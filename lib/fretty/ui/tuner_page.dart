import 'dart:async';

import 'package:flutter/material.dart';

import '../../bluetooth/devices/features/tuner.dart';
import '../amp.dart';
import 'amp_sheet.dart';
import 'look.dart';

/// The amp's own tuner, large enough to read from the floor.
class TunerScreen extends StatefulWidget {
  const TunerScreen({super.key, required this.amp});
  final Amp amp;

  @override
  State<TunerScreen> createState() => _TunerScreenState();
}

class _TunerScreenState extends State<TunerScreen> {
  static const notes = [
    'A', 'A#', 'B', 'C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#' //
  ];

  StreamSubscription<TunerData>? _sub;
  Timer? _quiet;
  bool _running = false;
  bool _hearing = false;
  int _note = 0, _off = 0;
  bool _muted = false;
  late bool _wasConnected = widget.amp.connected;

  @override
  void initState() {
    super.initState();
    widget.amp.addListener(_onAmp);
    if (_wasConnected) _begin();
  }

  void _begin() {
    final tuner = widget.amp.tuner;
    _sub ??= tuner.getTunerDataStream().listen(_onData);
    // the amp answers only the second question
    tuner.tunerRequestSettings();
    tuner.tunerRequestSettings();
  }

  void _onAmp() {
    if (!mounted || widget.amp.connected == _wasConnected) return;
    _wasConnected = widget.amp.connected;
    _running = false;
    _hearing = false;
    if (_wasConnected) _begin();
    setState(() {});
  }

  void _onData(TunerData d) {
    if (!mounted) return;
    if (!_running) {
      _running = true;
      widget.amp.tuner.tunerEnable(true);
      setState(() => _muted = d.muted);
      return;
    }
    final heard = !(d.note == 0 && d.cents == 0 && d.stringNumber == 0);
    setState(() {
      _muted = d.muted;
      _hearing = heard;
      if (heard) {
        _note = d.note % 12;
        _off = (d.cents - 50).clamp(-50, 50);
      }
    });
    _quiet?.cancel();
    _quiet = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _hearing = false);
    });
  }

  @override
  void dispose() {
    _quiet?.cancel();
    _sub?.cancel();
    widget.amp.removeListener(_onAmp);
    if (widget.amp.connected) widget.amp.tuner.tunerEnable(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final good = _hearing && _off.abs() <= 3;
    final colour = !_hearing
        ? Look.idle
        : good
            ? Look.green
            : Look.accent;
    final hint = !widget.amp.connected
        ? 'Connect the amp to tune'
        : !_hearing
            ? 'Play one string'
            : good
                ? 'In tune'
                : _off < 0
                    ? 'Tune up'
                    : 'Tune down';
    return AnnotatedRegion(
      value: Look.bars,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Look.side, 0, Look.side, 16),
            child: Column(
              children: [
                Row(children: [
                  Transform.translate(
                    offset: const Offset(-12, 0),
                    child: IconButton(
                        tooltip: 'Back to tones',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back, color: Look.ink)),
                  ),
                  const Spacer(),
                  ListenableBuilder(
                      listenable: widget.amp,
                      builder: (_, __) =>
                          AmpLine(amp: widget.amp, short: true)),
                ]),
                const Spacer(),
                Text(_hearing ? notes[_note] : '–',
                    style: TextStyle(
                        fontSize: 132,
                        height: 1,
                        fontWeight: FontWeight.w700,
                        color: _hearing ? Look.ink : Look.idle)),
                const SizedBox(height: 36),
                SizedBox(
                  height: 76,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: _hearing ? _off / 50 : 0),
                    duration: const Duration(milliseconds: 140),
                    builder: (_, v, __) => CustomPaint(
                        size: Size.infinite,
                        painter: _ScalePainter(v, colour, _hearing)),
                  ),
                ),
                const SizedBox(height: 28),
                Text(hint,
                    style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                        color: _hearing ? colour : Look.soft)),
                const Spacer(flex: 2),
                Block('Silent while tuning',
                    fill: _muted ? Fill.black : Fill.grey,
                    onTap: widget.amp.connected && _running
                        ? () => widget.amp.tuner.tunerMute(!_muted)
                        : null),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScalePainter extends CustomPainter {
  const _ScalePainter(this.at, this.colour, this.active);
  final double at;
  final Color colour;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()..strokeCap = StrokeCap.round;
    final mid = size.width / 2, reach = size.width / 2 - 8;
    for (int i = -10; i <= 10; i++) {
      final x = mid + reach * i / 10;
      final h = i == 0 ? size.height : (i % 5 == 0 ? 34.0 : 20.0);
      canvas.drawLine(
          Offset(x, (size.height - h) / 2),
          Offset(x, (size.height + h) / 2),
          pen
            ..strokeWidth = i == 0 ? 3 : 2
            ..color = i == 0 ? Look.ink : const Color(0xFFC9CDD3));
    }
    if (!active) return;
    final x = mid + reach * at;
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: Offset(x, size.height / 2), width: 12, height: 58),
            const Radius.circular(6)),
        Paint()..color = colour);
  }

  @override
  bool shouldRepaint(_ScalePainter old) =>
      old.at != at || old.colour != colour || old.active != active;
}
