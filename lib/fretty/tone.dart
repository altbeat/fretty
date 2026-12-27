import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'builtin.dart';

/// Size of one tone as the amp stores it.
const int toneLength = 113;
const int masterIndex = 84;

/// The five positions of the Pacifica's switch, bridge side first.
enum Pickup {
  bridge('Bridge pickup', [false, false, true]),
  bridgeMiddle('Bridge and middle', [false, true, true]),
  middle('Middle pickup', [false, true, false]),
  neckMiddle('Neck and middle', [true, true, false]),
  neck('Neck pickup', [true, false, false]);

  const Pickup(this.label, this.lit);
  final String label;

  /// neck, middle, bridge
  final List<bool> lit;
}

@immutable
class GuitarSetup {
  final Pickup pickup;
  final int volume;
  final int tone;
  const GuitarSetup(this.pickup, this.volume, this.tone);

  static const standard = GuitarSetup(Pickup.bridge, 10, 8);

  List<int> toJson() => [pickup.index, volume, tone];

  static GuitarSetup fromJson(dynamic json) {
    if (json is! List || json.length < 3) return standard;
    int at(int i, int max) =>
        json[i] is num ? (json[i] as num).toInt().clamp(0, max) : 0;
    return GuitarSetup(
        Pickup.values[at(0, Pickup.values.length - 1)], at(1, 10), at(2, 10));
  }

  @override
  bool operator ==(Object other) =>
      other is GuitarSetup &&
      other.pickup == pickup &&
      other.volume == volume &&
      other.tone == tone;

  @override
  int get hashCode => Object.hash(pickup, volume, tone);
}

@immutable
class Tone {
  final String id;
  final String title;
  final String part;
  final List<int> bytes;
  final GuitarSetup guitar;
  final bool quick;

  /// Listed under Amps rather than Songs. Null when nobody has said.
  final bool? isAmp;

  const Tone(
      {required this.id,
      required this.title,
      this.part = '',
      required this.bytes,
      this.guitar = GuitarSetup.standard,
      this.quick = false,
      this.isAmp});

  /// The amp models that came in the "Famous amps" code.
  static const _ampNames = {
    'Fender Deluxe', 'Fender Tweed', 'Roland Jazz Chorus', 'Vox AC30', //
    'Hiwatt', 'Marshall Plexi', 'Marshall JCM800', 'Soldano', 'Friedman',
    'Mesa Rectifier', 'Diezel VH4', 'JCM800', 'Fireman lead', 'Funky',
    'Roads', 'Ambient Heaven', 'Clean Flanger'
  };

  bool get forAmp => isAmp ?? (quick || fromAmp || _ampNames.contains(title));

  /// One of the presets the amp itself came with.
  bool get fromAmp => id.startsWith('original-');

  /// Order in lists: by letter, whatever the case.
  static int byName(Tone a, Tone b) {
    final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return c != 0 ? c : a.part.toLowerCase().compareTo(b.part.toLowerCase());
  }

  bool matches(String words) {
    final here = '$title $part'.toLowerCase();
    return words
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .every((w) => here.contains(w));
  }

  /// What a tone is good for, in a few words.
  static const _abouts = {
    'clean': 'Open and bright, for chords',
    'blues': 'Warm, breaks up when you dig in',
    'crunch': 'Rock rhythm, medium gain',
    'distortion': 'Thick, for power chords',
    'lead': 'Singing solo with echo',
    'dreamy': 'Chorus and a long echo',
    'metal': 'Tight and heavy',
    'chime': 'Jangly, for picked chords',
    'funk': 'Snappy and even, for rhythm',
    'classic': 'Cranked British stack',
    'bass': 'Round and dry, for bass loops',
  };
  String get about => part.isNotEmpty ? part : _abouts[id] ?? '';

  /// What this one is called next to others of the same name.
  String get version => part.isEmpty ? 'First' : part;

  String get fullName => part.isEmpty ? title : '$title, $part';

