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
  return nameAndSave(context, amp, text);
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
