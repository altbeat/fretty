import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../amp.dart';
import '../tone.dart';
import 'add_song.dart';
import 'amp_sheet.dart';
import 'look.dart';
import 'tone_page.dart';
import 'tuner_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.amp});
  final Amp amp;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  Amp get amp => widget.amp;
  bool? _awake;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    amp.addListener(_keepAwake);
    amp.store.addListener(_keepAwake);
    amp.start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    amp.removeListener(_keepAwake);
    amp.store.removeListener(_keepAwake);
    super.dispose();
  }

  void _keepAwake() {
    final want = amp.connected && amp.store.keepAwake;
    if (want == _awake) return;
    _awake = want;
    WakelockPlus.toggle(enable: want).catchError((_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) amp.appVisible(true);
    if (state == AppLifecycleState.paused) amp.appVisible(false);
  }

  void _open(Tone t) {
    amp.play(t);
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => TonePage(amp: amp)));
  }

  Future<void> _leave() async {
    // let go of the amp properly, or it can't be found on the next start
    amp.disconnect();
    await Future.delayed(const Duration(milliseconds: 200));
    await SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _leave();
        },
        child: AnnotatedRegion(
          value: Look.bars,
          child: Scaffold(
            body: SafeArea(
              bottom: false,
              child: ListenableBuilder(
                listenable: Listenable.merge([amp, amp.store]),
                builder: (context, _) => _list(context),
              ),
            ),
          ),
        ),
      );

  Widget _list(BuildContext context) {
    final playing = amp.tone?.id;
    final quick = amp.store.quick;
    final songs = amp.store.songs;
    return ListView(
      padding: EdgeInsets.fromLTRB(Look.side, 4, Look.side,
          24 + MediaQuery.paddingOf(context).bottom),
      children: [
        AmpLine(amp: amp),
        const SizedBox(height: 4),
        const Text('Tones', style: Look.title),
        const SizedBox(height: 16),
        const Text('Quick tones', style: Look.heading),
        const SizedBox(height: 8),
        GridView.count(
          crossAxisCount: 4,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1.42,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final t in quick)
              Block(t.title,
                  fill: t.id == playing ? Fill.black : Fill.grey,
                  height: double.infinity,
                  textSize: 15,
                  onTap: () => _open(t)),
            Block('Tuner',
                fill: Fill.outline,
                height: double.infinity,
                  textSize: 15,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => TunerScreen(amp: amp)))),
          ],
        ),
        const SizedBox(height: 26),
        const Text('Songs', style: Look.heading),
        const SizedBox(height: 4),
        for (final t in songs)
          SongRow(
              key: ValueKey(t.id),
              tone: t,
              playing: t.id == playing,
              onTap: () => _open(t)),
        const SizedBox(height: 16),
        Block('Add from QR code', onTap: () async {
          final added = await addSong(context, amp);
          if (added != null && mounted) _open(added);
        }),
      ],
    );
  }
}

class SongRow extends StatelessWidget {
  const SongRow(
      {super.key,
      required this.tone,
      required this.playing,
      required this.onTap});
  final Tone tone;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Look.line))),
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(tone.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Look.body),
                    if (tone.part.isNotEmpty)
                      Text(tone.part,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Look.note),
                  ],
                ),
              ),
              if (playing)
                const Text('Playing',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Look.accent)),
            ],
          ),
        ),
      );
}
