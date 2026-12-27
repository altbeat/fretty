import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../amp.dart';
import '../looper.dart';
import '../recorder.dart';
import '../tone.dart';
import 'amp_sheet.dart';
import 'laptop_view.dart';
import 'look.dart';
import 'loop_view.dart';
import 'record_view.dart';
import 'tone_page.dart';
import 'tones_view.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.amp, required this.recorder});
  final Amp amp;
  final Recorder recorder;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  Amp get amp => widget.amp;
  Recorder get recorder => widget.recorder;
  bool? _awake;
  final _place = TonesPlace();
  late final _looper = Looper(amp, recorder);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    amp.addListener(_keepAwake);
    amp.store.addListener(_keepAwake);
    amp.addListener(_follow);
    recorder.addListener(_follow);
    _looper;
    amp.start();
    recorder.update();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    amp.removeListener(_keepAwake);
    amp.removeListener(_follow);
    recorder.removeListener(_follow);
    amp.store.removeListener(_keepAwake);
    _looper.dispose();
    _place.dispose();
    super.dispose();
  }

  /// While the phone records, the amp sends tone and music together, and the
  /// recording is named after the tone.
  void _follow() {
    amp.forPhone = recorder.armed;
    recorder.setLabel(amp.tone?.fullName ?? 'Guitar');
  }

  void _keepAwake() {
    final want = amp.connected && amp.store.keepAwake;
    if (want == _awake) return;
    _awake = want;
    WakelockPlus.toggle(enable: want).catchError((_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      amp.appVisible(true);
      _tab == 2 || _tab == 3 ? recorder.arm() : recorder.update();
    }
    if (state == AppLifecycleState.paused) amp.appVisible(false);
  }

  /// Picking a tone brings up its knobs.
  void _open(Tone t) {
    FocusScope.of(context).unfocus();
    amp.play(t);
    setState(() => _tab = 0);
  }

  Future<void> _leave() async {
    if (recorder.armed) {
      // the amp has to keep sending the music, so stay in the background
      await recorder.toBack();
      return;
    }
    // let go of the amp properly, or it can't be found on the next start
    amp.disconnect();
    await Future.delayed(const Duration(milliseconds: 200));
    await SystemNavigator.pop();
  }

  int _tab = 0;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          if (_tab != 0) {
            setState(() => _tab = 0);
          } else {
            _leave();
          }
        },
        child: AnnotatedRegion(
          value: Look.bars,
          child: Scaffold(
            body: SafeArea(
              bottom: false,
              child: ListenableBuilder(
                listenable: Listenable.merge([amp, amp.store]),
                builder: (context, _) => switch (_tab) {
                  0 => AmpView(amp: amp),
                  1 => TonesView(amp: amp, place: _place, onPick: _open),
                  2 => LoopView(amp: amp, recorder: recorder, looper: _looper),
                  3 => RecordView(amp: amp, recorder: recorder),
                  _ => LaptopView(amp: amp),
                },
              ),
            ),
            bottomNavigationBar: _Tabs(
                at: _tab, onPick: (i) => setState(() => _tab = i)),
          ),
        ),
      );
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.at, required this.onPick});
  final int at;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Look.line))),
        child: SafeArea(
          top: false,
          child: Row(children: [
            for (final (i, name) in const [
              (0, 'Amp'),
              (1, 'Tones'),
              (2, 'Looper'),
              (3, 'Record'),
              (4, 'Laptop')
            ])
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == at,
                  child: InkWell(
                    onTap: () => onPick(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 17),
                      child: Text(name,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          softWrap: false,
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.1),
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight:
                                  i == at ? FontWeight.w700 : FontWeight.w500,
                              color: i == at ? Look.ink : Look.soft)),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}
