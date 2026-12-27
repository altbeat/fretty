import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum RecorderState { off, noAmp, asking, denied, ready, recording, failed }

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

  /// The Bluetooth speaker that music goes to, when there is one.
  String? music;

  /// Android sends the phone's sound to the USB port, where nobody hears it.
  bool soundLost = false;

  /// Developer options are unlocked on this phone.
  bool developer = false;

  /// How the latest recording measured.
  String last = '';
  bool get musicOnAmp =>
      music != null &&
      RegExp('nux|mighty|nga', caseSensitive: false).hasMatch(music!);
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
    final sound = m['sound'] as String? ?? 'phone';
    music = sound.startsWith('bluetooth:') ? sound.substring(10) : null;
    soundLost = armed && sound == 'usb';
    last = m['last'] as String? ?? '';
    developer = m['developer'] as bool? ?? false;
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
  Future<void> openBluetoothSettings() => _do('bluetoothSettings');
  Future<void> openDeveloperSettings() => _do('developerSettings');
  Future<void> openAboutPhone() => _do('aboutPhone');
  Future<void> chooseOutput() => _do('chooseOutput');
  Future<void> toBack() => _do('toBack');

  /// Plays the test chord over Bluetooth. Returns what is in the way, if
  /// anything.
  Future<String> toneOn() async {
    try {
      return await _channel.invokeMethod<String>('tone') ?? '';
    } on PlatformException catch (e) {
      return e.message ?? 'The test sound could not be played.';
    }
  }

  Future<void> toneOff() => _do('toneOff');

  /// How strongly the chord comes back over USB, in dB. Null when not heard.
  Future<double?> listen(int ms) async {
    try {
      return (await _channel.invokeMethod<num>('listen', ms))?.toDouble();
    } on PlatformException {
      return null;
    }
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
