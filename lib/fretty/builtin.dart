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
          'AAAAACgyAAAAADwkAAAAAEscAAAAAAAAAC0gAAAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'blues',
      title: 'Blues',
      quick: true,
      guitar: const GuitarSetup(Pickup.neck, 8, 7),
      bytes: base64Decode(
          'AAAGAgBBQQEEAgAAAAAAAAAAAAA6MioAAAAAOEQuPjgAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAADwkAAAAAC0PDgAAAAAAACocAAAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'crunch',
      title: 'Crunch',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 9, 8),
      bytes: base64Decode(
          'AABOCwABQUEBBwAAAAAAAAAAAAAjMgAAAAAAOjoyQDo3AAAAAAAAAAAAAAAA'
          'AAAAABk3AAAAADwkAAAAAEscAAAAAAAAACMUMgAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'distortion',
      title: 'Distortion',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 10, 8),
      bytes: base64Decode(
          'AABODAABQUEBCQAAAAAAAAAAAAAjMgAAAAAASjgyQDg0AAAAAAAAAAAAAAAA'
          'AAAAACotAAAAADwkAAAAAEscAAAAAAAAACMQMgAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'lead',
      title: 'Lead',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 10, 7),
      bytes: base64Decode(
          'AAAFDgABQQICCwAAAAAAAAAAAAAcN0IAAAAAPDosRDQyAAAAAAAAAAAAAAAA'
          'AAAAACoyAAAAADwkAAAAAF8eHAAAAAAAADQaMgAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'dreamy',
      title: 'Dreamy',
      quick: true,
      guitar: const GuitarSetup(Pickup.neckMiddle, 8, 7),
      bytes: base64Decode(
          'AABOAQBBAwECAQAAAAAAAAAAAAAjMgAAAAAALkIyNzYAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAANDccAAAAAF8mIgAAAAAAAE40MAAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'metal',
      title: 'Metal',
      quick: true,
      guitar: const GuitarSetup(Pickup.bridge, 10, 10),
      bytes: base64Decode(
          'AAAFEAABQUEBDQAAAAAAAAAAAAAMOlAAAAAAQjQ4Ljo6AAAAAAAAAAAAAAAA'
          'AAAAADogAAAAADwkAAAAAEscAAAAAAAAABwKMgAAAAAAMgBkAAAAMgAAAAAA'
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
          'AAAAACgyAAAANz4kAAAAAEsWEgAAAAAAADomNwAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'purple-rain-solo',
      title: 'Purple Rain',
      part: 'Solo',
      quick: false,
      guitar: const GuitarSetup(Pickup.bridge, 10, 7),
      bytes: base64Decode(
          'AAAEBwABQQICBQAAAAAAAAAAAAAyMDQAAAAAOkguQDgwAAAAAAAAAAAAAAAA'
          'AAAAACM3AAAAIDwkAAAAAFogHAAAAAAAAD4kMgAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'choo-lo-clean',
      title: 'Choo Lo',
      part: 'Clean solo',
      quick: false,
      guitar: const GuitarSetup(Pickup.neckMiddle, 8, 8),
      bytes: base64Decode(
          'AABOAgBBQQEEAgAAAAAAAAAAAAAjMgAAAAAAMEouPjwAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAIDwkAAAAAGQiHgAAAAAAAC0iAAAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'choo-lo-lead',
      title: 'Choo Lo',
      part: 'Lead solo',
      quick: false,
      guitar: const GuitarSetup(Pickup.bridge, 10, 8),
      bytes: base64Decode(
          'AAAFDAABQQQCCQAAAAAAAAAAAABMQDoAAAAASDwyUCgqAAAAAAAAAAAAAAAA'
          'AAAAAC0jAAAAIDwkAAAAAGQeIAAAAAAAACgQMgAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
  Tone(
      id: 'slow-dancing',
      title: 'Slow Dancing in the Dark',
      part: 'Dreamy clean',
      quick: false,
      guitar: const GuitarSetup(Pickup.neck, 7, 6),
      bytes: base64Decode(
          'AABOAQBBAwECAQAAAAAAAAAAAAAjMgAAAAAAMEI2NzAAAAAAAAAAAAAAAAAA'
          'AAAAACgyAAAAPjwcAAAAAFokHgAAAAAAAFA6KgAAAAAAMgBkAAAAMgAAAAAA'
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=')),
];
