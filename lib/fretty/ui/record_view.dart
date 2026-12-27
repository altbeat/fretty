import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../amp.dart';
import '../music_test.dart';
import '../recorder.dart';
import 'amp_sheet.dart';
import 'laptop_view.dart';
import 'look.dart';

/// Record what comes out of the amp, by USB.
class RecordView extends StatefulWidget {
  const RecordView({super.key, required this.amp, required this.recorder});
  final Amp amp;
  final Recorder recorder;

  @override
  State<RecordView> createState() => _RecordViewState();
}

class _RecordViewState extends State<RecordView> {
  Amp get amp => widget.amp;
  Recorder get rec => widget.recorder;

  @override
  void initState() {
    super.initState();
    rec.arm();
    rec.refresh();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: rec,
        builder: (context, _) => ListView(
          key: const PageStorageKey('record'),
          padding: const EdgeInsets.fromLTRB(Look.side, 4, Look.side, 24),
          children: [
            AmpLine(amp: amp),
            const SizedBox(height: 4),
            const Text('Record', style: Look.title),
            const SizedBox(height: 4),
            Text(
                'Records the amp by USB, never the microphone.'
                '${amp.tone == null ? '' : ' Tone: ${amp.tone!.fullName}'}',
                style: Look.note),
            const SizedBox(height: 14),
            _checks(),
            const SizedBox(height: 18),
            _deck(),
            const SizedBox(height: 22),
            if (rec.armed && amp.connected) ...[
              LevelRow(
                  label: 'Recording level',
                  note: 'Changes the recording, not the speaker',
                  value: amp.store.usb.recording,
                  onChanged: amp.busy ? null : amp.setRecordingLevel),
              const SizedBox(height: 16),
            ],
            const Text('Recordings', style: Look.heading),
            const SizedBox(height: 4),
            if (rec.recordings.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                    'None yet. They are kept in the phone’s Music folder, '
                    'under Fretty.',
                    style: Look.note),
              ),
            for (final r in rec.recordings)
              _RecordingRow(key: ValueKey(r.id), rec: rec, r: r),
            if (rec.details.isNotEmpty || rec.last.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text([rec.last, rec.details].where((s) => s.isNotEmpty).join('\n'),
                  style: const TextStyle(
                      fontSize: 13, height: 1.35, color: Look.soft)),
            ],
          ],
        ),
      );

  /// The three things that must be connected, one line each.
  Widget _checks() {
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
    if (rec.armed && amp.connected && rec.musicOnAmp) {
      final proven = amp.store.usb.musicRecords;
      return _Check(
          ok: proven ?? false,
          text: switch (proven) {
            true => 'Guitar and phone music both record',
            false => 'The amp leaves phone music out of the recording',
            null => 'Test once that phone music is recorded too',
          },
          action: rec.isRecording ? null : 'Test',
          onTap: () => showSheet(
              context, (_) => MusicTestSheet(amp: amp, rec: rec)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Check(ok: rec.armed, text: usb, action: action, onTap: go),
        _Check(
            ok: amp.connected,
            text: amp.connected
                ? 'Fretty controls the amp'
                : 'Connect Fretty to the amp, or music is left out',
            action: amp.connected ? null : 'Connect',
            onTap: amp.search),
        _Check(
            ok: rec.musicOnAmp,
            text: rec.musicOnAmp
                ? 'Phone music plays through the amp'
                : rec.music != null
                    ? 'Phone music goes to ${rec.music}, not the amp'
                    : rec.soundLost
                        ? 'The cable took the phone’s sound, so music is silent'
                        : 'Phone music is not going to the amp',
            action: rec.musicOnAmp ? null : 'Fix',
            onTap: () => showSheet(context, (_) => MusicFix(rec: rec))),
      ],
    );
  }

  Widget _deck() => ValueListenableBuilder(
        valueListenable: rec.meter,
        builder: (context, Meter m, _) {
          final on = rec.isRecording;
          return Column(
            children: [
              Text(clock(m.time),
                  style: TextStyle(
                      fontSize: 60,
                      height: 1.05,
                      fontWeight: FontWeight.w700,
                      color: on ? Look.ink : Look.idle,
                      fontFeatures: const [FontFeature.tabularFigures()])),
              const SizedBox(height: 12),
              ExcludeSemantics(
                child: SizedBox(
                    height: 64,
                    width: double.infinity,
                    child: CustomPaint(painter: _MeterPainter(m.levels, on))),
              ),
              SizedBox(
                height: 28,
                child: Center(
                  child: Text(
                      m.tooLoud
                          ? 'Too loud. Lower the recording level.'
                          : rec.armed && rec.problem.isNotEmpty
                              ? rec.problem
                              : '',
                      style: Look.note.copyWith(color: Look.accent)),
                ),
              ),
              const SizedBox(height: 6),
              _RecordButton(
                  key: const ValueKey('record-button'),
                  on: on,
                  enabled: rec.armed,
                  onTap: on ? rec.stop : rec.record),
              const SizedBox(height: 10),
              Text(
                  on
                      ? 'Tap to stop and save'
                      : rec.armed
                          ? 'Record here or from the notification shade'
                          : '',
                  textAlign: TextAlign.center,
                  style: Look.note),
            ],
          );
        },
      );
}