  Tone copyWith(
          {String? id,
          String? title,
          String? part,
          List<int>? bytes,
          GuitarSetup? guitar,
          bool? quick,
          bool? isAmp}) =>
      Tone(
          id: id ?? this.id,
          title: title ?? this.title,
          part: part ?? this.part,
          bytes: bytes ?? this.bytes,
          guitar: guitar ?? this.guitar,
          quick: quick ?? this.quick,
          isAmp: isAmp ?? this.isAmp);

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'part': part,
        'bytes': base64Encode(bytes),
        'guitar': guitar.toJson(),
        if (isAmp != null) 'amp': isAmp,
      };

  static Tone? fromJson(dynamic json) {
    try {
      final bytes = base64Decode(json['bytes'] as String);
      if (bytes.length != toneLength) return null;
      return Tone(
          id: json['id'] as String,
          title: json['title'] as String,
          part: (json['part'] ?? '') as String,
          bytes: bytes,
          guitar: GuitarSetup.fromJson(json['guitar']),
          isAmp: json['amp'] as bool?);
    } catch (_) {
      return null;
    }
  }
}

class ToneCodeError implements Exception {
  final String message;
  const ToneCodeError(this.message);
}

/// Several songs that came in one QR code.
class TonePack {
  final String name;
  final List<Tone> tones;
  const TonePack(this.name, this.tones);
}

/// Reads what is inside a tone QR code.
///
/// Two kinds exist: the amp maker's own, which holds only the sound, and ours,
/// which also carries the song name and the guitar settings.
class ToneCode {
  static const nuxPrefix = 'nux://MightyAmp:';
  static const frettyPrefix = 'fretty1:';
  static const packPrefix = 'frettypack1:';
  static const _nuxHeaderIds = [0x13, 0x14];

  static bool isPack(String text) => text.contains(packPrefix);

  /// One code that holds many songs. The knob values are stored knob by knob
  /// across all songs, because that packs smaller than song by song.
  static TonePack parsePack(String text) {
    try {
      final b64 =
          text.substring(text.indexOf(packPrefix) + packPrefix.length).trim();
      final raw = zlib.decode(base64Url.decode(base64Url.normalize(b64)));
      final headLength = raw[0] * 256 + raw[1];
      final head =
          jsonDecode(utf8.decode(raw.sublist(2, 2 + headLength))) as Map;
      final data = raw.sublist(2 + headLength);
      final list = head['s'] as List;
      final n = list.length;
      if (n == 0 || data.length != n * toneLength) {
        throw const FormatException();
      }
      return TonePack((head['n'] ?? '') as String, [
        for (final (k, s) in list.indexed)
          Tone(
              id: '',
              title: s[0] as String,
              part: s[1] as String,
              guitar: GuitarSetup.fromJson(s[2]),
              bytes: _tidy([
                for (int i = 0; i < toneLength; i++) data[i * n + k]
              ])),
      ]);
    } catch (_) {
      throw const ToneCodeError('This QR code is damaged.');
    }
  }

  static Tone parse(String text) {
    try {
      final own = text.indexOf(frettyPrefix);
      if (own >= 0) return _parseOwn(text.substring(own + frettyPrefix.length));
      final nux = text.indexOf(nuxPrefix);
      if (nux >= 0) return _parseNux(text.substring(nux + nuxPrefix.length));
    } on ToneCodeError {
      rethrow;
    } catch (_) {
      throw const ToneCodeError('This QR code is damaged.');
    }
    throw const ToneCodeError('This QR code is not a guitar tone.');
  }

  static Tone _parseNux(String b64) {
    final data = base64Decode(base64.normalize(b64.trim()));
    if (data.length < 90) {
      throw const ToneCodeError('This QR code is damaged.');
    }
    if (!_nuxHeaderIds.contains(data[0])) {
      throw const ToneCodeError('This tone is for a different NUX amp.');
    }
    if (data[1] != 1) {
      throw const ToneCodeError('This tone is for a different amp version.');
    }
    return Tone(id: '', title: '', bytes: _tidy(data.sublist(2)));
  }

