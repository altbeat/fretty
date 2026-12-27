import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../amp.dart';
import '../looper.dart';
import '../recorder.dart';
import '../tone.dart';
import 'amp_sheet.dart';
import 'cables.dart';
import 'layers_page.dart';
import 'look.dart';
import 'metronome.dart';

/// What the looper needs, and the way into it.
class LoopView extends StatefulWidget {
  const LoopView(
      {super.key,
      required this.amp,
      required this.recorder,
      required this.looper});
  final Amp amp;
  final Recorder recorder;
  final Looper looper;

  @override
  State<LoopView> createState() => _LoopViewState();
}

class _LoopViewState extends State<LoopView> {
  Amp get amp => widget.amp;
  Recorder get rec => widget.recorder;

  @override
  void initState() {
    super.initState();
    rec.arm();
  }

  void _open() {
    if (!rec.loopOn) widget.looper.open();
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            LoopPage(amp: amp, recorder: rec, looper: widget.looper)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: rec,
        builder: (context, _) => ListView(
          key: const PageStorageKey('loop'),
          padding: const EdgeInsets.fromLTRB(Look.side, 4, Look.side, 24),
          children: [
            AmpLine(amp: amp),
            const SizedBox(height: 4),
            const Text('Looper', style: Look.title),
            const SizedBox(height: 4),
            const Text('Play over yourself, layer by layer.', style: Look.note),
            const SizedBox(height: 14),
            Cables(amp: amp, recorder: rec),
            const SizedBox(height: 18),
            Block(rec.loopOn ? 'Back to the looper' : 'Open the looper',
                fill: Fill.orange,
                height: 64,
                textSize: 18,
                onTap: rec.armed && amp.connected ? _open : null),
            if (rec.loopOn) ...[
              const SizedBox(height: 8),
              Block('End the loop', onTap: rec.loopClose),
            ],
            const SizedBox(height: 26),
            for (final (what, how) in const [
              ('Tap', 'Records, then loops, then adds a layer'),
              ('Bass', 'Your next layer comes back one octave lower. Pick '
                  'single notes with a clean tone'),
              ('Undo', 'Takes off the last layer, or puts it back'),
              ('Stop', 'Stops the loop. Once stopped it becomes Clear'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(what, style: Look.body),
                    Text(how, style: Look.note),
                  ],
                ),
              ),
            const Text('A bare toe works on the screen, a shoe does not.',
                style: Look.note),
          ],
        ),
      );
}

/// The pedal itself: nearly all of the screen is one button.
class LoopPage extends StatefulWidget {
  const LoopPage(
      {super.key,
      required this.amp,
      required this.recorder,
      required this.looper});
  final Amp amp;
  final Recorder recorder;
  final Looper looper;

  @override
  State<LoopPage> createState() => _LoopPageState();
}

class _LoopPageState extends State<LoopPage> {
  Recorder get rec => widget.recorder;
  Looper get looper => widget.looper;
  LoopSettings get set => widget.amp.store.loop;

