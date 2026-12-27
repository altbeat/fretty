import 'package:flutter/material.dart';

import '../amp.dart';
import '../tone.dart';
import 'amp_sheet.dart';
import 'look.dart';

/// The amp on the computer's USB port.
class ComputerView extends StatelessWidget {
  const ComputerView({super.key, required this.amp});
  final Amp amp;

  @override
  Widget build(BuildContext context) {
    final on = amp.speakerOnly;
    final usb = amp.store.usb;
    final ready = amp.connected && !amp.busy && !amp.forPhone;
    return ListView(
      key: const PageStorageKey('computer'),
      padding: const EdgeInsets.fromLTRB(Look.side, 4, Look.side, 24),
      children: [
        AmpLine(amp: amp),
        const SizedBox(height: 4),
        const Text('Computer', style: Look.title),
        const SizedBox(height: 4),
        const Text('Amp to computer by USB. Phone to amp by Bluetooth.',
            style: Look.note),
        const SizedBox(height: 18),
        _speaker(on, ready),
        if (on) ...[
          const SizedBox(height: 14),
          _hear('Amp plugin open', 'Your guitar through the plugin'),
          _hear('Amp plugin closed', 'Silence from the guitar'),
        ],
        if (!ready && !amp.busy) ...[
          const SizedBox(height: 14),
          Text(
              amp.forPhone
                  ? 'The phone has the USB cable now and is recording from it. '
                      'Plug the amp into the computer to use this page.'
                  : 'Connect the amp to change these.',
              style: Look.note),
        ],
        const SizedBox(height: 26),
        const Text('USB settings', style: Look.heading),
        const SizedBox(height: 12),
        if (on)
          const Text(
              'Speaker only looks after what the computer records and hears. '
              'Turn it off to choose yourself.',
              style: Look.note)
        else ...[
          const Text('The computer records', style: Look.body),
          const SizedBox(height: 8),
          Row(children: [
            for (final (mode, name) in const [
              (UsbMode.tone, 'Your tone'),
              (UsbMode.plain, 'Plain guitar'),
              (UsbMode.reamp, 'Reamp'),
            ]) ...[
              if (mode != UsbMode.tone) const SizedBox(width: 8),
              Expanded(
                child: Block(name,
                    height: 46,
                    textSize: 15,
                    fill: usb.mode == mode ? Fill.black : Fill.grey,
                    onTap: ready ? () => amp.setUsbMode(mode) : null),
              ),
            ],
          ]),
          const SizedBox(height: 8),
          Text(
              switch (usb.mode) {
                UsbMode.tone => 'The guitar with the amp’s sound on it.',
                UsbMode.plain =>
                  'The guitar with no effects. You still hear your tone.',
                UsbMode.reamp =>
                  'The computer’s sound goes through the tone. The guitar is '
                      'silent.',
              },
              style: Look.note),
          if (usb.mode == UsbMode.tone) ...[
            const SizedBox(height: 14),
            LevelRow(
                label: 'Guitar and computer mix',
                note: '0 plays only the guitar, 100 only the computer',
                value: usb.computerShare,
                onChanged: ready ? amp.setComputerShare : null),
            const SizedBox(height: 8),
            _loopback(ready, usb.loopback),
          ],
        ],
        const SizedBox(height: 14),
        LevelRow(
            label: 'Recording level',
            note: 'How loud the computer hears you',
            value: usb.recording,
            onChanged: ready ? amp.setRecordingLevel : null),
        const SizedBox(height: 12),
        LevelRow(
            label: 'Playback level',
            note: 'How loud the computer plays through the amp',
            value: usb.playback,
            onChanged: ready ? amp.setPlaybackLevel : null),
        const SizedBox(height: 14),
        const Text(
            'The amp can’t tell the phone its USB settings. A dash means '
            'Fretty has not set it yet.',
            style: TextStyle(fontSize: 13, height: 1.35, color: Look.soft)),
      ],
    );
  }

  Widget _speaker(bool on, bool ready) => MergeSemantics(
        child: Material(
          color: on ? Look.ink : Look.tile,
          borderRadius: Look.radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: ready ? () => amp.setSpeakerOnly(!on) : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
              child: Row(children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Speaker only',
                          style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              color: on ? Colors.white : Look.ink)),
                      const SizedBox(height: 2),
                      Text(
                          on
                              ? 'Amp effects are off. The computer makes the sound.'
                              : 'For amp plugins on the computer',
                          style: Look.note.copyWith(
                              color: on ? const Color(0xFFC9CDD3) : Look.soft)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Switch(
                    value: on,
                    onChanged: ready ? amp.setSpeakerOnly : null),
              ]),
            ),
          ),
        ),
      );

  Widget _hear(String when, String what) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Look.line))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(when, style: Look.body),
            Text(what, style: Look.note),
          ],
        ),
      );

  Widget _loopback(bool ready, bool value) => MergeSemantics(
        child: InkWell(
          onTap: ready ? () => amp.setLoopback(!value) : null,
          child: Row(children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Loopback', style: Look.body),
                  Text('Also record what the computer plays',
                      style: Look.note),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch(value: value, onChanged: ready ? amp.setLoopback : null),
          ]),
        ),
      );
}

/// A 0 to 100 slider with a line saying what it does.
class LevelRow extends StatelessWidget {
  const LevelRow(
      {super.key,
      required this.label,
      required this.note,
      required this.value,
      required this.onChanged});
  final String label;
  final String note;
  final int? value;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: Text(label, style: Look.body)),
            Text(value == null ? '–' : '$value',
                style: Look.body.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
          Text(note, style: Look.note),
          SliderTheme(
            data: SliderTheme.of(context)
                .copyWith(overlayShape: SliderComponentShape.noOverlay),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Slider(
                  value: (value ?? 50).toDouble(),
                  max: 100,
                  semanticFormatterCallback: (v) => '$label ${v.round()}',
                  onChanged: onChanged == null
                      ? null
                      : (v) {
                          if (v.round() != value) onChanged!(v.round());
                        }),
            ),
          ),
        ],
      );
}
