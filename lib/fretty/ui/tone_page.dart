import 'package:flutter/material.dart';

import '../amp.dart';
import '../recorder.dart';
import '../tone.dart';
import 'amp_sheet.dart';
import 'details_sheet.dart';
import 'guitar_card.dart';
import 'knob.dart';
import 'look.dart';
import 'metronome.dart';
import 'settings_page.dart';
import 'tuner_page.dart';

/// What the amp plays now, with its knobs. The first thing the app shows.
/// The numbers at the bottom are the amp's own seven presets.
class AmpView extends StatelessWidget {
  const AmpView({super.key, required this.amp, required this.recorder});
  final Amp amp;
  final Recorder recorder;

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
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (tone == null)
                        _nothing()
                      else ...[
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _side(_name(tone)),
                            _versions(context, tone),
                          ],
                        ),
                        _side(_knobGrid(context)),
                        _side(Column(children: [
                          // nobody knows a guitar setting for the amp's own
                          if (amp.store.byId(tone.id) != null &&
                              !tone.fromAmp) ...[
                            GuitarStrip(
                                setup: tone.guitar,
                                onTap: () => editDetails(context, amp, tone)),
                            const SizedBox(height: 10),
                          ],
                          _buttons(context),
                        ])),
                      ],
                      _picks(context),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (amp.connected)
            Padding(
                padding:
                    const EdgeInsets.fromLTRB(Look.side, 8, Look.side, 12),
                child: _presets(context, tone)),
        ],
      );

  static Widget _side(Widget child) => Padding(
      padding: const EdgeInsets.fromLTRB(Look.side, 0, Look.side, 10),
      child: child);

  Widget _nothing() => Padding(
        padding: const EdgeInsets.fromLTRB(40, 120, 40, 40),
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
      );

  Widget _buttons(BuildContext context) {
    final on = amp.isChanged && !amp.busy;
    return Row(children: [
      Expanded(child: Block('Undo', onTap: on ? amp.undo : null)),
      const SizedBox(width: 8),
      Expanded(
          child: Block('Save',
              fill: Fill.orange,
              onTap: on ? () => saveNow(context, amp) : null)),
      const SizedBox(width: 8),
      Expanded(
          child: Block('All settings',
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SettingsPage(amp: amp))))),
    ]);
  }

  /// The rhythm, the solo and so on of the same song, one tap apart.
  Widget _versions(BuildContext context, Tone tone) {
    final all = amp.store.versionsOf(tone);
    if (all.length < 2) return const SizedBox(height: 8);
    return SizedBox(
      height: 54,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Look.side, 4, Look.side, 10),
        children: [
          for (final v in all)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _pill(v.version, v.id == tone.id,
                  amp.busy || v.id == tone.id ? null : () => amp.play(v)),
            ),
        ],
      ),
    );
  }

  Widget _pill(String name, bool on, VoidCallback? onTap) => Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on ? Look.ink : Look.tile,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(name,
                  style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: on ? Colors.white : Look.ink)),
            ),
          ),
        ),
      );

  /// Tones within reach, with what they are good for.
  Widget _picks(BuildContext context) {
    final tones = amp.store.pinned;
    if (tones.isEmpty) return const SizedBox();
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    return SizedBox(
      height: 76 * scale,
      child: ListView.separated(
        key: const PageStorageKey('picks'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Look.side),
        itemCount: tones.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final t = tones[i];
          final on = t.id == amp.tone?.id;
          return SizedBox(
            width: 148 * scale,
            child: Material(
              color: on ? Look.ink : Look.tile,
              borderRadius: Look.radius,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: amp.busy ? null : () => amp.play(t),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 9, 10, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Look.body.copyWith(
                              fontSize: 16,
                              color: on ? Colors.white : Look.ink)),
                      Text(t.about,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Look.note.copyWith(
                              fontSize: 13.5,
                              height: 1.2,
                              color:
                                  on ? const Color(0xFFC9CDD3) : Look.soft)),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// The amp's own seven, like its PRESET button but any of them at once.
  Widget _presets(BuildContext context, Tone? tone) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 30,
            child: Row(children: [
              const Expanded(
                  child: Text('Presets on the amp', style: Look.heading)),
              if (tone != null && !amp.isPlayingPreset(amp.channel))
                InkWell(
                  onTap: amp.busy
                      ? null
                      : () => showSheet(context, (_) => PutOnAmp(amp: amp)),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                    child: Text('Put on amp',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Look.accent)),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 2),
          Row(children: [
            for (int i = 0; i < 7; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: Semantics(
                  label: 'Preset ${i + 1}',
                  child: Block('${i + 1}',
                      height: 46,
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
          ValueListenableBuilder(
            valueListenable: recorder.ticking,
            builder: (context, bool on, _) => IconButton(
                tooltip: 'Metronome',
                onPressed: () => showSheet(
                    context,
                    (_) => MetronomeSheet(
                        store: amp.store, recorder: recorder)),
                icon: MetronomeMark(
                    on: on, color: on ? Look.accent : Look.ink)),
          ),
          TextButton(
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(48, 48)),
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
          case 'version':
            saveCopy(context, amp, tone, version: true);
          case 'pin':
            amp.store.setPinned(tone, !amp.store.isPinned(tone));
          case 'back':
            amp.restoreOriginal();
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
        const PopupMenuItem(
            value: 'version', child: Text('Save as another version')),
        const PopupMenuItem(value: 'copy', child: Text('Save as new')),
        if (ours && !tone.fromAmp)
          PopupMenuItem(
              value: 'pin',
              child: Text(amp.store.isPinned(tone)
                  ? 'Take off the first page'
                  : 'Keep on the first page')),
        if (amp.store.isTweaked(tone))
          const PopupMenuItem(
              value: 'back', child: Text('Back to how it came')),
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

  Widget _name(Tone tone) {
    final several = amp.store.versionsOf(tone).length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tone.title,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.title),
        // with several versions the buttons below say which one it is
        if (!several && tone.about.isNotEmpty)
          Text(tone.about,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: Look.note),
      ],
    );
  }

  Widget _knobGrid(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final size = (box.maxWidth / 4 - 8).clamp(56.0, 92.0);
          return Column(
            children: [
              for (final row in _knobs) ...[
                if (row != _knobs.first) const SizedBox(height: 12),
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
                            onReset: () => amp.turn(k, amp.savedValue(k)),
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
