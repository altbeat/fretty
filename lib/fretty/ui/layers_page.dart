import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../recorder.dart';
import 'look.dart';

/// One colour for each layer, by its number and never by its place in a list.
/// Checked to stay apart for colour-blind eyes.
Color layerColor(int id) => const [
      Color(0xFF257DE0),
      Color(0xFFF47230),
      Color(0xFF00B894),
      Color(0xFFF2A600),
      Color(0xFFEE7FAC),
      Color(0xFF008A17),
      Color(0xFF6A4CE2),
      Color(0xFFEC4647),
    ][(id - 1) % 8];

/// All layers under each other, small, with the place in the loop.
class LayersStrip extends StatelessWidget {
  const LayersStrip(
      {super.key, required this.layers, required this.loop, this.onTap});
  final List<LoopLayer> layers;
  final Loop loop;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '${layers.length} layers. Open',
        child: Material(
          color: Look.tile,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
              child: Row(children: [
                Expanded(
                  child: SizedBox(
                    height: (layers.length * 22.0).clamp(30, 76),
                    child: CustomPaint(
                        painter: ShapePainter(layers, _at(loop)),
                        size: Size.infinite),
                  ),
                ),
                const Icon(Icons.chevron_right, color: Look.soft),
              ]),
            ),
          ),
        ),
      );
}

double? _at(Loop l) => l.turning && l.length > 0 ? l.place / l.length : null;

/// Loudness along the loop, one lane for each layer.
class ShapePainter extends CustomPainter {
  const ShapePainter(this.layers, this.at);
  final List<LoopLayer> layers;
  final double? at;

  @override
  void paint(Canvas canvas, Size size) {
    if (layers.isEmpty) return;
    double top = .02;
    for (final l in layers) {
      top = math.max(top, l.shape.reduce(math.max));
    }
    final lane = size.height / layers.length;
    for (final (k, l) in layers.indexed) {
      final mid = lane * (k + .5), step = size.width / l.shape.length;
      final p = Paint()
        ..color = l.heard ? layerColor(l.id) : const Color(0xFFC4C8CE)
        ..strokeCap = StrokeCap.round
        ..strokeWidth = math.max(1.5, step * .6);
      for (final (i, v) in l.shape.indexed) {
        // quiet notes should still be seen
        final h = math.max(.6, math.sqrt(v / top) * (lane / 2 - 1.5));
        final x = step * (i + .5);
        canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), p);
      }
    }
    if (at != null) {
      final x = size.width * at!.clamp(0, 1);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height),
          Paint()..color = Look.ink..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(ShapePainter o) => o.layers != layers || o.at != at;
}

/// Every layer with its own picture, volume and sound, and one chart of where
/// each of them sits between low and high.
class LayersPage extends StatefulWidget {
  const LayersPage({super.key, required this.recorder});
  final Recorder recorder;

  @override
  State<LayersPage> createState() => _LayersPageState();
}

class _LayersPageState extends State<LayersPage> {
  Recorder get rec => widget.recorder;
  final Map<int, List<double>> _curves = {};
  String _known = '';
  Timer? _soon;

  @override
  void initState() {
    super.initState();
    rec.layers.addListener(_check);
    rec.loop.addListener(_check);
    _check();
  }

  @override
  void dispose() {
    _soon?.cancel();
    rec.layers.removeListener(_check);
    rec.loop.removeListener(_check);
    super.dispose();
  }

  /// Measures again when a layer came, went, or changed its sound.
  void _check() {
    final s = rec.loop.value.state;
    final busy = s == LoopState.recording || s == LoopState.adding;
    final now = [
      for (final l in rec.layers.value) '${l.id}${l.bass}',
      busy
    ].join(' ');
    if (now == _known) return;
    final first = _known.isEmpty;
    _known = now;
    _soon?.cancel();
    if (busy) return;
    // what still rings belongs to the layer as well
    _soon = Timer(Duration(milliseconds: first ? 0 : 1300), _measure);
  }

