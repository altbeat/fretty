import 'package:flutter/material.dart';

import '../amp.dart';
import 'look.dart';

/// The connection in a word or two, the same in a sentence, and what to do
/// when there is none.
({String text, String more, Color dot, String? action}) describe(Amp amp) =>
    switch (amp.status) {
      AmpStatus.connected => (
          text: 'Amp connected',
          more: 'Mighty Lite connected',
          dot: Look.green,
          action: null
        ),
      AmpStatus.starting => (
          text: 'Starting',
          more: 'One moment.',
          dot: Look.idle,
          action: null
        ),
      AmpStatus.searching => (
          text: 'Looking for it',
          more: 'Looking for the amp. Is it switched on?',
          dot: Look.idle,
          action: null
        ),
      AmpStatus.connecting => (
          text: 'Connecting',
          more: 'Connecting to the amp.',
          dot: Look.idle,
          action: null
        ),
      AmpStatus.notFound => (
          text: 'Not found',
          more: 'Switch the amp on, then search again.',
          dot: Look.accent,
          action: 'Search'
        ),
      AmpStatus.bluetoothOff => (
          text: 'Bluetooth is off',
          more: 'Turn on Bluetooth on the phone.',
          dot: Look.accent,
          action: null
        ),
      AmpStatus.noPermission => (
          text: 'Not allowed',
          more: 'Fretty needs Bluetooth to reach the amp.',
          dot: Look.accent,
          action: 'Allow'
        ),
      AmpStatus.locationOff => (
          text: 'Location is off',
          more: 'Turn on location on the phone, so it can find the amp.',
          dot: Look.accent,
          action: 'Search'
        ),
      AmpStatus.noBluetooth => (
          text: 'No Bluetooth',
          more: 'This phone has no Bluetooth.',
          dot: Look.accent,
          action: null
        ),
      AmpStatus.otherAmp => (
          text: 'Another amp',
          more: 'This is a different NUX amp. Fretty knows the Mighty Lite '
              'BT MKII.',
          dot: Look.accent,
          action: null
        ),
      AmpStatus.resting => (
          text: 'Not connected',
          more: 'Connect to see the amp’s presets here.',
          dot: Look.idle,
          action: 'Connect'
        ),
    };

void _act(Amp amp) => amp.status == AmpStatus.noPermission
    ? amp.askPermission()
    : amp.search();

/// Dot and words at the top of every page. Tap it for the amp's own page.
class AmpLine extends StatelessWidget {
  const AmpLine({super.key, required this.amp, this.short = false});
  final Amp amp;
  final bool short;

  @override
  Widget build(BuildContext context) {
    final d = describe(amp);
    return Row(
      mainAxisSize: short ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Flexible(
          child: InkWell(
            borderRadius: Look.radius,
            onTap: () => showSheet(context, (_) => AmpSheet(amp: amp)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                    width: 9,
                    height: 9,
                    decoration:
                        BoxDecoration(color: d.dot, shape: BoxShape.circle)),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                      short
                          ? (amp.connected ? 'Connected' : 'Not connected')
                          : d.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Look.note),
                ),
              ]),
            ),
          ),
        ),
        if (!short && d.action != null)
          TextButton(
              onPressed: () => _act(amp),
              child: Text(d.action!,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700))),
      ],
    );
  }
}

class AmpSheet extends StatefulWidget {
  const AmpSheet({super.key, required this.amp});
  final Amp amp;

  @override
  State<AmpSheet> createState() => _AmpSheetState();
}

class _AmpSheetState extends State<AmpSheet> {
  int? _done;
  bool _sure = false;
  String? _result;

