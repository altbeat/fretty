import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../looper.dart';
import '../recorder.dart';
import '../tone.dart';
import 'look.dart';

/// A small metronome, its arm leaning over while it ticks.
class MetronomeMark extends StatelessWidget {
  const MetronomeMark({super.key, this.on = false, this.color = Look.ink});
  final bool on;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: const Size(20, 22), painter: _Mark(on, color));
}

class _Mark extends CustomPainter {
  const _Mark(this.on, this.color);
  final bool on;
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawPath(
        Path()
          ..moveTo(s.width * .34, 1.5)
          ..lineTo(s.width * .66, 1.5)
          ..lineTo(s.width - 1.5, s.height - 1.5)
          ..lineTo(1.5, s.height - 1.5)
          ..close(),
        p);
    final foot = Offset(s.width / 2, s.height * .74);
    final a = on ? .55 : 0.0;
    canvas.drawLine(foot,
        foot + Offset(math.sin(a), -math.cos(a)) * s.height * .52, p);
    canvas.drawLine(Offset(4, s.height * .74),
        Offset(s.width - 4, s.height * .74), p);
  }

  @override
  bool shouldRepaint(_Mark o) => o.on != on || o.color != color;
}

/// Tempo and bar, for the looper or on its own.
class MetronomeSheet extends StatefulWidget {
  const MetronomeSheet(
      {super.key, required this.store, required this.recorder, this.looper});
  final ToneStore store;
  final Recorder recorder;

  /// Given inside the looper, where it also decides how long the loop gets.
  final Looper? looper;

  @override
  State<MetronomeSheet> createState() => _MetronomeSheetState();
}

class _MetronomeSheetState extends State<MetronomeSheet> {
  LoopSettings get s => widget.store.loop;
  Recorder get rec => widget.recorder;
  final List<DateTime> _taps = [];

  void _set(void Function(LoopSettings) change) {
    widget.store.setLoop(change);
    if (widget.looper == null && rec.ticking.value) {
      rec.tick(s.bpm, s.beats, s.tickLevel);
    }
  }

  void _tempo(int v) => _set((s) => s.bpm = v.clamp(40, 240));

  void _tap() {
    final now = DateTime.now();
    if (_taps.isNotEmpty && now.difference(_taps.last).inMilliseconds > 2000) {
      _taps.clear();
    }
    _taps.add(now);
    if (_taps.length > 6) _taps.removeAt(0);
    if (_taps.length < 3) return;
    final ms = _taps.last.difference(_taps.first).inMilliseconds /
        (_taps.length - 1);
    if (ms > 0) _tempo((60000 / ms).round());
  }