  Future<void> _measure() async {
    final fresh = <int, List<double>>{};
    for (final l in rec.layers.value) {
      final c = await rec.loopCurve(l);
      if (c.isNotEmpty) fresh[l.id] = c;
    }
    if (!mounted) return;
    setState(() => _curves
      ..clear()
      ..addAll(fresh));
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
        value: Look.bars,
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: ListenableBuilder(
              listenable: Listenable.merge([rec, rec.layers, rec.loop]),
              builder: (context, _) {
                final layers = rec.layers.value;
                return ListView(
                  padding: EdgeInsets.fromLTRB(Look.side, 0, Look.side,
                      24 + MediaQuery.paddingOf(context).bottom),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Transform.translate(
                        offset: const Offset(-12, 0),
                        child: IconButton(
                            tooltip: 'Back',
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.arrow_back,
                                color: Look.ink)),
                      ),
                    ),
                    const Text('Layers', style: Look.title),
                    const SizedBox(height: 14),
                    if (layers.isEmpty)
                      const Text('Record a loop first.', style: Look.note)
                    else ...[
                      const Text('Low to high', style: Look.body),
                      const Text(
                          'Where two layers peak in the same place, they cover '
                          'each other.',
                          style: Look.note),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 170,
                        child: CustomPaint(
                            painter: CurvePainter(layers, _curves),
                            size: Size.infinite),
                      ),
                      const SizedBox(height: 18),
                      for (final (i, l) in layers.indexed)
                        _LayerCard(
                            key: ValueKey(l.id),
                            number: i + 1,
                            layer: l,
                            loop: rec.loop.value,
                            recorder: rec),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      );
}

class _LayerCard extends StatelessWidget {
  const _LayerCard(
      {super.key,
      required this.number,
      required this.layer,
      required this.loop,
      required this.recorder});
  final int number;
  final LoopLayer layer;
  final Loop loop;
  final Recorder recorder;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Look.line))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                      color: layerColor(layer.id), shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(
                      'Layer $number${layer.undone ? ', undone' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Look.body)),
              _pill('Bass', layer.bass, () {
                HapticFeedback.selectionClick();
                recorder.loopBass(layer, !layer.bass);
              }),
              const SizedBox(width: 6),
              _pill('Mute', !layer.on,
                  () => recorder.loopLayer(layer, on: !layer.on)),
              IconButton(
                  tooltip: 'Delete layer $number',
                  onPressed: () => recorder.loopRemove(layer),
                  icon: const Icon(Icons.delete_outline, color: Look.soft)),
            ]),
            const SizedBox(height: 4),
            SizedBox(
              height: 44,
              child: CustomPaint(
                  painter: ShapePainter([layer], _at(loop)),
                  size: Size.infinite),
            ),
            SliderTheme(
              data: SliderTheme.of(context)
                  .copyWith(overlayShape: SliderComponentShape.noOverlay),
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Slider(
                    value: layer.level.clamp(0, 1.5),
                    max: 1.5,
                    semanticFormatterCallback: (v) =>
                        'Volume of layer $number ${(v * 100).round()}',
                    onChanged: (v) => recorder.loopLayer(layer, level: v)),
              ),
            ),
          ],
        ),
      );

  Widget _pill(String name, bool on, VoidCallback onTap) => SizedBox(
      width: 66,
      child: Block(name,
          height: 38,
          textSize: 14.5,
          fill: on ? Fill.black : Fill.grey,
          onTap: onTap));
}

/// Strength from 35 Hz to 7 kHz, one line for each layer.
class CurvePainter extends CustomPainter {
  CurvePainter(this.layers, this.curves);
  final List<LoopLayer> layers;
  final Map<int, List<double>> curves;

  static const _low = 35.0, _span = 200.0, _range = 42.0;

  static double _x(double hz, double w) =>
      math.log(hz / _low) / math.log(_span) * w;

  void _text(Canvas c, String s, Offset at,
      {Color color = Look.soft, FontWeight weight = FontWeight.w500}) {
    final t = TextPainter(
        text: TextSpan(
            text: s,
            style: TextStyle(
                fontFamily: 'Hanken',
                fontSize: 13,
                fontWeight: weight,
                color: color)),
        textDirection: TextDirection.ltr)
      ..layout();
    t.paint(c, at - Offset(t.width / 2, 0));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height - 24;
    final grid = Paint()..color = Look.line;
    for (final hz in const [100.0, 400.0, 1600.0]) {
      final x = _x(hz, w);
      canvas.drawLine(Offset(x, 0), Offset(x, h), grid);
    }
    canvas.drawLine(Offset(0, h), Offset(w, h), grid);
    for (final (name, a, b) in const [
      ('Bass', 35.0, 100.0),
      ('Low mids', 100.0, 400.0),
      ('Mids', 400.0, 1600.0),
      ('Treble', 1600.0, 7000.0)
    ]) {
      _text(canvas, name, Offset((_x(a, w) + _x(b, w)) / 2, h + 5));
    }
    double top = -200;
    for (final l in layers) {
      for (final v in curves[l.id] ?? const <double>[]) {
        top = math.max(top, v);
      }
    }
    canvas.clipRect(Rect.fromLTRB(-2, -2, w + 2, h + 1));
    for (final (i, l) in layers.indexed) {
      final c = curves[l.id];
      if (c == null) continue;
      final path = Path();
      int peak = 0;
      Offset at(int k) => Offset(w * k / (c.length - 1),
          ((top - c[k]) / _range).clamp(0, 1.1) * (h - 20) + 18);
      for (int k = 0; k < c.length; k++) {
        if (c[k] > c[peak]) peak = k;
        k == 0
            ? path.moveTo(at(k).dx, at(k).dy)
            : path.lineTo(at(k).dx, at(k).dy);
      }
      final color = layerColor(l.id);
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = l.heard ? 2.4 : 1.2
            ..strokeJoin = StrokeJoin.round
            ..color = l.heard ? color : color.withValues(alpha: .4));
      final p = at(peak);
      _text(canvas, '${i + 1}',
          Offset(p.dx.clamp(6, w - 6), math.max(0, p.dy - 18)),
          color: Look.ink, weight: FontWeight.w700);
    }
  }

  @override
  bool shouldRepaint(CurvePainter o) =>
      o.layers != layers || o.curves != curves || true;
}
