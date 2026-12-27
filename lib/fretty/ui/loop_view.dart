import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../amp.dart';
import '../looper.dart';
import '../recorder.dart';
import 'amp_sheet.dart';
import 'cables.dart';
import 'look.dart';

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
              ('Tap', 'Record, then loop it, then add a layer'),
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
            const Text(
                'A bare toe works on the screen, a shoe does not. '
                'You can change tones while a loop plays.',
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
  static double _volume = 1;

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
              listenable: rec,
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
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back, color: Look.ink)),
            const SizedBox(width: 4),
            const Text('Loop volume', style: Look.note),
            Expanded(
              child: Slider(
                  value: _volume,
                  max: 1.5,
                  semanticFormatterCallback: (v) =>
                      'Loop volume ${(v * 100).round()}',
                  onChanged: ready
                      ? (v) {
                          setState(() => _volume = v);
                          rec.loopVolume(v);
                        }
                      : null),
            ),
          ]),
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
                  onDown: ready && l.hasLayer ? (_) => rec.loopUndo() : null,
                  child: _label(
                      l.hasLayer && !l.layerOn ? 'Redo' : 'Undo',
                      ready && l.hasLayer),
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
                    'Then play',
                    Look.tile,
                    Look.ink
                  ),
                LoopState.recording => (
                    'Recording',
                    'Tap to loop it',
                    Look.accent,
                    Colors.white
                  ),
                LoopState.playing => (
                    'Playing',
                    'Tap to add a layer',
                    Look.green,
                    Colors.white
                  ),
                LoopState.adding => (
                    'Adding',
                    'Tap when done',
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
    final time = !ready || l.state == LoopState.empty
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
              painter: _Ring(
                  !recording && l.length > 0 ? l.place / l.length : 0,
                  front),
              child: Padding(
                padding: EdgeInsets.all(size * .13),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                              fontSize: 44,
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