  @override
  void dispose() {
    widget.looper?.listening = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable:
            Listenable.merge([widget.store, rec.ticking, rec.loop]),
        builder: (context, _) {
          final looper = widget.looper;
          final loop = rec.loop.value;
          final fixed = looper != null && loop.state != LoopState.empty;
          final bpm = fixed && loop.bpm > 0 ? loop.bpm : s.bpm;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Look.side, 20, Look.side, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (looper != null)
                  _switch('Metronome', 'Counts one bar in before recording',
                      s.metronome, (v) => _set((s) => s.metronome = v),
                      style: Look.title)
                else
                  const Text('Metronome', style: Look.title),
                const SizedBox(height: 12),
                Row(children: [
                  _step(Icons.remove, 'Slower',
                      fixed ? null : () => _tempo(s.bpm - 1)),
                  Expanded(
                    child: Column(children: [
                      Text('$bpm',
                          style: const TextStyle(
                              fontSize: 54,
                              height: 1.1,
                              fontWeight: FontWeight.w700,
                              color: Look.ink,
                              fontFeatures: [FontFeature.tabularFigures()])),
                      Text(fixed ? 'The tempo of this loop' : 'beats a minute',
                          style: Look.note),
                    ]),
                  ),
                  _step(Icons.add, 'Faster',
                      fixed ? null : () => _tempo(s.bpm + 1)),
                ]),
                Slider(
                    value: s.bpm.toDouble(),
                    min: 40,
                    max: 240,
                    semanticFormatterCallback: (v) => '${v.round()} a minute',
                    onChanged: fixed
                        ? null
                        : (v) {
                            if (v.round() != s.bpm) _tempo(v.round());
                          }),
                Row(children: [
                  Expanded(
                      child: Block('Tap the tempo',
                          onTap: fixed ? null : _tap)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: looper == null
                        ? Block(rec.ticking.value ? 'Stop' : 'Start',
                            fill: rec.ticking.value ? Fill.black : Fill.orange,
                            onTap: () => rec.ticking.value
                                ? rec.tickStop()
                                : rec.tick(s.bpm, s.beats, s.tickLevel))
                        : Block(looper.listening ? 'Stop' : 'Listen',
                            fill: looper.listening ? Fill.black : Fill.grey,
                            onTap: fixed
                                ? null
                                : () => setState(() =>
                                    looper.listening = !looper.listening)),
                  ),
                ]),
                const SizedBox(height: 18),
                _choice('Beats in a bar', const [2, 3, 4, 6], s.beats,
                    (v) => '$v', (v) => _set((s) => s.beats = v)),
                if (looper != null) ...[
                  const SizedBox(height: 16),
                  _choice(
                      'Loop length in bars',
                      const [0, 1, 2, 4, 8],
                      s.bars,
                      (v) => v == 0 ? 'Free' : '$v',
                      (v) => _set((s) => s.bars = v)),
                  const SizedBox(height: 6),
                  Text(
                      s.bars == 0
                          ? 'You end it. It snaps to the nearest full bar.'
                          : 'Ends by itself, so nothing is cut at the join.',
                      style: Look.note),
                ],
                const SizedBox(height: 14),
                Row(children: [
                  const Text('Volume', style: Look.body),
                  Expanded(
                    child: Slider(
                        value: s.tickLevel,
                        max: 2,
                        semanticFormatterCallback: (v) =>
                            'Volume ${(v * 50).round()}',
                        onChanged: (v) => _set((s) => s.tickLevel = v)),
                  ),
                ]),
                if (looper != null)
                  _switch('Keep ticking', 'After the first recording too',
                      s.keepTicking, (v) => _set((s) => s.keepTicking = v)),
              ],
            ),
          );
        },
      );

  Widget _step(IconData icon, String name, VoidCallback? onTap) => SizedBox(
        width: 64,
        height: 56,
        child: Material(
          color: Look.tile,
          borderRadius: Look.radius,
          clipBehavior: Clip.antiAlias,
          child: IconButton(
              tooltip: name,
              onPressed: onTap,
              icon: Icon(icon, color: onTap == null ? Look.idle : Look.ink)),
        ),
      );

  Widget _choice(String name, List<int> values, int now,
          String Function(int) label, ValueChanged<int> onPick) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(name, style: Look.body),
        const SizedBox(height: 8),
        Row(children: [
          for (final v in values) ...[
            if (v != values.first) const SizedBox(width: 6),
            Expanded(
                child: Block(label(v),
                    height: 44,
                    fill: v == now ? Fill.black : Fill.grey,
                    onTap: () => onPick(v))),
          ],
        ]),
      ]);

  Widget _switch(String title, String note, bool value,
          ValueChanged<bool> onChanged,
          {TextStyle style = Look.body}) =>
      SwitchLine(
          title: title,
          note: note,
          value: value,
          onChanged: onChanged,
          style: style);
}

/// A switch with a line saying what it does.
class SwitchLine extends StatelessWidget {
  const SwitchLine(
      {super.key,
      required this.title,
      required this.note,
      required this.value,
      required this.onChanged,
      this.style = Look.body});
  final String title, note;
  final bool value;
  final ValueChanged<bool> onChanged;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: style),
                    Text(note, style: Look.note),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch(value: value, onChanged: onChanged),
            ]),
          ),
        ),
      );
}
