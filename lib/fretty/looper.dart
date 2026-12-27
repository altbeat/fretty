import 'dart:async';

import 'package:flutter/foundation.dart';

import 'amp.dart';
import 'recorder.dart';

/// Gets the amp and the phone's sound ready for loops, in the right order:
/// the amp returns everything while the delay is measured, and only the guitar
/// after that.
class Looper {
  Looper(this.amp, this.recorder) {
    recorder.addListener(_follow);
    amp.store.addListener(_tell);
    bass.addListener(_tell);
  }
  final Amp amp;
  final Recorder recorder;
  bool _starting = false;

  /// The next layer is turned into a bass.
  final ValueNotifier<bool> bass = ValueNotifier(false);

  /// The metronome is heard now, to find the tempo.
  bool get listening => _listening;
  bool _listening = false;
  set listening(bool on) {
    _listening = on;
    _tell();
  }

  List<double> _told = const [];

  void _tell({bool always = false}) {
    if (!recorder.loopOn && !always) return;
    final s = amp.store.loop;
    double n(bool v) => v ? 1 : 0;
    final now = [
      n(s.fromTop), n(s.ring), n(s.metronome), s.bpm.toDouble(), //
      s.beats.toDouble(), s.bars.toDouble(), s.tickLevel, n(s.keepTicking),
      n(_listening), n(bass.value)
    ];
    if (!always && listEquals(now, _told)) return;
    _told = now;
    recorder.loopSet(now);
  }
  bool _switching = false;

  /// The amp needs a moment to act on a setting sent by Bluetooth.
  static const _moment = Duration(milliseconds: 400);

  Future<void> open() async {
    if (_starting || recorder.loopOn) return;
    if (!recorder.armed || !amp.connected) return;
    _starting = true;
    try {
      amp.looping = false;
      if (recorder.ticking.value) recorder.tickStop();
      _tell(always: true);
      amp.readyForMusic();
      await Future.delayed(_moment);
      await recorder.loopOpen();
    } finally {
      _starting = false;
    }
  }

  Future<void> _follow() async {
    if (recorder.loopSetup == LoopSetup.measured && !_switching) {
      _switching = true;
      amp.looping = true;
      await Future.delayed(_moment);
      await recorder.loopCheck();
      await recorder.loopVolume(amp.store.loop.volume);
      _switching = false;
    } else if (!recorder.loopOn && !_starting && amp.looping) {
      amp.looping = false;
    }
  }

  void dispose() {
    recorder.removeListener(_follow);
    amp.store.removeListener(_tell);
    bass.dispose();
  }
}