  static Tone _parseOwn(String b64) {
    final raw = Uint8List.fromList(
        zlib.decode(base64Url.decode(base64Url.normalize(b64.trim()))));
    final headLength = raw[0] * 256 + raw[1];
    final head =
        jsonDecode(utf8.decode(raw.sublist(2, 2 + headLength))) as Map;
    final bytes = raw.sublist(2 + headLength);
    if (bytes.length < 90) {
      throw const ToneCodeError('This QR code is damaged.');
    }
    return Tone(
        id: '',
        title: (head['t'] ?? '') as String,
        part: (head['p'] ?? '') as String,
        bytes: _tidy(bytes),
        guitar: GuitarSetup.fromJson(head['g']));
  }

  static String encode(Tone tone) {
    final head = utf8.encode(jsonEncode(
        {'t': tone.title, 'p': tone.part, 'g': tone.guitar.toJson()}));
    final raw = [head.length >> 8, head.length & 255, ...head, ...tone.bytes];
    return frettyPrefix + base64Url.encode(ZLibEncoder(level: 9).convert(raw));
  }

  static List<int> _tidy(List<int> data) {
    final bytes = List<int>.filled(toneLength, 0);
    for (int i = 0; i < toneLength && i < data.length; i++) {
      bytes[i] = data[i];
    }
    // some apps leave the overall level empty, which would mean -12 dB
    if (bytes[masterIndex] == 0) bytes[masterIndex] = 50;
    return bytes;
  }
}

/// What the computer hears of the guitar.
enum UsbMode { plain, tone, reamp }

/// The amp can't report these, so an empty one means Fretty never set it.
class UsbSettings {
  UsbMode mode = UsbMode.tone;
  bool loopback = false;
  int? recording;
  int? playback;
  int? computerShare;
  bool speakerOnly = false;

  /// How loud phone music goes to the amp while the phone records.
  int musicVolume = 50;

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'loopback': loopback,
        'recording': recording,
        'playback': playback,
        'laptopShare': computerShare,
        'speakerOnly': speakerOnly,
        'musicVolume': musicVolume,
      };

  void read(Map json) {
    mode = UsbMode.values
        .firstWhere((m) => m.name == json['mode'], orElse: () => UsbMode.tone);
    loopback = json['loopback'] == true;
    int? level(String k) => (json[k] as num?)?.toInt().clamp(0, 100);
    recording = level('recording');
    playback = level('playback');
    computerShare = level('laptopShare');
    speakerOnly = json['speakerOnly'] == true;
    musicVolume = level('musicVolume') ?? 50;
  }
}

/// How the looper and the metronome behave.
class LoopSettings {
  bool fromTop = true, ring = true;
  bool metronome = false, keepTicking = true;
  int bpm = 90, beats = 4;

  /// Bars until the first recording ends by itself, 0 to end it by hand.
  int bars = 0;
  double tickLevel = 1, volume = 1;

  Map<String, dynamic> toJson() => {
        'fromTop': fromTop,
        'ring': ring,
        'metronome': metronome,
        'keepTicking': keepTicking,
        'bpm': bpm,
        'beats': beats,
        'bars': bars,
        'tickLevel': tickLevel,
        'volume': volume,
      };

  void read(Map json) {
    bool yes(String k, bool or) => json[k] as bool? ?? or;
    num n(String k, num or, num low, num high) =>
        (json[k] as num? ?? or).clamp(low, high);
    fromTop = yes('fromTop', true);
    ring = yes('ring', true);
    metronome = yes('metronome', false);
    keepTicking = yes('keepTicking', true);
    bpm = n('bpm', 90, 40, 240).toInt();
    beats = n('beats', 4, 2, 8).toInt();
    bars = n('bars', 0, 0, 16).toInt();
    tickLevel = n('tickLevel', 1, 0, 2).toDouble();
    volume = n('volume', 1, 0, 1.5).toDouble();
  }
}

/// Everything the user keeps: songs, tweaks, switches. One small file.
class ToneStore extends ChangeNotifier {
  ToneStore(this._file);

  final File? _file;
  final List<Tone> _songs = [];
  final Map<String, List<int>> _edits = {};
  final Map<String, Map<String, dynamic>> _details = {};
  final Set<String> _hidden = {};

