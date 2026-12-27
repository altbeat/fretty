import 'package:flutter/material.dart';

import '../amp.dart';
import '../tone.dart';
import 'amp_sheet.dart';
import 'details_sheet.dart';
import 'guitar_card.dart';
import 'knob.dart';
import 'look.dart';
import 'settings_page.dart';
import 'tuner_page.dart';

/// What the amp plays now, with its knobs. The first thing the app shows.
/// The numbers at the bottom are the amp's own seven presets.
class AmpView extends StatelessWidget {
  const AmpView({super.key, required this.amp});
  final Amp amp;

  static const _knobs = [
    [Knob.gain, Knob.bass, Knob.middle, Knob.treble],
    [Knob.delay, Knob.reverb, Knob.mod, Knob.volume],
  ];

  @override
  Widget build(BuildContext context) {
    final tone = amp.tone;
    // names and guitar settings may have been edited meanwhile
    return _page(context, tone == null ? null : amp.store.byId(tone.id) ?? tone);
  }

  Widget _page(BuildContext context, Tone? tone) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: Look.side),
              child: _top(context, tone)),
          if (tone == null)
            Expanded(
                child: Center(
                    child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Text(
                  amp.speakerOnly
                      ? 'Speaker only is on, so the guitar is silent here. '
                          'Pick a preset or a tone to end it.'
                      : amp.connected
                          ? 'Pick a preset or a tone.'
                          : 'Switch the amp on, and its preset shows here '
                              'with all its knobs.',
                  textAlign: TextAlign.center,
                  style: Look.note),
            )))
          else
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
                      // nobody knows a guitar setting for the amp's presets
                      if (amp.store.byId(tone.id) != null && !tone.fromAmp) ...[
                        GuitarCard(
                            setup: tone.guitar,
                            onTap: () => editDetails(context, amp, tone)),
                      ],
                      const SizedBox(height: 14),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (tone != null)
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
          if (amp.connected) ...[
            const SizedBox(height: 12),
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: Look.side),
                child: _presets(context)),
          ],
          const SizedBox(height: 12),
        ],
      );

  /// The amp's own seven, like its PRESET button but any of them at once.
  Widget _presets(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Expanded(
                child: Text('Presets on the amp', style: Look.heading)),
            if (amp.hasOursOnAmp)
              InkWell(
                onTap: amp.busy ? null : () => bringBackOriginals(context, amp),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                  child: Text('Bring back originals',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Look.accent)),
                ),
              ),
          ]),
          const SizedBox(height: 6),
          Row(children: [
            for (int i = 0; i < 7; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Semantics(
                  label: 'Preset ${i + 1}',
                  child: Block('${i + 1}',
                      height: 48,
                      textSize: 18,
                      fill: amp.isPlayingPreset(i) ? Fill.black : Fill.grey,
                      onTap: amp.busy ? null : () => amp.selectPreset(i)),
                ),
              ),
            ],
          ]),
        ],
      );

  Widget _top(BuildContext context, Tone? tone) => Row(
        children: [
          Expanded(child: AmpLine(amp: amp)),
          TextButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => TunerScreen(amp: amp))),
              child: const Text('Tuner',
                  style:
                      TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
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
          case 'move':
            amp.store.setForAmp(tone, !tone.forAmp);
            Look.say(context,
                'Moved to ${tone.forAmp ? 'Songs' : 'Amps'} in Tones');
          case 'delete':
            _delete(context, tone);
        }
      },
      itemBuilder: (_) => [
        if (ours && !tone.fromAmp)
          const PopupMenuItem(
              value: 'edit', child: Text('Name and guitar settings')),
        const PopupMenuItem(value: 'copy', child: Text('Save as a new song')),
        if (ours && !tone.quick && !tone.fromAmp) ...[
          PopupMenuItem(
              value: 'move',
              child: Text('Move to ${tone.forAmp ? 'Songs' : 'Amps'}')),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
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
    if (amp.connected) {
      amp.selectPreset(amp.channel);
    } else {
      amp.play(amp.store.quick.first);
    }
  }

  Widget _name(Tone tone) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tone.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Look.title),
          Text(tone.part.isEmpty ? 'Fretty tone' : tone.part,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.note),
        ],
      );

  Widget _knobGrid(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final size = (box.maxWidth / 4 - 8).clamp(56.0, 92.0);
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