  @override
  void initState() {
    super.initState();
    // a toe must not pull down the shade or leave the app
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
        overlays: SystemUiOverlay.values);
    super.dispose();
  }

  void _touch(Duration at) {
    if (!rec.armed) return;
    if (rec.loopSetup == LoopSetup.ready) {
      HapticFeedback.heavyImpact();
      rec.loopTap(at);
    } else if (!rec.loopOn) {
      widget.looper.open();
    }
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
        value: Look.bars,
        child: Scaffold(
          body: SafeArea(
            child: ListenableBuilder(
              listenable: Listenable.merge(
                  [rec, rec.layers, widget.amp.store, looper.bass]),
              builder: (context, _) => ValueListenableBuilder(
                valueListenable: rec.loop,
                builder: (context, Loop l, _) => _page(context, l),
              ),
            ),
          ),
        ),
      );

  Widget _page(BuildContext context, Loop l) {
    final ready = rec.armed && rec.loopSetup == LoopSetup.ready;
    final stopped = l.state == LoopState.stopped;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 12, 0),
          child: SizedBox(
            height: 52,
            child: Row(children: [
              IconButton(
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back, color: Look.ink)),
              const Spacer(),
              _Chip(
                  name: 'Metronome',
                  on: set.metronome,
                  onTap: () => showSheet(
                      context,
                      (_) => MetronomeSheet(
                          store: widget.amp.store,
                          recorder: rec,
                          looper: looper)),
                  child: (color) => Row(children: [
                        MetronomeMark(on: set.metronome, color: color),
                        const SizedBox(width: 7),
                        Text(
                            set.metronome
                                ? '${l.bpm > 0 ? l.bpm : set.bpm}'
                                : 'Off',
                            textScaler: TextScaler.noScaling,
                            style: _chipText.copyWith(color: color)),
                      ])),
              const SizedBox(width: 8),
              _Chip(
                  name: 'Next layer as bass',
                  on: looper.bass.value,
                  onTap: () => looper.bass.value = !looper.bass.value,
                  child: (color) => Text('Bass',
                      textScaler: TextScaler.noScaling,
                      style: _chipText.copyWith(color: color))),
              const SizedBox(width: 8),
              _Chip(
                  name: 'Looper settings',
                  on: false,
                  onTap: () => showSheet(context,
                      (_) => LoopSheet(amp: widget.amp, recorder: rec)),
                  child: (color) => Icon(Icons.tune, size: 21, color: color)),
            ]),
          ),
        ),
        if (rec.layers.value.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: LayersStrip(
                layers: rec.layers.value,
                loop: l,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => LayersPage(recorder: rec)))),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: _big(l, ready),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: math.max(96, MediaQuery.sizeOf(context).height * .16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(width: 12),
              Expanded(
                child: Pad(
                  key: const ValueKey('loop-stop'),
                  rest: const Duration(milliseconds: 700),
                  back: Look.tile,
                  onDown: !ready || l.state == LoopState.empty
                      ? null
                      : (_) => stopped ? rec.loopClear() : rec.loopStop(),
                  child: _label(stopped ? 'Clear' : 'Stop',
                      ready && l.state != LoopState.empty),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Pad(
                  key: const ValueKey('loop-undo'),
                  rest: const Duration(milliseconds: 500),
                  back: Look.tile,
                  onDown: ready && l.canUndo ? (_) => rec.loopUndo() : null,
                  child: _label(
                      l.canUndo && l.undone ? 'Redo' : 'Undo',
                      ready && l.canUndo),
                ),
              ),
              const SizedBox(width: 12),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _label(String text, bool on) => Text(text,
      style: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: on ? Look.ink : Look.idle));

  Widget _big(Loop l, bool ready) {
    final (String title, String hint, Color back, Color front) = !rec.armed
        ? ('Cable is out', 'Plug the amp’s USB back in', Look.tile, Look.ink)
        : !ready
            ? rec.loopOn
                ? (
                    'Getting ready',
                    'You hear a short hiss. Don’t play yet',
                    Look.tile,
                    Look.ink
                  )
                : rec.loopSetup == LoopSetup.failed
                    ? (
                        'Not ready',
                        '${rec.loopProblem}. Tap to try again',
                        Look.tile,
                        Look.ink
                      )
                    : ('Getting ready', '', Look.tile, Look.ink)
            : switch (l.state) {
                LoopState.empty => (
                    'Tap to record',
                    set.metronome
                        ? 'One bar is counted in'
                        : 'Recording starts at once',
                    Look.tile,
                    Look.ink
                  ),
                LoopState.counting => (
                    '${l.until}',
                    'Get ready',
                    Look.ink,
                    Colors.white
                  ),
                LoopState.recording => (
                    'Recording',
                    l.length > 0 ? 'Loops by itself' : 'Tap to loop it',
                    Look.accent,
                    Colors.white
                  ),
                LoopState.playing => (
                    'Playing',
                    l.mayAdd ? 'Tap to add a layer' : 'No room for more layers',
                    Look.green,
                    Colors.white
                  ),
                LoopState.waiting => (
                    (l.until / 1000).clamp(0, 999).toStringAsFixed(1),
                    'The layer starts with the loop',
                    Look.ink,
                    Colors.white
                  ),
                LoopState.adding => (
                    'Adding',
                    set.fromTop ? 'Ends with the loop' : 'Tap when done',
                    Look.accent,
                    Colors.white
                  ),
                LoopState.stopped => (
                    'Stopped',
                    'Tap to play',
                    Look.ink,
                    Colors.white
                  ),
              };
    final recording = l.state == LoopState.recording;
    final time = !ready ||
            l.state == LoopState.empty ||
            l.state == LoopState.counting ||
            l.state == LoopState.waiting
        ? ''
        : ((recording ? l.place : l.length) / 1000).toStringAsFixed(1);
    return Semantics(
      button: true,
      label: '$title. $hint',
      onTap: () => _touch(Duration.zero),
      excludeSemantics: true,
      child: Pad(
        key: const ValueKey('loop-button'),
        rest: const Duration(milliseconds: 250),
        back: back,
        onDown: _touch,
        child: LayoutBuilder(builder: (context, box) {
          final size = math.min(box.maxWidth, box.maxHeight) * .8;
          return SizedBox.square(
            dimension: size,
            child: CustomPaint(
              painter: _Ring(l.length > 0 ? l.place / l.length : 0, front),
              child: Padding(
                padding: EdgeInsets.all(size * .13),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (ready && l.beat > 0) ...[
                        _Beats(count: set.beats, at: l.beat, color: front),
                        const SizedBox(height: 10),
                      ],
                      if (time.isNotEmpty)
                        Text('$time s',
                            style: TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w600,
                                color: front,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ])),
                      Text(title,
                          style: TextStyle(
                              fontSize: l.state == LoopState.counting ||
                                      l.state == LoopState.waiting
                                  ? 84
                                  : 44,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: front)),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Text(hint,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 19,
                                height: 1.3,
                                fontWeight: FontWeight.w500,
                                color: front)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

const _chipText = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w700,
    fontFeatures: [FontFeature.tabularFigures()]);

/// A small switch at the top, out of the toe's way.
class _Chip extends StatelessWidget {
  const _Chip(
      {required this.name,
      required this.on,
      required this.onTap,
      required this.child});
  final String name;
  final bool on;
  final VoidCallback onTap;
  final Widget Function(Color) child;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: on,
        label: name,
        child: Tooltip(
          message: name,
          child: Material(
            color: on ? Look.ink : Look.tile,
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Container(
                  height: 42,
                  constraints: const BoxConstraints(minWidth: 48),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                      widthFactor: 1, child: child(on ? Colors.white : Look.ink))),
            ),
          ),
        ),
      );
}

class _Beats extends StatelessWidget {
  const _Beats({required this.count, required this.at, required this.color});
  final int count, at;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        for (int i = 1; i <= count; i++)
          Container(
              margin: const EdgeInsets.symmetric(horizontal: 5),
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i == at ? color : color.withValues(alpha: .25))),
      ]);
}

