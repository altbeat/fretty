import 'package:flutter/material.dart';

import 'amp.dart';
import 'recorder.dart';
import 'ui/home.dart';
import 'ui/look.dart';

class FrettyApp extends StatelessWidget {
  const FrettyApp({super.key, required this.amp, required this.recorder, this.navigatorKey});
  final Amp amp;
  final Recorder recorder;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Fretty',
        debugShowCheckedModeBanner: false,
        navigatorKey: navigatorKey,
        theme: Look.theme(),
        home: HomePage(amp: amp, recorder: recorder),
      );
}
