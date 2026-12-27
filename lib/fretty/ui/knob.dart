import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../amp.dart';
import 'look.dart';

/// A knob that glides to a new value when the tone changes, and follows the
/// finger when it is turned. Drag up or right for more, double tap to put it
/// back where the tone had it.
class KnobView extends StatefulWidget {
  const KnobView(
      {super.key,
      required this.reading,
      required this.onTurn,
      required this.onReset,
      this.size = 66});
  final KnobReading reading;
  final ValueChanged<int> onTurn;
  final VoidCallback onReset;
  final double size;

  @override
  State<KnobView> createState() => _KnobViewState();
}

class _KnobViewState extends State<KnobView> {
  double? _held;
  bool _skip = false; // the rest of a double tap must not turn the knob

  void _start(DragStartDetails d) {
    if (_skip) return;
    setState(() => _held = widget.reading.value.toDouble());
  }

  void _reset() {
    _skip = true;
    setState(() => _held = null);
    HapticFeedback.lightImpact();
    widget.onReset();
  }

  void _move(DragUpdateDetails d) {
    final before = _held;
    if (before == null || _skip) return;
    // a full sweep takes about the length of a thumb's reach
    final next = (before + (d.delta.dx - d.delta.dy) * .5).clamp(0.0, 100.0);
    if (next.round() != before.round()) {
      if (next.round() == 0 || next.round() == 100) {
        HapticFeedback.lightImpact();
      }
      widget.onTurn(next.round());
    }
    setState(() => _held = next);
  }

  void _end() => setState(() {
        _held = null;
        _skip = false;
      });

  @override
  Widget build(BuildContext context) {
    final r = widget.reading;
    final value = _held?.round() ?? r.value;
    return Semantics(
      slider: true,
      enabled: r.works,
      label: r.label,
      value: '$value',
      increasedValue: '${math.min(100, value + 5)}',
      decreasedValue: '${math.max(0, value - 5)}',
      onIncrease: r.works ? () => widget.onTurn(math.min(100, value + 5)) : null,
      onDecrease: r.works ? () => widget.onTurn(math.max(0, value - 5)) : null,
      excludeSemantics: true,
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: !r.works
            ? const {}
            : {
                _KnobDrag: GestureRecognizerFactoryWithHandlers<_KnobDrag>(
                    _KnobDrag.new,
                    (g) => g
                      ..dragStartBehavior = DragStartBehavior.down
                      ..onStart = _start
                      ..onUpdate = _move
                      ..onEnd = ((_) => _end())
                      ..onCancel = _end
                      ..onDoubleTap = _reset),
              },
        child: Opacity(
          opacity: r.works ? 1 : .3,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(end: _held ?? r.value.toDouble()),
                duration: _held != null
                    ? Duration.zero
                    : const Duration(milliseconds: 550),
                curve: Curves.easeInOutCubic,
                builder: (_, v, __) => CustomPaint(
                    size: Size.square(widget.size), painter: _KnobPainter(v)),
              ),
              const SizedBox(height: 6),
              Text(r.label,
                  style: const TextStyle(
                      fontSize: 15,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      color: Look.ink)),
              Text(r.works ? '$value' : '–',
                  style: TextStyle(
                      fontSize: 15,
                      height: 1.25,
                      fontWeight:
                          _held != null ? FontWeight.w700 : FontWeight.w500,
                      color: _held != null ? Look.accent : Look.soft,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ),
        ),
      ),
    );
  }
}

/// Takes the finger at once, so that the page never scrolls under a knob.
class _KnobDrag extends PanGestureRecognizer {
  VoidCallback? onDoubleTap;
  DateTime _last = DateTime(0);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
    final now = DateTime.now();
    if (now.difference(_last) < const Duration(milliseconds: 300)) {
      _last = DateTime(0);
      onDoubleTap?.call();
    } else {
      _last = now;
    }
  }

  @override
  String get debugDescription => 'knob';
}

class _KnobPainter extends CustomPainter {
  const _KnobPainter(this.value);
  final double value;

  static const _from = math.pi * .75, _sweep = math.pi * 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final stroke = size.width * .085;
    final ring = Rect.fromCircle(center: c, radius: (size.width - stroke) / 2);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(ring, _from, _sweep, false, pen..color = Look.line);
    final turn = _sweep * value / 100;
    if (value > .5) {
      canvas.drawArc(ring, _from, turn, false, pen..color = Look.accent);
    }
    final r = size.width * .335;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF24282C));
    final dir = Offset(math.cos(_from + turn), math.sin(_from + turn));
    canvas.drawLine(
        c + dir * r * .48,
        c + dir * r * .86,
        Paint()
          ..color = Colors.white
          ..strokeWidth = size.width * .045
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_KnobPainter old) => old.value != value;
}
