import 'package:flutter/material.dart';

import '../amp.dart';
import '../recorder.dart';
import 'look.dart';

/// What must be connected for sound over USB, one line each.
class Cables extends StatelessWidget {
  const Cables({super.key, required this.amp, required this.recorder});
  final Amp amp;
  final Recorder recorder;

  @override
  Widget build(BuildContext context) {
    final rec = recorder;
    final (String usb, String? action, VoidCallback? go) = switch (rec.state) {
      RecorderState.ready || RecorderState.recording => (
          'Amp plugged into the phone',
          null,
          null
        ),
      RecorderState.asking => ('Allow Fretty to use the amp', null, null),
      RecorderState.denied => (
          'Fretty may not use the amp’s USB yet',
          'Allow',
          rec.arm
        ),
      RecorderState.failed => (
          'The amp is plugged in but can’t be read: ${rec.problem}. '
              '${rec.details}',
          'Try again',
          rec.arm
        ),
      RecorderState.off => ('USB recording is closed', 'Open', rec.arm),
      RecorderState.noAmp => (
          rec.problem.isNotEmpty
              ? rec.problem
              : 'Plug the amp’s USB cable into the phone',
          null,
          null
        ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (rec.armed && amp.connected)
          const Check(ok: true, text: 'Amp connected by USB and Bluetooth')
        else ...[
          Check(ok: rec.armed, text: usb, action: action, onTap: go),
          Check(
              ok: amp.connected,
              text: amp.connected
                  ? 'Fretty controls the amp'
                  : 'Connect Fretty to the amp',
              action: amp.connected ? null : 'Connect',
              onTap: amp.search),
        ],
      ],
    );
  }
}

class Check extends StatelessWidget {
  const Check({super.key, this.ok, required this.text, this.action, this.onTap});

  /// Null for something that is neither right nor wrong.
  final bool? ok;
  final String text;
  final String? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(children: [
          Icon(
              switch (ok) {
                true => Icons.check,
                false => Icons.close,
                null => Icons.music_note
              },
              size: 20,
              color: switch (ok) {
                true => Look.green,
                false => Look.accent,
                null => Look.soft
              }),
          const SizedBox(width: 10),
          Expanded(
              child: Text(text,
                  style: Look.note.copyWith(color: ok == true ? Look.soft : Look.ink))),
          if (action != null)
            TextButton(
                onPressed: onTap,
                child: Text(action!,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700))),
        ]),
      );
}

