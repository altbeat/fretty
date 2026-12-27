import 'package:flutter/foundation.dart';

import 'amp.dart';
import 'recorder.dart';

/// Finds the amp setting with which Bluetooth music is part of the recording,
/// by playing a chord over Bluetooth and listening for it on the cable.
class MusicTest extends ChangeNotifier {
  MusicTest(this.amp, this.recorder);
  final Amp amp;
  final Recorder recorder;

  /// Routing and mix. The first ones keep the guitar as it should be; the last
  /// ones only tell what the amp is able to do.
  static const tries = [(17, 50), (17, 0), (17, 25), (17, 75), (17, 100)];
  static const extra = [(1, 50), (16, 50), (18, 50)];

  bool running = false;
  int step = 0;
  int get steps => tries.length + 2;
  bool? works;
  String message = '';
  final List<String> report = [];
  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  void _tell() {
    if (!_gone) notifyListeners();
  }

  static Future<void> _pause(int ms) => Future.delayed(Duration(milliseconds: ms));

  Future<void> run() async {
    if (running) return;
    running = true;
    works = null;
    message = '';
    step = 0;
    report.clear();
    _tell();
    try {
      await _run();
    } finally {
      await recorder.toneOff();
      running = false;
      _tell();
    }
  }

  Future<double?> _hear(String name) async {
    final v = await recorder.listen(800);
    report.add('$name: ${v == null ? 'nothing' : '${v.round()} dB'}');
    step++;
    _tell();
    return v;
  }

  Future<void> _run() async {
    if (!amp.connected || recorder.state != RecorderState.ready) {
      message = 'Plug in the amp and connect Fretty to it first.';
      return;
    }
    final quiet = await _hear('silence');
    if (quiet == null) {
      message = 'No sound is coming in over USB.';
      return;
    }
    final trouble = await recorder.toneOn();
    if (trouble.isNotEmpty) {
      message = trouble;
      return;
    }
    // Bluetooth takes a moment before it is heard
    await _pause(1800);
    // clearly above what was there before, so that a hum can't pass for it
    bool clear(double? v) => v != null && v > quiet + 15 && v > -85;

    int? best;
    await _hear('as it was');
    for (final (mode, mix) in tries) {
      if (_gone || !amp.connected) return;
      amp.tryUsb(mode, mix);
      await _pause(600);
      if (clear(await _hear('routing $mode, mix $mix'))) {
        best = mix;
        break;
      }
    }
    if (best == null) {
      for (final (mode, mix) in extra) {
        if (_gone || !amp.connected) return;
        amp.tryUsb(mode, mix);
        await _pause(600);
        await _hear('routing $mode, mix $mix');
      }
    }
    works = best != null;
    amp.keepMusicTest(best != null, best ?? 50);
    message = best != null
        ? 'It works. Your music is recorded together with the guitar.'
        : 'The amp does not send Bluetooth music over USB with any of its '
            'settings. Send me a picture of this page.';
  }
}