/// How layers start, how joins sound, how loud the loop is.
class LoopSheet extends StatelessWidget {
  const LoopSheet({super.key, required this.amp, required this.recorder});
  final Amp amp;
  final Recorder recorder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: amp.store,
        builder: (context, _) {
          final s = amp.store.loop;
          final stumbles = recorder.loop.value.stumbles;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Look.side, 20, Look.side, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Looper settings', style: Look.title),
                const SizedBox(height: 10),
                SwitchLine(
                    title: 'Layers start with the loop',
                    note: s.fromTop
                        ? 'Tap any time. The layer waits for the start and '
                            'takes one turn'
                        : 'A layer starts when you tap and goes on until you '
                            'tap again',
                    value: s.fromTop,
                    onChanged: (v) =>
                        amp.store.setLoop((s) => s.fromTop = v)),
                SwitchLine(
                    title: 'Let notes ring over',
                    note: 'The last note fades into the start of the loop',
                    value: s.ring,
                    onChanged: (v) => amp.store.setLoop((s) => s.ring = v)),
                const SizedBox(height: 10),
                Row(children: [
                  const Text('Loop volume', style: Look.body),
                  Expanded(
                    child: Slider(
                        value: s.volume,
                        max: 1.5,
                        semanticFormatterCallback: (v) =>
                            'Loop volume ${(v * 100).round()}',
                        onChanged: (v) {
                          amp.store.setLoop((s) => s.volume = v);
                          recorder.loopVolume(v);
                        }),
                  ),
                ]),
                if (stumbles > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                      'The phone was too slow $stumbles '
                      '${stumbles == 1 ? 'time' : 'times'}, which makes short '
                      'gaps. Turning battery saver off helps.',
                      style: Look.note),
                ],
              ],
            ),
          );
        },
      );
}

/// A surface that answers the moment it is touched, not when the toe leaves,
/// and takes a whole foot as one touch.
class Pad extends StatefulWidget {
  const Pad(
      {super.key,
      required this.child,
      required this.back,
      required this.rest,
      this.onDown});
  final Widget child;
  final Color back;

  /// Touches this soon after the last one are a wobble, not a wish.
  final Duration rest;
  final ValueChanged<Duration>? onDown;

  @override
  State<Pad> createState() => _PadState();
}

class _PadState extends State<Pad> {
  final Set<int> _touching = {};
  final Stopwatch _since = Stopwatch();

  void _down(PointerDownEvent e) {
    final first = _touching.isEmpty;
    _touching.add(e.pointer);
    if (!first) return;
    if (_since.isRunning && _since.elapsed < widget.rest) return;
    _since
      ..reset()
      ..start();
    widget.onDown?.call(e.timeStamp);
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerUp: (e) => _touching.remove(e.pointer),
        onPointerCancel: (e) => _touching.remove(e.pointer),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          decoration: BoxDecoration(
              color: widget.back, borderRadius: BorderRadius.circular(24)),
          child: Center(child: widget.child),
        ),
      );
}

class _Ring extends CustomPainter {
  const _Ring(this.at, this.color);
  final double at;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(6);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
        r, 0, math.pi * 2, false, p..color = color.withValues(alpha: .18));
    if (at > 0) {
      canvas.drawArc(r, -math.pi / 2, math.pi * 2 * at.clamp(0, 1), false,
          p..color = color);
    }
  }

  @override
  bool shouldRepaint(_Ring o) => o.at != at || o.color != color;
}
