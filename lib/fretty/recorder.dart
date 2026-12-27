import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum MusicState { off, asking, checking, on, failed }

enum RecorderState { off, noAmp, asking, denied, ready, recording, failed }

enum LoopSetup { off, measuring, measured, checking, ready, failed }

enum LoopState {
  empty,
  recording,
  playing,
  adding,
  stopped,
  counting,
  waiting
}

/// Where the loop stands.
@immutable
class Loop {
  final LoopState state;
  final int place, length; // ms
  final int layers;
  final bool undone; // the latest layer was taken off
  final int stumbles; // times the phone was too slow
  final int beat; // in the bar, from 1, or 0
  final int until; // beats until recording, or ms until a layer starts
  final bool mayAdd;
  final int bpm, bars; // of the loop, 0 without one

  const Loop(
      {this.state = LoopState.empty,
      this.place = 0,
      this.length = 0,
      this.layers = 0,
      this.undone = false,
      this.stumbles = 0,
      this.beat = 0,
      this.until = 0,
      this.mayAdd = false,
      this.bpm = 0,
      this.bars = 0});

  factory Loop.read(List<int> v) => Loop(
      state: LoopState.values[v[0]],
      place: v[1],
      length: v[2],
      layers: v[3],
      undone: v[4] != 0,
      stumbles: v[6],
      beat: v[7],
      until: v[8],
      mayAdd: v[9] != 0,
      bpm: (v[10] / 10).round(),
      bars: v[11]);

  bool get canUndo => layers > 1;
  bool get turning =>
      state == LoopState.playing ||
      state == LoopState.adding ||
      state == LoopState.waiting;
}

/// One layer of the loop.
@immutable
class LoopLayer {
  final int id;
  final bool on, undone, bass;
  final double level;
  final List<double> shape; // its loudness along the loop
  const LoopLayer(
      this.id, this.on, this.level, this.undone, this.bass, this.shape);

  bool get heard => on && !undone;

  static const _steps = 90;
  static List<LoopLayer> read(List<double> v) => [
        for (int i = 0; i + 5 + _steps <= v.length; i += 5 + _steps)
          LoopLayer(v[i].toInt(), v[i + 1] != 0, v[i + 2], v[i + 3] != 0,
              v[i + 4] != 0, v.sublist(i + 5, i + 5 + _steps)),
      ];
}

class Recording {
  final String id;
  final String name;
  final Duration length;
  const Recording(this.id, this.name, this.length);
}

/// The phone's side of recording. The work happens in Kotlin, in a service
/// that goes on when the app is closed; this only shows and steers it.
class Recorder extends ChangeNotifier {
  Recorder() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('fretty/recorder');
  static const bars = 48;

  RecorderState state = RecorderState.off;
  String problem = '';
  String details = '';

  /// Music from other apps, on its way to the amp through the cable.
  MusicState music = MusicState.off;
  String musicProblem = '';
  bool musicHeard = false;
  bool musicPossible = true;
  bool get musicOn => music == MusicState.on || music == MusicState.checking;

  LoopSetup loopSetup = LoopSetup.off;
  String loopProblem = '';
  bool get loopOn =>
      loopSetup != LoopSetup.off && loopSetup != LoopSetup.failed;

  /// Changes many times a second.
  final ValueNotifier<Loop> loop = ValueNotifier(const Loop());
  final ValueNotifier<List<LoopLayer>> layers = ValueNotifier(const []);

  /// The metronome outside the looper.
  final ValueNotifier<bool> ticking = ValueNotifier(false);

  /// How the latest recording measured.
  String last = '';
  bool canShare = true;
  String? playing;
  List<Recording> recordings = const [];

  /// Changes many times a second, so it is kept apart from the rest.
  final ValueNotifier<Meter> meter = ValueNotifier(Meter.empty);

  int _saved = -1;
  bool _askedToNotify = false;

  bool get armed =>
      state == RecorderState.ready || state == RecorderState.recording;
  bool get isRecording => state == RecorderState.recording;

  Future<dynamic> _onCall(MethodCall call) async {
    if (call.method == 'state') _read(call.arguments as Map);
    if (call.method == 'loop') {
      final v = (call.arguments as List).cast<int>();
      loop.value = Loop.read(v);
    }
    if (call.method == 'layers') {
      layers.value =
          LoopLayer.read((call.arguments as List).cast<num>().map((x) => x.toDouble()).toList());
    }
    if (call.method == 'level') {
      final m = call.arguments as Map;
      meter.value = meter.value.add((m['level'] as num).toDouble(),
          Duration(milliseconds: (m['ms'] as num).toInt()));
    }
  }

  void _read(Map m) {
    final before = state;
    state = switch (m['state']) {
      'NO_AMP' => RecorderState.noAmp,
      'ASKING' => RecorderState.asking,
      'DENIED' => RecorderState.denied,
      'READY' => RecorderState.ready,
      'RECORDING' => RecorderState.recording,
      'FAILED' => RecorderState.failed,
      _ => RecorderState.off,
    };
    problem = m['problem'] as String? ?? '';
    details = m['details'] as String? ?? '';
    music = switch (m['music']) {
      'ASKING' => MusicState.asking,
      'CHECKING' => MusicState.checking,
      'ON' => MusicState.on,
      'FAILED' => MusicState.failed,
      _ => MusicState.off,
    };
    musicProblem = m['musicProblem'] as String? ?? '';
    musicHeard = m['musicHeard'] as bool? ?? false;
    musicPossible = m['musicPossible'] as bool? ?? true;
    loopSetup = switch (m['loop']) {
      'MEASURING' => LoopSetup.measuring,
      'MEASURED' => LoopSetup.measured,
      'CHECKING' => LoopSetup.checking,
      'READY' => LoopSetup.ready,
      'FAILED' => LoopSetup.failed,
      _ => LoopSetup.off,
    };
    loopProblem = m['loopProblem'] as String? ?? '';
    if (loopSetup != LoopSetup.ready) {
      loop.value = const Loop();
      layers.value = const [];
    }
    last = m['last'] as String? ?? '';
    canShare = m['canShare'] as bool? ?? true;
    playing = m['playing'] as String?;
    if (!armed) meter.value = Meter.empty;
    if (state == RecorderState.recording && before != state) {
      meter.value = Meter.empty;
    }
    final saved = m['saved'] as int? ?? 0;
    if (saved != _saved) {
      _saved = saved;
      refresh();
    }
    notifyListeners();
  }

