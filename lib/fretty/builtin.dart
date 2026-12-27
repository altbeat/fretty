// The numbers are the amp's own settings, 0 to 100.
import 'dart:convert';

import 'tone.dart';

final List<Tone> quickTones = [
  Tone(
      id: 'clean',
      title: 'Clean',
      quick: true,
      guitar: const GuitarSetup(Pickup.neckMiddle, 8, 8),
      bytes: base64Decode(
          'AABOAgBBQUEEAgAAAAAAAAAAAAAjMgAAAAAAKEgwODwAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAADwkAAAAAEscAAAAAAAAAC0gAAAAAAAAMhJAAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'blues',
      title: 'Blues',
      quick: true,
      guitar: const GuitarSetup(Pickup.neck, 8, 7),
      bytes: base64Decode(
          'AAAGAgBBQQEEAgAAAAAAAAAAAAA6MioAAAAAOEQuPjgAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAADwkAAAAAC0PDgAAAAAAACocAAAAAAAAMhJAAAAAIQAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'crunch',
      title: 'Crunch',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 9, 8),
      bytes: base64Decode(
          'AABOCwABQUEBBwAAAAAAAAAAAAAjMgAAAAAAOjoyQDo3AAAAAAAAAAAAAAAA'
          'AAAAABk3AAAAADwkAAAAAEscAAAAAAAAACMUMgAAAAAAMhowAAAAQwAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'distortion',
      title: 'Distortion',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 10, 8),
      bytes: base64Decode(
          'AABODAABQUEBCQAAAAAAAAAAAAAjMgAAAAAASjgyQDg0AAAAAAAAAAAAAAAA'
          'AAAAACotAAAAADwkAAAAAEscAAAAAAAAACMQMgAAAAAAMhowAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'lead',
      title: 'Lead',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 10, 7),
      bytes: base64Decode(
          'AAAFDgABQQICCwAAAAAAAAAAAAAcN0IAAAAAPDosRDQyAAAAAAAAAAAAAAAA'
          'AAAAACoyAAAAADwkAAAAAC0eHAAAAAAAADQaMgAAAAAAMiAiAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'dreamy',
      title: 'Dreamy',
      quick: true,
      guitar: const GuitarSetup(Pickup.neckMiddle, 8, 7),
      bytes: base64Decode(
          'AABOAQBBAwECAQAAAAAAAAAAAAAjMgAAAAAALkIyNzYAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAANDccAAAAAF8mIgAAAAAAAE40MAAAAAAAMhJAAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'metal',
      title: 'Metal',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 10, 10),
      bytes: base64Decode(
          'AAAFEAABQUEBDQAAAAAAAAAAAAAMOlAAAAAAQjQ4Ljo6AAAAAAAAAAAAAAAA'
          'AAAAADogAAAAADwkAAAAAEscAAAAAAAAABwKMgAAAAAAMiAiAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
];

final List<Tone> moreTones = [
  Tone(
      id: 'chime',
      title: 'Chime',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridgeMiddle, 8, 9),
      bytes: base64Decode(
          'AABOCQBBQQEBEgAAAAAAAAAAAAAjMgAAAAAAKlAuAEAqAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAADwkAAAAAEsSDAAAAAAAACYaNwAAAAAAMhJAAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'funk',
      title: 'Funk',
      quick: true,
      guitar: const GuitarSetup(Pickup.neckMiddle, 8, 10),
      bytes: base64Decode(
          'AAAOAQBBQUEBAQAAAAAAAAAAAAA0NAAAAAAAMEgqOj4BAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAADwkAAAAAEscAAAAAAAAABwOMgAAAAAAMhJAAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'classic',
      title: 'Classic rock',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 9, 8),
      bytes: base64Decode(
          'AABOCgABQUEBBwAAAAAAAAAAAAAjMgAAAAAAREI2QDg+AAAAAAAAAAAAAAAA'
          'AAAAABw0AAAAADwkAAAAAEscAAAAAAAAACMUMgAAAAAAMhowAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'bass',
      title: 'Bass',
      quick: true,
      guitar: const GuitarSetup(Pickup.neck, 10, 4),
      bytes: base64Decode(
          'AAAOAwBBQUFBAgAAAAAAAAAAAAAtNwAAAAAALEo8OCIiAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAADwkAAAAAEscAAAAAAAAACMAMgAAAAAAMgAeAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
];

final List<Tone> songTones = [
  Tone(
      id: 'purple-rain-intro',
      title: 'Purple Rain',
      part: 'Intro',
      quick: false,
      guitar: const GuitarSetup(Pickup.neckMiddle, 8, 8),
      bytes: base64Decode(
          'AABOBwBBAQECBQAAAAAAAAAAAAAjMgAAAAAAGlAwND4yAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAANz4kAAAAAEsWEgAAAAAAADomNwAAAAAAMhJAAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'purple-rain-solo',
      title: 'Purple Rain',
      part: 'Solo',
      quick: false,
      guitar: const GuitarSetup(Pickup.bridge, 10, 7),
      bytes: base64Decode(
          'AAAEBwABQQICBQAAAAAAAAAAAAAyMDQAAAAAOkguQDgwAAAAAAAAAAAAAAAA'
          'AAAAACM3AAAAIDwkAAAAADAgHAAAAAAAAD4kMgAAAAAAMhowAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'choo-lo-clean',
      title: 'Choo Lo',
      part: 'Clean solo',
      quick: false,
      guitar: const GuitarSetup(Pickup.neckMiddle, 8, 8),
      bytes: base64Decode(
          'AABOAgBBQQEEAgAAAAAAAAAAAAAjMgAAAAAAMEouPjwAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAIDwkAAAAAGQiHgAAAAAAAC0iAAAAAAAAMhJAAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'choo-lo-lead',
      title: 'Choo Lo',
      part: 'Overdrive solo',
      quick: false,
      guitar: const GuitarSetup(Pickup.bridge, 10, 8),
      bytes: base64Decode(
          'AAAFDAABQQQCCQAAAAAAAAAAAABMQDoAAAAASDwyUCgqAAAAAAAAAAAAAAAA'
          'AAAAAC0jAAAAIDwkAAAAAGQeIAAAAAAAACgQMgAAAAAAMhowAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'choo-lo-rhythm',
      title: 'Choo Lo',
      part: 'Rhythm',
      quick: false,
      guitar: const GuitarSetup(Pickup.bridgeMiddle, 8, 8),
      bytes: base64Decode(
          'AABOCQBBQUEBEgAAAAAAAAAAAAAjMgAAAAAAME4uADwqAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAADwkAAAAAEscAAAAAAAAACgaNAAAAAAAMhJAAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'slow-dancing',
      title: 'Slow Dancing in the Dark',
      part: 'Dreamy clean',
      quick: false,
      guitar: const GuitarSetup(Pickup.neck, 7, 6),
      bytes: base64Decode(
          'AABOAQBBAwECAQAAAAAAAAAAAAAjMgAAAAAAMEI2NzAAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAPjwcAAAAAFokHgAAAAAAAFA6KgAAAAAAMhJAAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
];
