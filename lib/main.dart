// Based on Mightier Amp, (c) 2020-2021 Dian Iliev (Tuntorius)
// This code is licensed under MIT license (see LICENSE.md for details)

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

import 'fretty/amp.dart';
import 'fretty/app.dart';
import 'fretty/recorder.dart';
import 'fretty/tone.dart';
import 'platform/platformUtils.dart';
import 'platform/simpleSharedPrefs.dart';

//able to create snackbars/messages everywhere
final navigatorKey = GlobalKey<NavigatorState>();
final bucketGlobal = PageStorageBucket();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
        ['Mightier Amp'], await rootBundle.loadString('LICENSE.md'));
    yield LicenseEntryWithLineBreaks(['Hanken Grotesk'],
        await rootBundle.loadString('assets/fretty/OFL.txt'));
  });

  //configuration data is needed before start of the app
  await SharedPrefs().waitLoading();

  File? file;
  try {
    final dir = await PlatformUtils.getAppDataDirectory();
    if (dir != null) file = File(path.join(dir.path, 'tones.json'));
  } catch (e) {
    debugPrint('No folder for saving: $e');
  }
  final store = ToneStore(file);
  await store.load();

  runApp(FrettyApp(
      amp: Amp(store), recorder: Recorder(), navigatorKey: navigatorKey));
}