  /// The presets the amp came with, kept so that they are never lost.
  List<Tone> _originals = [];
  List<Tone> get originals => [
        ..._originals.where((t) => !_hidden.contains(t.id)).map(_withDetails)
      ];
  bool get hasOriginals => _originals.isNotEmpty;

  void setOriginals(List<Tone> tones) {
    _originals = List.of(tones);
    for (final t in tones) {
      _hidden.remove(t.id);
      _details.remove(t.id);
    }
    _changed();
  }

  final UsbSettings usb = UsbSettings();

  /// Change USB settings through here so that they are kept.
  void setUsb(void Function(UsbSettings) change) {
    change(usb);
    _changed();
  }

  final LoopSettings loop = LoopSettings();
  void setLoop(void Function(LoopSettings) change) {
    change(loop);
    _changed();
  }

  /// The tones on the first page. Null until the user chooses.
  List<String>? _pins;
  List<Tone> get pinned {
    final pins = _pins;
    if (pins == null) return [...quick, ...more];
    return [for (final id in pins) byId(id)].whereType<Tone>().toList();
  }

  bool isPinned(Tone t) =>
      _pins?.contains(t.id) ?? (t.quick && byId(t.id) != null);

  void setPinned(Tone t, bool on) {
    final pins = _pins ?? [for (final t in pinned) t.id];
    pins.remove(t.id);
    if (on) pins.insert(0, t.id);
    _pins = pins;
    _changed();
  }

  /// The tones that share a name, such as the rhythm and the solo of a song.
  List<Tone> versionsOf(Tone t) => [
        for (final v in all)
          if (sameName(v, t)) v
      ]..sort(Tone.byName);

  static bool sameName(Tone a, Tone b) =>
      a.forAmp == b.forAmp &&
      a.title.trim().toLowerCase() == b.title.trim().toLowerCase();

  bool _phoneInCharge = true;
  bool _keepAwake = true;

  bool get phoneInCharge => _phoneInCharge;
  set phoneInCharge(bool v) {
    _phoneInCharge = v;
    _changed();
  }

  bool get keepAwake => _keepAwake;
  set keepAwake(bool v) {
    _keepAwake = v;
    _changed();
  }

  List<Tone> get quick => quickTones.map(_withDetails).toList();
  List<Tone> get more => moreTones.map(_withDetails).toList();

  List<Tone> get songs => [
        ..._songs,
        ...songTones.where((t) => !_hidden.contains(t.id)).map(_withDetails),
      ];

  List<Tone> get all => [...originals, ...quick, ...more, ...songs];

  Tone? byId(String id) {
    for (final t in all) {
      if (t.id == id) return t;
    }
    return null;
  }

  Tone _withDetails(Tone t) {
    final d = _details[t.id];
    if (d == null) return t;
    return t.copyWith(
        title: d['title'] as String?,
        part: d['part'] as String?,
        guitar:
            d['guitar'] == null ? null : GuitarSetup.fromJson(d['guitar']),
        isAmp: d['amp'] as bool?);
  }

  /// Moves a tone between the Amps and the Songs list.
  void setForAmp(Tone t, bool amp) {
    final i = _songs.indexWhere((s) => s.id == t.id);
    if (i >= 0) {
      _songs[i] = _songs[i].copyWith(isAmp: amp);
    } else {
      _details[t.id] = {...?_details[t.id], 'amp': amp};
    }
    _changed();
  }

  /// The user's tweaked version, or the tone as it came.
  List<int> bytesFor(Tone t) => _edits[t.id] ?? t.bytes;

  bool isTweaked(Tone t) => _edits.containsKey(t.id);

  void setTweak(Tone t, List<int>? bytes) {
    // the amp's own presets come back as they are, as on the amp
    if (t.fromAmp || byId(t.id) == null) return;
    if (bytes == null || listEquals(bytes, t.bytes)) {
      if (_edits.remove(t.id) == null) return;
    } else {
      if (listEquals(_edits[t.id], bytes)) return;
      _edits[t.id] = List.of(bytes);
    }
    _changed();
  }

