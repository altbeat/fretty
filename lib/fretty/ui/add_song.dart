import 'package:flutter/material.dart';
import 'package:qr_utils/qr_utils.dart';

import '../../platform/fileSaver.dart';
import '../amp.dart';
import '../tone.dart';
import 'details_sheet.dart';
import 'look.dart';

/// Picture or camera, then a name, then it is in the list.
Future<Tone?> addSong(BuildContext context, Amp amp) async {
  final camera = await showSheet<bool>(
    context,
    (context) => Padding(
      padding: const EdgeInsets.fromLTRB(Look.side, 22, Look.side, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Add a song', style: Look.title),
          const SizedBox(height: 16),
          Block('Choose a picture',
              fill: Fill.black, onTap: () => Navigator.pop(context, false)),
          const SizedBox(height: 8),
          Block('Scan with the camera',
              onTap: () => Navigator.pop(context, true)),
        ],
      ),
    ),
  );
  if (camera == null || !context.mounted) return null;

  String? text;
  try {
    if (camera) {
      text = await QrUtils.scanQR;
      if (text == null) return null;
    } else {
      final List<int> picture;
      try {
        picture = await openFile('image/*');
      } catch (_) {
        return null; // nothing was chosen
      }
      text = await QrUtils.scanImageFromData(picture);
    }
  } catch (_) {
    text = null;
  }
  if (!context.mounted) return null;
  if (text == null) {
    Look.say(context, 'No QR code could be read in that picture.');
    return null;
  }
  if (ToneCode.isPack(text)) {
    await pickAndSave(context, amp, text);
    return null;
  }
  return nameAndSave(context, amp, text);
}

/// One code with many songs: shows them, and adds the ticked ones.
Future<void> pickAndSave(BuildContext context, Amp amp, String text) async {
  final TonePack pack;
  try {
    pack = ToneCode.parsePack(text);
  } on ToneCodeError catch (e) {
    Look.say(context, e.message);
    return;
  }
  final fresh = pack.tones.where((t) => !amp.store.has(t)).toList();
  if (fresh.isEmpty) {
    Look.say(context, 'You already have all of these.');
    return;
  }
  final picked = await showSheet<List<Tone>>(
      context, (_) => PackSheet(name: pack.name, tones: fresh));
  if (picked == null || picked.isEmpty) return;
  amp.store.addSongs(picked);
  if (context.mounted) {
    Look.say(context,
        picked.length == 1 ? '1 tone added.' : '${picked.length} tones added.');
  }
}

class PackSheet extends StatefulWidget {
  const PackSheet({super.key, required this.name, required this.tones});
  final String name;
  final List<Tone> tones;

  @override
  State<PackSheet> createState() => _PackSheetState();
}

class _PackSheetState extends State<PackSheet> {
  late final List<bool> _on = List.filled(widget.tones.length, true);

  @override
  Widget build(BuildContext context) {
    final count = _on.where((v) => v).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Look.side, 22, Look.side, 10),
          child: Text(widget.name.isEmpty ? 'Tones' : widget.name,
              style: Look.title),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final (i, t) in widget.tones.indexed)
                CheckboxListTile(
                  value: _on[i],
                  onChanged: (v) => setState(() => _on[i] = v ?? false),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: Look.side),
                  activeColor: Look.ink,
                  visualDensity: VisualDensity.compact,
                  title: Text(t.title, style: Look.body),
                  subtitle: t.part.isEmpty
                      ? null
                      : Text(t.part, style: Look.note),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Look.side, 12, Look.side, 16),
          child: Block(count == 0 ? 'Nothing ticked' : 'Add $count',
              fill: Fill.orange,
              onTap: count == 0
                  ? null
                  : () => Navigator.pop(context, [
                        for (final (i, t) in widget.tones.indexed)
                          if (_on[i]) t
                      ])),
        ),
      ],
    );
  }
}

/// Turns the text of a QR code into a saved song.
Future<Tone?> nameAndSave(BuildContext context, Amp amp, String text) async {
  final Tone found;
  try {
    found = ToneCode.parse(text);
  } on ToneCodeError catch (e) {
    Look.say(context, e.message);
    return null;
  }
  final named = await showSheet<Tone>(
      context,
      (_) => DetailsSheet(
          heading: found.title.isEmpty ? 'Name this song' : 'Add this song',
          tone: found,
          nameEditable: true));
  return named == null ? null : amp.store.addSong(named);
}