class _Check extends StatelessWidget {
  const _Check(
      {required this.ok, required this.text, this.action, this.onTap});
  final bool ok;
  final String text;
  final String? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(children: [
          Icon(ok ? Icons.check : Icons.close,
              size: 20, color: ok ? Look.green : Look.accent),
          const SizedBox(width: 10),
          Expanded(
              child: Text(text,
                  style: Look.note.copyWith(color: ok ? Look.soft : Look.ink))),
          if (action != null)
            TextButton(
                onPressed: onTap,
                child: Text(action!,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700))),
        ]),
      );
}

class _RecordButton extends StatelessWidget {
  const _RecordButton(
      {super.key,
      required this.on, required this.enabled, required this.onTap});
  final bool on;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: enabled,
        label: on ? 'Stop recording' : 'Record',
        excludeSemantics: true,
        child: GestureDetector(
          onTap: enabled ? onTap : null,
          child: Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
                border: Border.all(
                    color: enabled ? Look.ink : Look.line, width: 3)),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: on ? 32 : 64,
                height: on ? 32 : 64,
                decoration: BoxDecoration(
                    color: enabled ? Look.accent : Look.line,
                    borderRadius: BorderRadius.circular(on ? 6 : 32)),
              ),
            ),
          ),
        ),
      );
}

class _MeterPainter extends CustomPainter {
  const _MeterPainter(this.levels, this.recording);
  final List<double> levels;
  final bool recording;

  @override
  void paint(Canvas canvas, Size size) {
    const n = Recorder.bars;
    final step = size.width / n;
    final pen = Paint()
      ..strokeWidth = step * .55
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < n; i++) {
      final at = i - (n - levels.length);
      final heard = at >= 0;
      // quiet playing should still be visible, so show loudness as the ear does
      final v = heard ? math.pow(levels[at], .55).toDouble() : 0.0;
      final h = math.max(1.0, v * (size.height - step));
      final x = step * (i + .5), y = size.height / 2;
      canvas.drawLine(
          Offset(x, y - h / 2),
          Offset(x, y + h / 2),
          pen
            ..color = heard
                ? (recording ? Look.accent : const Color(0xFFB9BEC5))
                : Look.line);
    }
  }

  @override
  bool shouldRepaint(_MeterPainter old) =>
      old.levels != levels || old.recording != recording;
}

class _RecordingRow extends StatelessWidget {
  const _RecordingRow({super.key, required this.rec, required this.r});
  final Recorder rec;
  final Recording r;

