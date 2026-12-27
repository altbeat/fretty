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
                  decoration: const InputDecoration(labelText: 'Song')),
              const SizedBox(height: 10),
              TextField(
                  controller: _part,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                      labelText: 'Part, such as solo (optional)')),
              const SizedBox(height: 18),
            ],
            const Text('On the guitar', style: Look.heading),
            const SizedBox(height: 10),
            Row(children: [
              PickupDrawing(pickup: _g.pickup),
              const SizedBox(width: 20),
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
          heading: tone.quick ? tone.title : 'Edit song',
          tone: tone,
          nameEditable: !tone.quick));
  if (t != null) amp.store.setDetails(tone, t.title, t.part, t.guitar);
}

/// Keeps the sound as it is now under a new name.
Future<void> saveCopy(BuildContext context, Amp amp, Tone tone) async {
  final now = List.of(amp.bytes);
  final t = await showSheet<Tone>(
      context,
      (_) => DetailsSheet(
          heading: 'New song',
          tone: tone.copyWith(title: '', part: '', bytes: now),
          nameEditable: true));
  if (t == null) return;
  amp.play(amp.store.addSong(t));
}
