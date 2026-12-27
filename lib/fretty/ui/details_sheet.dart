import 'package:flutter/material.dart';

import '../amp.dart';
import '../tone.dart';
import 'guitar_card.dart';
import 'look.dart';

/// Name, part and the settings on the guitar.
class DetailsSheet extends StatefulWidget {
  const DetailsSheet(
      {super.key,
      required this.heading,
      required this.tone,
      required this.nameEditable});
  final String heading;
  final Tone tone;
  final bool nameEditable;

  @override
  State<DetailsSheet> createState() => _DetailsSheetState();
}

class _DetailsSheetState extends State<DetailsSheet> {
  late final _title = TextEditingController(text: widget.tone.title);
  late final _part = TextEditingController(text: widget.tone.part);
  late GuitarSetup _g = widget.tone.guitar;

  @override
  void dispose() {
    _title.dispose();
    _part.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(
      context,
      widget.tone.copyWith(
          title: _title.text.trim(), part: _part.text.trim(), guitar: _g));

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Look.side, 22, Look.side, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.heading, style: Look.title),
            const SizedBox(height: 16),
            if (widget.nameEditable) ...[
              TextField(
                  controller: _title,
                  textCapitalization: TextCapitalization.words,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Name')),
              const SizedBox(height: 10),
              TextField(
                  controller: _part,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                      labelText: 'Version, such as solo (optional)')),
              const SizedBox(height: 18),
            ],
            const Text('On the guitar', style: Look.heading),
            const SizedBox(height: 10),
            Row(children: [
              PickupSwitch(pickup: _g.pickup),
              const SizedBox(width: 16),
              Expanded(child: Text(_g.pickup.label, style: Look.body)),
            ]),
            _slider('Pickup switch', (Pickup.values.length - 1 - _g.pickup.index),
                Pickup.values.length - 1, (v) {
              _g = GuitarSetup(Pickup.values[Pickup.values.length - 1 - v],
                  _g.volume, _g.tone);
            }, showNumber: false),
            _slider('Volume', _g.volume, 10,
                (v) => _g = GuitarSetup(_g.pickup, v, _g.tone)),
            _slider('Tone', _g.tone, 10,
                (v) => _g = GuitarSetup(_g.pickup, _g.volume, v)),
            const SizedBox(height: 14),
            Block('Save',
                fill: Fill.orange,
                onTap: _title.text.trim().isEmpty ? null : _save),
          ],
        ),
      );

  Widget _slider(String label, int value, int max, ValueChanged<int> set,
          {bool showNumber = true}) =>
      Row(children: [
        SizedBox(width: 108, child: Text(label, style: Look.note)),
        Expanded(
            child: Slider(
                value: value.toDouble(),
                max: max.toDouble(),
                divisions: max,
                semanticFormatterCallback: (v) =>
                    showNumber ? '${v.round()}' : _g.pickup.label,
                onChanged: (v) => setState(() => set(v.round())))),
        SizedBox(
            width: 24,
            child: Text(showNumber ? '$value' : '',
                textAlign: TextAlign.end, style: Look.body)),
      ]);
}

Future<void> editDetails(BuildContext context, Amp amp, Tone tone) async {
  final t = await showSheet<Tone>(
      context,
      (_) => DetailsSheet(
          heading: tone.quick ? tone.title : 'Name and guitar',
          tone: tone,
          nameEditable: !tone.quick));
  if (t != null) amp.store.setDetails(tone, t.title, t.part, t.guitar);
}

/// Keeps the sound as it is now: under a new name, or next to the others of
/// the same name.
Future<void> saveCopy(BuildContext context, Amp amp, Tone tone,
    {bool version = false}) async {
  final now = List.of(amp.bytes);
  final t = await showSheet<Tone>(
      context,
      (_) => version
          ? VersionSheet(tone: tone.copyWith(part: '', bytes: now))
          : DetailsSheet(
              heading: 'Save as new',
              tone: tone.copyWith(title: '', part: '', bytes: now),
              nameEditable: true));
  if (t == null) return;
  amp.play(amp.store.addSong(t.copyWith(isAmp: tone.forAmp)));
}

/// Only a name is needed for another version of the same song.
class VersionSheet extends StatefulWidget {
  const VersionSheet({super.key, required this.tone});
  final Tone tone;

  @override
  State<VersionSheet> createState() => _VersionSheetState();
}

class _VersionSheetState extends State<VersionSheet> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(String name) =>
      Navigator.pop(context, widget.tone.copyWith(part: name.trim()));

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Look.side, 22, Look.side, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('New version', style: Look.title),
            Text('of ${widget.tone.title}', style: Look.note),
            const SizedBox(height: 16),
            Row(children: [
              for (final (i, n) in const ['Rhythm', 'Clean', 'Solo'].indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                    child: Block(n, height: 46, onTap: () => _pick(n))),
              ],
            ]),
            const SizedBox(height: 12),
            TextField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Another name')),
            const SizedBox(height: 14),
            Block('Save',
                fill: Fill.orange,
                onTap: _name.text.trim().isEmpty
                    ? null
                    : () => _pick(_name.text)),
          ],
        ),
      );
}