  @override
  Widget build(BuildContext context) {
    final playing = rec.playing == r.id;
    return Container(
      decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Look.line))),
      child: Row(children: [
        Transform.translate(
          offset: const Offset(-10, 0),
          child: IconButton(
              tooltip: playing ? 'Stop' : 'Play',
              onPressed: rec.isRecording
                  ? null
                  : playing
                      ? rec.stopPlaying
                      : () => rec.play(r),
              icon: Icon(playing ? Icons.stop : Icons.play_arrow,
                  color: rec.isRecording
                      ? Look.idle
                      : playing
                          ? Look.accent
                          : Look.ink)),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Look.body.copyWith(fontSize: 16)),
                Text(clock(r.length), style: Look.note),
              ],
            ),
          ),
        ),
        if (rec.canShare)
          IconButton(
              tooltip: 'Share',
              onPressed: () => rec.share(r),
              icon: const Icon(Icons.share_outlined, color: Look.ink)),
        Transform.translate(
          offset: const Offset(10, 0),
          child: IconButton(
              tooltip: 'Delete',
              onPressed: () => _delete(context),
              icon: const Icon(Icons.delete_outline, color: Look.ink)),
        ),
      ]),
    );
  }

  Future<void> _delete(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Delete this recording?', style: Look.body),
        content: Text(r.name, style: Look.note),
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
    if (yes == true) await rec.delete(r);
  }
}

/// Android moves the phone's sound to whatever was plugged in last. This
/// explains the switch that stops it, and offers a quick way for now.
class MusicFix extends StatelessWidget {
  const MusicFix({super.key, required this.rec});
  final Recorder rec;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: rec,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Look.side, 22, Look.side, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Keep music on the amp', style: Look.title),
              const SizedBox(height: 6),
              const Text(
                  'When the USB cable goes in, Android moves all sound from '
                  'Bluetooth to the cable. One switch stops that for good.',
                  style: Look.note),
              const SizedBox(height: 14),
              if (!rec.developer) ...[
                const _Step('1', 'Open About phone and tap Build number seven '
                    'times. It may be under Software information.'),
                const _Step('2', 'Come back here and open Developer options.'),
              ] else ...[
                const _Step('1', 'Open Developer options and turn on '
                    '“Disable USB audio routing”.'),
                const _Step('2', 'Unplug the amp’s USB cable and plug it '
                    'back in.'),
              ],
              const SizedBox(height: 12),
              Block(rec.developer ? 'Open Developer options' : 'Open About phone',
                  fill: Fill.black,
                  onTap: rec.developer
                      ? rec.openDeveloperSettings
                      : rec.openAboutPhone),
              const SizedBox(height: 8),
              Block('Only for now: choose the amp', onTap: rec.chooseOutput),
              const SizedBox(height: 12),
              const Text(
                  'While the switch is on, USB-C headphones stay silent. '
                  'Bluetooth and the phone’s speaker work as usual.',
                  style: Look.note),
            ],
          ),
        ),
      );
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text);
  final String number;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 24,
              child: Text(number,
                  style: Look.body.copyWith(color: Look.accent))),
          Expanded(
              child: Text(text,
                  style: Look.body.copyWith(fontWeight: FontWeight.w500))),
        ]),
      );
}

/// Plays a chord over Bluetooth and listens for it on the cable.
class MusicTestSheet extends StatefulWidget {
  const MusicTestSheet({super.key, required this.amp, required this.rec});
  final Amp amp;
  final Recorder rec;

  @override
  State<MusicTestSheet> createState() => _MusicTestSheetState();
}

class _MusicTestSheetState extends State<MusicTestSheet> {
  late final _test = MusicTest(widget.amp, widget.rec);

  @override
  void dispose() {
    _test.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _test,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Look.side, 22, Look.side, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Test the music', style: Look.title),
              const SizedBox(height: 6),
              Text(
                  _test.message.isNotEmpty
                      ? _test.message
                      : 'The amp plays a soft chord for a few seconds while '
                          'Fretty finds the setting that records it. Don’t '
                          'play the guitar meanwhile.',
                  style: _test.message.isEmpty
                      ? Look.note
                      : Look.body.copyWith(
                          color: _test.works == true
                              ? Look.green
                              : Look.accent)),
              const SizedBox(height: 16),
              if (_test.running)
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                      minHeight: 6,
                      value: (_test.step / _test.steps).clamp(0.0, 1.0),
                      backgroundColor: Look.line),
                )
              else if (_test.works == true)
                Block('Done',
                    fill: Fill.black, onTap: () => Navigator.pop(context))
              else
                Block(_test.message.isEmpty ? 'Start' : 'Test again',
                    fill: Fill.black, onTap: _test.run),
              if (_test.report.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(_test.report.join('\n'),
                    style: const TextStyle(
                        fontSize: 13, height: 1.4, color: Look.soft)),
              ],
            ],
          ),
        ),
      );
}
