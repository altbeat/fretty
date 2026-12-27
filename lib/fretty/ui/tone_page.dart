import 'package:flutter/material.dart';

import '../amp.dart';
import '../tone.dart';
import 'amp_sheet.dart';
import 'details_sheet.dart';
import 'guitar_card.dart';
import 'knob.dart';
import 'look.dart';
import 'settings_page.dart';

/// The tone playing now. The strip at the bottom switches to another one
/// without leaving, and the knobs move to where that tone has them.
class TonePage extends StatelessWidget {
  const TonePage({super.key, required this.amp});
  final Amp amp;

  static const _knobs = [
    [Knob.gain, Knob.bass, Knob.middle, Knob.treble],
    [Knob.delay, Knob.reverb, Knob.mod, Knob.volume],
  ];

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
        value: Look.bars,
        child: Scaffold(
          body: SafeArea(
            child: ListenableBuilder(
              listenable: Listenable.merge([amp, amp.store]),
              builder: (context, _) {
                final tone = amp.tone;
                if (tone == null) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Look.side),
                    child: Column(children: [
                      _top(context, null),
                      const Expanded(
                          child: Center(
                              child: Text('Pick a tone to start.',
                                  style: Look.note))),
                      _Strip(amp: amp),
                    ]),
                  );
                }
                // names and guitar settings may have been edited meanwhile
                return _page(context, amp.store.byId(tone.id) ?? tone);
              },
            ),
          ),
        ),
      );

  Widget _page(BuildContext context, Tone tone) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: Look.side),
              child: _top(context, tone)),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: Look.side),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _name(tone),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: _knobGrid(context),
                      ),
                      GuitarCard(
                          setup: tone.guitar,
                          onTap: amp.store.byId(tone.id) == null
                              ? null
                              : () => editDetails(context, amp, tone)),
                      const SizedBox(height: 14),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Look.side),
            child: Row(children: [
              Expanded(
                  child: Block('Original',
                      onTap: amp.isTweaked && !amp.busy
                          ? amp.restoreOriginal
                          : null)),
              const SizedBox(width: 8),
              Expanded(
                  child: Block('All settings',
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => SettingsPage(amp: amp))))),
              const SizedBox(width: 8),
              Expanded(
                  child: Block('Put on amp',
                      fill: Fill.orange,
                      onTap: amp.connected && !amp.busy
                          ? () => showSheet(context, (_) => PutOnAmp(amp: amp))
                          : null)),
            ]),
          ),
          const SizedBox(height: 12),
          _Strip(amp: amp),
          const SizedBox(height: 10),
        ],
      );

  Widget _top(BuildContext context, Tone? tone) => Row(
        children: [
          Transform.translate(
            offset: const Offset(-12, 0),
            child: IconButton(
                tooltip: 'Back to tones',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back, color: Look.ink)),
          ),
          const Spacer(),
          AmpLine(amp: amp, short: true),
          if (tone != null)
            Transform.translate(
              offset: const Offset(12, 0),
              child: _menu(context, tone),
            ),
        ],
      );

  Widget _menu(BuildContext context, Tone tone) {
    final ours = amp.store.byId(tone.id) != null;
    return PopupMenuButton<String>(
      tooltip: 'More',
      color: Colors.white,
      surfaceTintColor: Colors.white,
      icon: const Icon(Icons.more_vert, color: Look.ink),
      onSelected: (v) {
        switch (v) {
          case 'edit':
            editDetails(context, amp, tone);
          case 'copy':
            saveCopy(context, amp, tone);
          case 'delete':
            _delete(context, tone);
        }
      },
      itemBuilder: (_) => [
        if (ours)
          const PopupMenuItem(
              value: 'edit', child: Text('Name and guitar settings')),
        const PopupMenuItem(value: 'copy', child: Text('Save as a new song')),
        if (ours && !tone.quick)
          const PopupMenuItem(value: 'delete', child: Text('Delete song')),
      ],
    );
  }

  Future<void> _delete(BuildContext context, Tone tone) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('Delete ${tone.fullName}?', style: Look.body),
        content: const Text('The amp keeps its own copy if you put it there.',
            style: Look.note),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep', style: TextStyle(color: Look.ink))),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    amp.store.remove(tone);
    Navigator.of(context).pop();
  }

  Widget _name(Tone tone) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tone.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Look.title),
          Text(tone.part.isEmpty ? 'Quick tone' : tone.part,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.note),
        ],
      );

  Widget _knobGrid(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final size = (box.maxWidth / 4 - 16).clamp(52.0, 84.0);
          return Column(
            children: [
              for (final row in _knobs) ...[
                if (row != _knobs.first) const SizedBox(height: 18),
                Row(
                  children: [
                    for (final k in row)
                      Expanded(
                        child: Center(
                          child: KnobView(
                            key: ValueKey(k),
                            size: size,
                            reading: amp.read(k),
                            onTurn: (v) => amp.turn(k, v),
                            onReset: () => amp.turn(k, amp.originalValue(k)),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          );
        },
      );
}

/// Every tone in one row, for switching between songs with one tap.
class _Strip extends StatefulWidget {
  const _Strip({required this.amp});
  final Amp amp;

  @override
  State<_Strip> createState() => _StripState();
}

class _StripState extends State<_Strip> {
  final _here = GlobalKey();
  String? _shown;

  void _bringIntoView() {
    final id = widget.amp.tone?.id;
    if (id == _shown) return;
    final first = _shown == null;
    _shown = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final at = _here.currentContext;
      if (at == null) return;
      Scrollable.ensureVisible(at,
          alignment: .5,
          duration: Duration(milliseconds: first ? 1 : 300),
          curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    _bringIntoView();
    final playing = widget.amp.tone?.id;
    return SizedBox(
      height: 46,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Look.side),
        child: Row(
          children: [
            for (final t in widget.amp.store.all)
              Padding(
                key: t.id == playing ? _here : null,
                padding: const EdgeInsets.only(right: 8),
                child: _chip(t, t.id == playing),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chip(Tone t, bool on) => Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on ? Look.ink : Look.tile,
          borderRadius: BorderRadius.circular(23),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.amp.play(t),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: Text(t.fullName,
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: on ? Colors.white : Look.ink)),
              ),
            ),
          ),
        ),
      );
}

/// Choose which press of the amp's button this tone goes under.
class PutOnAmp extends StatefulWidget {
  const PutOnAmp({super.key, required this.amp});
  final Amp amp;

  @override
  State<PutOnAmp> createState() => _PutOnAmpState();
}

class _PutOnAmpState extends State<PutOnAmp> {
  int? _saving;
  String? _problem;

  Future<void> _put(int i) async {
    if (_saving != null) return;
    setState(() {
      _saving = i;
      _problem = null;
    });
    final r = await widget.amp.putOnAmp(i);
    if (!mounted) return;
    if (r == SaveResult.done) {
      final page = Navigator.of(context);
      Look.say(context, 'Saved as preset ${i + 1} on the amp');
      page.pop();
    } else {
      setState(() {
        _saving = null;
        _problem = saveProblem(r);
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.amp,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Look.side, 22, Look.side, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Put on amp', style: Look.title),
              const SizedBox(height: 4),
              Text(
                  _problem ??
                      'Tap the preset to replace. The PRESET button on the amp '
                          'steps through them.',
                  style: _problem == null
                      ? Look.note
                      : Look.note.copyWith(color: Look.accent)),
              const SizedBox(height: 10),
              for (int i = 0; i < 7; i++)
                PresetRow(
                    number: i + 1,
                    name: _saving == i
                        ? 'Saving'
                        : widget.amp.toneOnAmp(i)?.fullName ?? 'Unknown',
                    current: _saving == i,
                    onTap: () => _put(i)),
            ],
          ),
        ),
      );
}
