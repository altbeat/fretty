import 'dart:async';

import 'amp.dart';
import 'recorder.dart';

/// Gets the amp and the phone's sound ready for loops, in the right order:
/// the amp returns everything while the delay is measured, and only the guitar
/// after that.
class Looper {
  Looper(this.amp, this.recorder) {
    recorder.addListener(_follow);
  }
  final Amp amp;
  final Recorder recorder;
  bool _starting = false;
  bool _switching = false;

  /// The amp needs a moment to act on a setting sent by Bluetooth.
  static const _moment = Duration(milliseconds: 400);

  Future<void> open() async {
    if (_starting || recorder.loopOn) return;
    if (!recorder.armed || !amp.connected) return;
    _starting = true;
    try {
      amp.looping = false;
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
      _switching = false;
    } else if (!recorder.loopOn && !_starting && amp.looping) {
      amp.looping = false;
    }
  }

  void dispose() => recorder.removeListener(_follow);
}
