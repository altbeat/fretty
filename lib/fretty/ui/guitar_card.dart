import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tone.dart';
import 'look.dart';

/// Where to put the pickup switch and the two knobs, drawn as on the guitar.
class GuitarStrip extends StatelessWidget {
  const GuitarStrip({super.key, required this.setup, this.onTap});
  final GuitarSetup setup;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: onTap != null,
        label: '${setup.pickup.label}, volume ${setup.volume}, '
            'tone ${setup.tone} on the guitar',
        excludeSemantics: true,
        child: ClipRRect(
          borderRadius: Look.radius,
          child: CustomPaint(
            painter: const Wood(),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                child: SizedBox(
                  height: 60,
                  child: Row(children: [
                    const SizedBox(width: 10),
                    PickupSwitch(pickup: setup.pickup),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(setup.pickup.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.15),
                          style: Look.body.copyWith(height: 1.15)),
                    ),
                    _knob('Vol', setup.volume),
                    const SizedBox(width: 8),
                    _knob('Tone', setup.tone),
                    const SizedBox(width: 12),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _knob(String name, int value) => SizedBox(
        width: 40,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CustomPaint(size: const Size.square(28), painter: _Knob(value)),
          const SizedBox(height: 2),
          Text('$name $value',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              textScaler: TextScaler.noScaling,
              style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                  color: Look.ink)),
        ]),
      );
}

class _Knob extends CustomPainter {
  const _Knob(this.value);
  final int value;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = Look.ink);
    final a = math.pi * (.75 + 1.5 * value / 10);
    final way = Offset(math.cos(a), math.sin(a));
    canvas.drawLine(
        c + way * r * .35,
        c + way * r * .8,
        Paint()
          ..color = Look.cream
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_Knob oldDelegate) => oldDelegate.value != value;
}

/// The five-way switch: neck to the left, bridge to the right.
class PickupSwitch extends StatelessWidget {
  const PickupSwitch({super.key, required this.pickup, this.onPick});
  final Pickup pickup;
  final ValueChanged<Pickup>? onPick;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
        tween: Tween(end: 1 - pickup.index / 4),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        builder: (context, double at, _) => CustomPaint(
            size: const Size(104, 40), painter: _Switch(at)),
      );
}

class _Switch extends CustomPainter {
  const _Switch(this.at);
  final double at;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(9)),
        Paint()..color = Look.ink);
    final left = 22.0, right = size.width - 22, y = size.height / 2;
    canvas.drawLine(
        Offset(left - 5, y),
        Offset(right + 5, y),
        Paint()
          ..color = const Color(0xFF000000)
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round);
    for (int i = 0; i < 5; i++) {
      canvas.drawCircle(Offset(left + (right - left) * i / 4, y), 1.4,
          Paint()..color = const Color(0xFF6B7078));
    }
    final x = left + (right - left) * at;
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(x, y), width: 11, height: 26),
            const Radius.circular(5)),
        Paint()..color = Look.cream);
    for (final (name, at) in [('N', 9.0), ('B', size.width - 9)]) {
      final t = TextPainter(
          text: TextSpan(
              text: name,
              style: const TextStyle(
                  fontFamily: 'Hanken',
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFC9CDD3))),
          textDirection: TextDirection.ltr)
        ..layout();
      t.paint(canvas, Offset(at - t.width / 2, y - t.height / 2));
    }
  }

  @override
  bool shouldRepaint(_Switch oldDelegate) => oldDelegate.at != at;
}

/// Natural satin wood, quiet enough to read on.
class Wood extends CustomPainter {
  const Wood();

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(
        all,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFFF0D7A6),
                Color(0xFFE9CB93),
                Color(0xFFE2BF82)
              ]).createShader(all));
    final r = math.Random(11);
    final w = size.width, h = size.height;
    for (double y = -6; y < h + 6; y += 3 + r.nextDouble() * 6) {
      final lift = 9 * math.exp(-math.pow((y / h - .35) / .5, 2));
      final k = (r.nextDouble() - .5) * 5;
      canvas.drawPath(
          Path()
            ..moveTo(0, y)
            ..cubicTo(w * .28, y + k, w * .42, y + lift, w * .56, y + lift)
            ..cubicTo(w * .7, y + lift, w * .82, y - k, w, y + k),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = .6 + r.nextDouble() * 1.2
            ..color = const Color(0xFF9A6428)
                .withValues(alpha: .06 + r.nextDouble() * .12));
    }
  }

  @override
  bool shouldRepaint(Wood oldDelegate) => false;
}