  Tone addSong(Tone t) {
    final song = t.copyWith(
        id: 'song-${DateTime.now().microsecondsSinceEpoch}', quick: false);
    _songs.insert(0, song);
    _changed();
    return song;
  }

  /// True when this exact tone is already in the list.
  bool has(Tone t) => _songs.any((s) =>
      s.title == t.title && s.part == t.part && listEquals(s.bytes, t.bytes));

  /// Adds many at once, in the order given.
  void addSongs(List<Tone> tones) {
    final now = DateTime.now().microsecondsSinceEpoch;
    _songs.insertAll(0, [
      for (final (i, t) in tones.indexed)
        t.copyWith(id: 'song-$now-$i', quick: false)
    ]);
    _changed();
  }

  void setDetails(Tone t, String title, String part, GuitarSetup guitar) {
    final i = _songs.indexWhere((s) => s.id == t.id);
    if (i >= 0) {
      _songs[i] = _songs[i].copyWith(title: title, part: part, guitar: guitar);
    } else {
      _details[t.id] = {
        ...?_details[t.id],
        'title': title,
        'part': part,
        'guitar': guitar.toJson()
      };
    }
    _changed();
  }

  void remove(Tone t) {
    if (t.quick) return;
    if (t.fromAmp || songTones.any((s) => s.id == t.id)) {
      _hidden.add(t.id);
    } else {
      _songs.removeWhere((s) => s.id == t.id);
    }
    _edits.remove(t.id);
    _changed();
  }

  Future<void> load() async {
    final file = _file;
    if (file == null) return;
    for (final f in [file, File('${file.path}.old')]) {
      try {
        if (!await f.exists()) continue;
        _read(jsonDecode(await f.readAsString()) as Map<String, dynamic>);
        break;
      } catch (e) {
        debugPrint('Tones file unreadable: $e');
      }
    }
    notifyListeners();
  }

  void _read(Map<String, dynamic> json) {
    _songs
      ..clear()
      ..addAll(
          (json['songs'] as List? ?? []).map(Tone.fromJson).whereType<Tone>());
    _edits.clear();
    (json['edits'] as Map? ?? {}).forEach((id, b64) {
      final bytes = base64Decode(b64 as String);
      if (bytes.length == toneLength) _edits[id as String] = bytes;
    });
    _details.clear();
    (json['details'] as Map? ?? {}).forEach((id, d) {
      _details[id as String] = Map<String, dynamic>.from(d as Map);
    });
    _hidden
      ..clear()
      ..addAll((json['hidden'] as List? ?? []).cast<String>());
    _originals = [
      for (final t in json['originals'] as List? ?? []) Tone.fromJson(t)
    ].whereType<Tone>().toList();
    _phoneInCharge = json['phoneInCharge'] as bool? ?? true;
    _keepAwake = json['keepAwake'] as bool? ?? true;
    usb.read(json['usb'] as Map? ?? {});
    loop.read(json['loop'] as Map? ?? {});
    _pins = (json['pins'] as List?)?.cast<String>().toList();
  }

  Map<String, dynamic> _toJson() => {
        'songs': _songs.map((s) => s.toJson()).toList(),
        'edits': _edits.map((id, b) => MapEntry(id, base64Encode(b))),
        'details': _details,
        'hidden': _hidden.toList(),
        'originals': _originals.map((t) => t.toJson()).toList(),
        'phoneInCharge': _phoneInCharge,
        'keepAwake': _keepAwake,
        'usb': usb.toJson(),
        'loop': loop.toJson(),
        if (_pins != null) 'pins': _pins,
      };

  Future<void> _writing = Future.value();

  void _changed() {
    notifyListeners();
    final file = _file;
    if (file == null) return;
    final text = jsonEncode(_toJson());
    // one write at a time; the previous file stays as a spare copy
    _writing = _writing.then((_) async {
      try {
        final fresh = File('${file.path}.new');
        await fresh.writeAsString(text, flush: true);
        if (await file.exists()) await file.rename('${file.path}.old');
        await fresh.rename(file.path);
      } catch (e) {
        debugPrint('Could not save tones: $e');
      }
    });
  }

  @visibleForTesting
  Future<void> get saved => _writing;
}