  Future<void> _do(String what, [Object? argument]) async {
    try {
      final m = await _channel.invokeMethod(what, argument);
      if (m is Map) _read(m);
    } on MissingPluginException {
      // not on this kind of device
    } on PlatformException catch (e) {
      debugPrint('Recorder: $e');
    }
  }

  Future<void> update() => _do('state');

  /// Take hold of the amp's USB port, if it is plugged in.
  Future<void> arm() async {
    if (armed) return update();
    if (!_askedToNotify) {
      _askedToNotify = true;
      try {
        // the buttons in the notification shade need this on newer phones
        await Permission.notification.request();
      } catch (_) {}
    }
    await _do('arm');
  }

  Future<void> close() => _do('close');
  Future<void> record() => _do('record');
  Future<void> stop() => _do('stop');
  Future<void> play(Recording r) => _do('play', r.id);
  Future<void> stopPlaying() => _do('stopPlaying');
  Future<void> share(Recording r) => _do('share', r.id);
  Future<void> toBack() => _do('toBack');

  /// Whether Android's recording permission, which music needs, is there.
  Future<bool> musicAllowed() async {
    try {
      return await Permission.microphone.isGranted;
    } catch (_) {
      return true;
    }
  }

  /// Asks for the permission and then for the music itself.
  Future<void> addMusic(double gain) async {
    try {
      final p = await Permission.microphone.request();
      if (p.isPermanentlyDenied) {
        await openAppSettings();
        return;
      }
      if (!p.isGranted) return;
    } catch (_) {}
    await setMusicGain(gain);
    await _do('musicOn');
  }

  Future<void> removeMusic() => _do('musicOff');
  Future<void> setMusicGain(double gain) => _do('musicGain', gain);

  Future<void> loopOpen() => _do('loopOpen');
  Future<void> loopCheck() => _do('loopCheck');

  /// [at] is the time stamp of the touch itself.
  Future<void> loopTap(Duration at) => _do('loopTap', at.inMilliseconds);
  Future<void> loopStop() => _do('loopStop');
  Future<void> loopUndo() => _do('loopUndo');
  Future<void> loopClear() => _do('loopClear');
  Future<void> loopVolume(double v) => _do('loopVolume', v);
  Future<void> loopClose() => _do('loopClose');
  Future<void> loopSet(List<double> wishes) =>
      _do('loopSet', Float64List.fromList(wishes));
  Future<void> loopLayer(LoopLayer l, {bool? on, double? level}) =>
      _do('loopLayer', [l.id, on ?? l.on, level ?? l.level]);
  Future<void> loopRemove(LoopLayer l) => _do('loopRemove', l.id);
  Future<void> loopBass(LoopLayer l, bool on) => _do('loopBass', [l.id, on]);

  /// How strong a layer is from low to high, in dB. Empty when it can't tell.
  Future<List<double>> loopCurve(LoopLayer l) async {
    try {
      final v = await _channel.invokeMethod('loopCurve', l.id);
      return v is List ? v.cast<num>().map((x) => x.toDouble()).toList() : [];
    } on MissingPluginException {
      return [];
    } on PlatformException {
      return [];
    }
  }

  Future<void> tick(int bpm, int beats, double level) {
    ticking.value = true;
    return _do('tick',
        Float64List.fromList([bpm.toDouble(), beats.toDouble(), level]));
  }

  Future<void> tickStop() {
    ticking.value = false;
    return _do('tickStop');
  }

  Future<void> delete(Recording r) async {
    await _do('delete', r.id);
    await refresh();
  }

  String? _label;

  /// New recordings are named after the tone playing now.
  void setLabel(String label) {
    if (label == _label) return;
    _label = label;
    _do('label', label);
  }

  Future<void> refresh() async {
    try {
      final list = await _channel.invokeMethod<List>('list') ?? const [];
      recordings = [
        for (final r in list.cast<Map>())
          Recording(r['id'] as String, r['name'] as String,
              Duration(milliseconds: (r['ms'] as num).toInt()))
      ];
      notifyListeners();
    } on MissingPluginException {
      // not on this kind of device
    } on PlatformException catch (e) {
      debugPrint('Recorder: $e');
    }
  }
}

/// The last few seconds of loudness, and how long the recording is.
@immutable
class Meter {
  final List<double> levels;
  final Duration time;

  /// Counts down after a peak that hit the ceiling.
  final int hot;
  const Meter(this.levels, this.time, this.hot);

  static const empty = Meter([], Duration.zero, 0);

  bool get tooLoud => hot > 0;

  Meter add(double level, Duration time) => Meter(
      [
        ...levels.length >= Recorder.bars
            ? levels.sublist(levels.length - Recorder.bars + 1)
            : levels,
        level.clamp(0.0, 1.0)
      ],
      time,
      level > .985 ? 40 : (hot > 0 ? hot - 1 : 0));
}

String clock(Duration d) {
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  final m = d.inMinutes % 60;
  return d.inHours > 0
      ? '${d.inHours}:${m.toString().padLeft(2, '0')}:$s'
      : '$m:$s';
}
