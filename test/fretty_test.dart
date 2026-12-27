import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mighty_plug_manager/bluetooth/bleMidiHandler.dart';
import 'package:mighty_plug_manager/fretty/amp.dart';
import 'package:mighty_plug_manager/fretty/app.dart';
import 'package:mighty_plug_manager/fretty/recorder.dart';
import 'package:mighty_plug_manager/fretty/tone.dart';
import 'package:mighty_plug_manager/fretty/ui/guitar_card.dart';
import 'package:mighty_plug_manager/fretty/ui/layers_page.dart';
import 'package:mighty_plug_manager/fretty/ui/add_song.dart';
import 'package:mighty_plug_manager/fretty/ui/knob.dart';

import 'fake_amp.dart';

Future<void> wait(int ms) => Future.delayed(Duration(milliseconds: ms));

Future<void> until(bool Function() ok, {int ms = 8000}) async {
  for (int i = 0; i < ms ~/ 10; i++) {
    if (ok()) return;
    await wait(10);
  }
  fail('waited too long');
}

/// The amp's live sound must equal [bytes] wherever the tone uses it.
void expectSound(List<int> live, List<int> bytes) {
  for (final head in [2, 3, 5, 6, 7, 8, 9]) {
    expect(live[head], bytes[head], reason: 'block $head');
  }
  const ranges = {
    3: [27, 28, 29, 30, 31],
    5: [49, 50],
    7: [61, 62, 63],
    8: [70, 71],
    9: [78, 79, 80],
    6: [54, 55, 56],
    2: [20, 21]
  };
  ranges.forEach((head, params) {
    if (bytes[head] & 0x40 != 0) return;
    for (final p in params) {
      if (p == 30 && bytes[3] & 0x3f == 9) continue; // an AC30 has no middle
      expect(live[p], closeTo(bytes[p], 1), reason: 'setting $p');
    }
  });
  expect(live[84], bytes[84], reason: 'level');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeAmp fake;
  late ToneStore store;
  late Amp amp;
  late FakePhone phone;

  setUpAll(() async {
    BLEMidiHandler.instance().bleController = FakeAmp();
    for (final w in [400, 500, 600, 700]) {
      final l = FontLoader('Hanken')
        ..addFont(rootBundle.load('assets/fretty/Hanken-$w.ttf'));
      await l.load();
    }
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });

  Future<void> begin({bool on = true}) async {
    fake = BLEMidiHandler.instance().bleController as FakeAmp;
    fake
      ..stored = FakeAmp().stored
      ..factory = FakeAmp().stored
      ..channel = 0
      ..switchedOn = on
      ..deaf = false
      ..activeMask = null
      ..usbMode = 1
      ..usbMix = 50
      ..lag = const Duration(milliseconds: 1);
    store = ToneStore(null);
    amp = Amp(store);
  }

  Future<void> end() async {
    amp.disconnect();
    await wait(30);
    amp.dispose();
  }

  Tone quick(String id) => store.byId(id)!;

  group('amp', () {
    tearDown(end);
    Future<void> connect() async {
      await begin();
      await amp.start();
      await until(() => amp.connected);
    }

    test('connects and reads the seven presets', () async {
      await connect();
      expect(amp.toneOnAmp(3)!.title, 'Amp preset 4');
      expect(amp.tone!.id, 'original-1');
      expect(amp.read(Knob.gain).value, 30);
    });

    test('every tone arrives complete', () async {
      await connect();
      for (final t in store.all) {
        amp.play(t);
        await wait(250);
        expectSound(fake.live, t.bytes);
        expect(amp.isTweaked, false, reason: t.fullName);
        expect(amp.isChanged, false, reason: t.fullName);
      }
    });

    test('a tone picked before connecting is sent on connecting', () async {
      await begin(on: false);
      amp.play(quick('metal'));
      await amp.start();
      await until(() => amp.status == AmpStatus.notFound);
      fake.switchedOn = true;
      await until(() => amp.connected);
      await wait(300);
      expectSound(fake.live, quick('metal').bytes);
    });

    test('the last position of a fast knob turn always arrives', () async {
      await connect();
      amp.play(quick('clean'));
      await wait(250);
      fake.lag = const Duration(milliseconds: 7);
      for (int round = 0; round < 12; round++) {
        for (int v = 0; v <= 60 + round; v += 3) {
          amp.turn(Knob.gain, v);
          amp.turn(Knob.volume, v);
          await wait(v % 4);
        }
        amp.turn(Knob.gain, 60 + round);
        amp.turn(Knob.volume, 30 + round);
        await wait(60);
        expect(fake.live[27], 60 + round);
        expect(fake.live[84], 30 + round);
      }
    });

    test('delay, reverb and chorus switch on from zero and off at zero',
        () async {
      await connect();
      amp.play(quick('clean'));
      await wait(250);
      expect(amp.read(Knob.delay).value, 0);
      amp.turn(Knob.delay, 40);
      amp.turn(Knob.mod, 35);
      await wait(80);
      expect(fake.live[7] & 0x40, 0);
      expect(fake.live[63], 40);
      expect(fake.live[61], greaterThan(0));
      expect(fake.live[6] & 0x40, 0);
      amp.turn(Knob.delay, 0);
      await wait(80);
      expect(fake.live[7] & 0x40, 0x40);
      expect(amp.read(Knob.delay).value, 0);
      amp.restoreOriginal();
      await wait(250);
      expectSound(fake.live, quick('clean').bytes);
      expect(amp.isTweaked, false);
    });

    test('phone in charge puts a bumped knob back', () async {
      await connect();
      amp.play(quick('crunch'));
      await wait(250);
      for (int v = 60; v < 90; v += 5) {
        fake.turnKnob(23, v);
        await wait(20);
      }
      await wait(300);
      expect(fake.live[27], 58);
      expect(amp.read(Knob.gain).value, 58);
      expect(amp.isTweaked, false);

      store.phoneInCharge = false;
      fake.turnKnob(23, 80);
      fake.turnKnob(73, 40); // used to throw on this amp
      await wait(50);
      expect(amp.read(Knob.gain).value, 80);
      expect(amp.read(Knob.volume).value, 40);
      await wait(700);
      expect(fake.live[27], 80);
      // nothing is kept until it is saved
      expect(amp.isChanged, true);
      expect(store.isTweaked(quick('crunch')), false);
    });

    test('knobs go back unless they are saved', () async {
      await connect();
      amp.play(quick('crunch'));
      await wait(250);
      amp.turn(Knob.gain, 90);
      await wait(700);
      expect(amp.isChanged, true);
      amp.play(quick('lead'));
      await wait(250);
      amp.play(quick('crunch'));
      await wait(250);
      expect(fake.live[27], 58);
      expect(amp.isChanged, false);

      amp.turn(Knob.gain, 70);
      expect(await amp.save(), SaveResult.done);
      expect(amp.isChanged, false);
      amp.turn(Knob.gain, 20);
      await wait(100);
      amp.undo();
      await wait(250);
      expect(fake.live[27], 70);
      amp.play(quick('lead'));
      await wait(250);
      amp.play(quick('crunch'));
      await wait(250);
      expect(fake.live[27], 70);
      amp.restoreOriginal();
      await wait(250);
      expect(fake.live[27], 58);
      expect(amp.isChanged, false);

      // the amp's own preset: saved in the amp
      amp.selectPreset(1);
      await wait(250);
      amp.turn(Knob.bass, 77);
      await wait(100);
      final kept = List.of(fake.stored[1]);
      amp.undo();
      await wait(300);
      expect(fake.live, kept);
      amp.turn(Knob.bass, 66);
      await wait(100);
      expect(await amp.save(), SaveResult.done);
      expect(fake.stored[1][29], 66);
      expect(amp.isChanged, false);
      expect(amp.isPlayingPreset(1), true);
    });

    test('unsaved knobs survive a lost connection, unsaved', () async {
      await connect();
      amp.play(quick('crunch'));
      amp.turn(Knob.gain, 90);
      await wait(250);
      fake.switchedOn = false;
      fake.disconnectDevice();
      await until(() => amp.status == AmpStatus.notFound);
      fake.switchedOn = true;
      await until(() => amp.connected);
      await wait(300);
      expect(fake.live[27], 90);
      expect(amp.isChanged, true);
      amp.undo();
      await wait(250);
      expect(fake.live[27], 58);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('saves to a preset, and follows the button on the amp', () async {
      await connect();
      amp.play(store.byId('purple-rain-solo')!);
      amp.turn(Knob.reverb, 60);
      await wait(150);
      expect(await amp.putOnAmp(4), SaveResult.done);
      expect(fake.stored[4][71], 60);
      expect(amp.toneOnAmp(4)!.id, 'purple-rain-solo');
      expect(amp.tone!.id, 'purple-rain-solo');
      expect(amp.channel, 4);
      fake.pressPreset();
      await wait(50);
      expect(amp.tone!.id, 'original-6');
      for (int i = 0; i < 6; i++) {
        fake.pressPreset();
        await wait(20);
      }
      expect(amp.tone!.id, 'purple-rain-solo');
      expect(amp.read(Knob.reverb).value, 60);
    });

    test('all seven quick tones', () async {
      await connect();
      final steps = <int>[];
      expect(await amp.putQuickTonesOnAmp(steps.add), SaveResult.done);
      expect(steps, [1, 2, 3, 4, 5, 6, 7]);
      for (int i = 0; i < 7; i++) {
        expectSound(fake.stored[i], store.quick[i].bytes);
        expect(amp.toneOnAmp(i)!.id, store.quick[i].id);
      }
      await wait(50);
      expect(fake.activeMask, 127);
      expect(amp.tone!.id, 'clean');
      expect(amp.channel, 0);
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('any preset at once, with its knobs, and back as it was', () async {
      await connect();
      expect(amp.isPlayingPreset(0), true);
      amp.selectPreset(4);
      await wait(250);
      expect(fake.channel, 4);
      expect(amp.isPlayingPreset(4), true);
      expect(amp.read(Knob.gain).value, 34);
      amp.turn(Knob.gain, 80);
      await wait(700);
      expect(fake.live[27], 80);
      amp.selectPreset(2);
      await wait(200);
      amp.selectPreset(4);
      await wait(250);
      expect(fake.live[27], 34);
      expect(amp.isTweaked, false);
      // this one is a Twin Reverb, which the app itself never sends
      expect(fake.live[3], 5);
      expect(amp.tone!.part, 'Twin Reverb');
      amp.turn(Knob.gain, 60);
      await wait(100);
      expect(await amp.putOnAmp(1), SaveResult.onlyThere);
      expect(await amp.putOnAmp(4), SaveResult.done);
      expect([fake.stored[4][3], fake.stored[4][27]], [5, 60]);
      amp.play(quick('metal'));
      await wait(200);
      amp.play(amp.toneOnAmp(4)!.copyWith(id: 'song-x'));
      await wait(200);
      expect(fake.live[3] & 0x40, 0x40);
      // the same preset again, after a tone of ours was on top of it
      amp.play(quick('metal'));
      await wait(200);
      expect(amp.isPlayingPreset(4), false);
      amp.selectPreset(4);
      await wait(600);
      expectSound(fake.live, fake.stored[4]);
      expect(amp.isPlayingPreset(4), true);
    });

    test('the amp gets its own presets back', () async {
      await connect();
      expect(store.originals.length, 7);
      expect(amp.hasOursOnAmp, false);
      final first = List.of(fake.factory[0]);
      expect(await amp.putQuickTonesOnAmp((_) {}), SaveResult.done);
      expect(amp.hasOursOnAmp, true);
      expect(amp.toneOnAmp(0)!.id, 'clean');
      expect(await amp.bringBackOriginals(), true);
      expect(fake.stored[0], first);
      expect(amp.hasOursOnAmp, false);
      expect(amp.toneOnAmp(3)!.id, 'original-4');
      expect(amp.tone!.fromAmp, true);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('originals are not guessed once ours are on the amp', () async {
      await begin();
      fake.stored[2] = List.of(store.quick.first.bytes);
      await amp.start();
      await until(() => amp.connected);
      expect(store.hasOriginals, false);
      expect(amp.hasOursOnAmp, true);
      expect(amp.toneOnAmp(1)!.id, 'amp-1');
    });

    test('loops: the guitar alone comes back, then all again', () async {
      await connect();
      amp.forPhone = true;
      await wait(50);
      expect([fake.usbMode, fake.usbMix], [0x11, 50]);
      amp.looping = true;
      await wait(50);
      expect([fake.usbMode, fake.usbMix], [1, 50]);
      amp.looping = false;
      await wait(50);
      expect(fake.usbMode, 0x11);
      amp.looping = true;
      amp.forPhone = false;
      await wait(50);
      expect(amp.looping, false);
      expect(fake.usbMode, 1);
    });

    test('says so when the amp does not answer', () async {
      await connect();
      amp.play(quick('lead'));
      await wait(200);
      fake.deaf = true;
      expect(await amp.putOnAmp(2), SaveResult.noAnswer);
      expect(amp.busy, false);
    });

    test('comes back after the amp was switched off', () async {
      await connect();
      amp.play(quick('blues'));
      await wait(200);
      fake.switchedOn = false;
      fake.disconnectDevice();
      await until(() => amp.status == AmpStatus.notFound);
      fake.switchedOn = true;
      await until(() => amp.connected);
      await wait(300);
      expectSound(fake.live, quick('blues').bytes);
    });

    test('speaker only: no guitar, no effects, and back again', () async {
      await connect();
      amp.play(quick('lead'));
      amp.setSpeakerOnly(true);
      await wait(300);
      expect(fake.guitarHeard, false);
      expect(fake.anyEffect, false);
      expect(fake.live[84], 50);
      expect(amp.tone, null);

      // neither the amp's knobs nor its button bring effects back
      fake.turnKnob(73, 90);
      await wait(250);
      expect(fake.live[84], 50);
      fake.pressPreset();
      await wait(300);
      expect(fake.anyEffect, false);
      expect(fake.guitarHeard, false);

      amp.setSpeakerOnly(false);
      await wait(300);
      expect(fake.guitarHeard, true);
      expect(fake.usbMix, 0);
      expectSound(fake.live, quick('lead').bytes);
      expect(store.isTweaked(quick('lead')), false);
    });

    test('quick tapping can not leave the guitar silent', () async {
      await connect();
      fake.lag = const Duration(milliseconds: 6);
      amp.setSpeakerOnly(true);
      await wait(20);
      for (final t in store.quick) {
        amp.play(t);
        await wait(15);
      }
      await wait(700);
      expect(fake.guitarHeard, true);
      expect(amp.speakerOnly, false);
      expectSound(fake.live, store.quick.last.bytes);
    });

    test('speaker only survives a lost connection', () async {
      await connect();
      amp.play(quick('blues'));
      amp.setSpeakerOnly(true);
      await wait(200);
      fake
        ..disconnectDevice()
        ..usbMix = 0;
      await until(() => !amp.connected);
      await until(() => amp.connected);
      await wait(300);
      expect(fake.guitarHeard, false);
      expect(fake.anyEffect, false);
    });

    test('USB settings reach the amp', () async {
      await connect();
      amp.setUsbMode(UsbMode.plain);
      amp.setRecordingLevel(70);
      amp.setPlaybackLevel(35);
      await wait(60);
      expect([fake.usbMode, fake.usbRec, fake.usbPlay], [0, 70, 35]);
      amp.setUsbMode(UsbMode.tone);
      amp.setLoopback(true);
      amp.setComputerShare(40);
      await wait(60);
      expect([fake.usbMode, fake.usbMix], [0x11, 40]);
    });

    test('every effect in All settings can be chosen', () async {
      await connect();
      amp.play(quick('clean'));
      for (int slot = 0; slot < Slot.names.length; slot++) {
        for (int i = 0; i < amp.effects(slot).length; i++) {
          if (slot == Slot.amp &&
              Amp.leftAlone(amp.effects(slot)[i].nuxIndex)) {
            continue;
          }
          amp.setEffect(slot, i);
          for (final k in Knob.values) {
            amp.read(k);
          }
          final kept = amp.bytes;
          expect(kept.length, toneLength);
          expect(kept.every((b) => b >= 0 && b < 128), true);
        }
      }
    });
  });

  group('songs', () {
    test('both kinds of QR code', () {
      final store = ToneStore(null);
      final t = store.songs.first;
      final own = ToneCode.parse(ToneCode.encode(t));
      expect(own.title, t.title);
      expect(own.part, t.part);
      expect(own.guitar, t.guitar);
      expect(own.bytes, t.bytes);
      final nux = ToneCode.parse(
          '${ToneCode.nuxPrefix}${base64Encode([0x13, 1, ...t.bytes])}');
      expect(nux.bytes, t.bytes);
      final made = File('test/codes.txt').readAsLinesSync();
      for (final line in made.where((l) => l.isNotEmpty)) {
        expect(ToneCode.parse(line).title, 'Purple Rain');
      }
      for (final bad in [
        'https://example.com',
        '${ToneCode.nuxPrefix}AAAA',
        '${ToneCode.nuxPrefix}${base64Encode([0x0f, 1, ...t.bytes])}',
        '${ToneCode.frettyPrefix}nonsense',
      ]) {
        expect(() => ToneCode.parse(bad), throwsA(isA<ToneCodeError>()));
      }
    });

    test('one code with many songs', () {
      final code = File('test/pack.txt').readAsStringSync();
      expect(ToneCode.isPack(code), true);
      final pack = ToneCode.parsePack(code);
      expect(pack.name, 'Hindi and English songs');
      expect(pack.tones.length, 16);
      expect(pack.tones.first.title, 'Comfortably Numb');
      expect(pack.tones.first.guitar.pickup, Pickup.bridge);
      expect(pack.tones.last.title, 'Socha Hai');
      for (final t in pack.tones) {
        expect(t.bytes.every((b) => b >= 0 && b <= 100), true, reason: t.title);
        expect(t.bytes[masterIndex], 50, reason: t.title);
      }
      final store = ToneStore(null);
      final before = store.songs.length;
      expect(store.has(pack.tones[3]), false);
      store.addSongs(pack.tones);
      expect(store.songs.length, before + 16);
      expect(store.songs.map((s) => s.id).toSet().length, before + 16);
      expect(store.songs.first.title, 'Comfortably Numb');
      expect(store.has(pack.tones[3]), true);
      expect(() => ToneCode.parsePack('${ToneCode.packPrefix}eNpj'),
          throwsA(isA<ToneCodeError>()));
    });

    test('two lists, by letter, and a search', () {
      final store = ToneStore(null);
      store.addSongs([
        for (final n in ['zinda', 'Aadat', 'Vox AC30'])
          store.quick.first.copyWith(title: n, part: 'Heavy part')
      ]);
      final all = [...store.all]..sort(Tone.byName);
      final amps = [for (final t in all) if (t.forAmp) t.title];
      final songs = [for (final t in all) if (!t.forAmp) t.title];
      expect(amps.last, 'Vox AC30');
      expect(amps.first, 'Bass');
      expect(songs.first, 'Aadat');
      expect(songs.last, 'zinda');
      expect(store.songs.first.matches('heavy ZIN'), true);
      expect(store.songs.first.matches('zinda solo'), false);
      store.setForAmp(store.songs.first, true);
      expect(store.songs.first.forAmp, true);
      final rain = store.byId('purple-rain-solo')!;
      store.setForAmp(rain, true);
      store.setDetails(rain, 'Rain', '', rain.guitar);
      expect(store.byId('purple-rain-solo')!.forAmp, true);
      expect(store.byId('purple-rain-solo')!.title, 'Rain');
    });

    test('versions of a song, and the first page', () {
      final store = ToneStore(null);
      final lead = store.byId('choo-lo-lead')!;
      expect([for (final t in store.versionsOf(lead)) t.version],
          ['Clean solo', 'Overdrive solo', 'Rhythm']);
      store.addSong(lead.copyWith(title: 'choo lo ', part: 'Intro'));
      expect(store.versionsOf(lead).length, 4);
      // a preset and a song of the same name stay apart
      store.addSong(lead.copyWith(part: 'Amp', isAmp: true));
      expect(store.versionsOf(lead).length, 4);
      store.setForAmp(lead, true);
      expect(store.versionsOf(store.byId('choo-lo-lead')!).length, 2);

      expect(store.pinned.length, 11);
      expect(store.pinned.every((t) => t.about.isNotEmpty), true);
      expect(store.isPinned(lead), false);
      store.setPinned(lead, true);
      expect(store.pinned.first.id, 'choo-lo-lead');
      store.setPinned(store.quick.first, false);
      expect(store.pinned.length, 11);
      expect(store.isPinned(store.quick.first), false);
      store.remove(lead);
      expect(store.pinned.length, 10);
    });

    test('are still there after a restart', () async {
      final dir = Directory.systemTemp.createTempSync();
      final file = File('${dir.path}/tones.json');
      final a = ToneStore(file);
      final song = a.addSong(quickCopy(a));
      a.setTweak(a.byId('clean')!, List.filled(toneLength, 7));
      a.setDetails(a.byId('blues')!, 'Blues', '',
          const GuitarSetup(Pickup.middle, 3, 4));
      a.remove(a.byId('choo-lo-lead')!);
      a.setForAmp(a.songs.first, true);
      a.setOriginals([a.quick.last.copyWith(id: 'original-1', title: 'Own')]);
      a.setPinned(a.byId('metal')!, false);
      a.setLoop((l) => l
        ..bpm = 133
        ..bars = 4
        ..metronome = true);
      a.phoneInCharge = false;
      a.setUsb((u) => u
        ..recording = 61
        ..speakerOnly = true);
      await a.saved;

      final b = ToneStore(file);
      await b.load();
      expect(b.songs.first.title, 'My song');
      expect(b.songs.first.id, song.id);
      expect(b.songs.first.forAmp, true);
      expect(b.originals.single.title, 'Own');
      expect(b.isTweaked(b.byId('clean')!), true);
      expect(b.byId('blues')!.guitar.volume, 3);
      expect(b.byId('choo-lo-lead'), null);
      expect(b.isPinned(b.byId('metal')!), false);
      expect(b.isPinned(b.byId('clean')!), true);
      expect([b.loop.bpm, b.loop.bars, b.loop.metronome], [133, 4, true]);
      expect(b.phoneInCharge, false);
      expect(b.usb.recording, 61);
      expect(b.usb.playback, null);
      expect(b.usb.speakerOnly, true);

      // a half-written file falls back to the one before
      file.writeAsStringSync('{"songs": [');
      final c = ToneStore(file);
      await c.load();
      expect(c.songs.first.title, 'My song');
    });
  });

  group('screens', () {
    Future<void> frame(WidgetTester t, {double h = 780, double text = 1}) async {
      t.view.devicePixelRatio = 2;
      t.view.physicalSize = Size(720, h * 2);
      t.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    }

    Future<void> settle(WidgetTester t) async {
      for (int i = 0; i < 14; i++) {
        await t.runAsync(() => wait(10));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(WidgetTester t, String name) => expectLater(
        find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));

    /// Closes the sheet on top.
    Future<void> closeSheet(WidgetTester t) async =>
        t.state<NavigatorState>(find.byType(Navigator).last).pop();

    Future<void> open(WidgetTester t, {bool on = true}) async {
      await t.runAsync(() => begin(on: on));
      addTearDown(end);
      await t.runAsync(() async {
        await amp.start();
        if (on) {
          await until(() => amp.connected);
        } else {
          await until(() => amp.status == AmpStatus.notFound);
        }
      });
      phone = FakePhone(t);
      await t.pumpWidget(FrettyApp(amp: amp, recorder: Recorder()));
      await settle(t);
    }

    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
    }

    for (final (name, h, text) in [
      ('', 780.0, 1.0),
      ('small_', 600.0, 1.0),
      ('bigtext_', 780.0, 1.35)
    ]) {
      testWidgets('walk through $name', (t) async {
        await frame(t, h: h, text: text);
        await open(t);
        await shot(t, '${name}1_home');

        // the amp's own preset, open and ready to turn
        await t.tap(find.text('3'));
        await settle(t);
        expect(fake.channel, 2);
        expect(find.text('Amp preset 3'), findsOneWidget);

        await t.tap(find.text('Tones'));
        await settle(t);
        await shot(t, '${name}27_songs');
        await t.tap(find.text('Amps'));
        await settle(t);
        await shot(t, '${name}28_amps');
        await t.enterText(find.byType(TextField), 'le');
        await settle(t);
        await shot(t, '${name}29_search');
        await t.enterText(find.byType(TextField), 'LEAD');
        await settle(t);
        await t.drag(find.byType(ListView), const Offset(0, -300));
        await settle(t);
        await t.tap(find.text('Lead'));
        await settle(t);
        await shot(t, '${name}2_tone');
        expect(amp.tone!.id, 'lead');
        await t.tap(find.text('Tones'));
        await settle(t);
        await t.tap(find.byTooltip('Clear the search'));
        await settle(t);
        await t.dragUntilVisible(find.text('Dreamy'), find.byType(ListView),
            const Offset(0, -100));
        await settle(t);
        await t.tap(find.text('Dreamy'));
        await settle(t);

        final gain = find.byType(KnobView).first;
        final before = amp.read(Knob.gain).value;
        await t.ensureVisible(gain);
        await t.drag(gain, const Offset(0, -60));
        await settle(t);
        expect(amp.read(Knob.gain).value, before + 30);
        await shot(t, '${name}4_tweaked');
        await t.ensureVisible(find.text('Undo'));
        await t.tap(find.text('Undo'));
        await settle(t);
        expect(amp.read(Knob.gain).value, before);
        amp.turn(Knob.gain, before + 5);
        await settle(t);
        await t.tap(find.text('Save'));
        await settle(t);
        expect(store.isTweaked(quick('dreamy')), true);
        expect(find.text('Saved'), findsOneWidget);

        await t.ensureVisible(find.text('All settings'));
        await t.tap(find.text('All settings'));
        await settle(t);
        await shot(t, '${name}5_settings');
        await t.drag(find.byType(ListView), const Offset(0, -900));
        await settle(t);
        await shot(t, '${name}6_settings_end');
        await t.tap(find.byTooltip('Back'));
        await settle(t);

        await t.tap(find.text('Put on amp'));
        await settle(t);
        await shot(t, '${name}7_put_on_amp');
        await closeSheet(t);
        await settle(t);

        await t.ensureVisible(find.byType(GuitarStrip));
        await t.tap(find.byType(GuitarStrip));
        await settle(t);
        await shot(t, '${name}8_guitar');
        await closeSheet(t);
        await settle(t);

        // one song, three versions, one tap apart
        amp.play(store.byId('choo-lo-clean')!);
        await settle(t);
        await shot(t, '${name}42_versions');
        await t.ensureVisible(find.text('Overdrive solo'));
        await t.tap(find.text('Overdrive solo'));
        await settle(t);
        expect(amp.tone!.id, 'choo-lo-lead');
        await t.tap(find.byTooltip('More'));
        await settle(t);
        await shot(t, '${name}43_menu');
        await t.tap(find.text('Save as another version'));
        await settle(t);
        await shot(t, '${name}44_new_version');
        await t.tap(find.text('Solo'));
        await settle(t);
        expect(store.versionsOf(amp.tone!).length, 4);

        await t.tap(find.byTooltip('Metronome'));
        await settle(t);
        await t.tap(find.text('Start'));
        await settle(t);
        expect(phone.calls.any((c) => c.startsWith('tick ')), true);
        await shot(t, '${name}45_metronome');
        await t.tap(find.text('Stop'));
        await settle(t);
        expect(phone.calls, contains('tickStop'));
        await closeSheet(t);
        await settle(t);

        await t.tap(find.text('Amp connected'));
        await settle(t);
        await shot(t, '${name}9_amp');
        await close(t);
      });
    }

    for (final (name, h, text) in [
      ('', 780.0, 1.0),
      ('small_', 600.0, 1.0),
      ('bigtext_', 780.0, 1.35)
    ]) {
      testWidgets('record $name', (t) async {
        await frame(t, h: h, text: text);
        await open(t);
        amp.play(quick('lead'));
        await t.tap(find.text('Record'));
        await settle(t);
        expect(phone.calls, contains('arm'));
        await shot(t, '${name}20_record_nothing');

        await phone.tell({'state': 'READY'});
        await settle(t);
        // loopback, guitar and music both at full strength
        expect([fake.usbMode, fake.usbMix], [0x11, 50]);
        await shot(t, '${name}19_record_add_music');
        phone.microphone = false;
        await t.tap(find.text('Add music'));
        await settle(t);
        await shot(t, '${name}25_music_explained');
        await t.tap(find.text('Continue'));
        await settle(t);
        expect(phone.calls, containsAll(['musicGain 0.5', 'musicOn']));
        await phone.tell({'state': 'READY', 'music': 'ON', 'musicHeard': false});
        await settle(t);
        await shot(t, '${name}26_music_waiting');
        await phone.tell({'state': 'READY', 'music': 'ON', 'musicHeard': true});
        await settle(t);
        expect(find.textContaining('and is recorded'), findsOneWidget);
        expect(phone.calls, contains('label Lead'));
        await phone.play(.3, 40, recording: false);
        await settle(t);
        await shot(t, '${name}21_record_ready');

        await t.ensureVisible(find.byKey(const ValueKey('record-button')));
        await t.tap(find.byKey(const ValueKey('record-button')));
        await phone.tell({'state': 'RECORDING', 'music': 'ON',
          'musicHeard': true});
        await phone.play(.9, 60);
        await settle(t);
        expect(phone.calls, contains('record'));
        await shot(t, '${name}22_recording');

        // switching the tone goes on while recording
        await t.tap(find.text('Tones'));
        await settle(t);
        await t.enterText(find.byType(TextField), 'clean');
        await settle(t);
        await t.dragUntilVisible(find.text('Clean'), find.byType(ListView),
            const Offset(0, -80));
        await settle(t);
        await t.tap(find.text('Clean'));
        await settle(t);
        expect(phone.calls, contains('label Clean'));
        expect(fake.usbMode, 0x11);
        await t.tap(find.text('DAW'));
        await settle(t);
        await shot(t, '${name}23_daw_while_recording');
        await t.tap(find.text('Record'));
        await settle(t);

        phone.files = [
          {'id': 'content://1', 'name': 'Lead 2026-12-27 18-04-11', 'ms': 72000},
          {'id': 'content://2', 'name': 'Purple Rain Solo 2026-12-27 17-58-40', 'ms': 3725000},
        ];
        await phone.tell({
          'state': 'READY',
          'saved': 3,
          'last': 'Last recording: 72 s, loudest 43%',
          'details': 'NUX Mighty Lite (1fc9:8260) class 1, 2 ch, 24 bit, 48000 Hz'
        });
        await settle(t);
        await t.dragUntilVisible(find.text('1:12'),
            find.byType(ListView).first, const Offset(0, -120));
        await settle(t);
        await shot(t, '${name}24_recordings');

        await phone.tell({
          'state': 'NO_AMP',
          'saved': 4,
          'problem': 'The USB cable came out. The recording is saved.'
        });
        await settle(t);
        // the computer settings come back once the phone lets go
        expect(fake.usbMode, 1);
        await close(t);
      });
    }

    for (final (name, h, text) in [
      ('', 780.0, 1.0),
      ('small_', 600.0, 1.0),
      ('bigtext_', 780.0, 1.35)
    ]) {
      testWidgets('computer $name', (t) async {
        await frame(t, h: h, text: text);
        await open(t);
        await t.tap(find.text('DAW'));
        await settle(t);
        await shot(t, '${name}16_daw');
        await t.tap(find.text('Speaker only'));
        await settle(t);
        expect(fake.guitarHeard, false);
        await shot(t, '${name}17_speaker');
        await t.tap(find.text('Amp'));
        await settle(t);
        await shot(t, '${name}18_home_speaker');
        await close(t);
      });
    }

    for (final (name, h, text) in [
      ('', 780.0, 1.0),
      ('small_', 600.0, 1.0),
      ('bigtext_', 780.0, 1.35)
    ]) {
      testWidgets('looper $name', (t) async {
        await frame(t, h: h, text: text);
        await open(t);
        await t.tap(find.text('Looper'));
        await settle(t);
        await shot(t, '${name}30_looper_no_cable');
        await phone.tell({'state': 'READY'});
        await settle(t);
        await shot(t, '${name}31_looper');

        await t.tap(find.text('Open the looper'));
        await settle(t);
        expect(phone.calls, contains('loopOpen'));
        // everything comes back while the delay is measured
        expect(fake.usbMode, 0x11);
        await phone.tell({'state': 'READY', 'loop': 'MEASURING'});
        await settle(t);
        await shot(t, '${name}32_loop_measuring');
        await phone.tell({'state': 'READY', 'loop': 'MEASURED'});
        await settle(t);
        expect(fake.usbMode, 1);
        expect(phone.calls.where((c) => c == 'loopCheck').length, 1);
        await phone.tell({'state': 'READY', 'loop': 'READY'});
        // state, place, length, layers, undone, lag, stumbles, beat, until,
        // may add, bpm x 10, bars
        Future<void> loop(int s, int at, int len, int n,
            {int undone = 0, int beat = 0, int until = 0, int bpm = 0}) async {
          await phone.loop(
              [s, at, len, n, undone, 480, 0, beat, until, 1, bpm, bpm > 0 ? 4 : 0]);
          await settle(t);
        }

        Future<void> rest() => t.runAsync(() => wait(750));
        // from the top, ring over, no metronome, 90, 4 beats, free length ...
        expect(phone.calls.lastWhere((c) => c.startsWith('loopSet')),
            'loopSet [1.0, 1.0, 0.0, 90.0, 4.0, 0.0, 1.0, 1.0, 0.0, 0.0]');
        final big = find.byKey(const ValueKey('loop-button'));
        await loop(0, 0, 0, 0);
        await shot(t, '${name}33_loop_empty');

        await t.tap(find.byTooltip('Metronome'));
        await settle(t);
        await t.tap(find.text('Counts one bar in before recording'));
        await settle(t);
        await t.ensureVisible(find.text('8'));
        await t.tap(find.text('8'));
        await settle(t);
        await shot(t, '${name}46_loop_metronome');
        await closeSheet(t);
        await settle(t);
        await t.tap(find.text('Bass'));
        await settle(t);
        expect(phone.calls.lastWhere((c) => c.startsWith('loopSet')),
            'loopSet [1.0, 1.0, 1.0, 90.0, 4.0, 8.0, 1.0, 1.0, 0.0, 1.0]');
        await t.tap(find.byTooltip('Looper settings'));
        await settle(t);
        await shot(t, '${name}47_loop_settings');
        await closeSheet(t);
        await settle(t);

        await t.tap(big);
        await t.tap(big); // a wobble of the toe
        await settle(t);
        expect(phone.calls.where((c) => c.startsWith('loopTap')).length, 1);
        await loop(5, 0, 21333, 0, beat: 2, until: 3, bpm: 900);
        await shot(t, '${name}48_loop_counting');
        await phone.layers([(1, 1, 1, 0, 0)]);
        await loop(1, 3400, 21333, 1, beat: 2, bpm: 900);
        await shot(t, '${name}34_loop_recording');
        await loop(2, 5100, 8200, 1);
        await shot(t, '${name}35_loop_playing');
        await t.tap(find.byKey(const ValueKey('loop-undo')));
        expect(phone.calls, isNot(contains('loopUndo')));
        await phone.layers([(1, 1, 1, 0, 0), (2, 1, .8, 0, 1), (3, 1, 1, 0, 0)]);
        await loop(6, 6900, 8200, 3, until: 1300);
        await shot(t, '${name}49_loop_waiting');
        await loop(3, 2000, 8200, 3, beat: 1, bpm: 1170);
        await shot(t, '${name}36_loop_adding');
        await rest();
        await t.tap(find.byKey(const ValueKey('loop-undo')));
        await t.pump();
        expect(phone.calls, contains('loopUndo'));
        await loop(2, 6100, 8200, 3, undone: 1);
        expect(find.text('Redo'), findsOneWidget);

        await t.tap(find.byType(LayersStrip));
        await settle(t);
        await settle(t);
        expect(phone.calls.where((c) => c.startsWith('loopCurve')).length, 3);
        await shot(t, '${name}50_layers');
        await t.tap(find.text('Mute').first);
        await t.tap(find.text('Bass').first);
        await settle(t);
        expect(phone.calls, contains('loopLayer [1, false, 1.0]'));
        expect(phone.calls, contains('loopBass [1, true]'));
        await t.tap(find.byTooltip('Delete layer 1'));
        await settle(t);
        expect(phone.calls, contains('loopRemove 1'));
        await t.tap(find.byTooltip('Back'));
        await settle(t);

        await t.tap(find.byKey(const ValueKey('loop-stop')));
        await loop(4, 0, 8200, 3);
        expect(phone.calls, contains('loopStop'));
        await shot(t, '${name}37_loop_stopped');
        await rest();
        await t.tap(find.byKey(const ValueKey('loop-stop')));
        await t.pump();
        expect(phone.calls, contains('loopClear'));

        // the loop goes on behind the other pages, also with another tone
        await loop(2, 100, 8200, 1);
        await t.tap(find.byTooltip('Back'));
        await settle(t);
        await shot(t, '${name}38_looper_running');
        amp.play(quick('lead'));
        await settle(t);
        expect(fake.usbMode, 1);
        await t.tap(find.text('End the loop'));
        await phone.tell({'state': 'READY', 'loop': 'OFF'});
        await settle(t);
        expect(phone.calls, contains('loopClose'));
        expect(fake.usbMode, 0x11);

        await phone.tell({
          'state': 'READY',
          'loop': 'FAILED',
          'loopProblem': 'The test sound did not come back from the amp'
        });
        await t.tap(find.text('Open the looper'));
        await settle(t);
        if (name.isEmpty) await shot(t, '39_loop_failed');
        await close(t);
      });
    }

    testWidgets('fretty tones on the amp can be undone', (t) async {
      await frame(t);
      await t.runAsync(() => begin());
      fake.stored[0] = List.of(store.quick.first.bytes);
      fake.stored[1] = List.of(store.quick[1].bytes);
      addTearDown(end);
      await t.runAsync(() async {
        await amp.start();
        await until(() => amp.connected);
      });
      phone = FakePhone(t);
      await t.pumpWidget(FrettyApp(amp: amp, recorder: Recorder()));
      await settle(t);
      await shot(t, '40_ours_on_amp');
      expect(find.text('Bring back originals'), findsNothing);
      await t.tap(find.text('Amp connected'));
      await settle(t);
      await t.ensureVisible(find.text('Bring back the originals'));
      await t.tap(find.text('Bring back the originals'));
      await settle(t);
      await shot(t, '41_bring_back');
      await t.tap(find.text('Cancel'));
      await settle(t);
      await close(t);
    });

    testWidgets('adding, tuner, no amp', (t) async {
      await frame(t);
      await open(t, on: false);
      await shot(t, '10_no_amp');
      await t.tap(find.text('Tuner'));
      await settle(t);
      await shot(t, '11_tuner_idle');
      await t.tap(find.byTooltip('Back'));
      await settle(t);
      await t.tap(find.text('Tones'));
      await settle(t);
      await t.tap(find.text('Add from QR'));
      await settle(t);
      await shot(t, '12_add');
      await closeSheet(t);
      await settle(t);

      final context = t.element(find.text('Add from QR'));
      final code =
          '${ToneCode.nuxPrefix}${base64Encode([0x13, 1, ...store.songs.first.bytes])}';
      nameAndSave(context, amp, code);
      await settle(t);
      await t.enterText(find.byType(TextField).at(1), 'Comfortably Numb');
      await settle(t);
      await shot(t, '13_name');
      await t.ensureVisible(find.text('Save'));
      await t.tap(find.text('Save'));
      await settle(t);
      expect(store.songs.first.title, 'Comfortably Numb');

      final many = File('test/pack.txt').readAsStringSync();
      final had = store.songs.length;
      final there = t.element(find.byType(Scaffold).first);
      pickAndSave(there, amp, many);
      await settle(t);
      await shot(t, '14_pack');
      await t.tap(find.text('Sweet Child O Mine'));
      await settle(t);
      await t.tap(find.text('Add 15'));
      await settle(t);
      expect(store.songs.length, had + 15);
      await shot(t, '15_pack_added');
      pickAndSave(there, amp, many);
      await settle(t);
      expect(find.text('Add 1'), findsOneWidget);
      await closeSheet(t);
      await settle(t);
      await close(t);
    });

    testWidgets('tuner hears a string', (t) async {
      await frame(t);
      await open(t);
      await t.tap(find.text('Tuner'));
      await settle(t);
      fake.tuner(7, 6, 44); // first word from the amp starts it
      await settle(t);
      fake.tuner(7, 6, 38);
      await t.runAsync(() => wait(20));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      await shot(t, '14_tuner_flat');
      fake.tuner(7, 6, 51);
      await t.runAsync(() => wait(20));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      await shot(t, '15_tuner_good');
      await t.pump(const Duration(seconds: 2));
      await close(t);
    });
  });
}

Tone quickCopy(ToneStore s) =>
    s.quick.first.copyWith(title: 'My song', part: 'Solo');

/// Stands in for the Kotlin recorder.
class FakePhone {
  FakePhone(this.t) {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.arguments == null
          ? call.method
          : '${call.method} ${call.arguments}');
      if (call.method == 'list') return files;
      if (call.method == 'loopCurve') {
        final at = {1: 22.0, 2: 9.0, 3: 40.0}[call.arguments] ?? 30;
        return Float32List.fromList([
          for (int i = 0; i < 72; i++)
            (-12 - math.pow((i - at) / 7, 2) + 3 * math.sin(i * .9))
                .toDouble()
        ]);
      }
      return state;
    });
    addTearDown(() => _messenger.setMockMethodCallHandler(_channel, null));
    // in the permission plugin 1 means granted
    _messenger.setMockMethodCallHandler(_permissions, (call) async {
      if (call.method == 'checkPermissionStatus') return microphone ? 1 : 0;
      if (call.method == 'requestPermissions') {
        microphone = true;
        return {for (final p in call.arguments as List) p: 1};
      }
      return null;
    });
    addTearDown(() => _messenger.setMockMethodCallHandler(_permissions, null));
  }
  static const _channel = MethodChannel('fretty/recorder');
  static const _permissions =
      MethodChannel('flutter.baseflow.com/permissions/methods');
  final WidgetTester t;
  final List<String> calls = [];
  List<Map<String, Object>> files = [];
  bool microphone = true;
  Map<String, Object?> state = {'state': 'NO_AMP', 'saved': 0};

  TestDefaultBinaryMessenger get _messenger =>
      t.binding.defaultBinaryMessenger;

  Future<void> _send(String method, Object argument) =>
      _messenger.handlePlatformMessage(
          _channel.name,
          const StandardMethodCodec()
              .encodeMethodCall(MethodCall(method, argument)),
          (_) {});

  Future<void> tell(Map<String, Object?> s) {
    state = s;
    return _send('state', s);
  }

  Future<void> loop(List<int> v) => _send('loop', Int32List.fromList(v));

  /// id, on, level, undone, bass
  Future<void> layers(List<(int, int, double, int, int)> all) => _send(
      'layers',
      Float32List.fromList([
        for (final (id, on, level, undone, bass) in all) ...[
          id.toDouble(), on.toDouble(), level, undone.toDouble(), //
          bass.toDouble(),
          for (int i = 0; i < 90; i++)
            .3 * math.exp(-((i + id * 5) % (12.0 + 5 * id)) / 9),
        ]
      ]));

  Future<void> play(double loud, int count, {bool recording = true}) async {
    for (int i = 0; i < count; i++) {
      final v = loud * (.35 + .65 * math.sin(i * .5).abs()) * (i % 3 + 2) / 4;
      await _send('level', {'level': v, 'ms': recording ? 42000 + i * 60 : 0});
    }
  }
}