  Future<void> _fill() async {
    if (!_sure) {
      setState(() {
        _sure = true;
        _result = null;
      });
      return;
    }
    setState(() => _done = 0);
    final r = await widget.amp.putQuickTonesOnAmp((n) {
      if (mounted) setState(() => _done = n);
    });
    if (!mounted) return;
    setState(() {
      _done = null;
      _sure = false;
      _result = r == SaveResult.done
          ? 'Done. Press PRESET on the amp to step through them.'
          : saveProblem(r);
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([widget.amp, widget.amp.store]),
        builder: (context, _) {
          final amp = widget.amp;
          final d = describe(amp);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Look.side, 22, Look.side, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Amp', style: Look.title),
                const SizedBox(height: 4),
                Text(d.more, style: Look.note),
                const SizedBox(height: 16),
                _switch(
                    'Phone in charge',
                    'Bumping a knob on the amp changes nothing',
                    amp.store.phoneInCharge,
                    (v) => amp.store.phoneInCharge = v),
                _switch(
                    'Keep the screen on',
                    'While the amp is connected',
                    amp.store.keepAwake,
                    (v) => amp.store.keepAwake = v),
                const SizedBox(height: 20),
                const Text('On the amp’s PRESET button', style: Look.heading),
                const SizedBox(height: 4),
                if (!amp.connected)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10),
                    child: Text('Connect the amp to see its seven presets.',
                        style: Look.note),
                  )
                else ...[
                  for (int i = 0; i < 7; i++)
                    PresetRow(
                        number: i + 1,
                        name: amp.toneOnAmp(i)?.fullName ?? 'Unknown',
                        current: amp.channel == i),
                  const SizedBox(height: 14),
                  Block('Bring back the originals',
                      onTap: amp.busy
                          ? null
                          : () => bringBackOriginals(context, amp)),
                  const SizedBox(height: 8),
                  Block(
                      _done != null
                          ? 'Saving ${_done! + 1 > 7 ? 7 : _done! + 1} of 7'
                          : _sure
                              ? 'Yes, replace all seven'
                              : 'Put Fretty’s first seven on it',
                      fill: _sure ? Fill.orange : Fill.grey,
                      onTap: amp.busy ? null : _fill),
                  if (_result != null || _sure) ...[
                    const SizedBox(height: 10),
                    Text(
                        _sure
                            ? 'Clean to Metal replace the seven presets above.'
                            : _result!,
                        style: Look.note),
                  ],
                ],
                const SizedBox(height: 10),
                if (amp.connected)
                  Block('Disconnect', onTap: amp.busy ? null : amp.disconnect)
                else if (d.action != null)
                  Block(d.action!, fill: Fill.black, onTap: () => _act(amp)),
                const SizedBox(height: 16),
                InkWell(
                  onTap: () => showLicensePage(
                      context: context, applicationName: 'Fretty'),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                        'Built on Mightier Amp by Dian Iliev. Licences',
                        style: TextStyle(fontSize: 13, color: Look.soft)),
                  ),
                ),
              ],
            ),
          );
        },
      );

  Widget _switch(
          String title, String note, bool value, ValueChanged<bool> onChanged) =>
      MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Look.body),
                    Text(note, style: Look.note),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch(value: value, onChanged: onChanged),
            ]),
          ),
        ),
      );
}

class PresetRow extends StatelessWidget {
  const PresetRow(
      {super.key,
      required this.number,
      required this.name,
      required this.current,
      this.onTap});
  final int number;
  final String name;
  final bool current;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: onTap == null ? 42 : 52),
          decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Look.line))),
          child: Row(children: [
            SizedBox(
                width: 30,
                child: Text('$number',
                    style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: current ? Look.accent : Look.ink))),
            Expanded(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w500,
                        color: Look.ink))),
          ]),
        ),
      );
}

/// Asks first, since the amp forgets what it holds now.
Future<void> bringBackOriginals(BuildContext context, Amp amp) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: Colors.white,
      title: const Text('Bring back the amp’s own presets?', style: Look.body),
      content: const Text(
          'This replaces all seven presets on the amp with the ones it came '
          'with. Your tones stay in Fretty.',
          style: Look.note),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel', style: TextStyle(color: Look.ink))),
        TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Bring back')),
      ],
    ),
  );
  if (yes != true || !context.mounted) return;
  final say = ScaffoldMessenger.of(context);
  say
    ..clearSnackBars()
    ..showSnackBar(const SnackBar(
        duration: Duration(seconds: 12),
        content: Text('Bringing them back. This takes about ten seconds.')));
  final ok = await amp.bringBackOriginals();
  say
    ..clearSnackBars()
    ..showSnackBar(SnackBar(
        content: Text(ok
            ? 'The amp has its own presets again.'
            : 'The amp did not answer. Turn it off and on, then try again.')));
}

/// Keeps the knobs as they are now, and says where.
Future<void> saveNow(BuildContext context, Amp amp) async {
  final own = amp.tone != null && amp.store.byId(amp.tone!.id)?.fromAmp != false;
  final r = await amp.save();
  if (!context.mounted) return;
  Look.say(
      context,
      r != SaveResult.done
          ? saveProblem(r)
          : own
              ? 'Saved on the amp as preset ${amp.channel + 1}'
              : 'Saved');
}

String saveProblem(SaveResult r) => switch (r) {
      SaveResult.done => 'Saved',
      SaveResult.noAnswer => 'The amp did not answer. Try once more.',
      SaveResult.different =>
        'The amp kept something else. Try once more.',
      SaveResult.onlyThere =>
        'This amp model can only stay under its own number.',
      SaveResult.notConnected => 'The amp is not connected.',
    };
