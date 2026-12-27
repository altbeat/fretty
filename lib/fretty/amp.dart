import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../bluetooth/NuxDeviceControl.dart';
import '../bluetooth/bleMidiHandler.dart';
import '../bluetooth/ble_controllers/BLEController.dart';
import '../bluetooth/devices/NuxConstants.dart';
import '../bluetooth/devices/NuxMightyLiteMk2.dart';
import '../bluetooth/devices/NuxDevice.dart';
import '../bluetooth/devices/effects/Processor.dart';
import '../bluetooth/devices/features/proUsbSettings.dart';
import '../bluetooth/devices/features/tuner.dart';
import '../bluetooth/devices/presets/MightyMk2Preset.dart';
import '../bluetooth/devices/value_formatters/SwitchFormatters.dart';
import 'builtin.dart';
import 'tone.dart';

enum AmpStatus {
  starting,
  bluetoothOff,
  noPermission,
  locationOff,
  noBluetooth,
  searching,
  notFound,
  connecting,
  connected,
  otherAmp,
  resting
}

enum Knob { gain, bass, middle, treble, delay, reverb, mod, volume }

enum SaveResult { done, noAnswer, different, notConnected, onlyThere }

class KnobReading {
  final String label;
  final int value;

  /// False when this amp model has no such control.
  final bool works;
  const KnobReading(this.label, this.value, this.works);
}

/// The blocks of a tone, in the order the guitar passes through them.
class Slot {
  static const gate = 0, pedal = 1, amp = 2, cab = 3, mod = 4, delay = 5;
  static const reverb = 6;
  static const names = [
    'Noise gate',
    'Pedal',
    'Amp',
    'Speaker cabinet',
    'Chorus and modulation',
    'Delay',
    'Reverb'
  ];
}

/// One place that knows the amp: connection, the tone playing now, its knobs.
class Amp extends ChangeNotifier with _Connection {
  Amp(this.store) {
    _control.incomingFilter = _onIncoming;
    _control.addListener(_onControlChanged);
    _lastChannel = device.selectedChannel;
    store.addListener(_forget);
    _listenToConnection();
  }

  @override
  final ToneStore store;

  Tone? _tone;

  /// What the amp is set to, or null when we only know it plays its own thing.
  Tone? get tone => speakerOnly ? null : _tone;
  List<int> _bytes = List.filled(toneLength, 0);
  int _lastChannel = 0;
  bool _busy = false;
  bool get busy => _busy;

  /// The tones stored in the amp's own memory, as it reported them.
  final List<List<int>?> _onAmp = List.filled(7, null);

  int get channel => device.selectedChannel;

  // ---------------------------------------------------------------- playing

  /// Puts [t] on the amp right away, with the user's tweaks.
  void play(Tone t) {
    if (_busy) return;
    if (t.fromAmp && connected) {
      for (int i = 0; i < 7; i++) {
        if (toneOnAmp(i)?.id == t.id) {
          selectPreset(i);
          return;
        }
      }
    }
    _tone = t;
    _load(store.bytesFor(t));
    if (speakerOnly) _endSpeaker();
    notifyListeners();
  }

  /// The amp's own preset [ch], as if its PRESET button had been pressed.
  Future<void> selectPreset(int ch) async {
    final stored = _onAmp[ch];
    if (_busy || !connected || stored == null) return;
    if (speakerOnly) _endSpeaker();
    void go(int to) => device.setSelectedChannel(to,
        notifyBT: true, sendFullPreset: false, notifyUI: false);
    if (channel != ch) {
      go(ch);
    } else if (!_delicate(stored)) {
      _load(stored); // it is there already, with something else on top
    } else {
      go((ch + 1) % 7);
      _lastChannel = channel;
      _busy = true;
      await _pause(250);
      _busy = false;
      if (!connected) return;
      go(ch);
    }
    _lastChannel = ch;
    _followAmp();
    notifyListeners();
  }

  /// The amp plays exactly what it keeps under [ch].
  bool isPlayingPreset(int ch) =>
      channel == ch && _tone != null && _tone!.id == toneOnAmp(ch)?.id;

  /// Some of the amp's seven presets were replaced by Fretty's tones.
  bool get hasOursOnAmp {
    for (int i = 0; i < 7; i++) {
      final t = toneOnAmp(i);
      if (t != null && !_isAmpOwn(t)) return true;
    }
    return false;
  }

  bool _keepOriginals = false;

  /// Makes the amp forget all seven presets and take the ones it was sold with.
  Future<bool> bringBackOriginals() async {
    if (!connected || _busy) return false;
    if (speakerOnly) _endSpeaker();
    _tone = null;
    _keepOriginals = true;
    device.resetNuxPresets();
    for (int i = 0; i < 300 && _keepOriginals; i++) {
      await _pause(100);
    }
    final ok = !_keepOriginals && connected;
    _keepOriginals = false;
    return ok;
  }

  /// Keeps a copy of the amp's own presets: the first time they are seen
  /// untouched, and whenever they were just brought back.
  void _rememberOriginals() {
    if (_onAmp.any((b) => b == null)) return;
    if (!_keepOriginals && (store.hasOriginals || hasOursOnAmp)) return;
    store.setOriginals([
      for (int i = 0; i < 7; i++)
        Tone(
            id: 'original-${i + 1}',
            title: 'Amp preset ${i + 1}',
            part: _ampNameIn(_onAmp[i]!),
            bytes: List.of(_onAmp[i]!))
    ]);
    _keepOriginals = false;
  }

  String _ampNameIn(List<int> bytes) => _peek(
      bytes,
      () => isOn(Slot.amp)
          ? effect(Slot.amp).name
          : bytes[3] & 0x40 == 0
              ? 'other amp model'
              : 'no amp model');

  /// Back to how the tone came, before anything was saved over it.
  void restoreOriginal() {
    final t = _tone;
    if (t == null || _busy) return;
    store.setTweak(t, null);
    if (_isAmpOwn(t) && toneOnAmp(channel)?.id == t.id) {
      selectPreset(channel);
      return;
    }
    _load(t.bytes);
    notifyListeners();
  }

  /// Two amp models that can squeal or crash the amp when an app sends them.
  /// In the amp's own presets they are fine, since the amp loads those itself.
  static bool leftAlone(int model) => model == 5 || model == 18;
  static bool _delicate(List<int> b) =>
      b[3] & 0x40 == 0 && leftAlone(b[3] & 0x3f);

  void _load(List<int> bytes) {
    _bytes = List.of(bytes);
    if (_delicate(_bytes)) _bytes[3] |= 0x40;
    _saved = List.of(_bytes);
    _preset.setupPresetFromNuxDataArray(_bytes);
    if (connected) _control.sendFullPresetSettings();
  }

  /// The settings playing now.
  List<int> get bytes => List.unmodifiable(_bytes);

  void _capture() {
    final fresh = List.of(_bytes);
    for (int slot = 0; slot < Slot.names.length; slot++) {
      effect(slot).getNuxPayload(fresh, _preset.slotEnabled(slot));
    }
    fresh[masterIndex] =
        device.decibelFormatter!.valueToMidi7Bit(_preset.volume);
    _bytes = fresh;
  }

  void _tweaked() {
    _capture();
    notifyListeners();
  }

  /// The settings as they were loaded or last saved.
  List<int> _saved = List.filled(toneLength, 0);

  /// Knobs were moved since. Nothing is kept until [save].
  bool get isChanged => _tone != null && !_sameSound(_bytes, _saved);

  /// Keeps the knobs where they are: a tone in Fretty, one of the amp's own
  /// presets in the amp.
  Future<SaveResult> save() async {
    final t = _tone;
    if (t == null) return SaveResult.noAnswer;
    if (_isAmpOwn(t)) {
      final r = await putOnAmp(channel);
      if (r == SaveResult.done) _tone = toneOnAmp(channel);
      notifyListeners();
      return r;
    }
    store.setTweak(t, _bytes);
    _saved = List.of(_bytes);
    notifyListeners();
    return SaveResult.done;
  }

  /// Back to how it was before the knobs were moved.
  void undo() {
    final t = _tone;
    if (t == null || _busy) return;
    if (_isAmpOwn(t) && connected) {
      selectPreset(channel);
      return;
    }
    _load(_saved);
    notifyListeners();
  }

  /// Knobs moved and saved since the tone came.
  bool get isTweaked {
    final t = _tone;
    return t != null && !_sameSound(_bytes, t.bytes);
  }

  // ----------------------------------------------------------------- computer

  /// The amp is a plain speaker: the untouched guitar goes to the computer, and
  /// only what the computer sends back is heard.
  bool get speakerOnly => store.usb.speakerOnly;

  ProUsbSettings get _usb => device as ProUsbSettings;

  /// Every block off and the level in the middle.
  static final List<int> untouched = () {
    final b = List.of(quickTones.first.bytes);
    for (final head in [2, 3, 5, 6, 7, 8, 9]) {
      b[head] |= 0x40;
    }
    b[masterIndex] = 50;
    return List<int>.unmodifiable(b);
  }();

  bool _forPhone = false;

  /// The phone holds the amp's USB port and records from it. The amp then has
  /// to send your tone and the Bluetooth music together.
  bool get forPhone => _forPhone;
  set forPhone(bool on) {
    if (on == _forPhone) return;
    _forPhone = on;
    if (!on) _looping = false;
    if (on && speakerOnly) {
      if (connected && !_busy) {
        setSpeakerOnly(false);
      } else {
        store.setUsb((u) => u.speakerOnly = false);
      }
    }
    _sendUsbMode();
    if (!on && connected) _usb.setUsbDryWetVol(store.usb.computerShare ?? 0);
    notifyListeners();
  }

  bool _looping = false;

  /// The phone plays loops to the amp. The amp must then send the guitar alone,
  /// or every layer would be recorded again and again.
  bool get looping => _looping;
  set looping(bool on) {
    if (on == _looping) return;
    _looping = on;
    _sendUsbMode();
    notifyListeners();
  }

  /// Before music starts: make sure the amp is still set to pass it on.
  void readyForMusic() => _sendUsbMode();

  void setSpeakerOnly(bool on) {
    if (on == speakerOnly || _busy || !connected) return;
    if (on && _forPhone) return;
    if (on) {
      store.setUsb((u) => u.speakerOnly = true);
      _speakerNow();
    } else {
      // the tone first and the guitar after it, so nothing pops up in between
      final back = _tone ?? store.quick.first;
      _tone = back;
      _load(store.bytesFor(back));
      _endSpeaker();
    }
    notifyListeners();
  }

  void _speakerNow() {
    _load(untouched);
    if (!connected) return;
    _usb.setUsbMode(1);
    _usb.setUsbDryWetVol(100);
  }

  void _endSpeaker() {
    store.setUsb((u) => u.speakerOnly = false);
    _sendUsbMode();
    if (connected) _usb.setUsbDryWetVol(store.usb.computerShare ?? 0);
  }

  void _sendUsbMode() {
    if (!connected || speakerOnly) return;
    final u = store.usb;
    if (_forPhone) {
      // loopback, with guitar and music both at full strength
      _usb.setUsbMode(_looping ? 1 : 0x11);
      _usb.setUsbDryWetVol(50);
      return;
    }
    _usb.setUsbMode(switch (u.mode) {
      UsbMode.plain => 0,
      UsbMode.tone => u.loopback ? 0x11 : 1,
      UsbMode.reamp => 2,
    });
  }

  void setUsbMode(UsbMode mode) {
    store.setUsb((u) => u.mode = mode);
    _sendUsbMode();
  }

  void setLoopback(bool on) {
    store.setUsb((u) => u.loopback = on);
    _sendUsbMode();
  }

  void setRecordingLevel(int v) {
    store.setUsb((u) => u.recording = v);
    if (connected) _usb.setUsbRecordingVol(v);
  }

  void setPlaybackLevel(int v) {
    store.setUsb((u) => u.playback = v);
    if (connected) _usb.setUsbPlaybackVol(v);
  }

  void setComputerShare(int v) {
    store.setUsb((u) => u.computerShare = v);
    if (connected && !speakerOnly) _usb.setUsbDryWetVol(v);
  }

  // ------------------------------------------------------------ all settings

  List<Processor> effects(int slot) => _preset.getEffectsForSlot(slot);
  int effectIndex(int slot) {
    final i = _preset.getSelectedEffectForSlot(slot);
    return i < effects(slot).length ? i : 0;
  }

  Processor effect(int slot) => effects(slot)[effectIndex(slot)];
  bool isOn(int slot) => _preset.slotEnabled(slot);

  void setOn(int slot, bool on) {
    _preset.setSlotEnabled(slot, on, true);
    if (on) _prime(slot, null);
    _tweaked();
  }

  void setEffect(int slot, int index) {
    _preset.setSelectedEffectForSlot(slot, index, true);
    _tweaked();
  }

  void setParameter(Parameter p, double value) {
    _preset.setParameterValue(p, value);
    _tweaked();
  }

  /// A block that was never set up has every control at zero. Give it a
  /// sensible start so that switching it on is heard.
  void _prime(int slot, Parameter? except) {
    final params = effect(slot).parameters;
    final idle = params.where((p) =>
        p != except && p.formatter is! SwitchFormatter && p.value != 0);
    if (idle.isNotEmpty) return;
    for (final p in params) {
      if (p == except || p.formatter is SwitchFormatter) continue;
      _preset.setParameterValue(p, p.name == 'Repeat' ? 30 : 50);
    }
  }

  // ------------------------------------------------------------------ knobs

  static const _toneNames = {
    Knob.gain: ['Gain'],
    Knob.bass: ['Bass'],
    Knob.middle: ['Middle', 'Mid Freq'],
    Knob.treble: ['Treble', 'Tone', 'Cut'],
  };
  static const _effectSlots = {
    Knob.delay: Slot.delay,
    Knob.reverb: Slot.reverb,
    Knob.mod: Slot.mod,
  };
  static const _effectNames = {
    Knob.delay: ['Mix', 'Level', 'E.Level'],
    Knob.reverb: ['Level', 'Mix'],
    Knob.mod: ['Intensity', 'Depth', 'Mix', 'Width', 'Level', 'Speed', 'Rate'],
  };

  Parameter? _find(int slot, List<String> names) {
    final params = effect(slot).parameters;
    for (final n in names) {
      for (final p in params) {
        if (p.name == n && p.formatter is! SwitchFormatter) return p;
      }
    }
    return null;
  }

  Parameter? _knobParameter(Knob k) {
    final slot = _effectSlots[k];
    if (slot != null) return _find(slot, _effectNames[k]!);
    return _find(Slot.amp, _toneNames[k]!);
  }

  KnobReading read(Knob k) {
    if (k == Knob.volume) {
      return KnobReading('Volume', _bytes[masterIndex].clamp(0, 100), true);
    }
    final p = _knobParameter(k);
    final slot = _effectSlots[k];
    final label = switch (k) {
      Knob.gain => 'Gain',
      Knob.bass => 'Bass',
      Knob.middle => 'Middle',
      Knob.treble => p == null || p.name == 'Treble' ? 'Treble' : p.name,
      Knob.delay => 'Delay',
      Knob.reverb => 'Reverb',
      Knob.mod => _modLabel(),
      Knob.volume => 'Volume',
    };
    if (p == null) return KnobReading(label, 0, false);
    final on = slot == null || isOn(slot);
    return KnobReading(label, on ? p.value.round().clamp(0, 100) : 0, true);
  }

  String _modLabel() {
    final name = effect(Slot.mod).name;
    if (name.startsWith('Phase')) return 'Phaser';
    if (name == 'Flanger' || name == 'Tremolo' || name == 'Vibrato') {
      return name;
    }
    return name == 'U-Vibe' ? 'Vibe' : 'Chorus';
  }

  void turn(Knob k, int value) {
    final v = value.clamp(0, 100);
    if (read(k).value == v || _busy) return;
    if (k == Knob.volume) {
      _preset.setVolume(device.decibelFormatter!.midi7BitToValue(v), true);
      _tweaked();
      return;
    }
    final p = _knobParameter(k);
    if (p == null) return;
    final slot = _effectSlots[k];
    if (slot != null) {
      // delay, reverb and chorus switch off at zero and back on above it
      if (v == 0) {
        _preset.setSlotEnabled(slot, false, true);
        p.value = 0;
        _tweaked();
        return;
      }
      if (!isOn(slot)) {
        _preset.setSlotEnabled(slot, true, true);
        _prime(slot, p);
      }
    }
    _preset.setParameterValue(p, v.toDouble());
    _tweaked();
  }

  /// Where the knob stands in the tone as it came.
  int savedValue(Knob k) {
    final t = _tone;
    if (t == null) return read(k).value;
    return _peek(_saved, () => read(k).value);
  }

  /// Runs [f] as if [bytes] were loaded, without sending anything.
  T _peek<T>(List<int> bytes, T Function() f) {
    final keepPreset = _preset, keepBytes = _bytes;
    _scratch ??= device.getCustomPreset(0) as MightyMk2Preset;
    _scratch!.setupPresetFromNuxDataArray(bytes);
    _peeking = _scratch;
    _bytes = bytes;
    try {
      return f();
    } finally {
      _peeking = null;
      _bytes = keepBytes;
      assert(identical(_preset, keepPreset));
    }
  }

  MightyMk2Preset? _scratch;
  MightyMk2Preset? _peeking;

  MightyMk2Preset get _preset =>
      _peeking ?? device.presets[device.selectedChannel] as MightyMk2Preset;

  // ------------------------------------------------------------ amp messages

  final Map<int, Timer> _putBack = {};

  /// The value the amp should have for control [cc], if it belongs to a tone.
  int? _expected(int cc) {
    if (cc == MidiCCValuesPro.MASTER) return _bytes[masterIndex];
    for (int slot = 0; slot < Slot.names.length; slot++) {
      final fx = effect(slot);
      if (fx.midiCCEnableValue == cc) {
        return fx.nuxIndex | (isOn(slot) ? 0 : 0x40);
      }
      for (final p in fx.parameters) {
        if (p.midiCC == cc) return p.midiValue;
      }
    }
    return null;
  }

  bool _onIncoming(List<int> data) {
    if (data.length < 5 || data[2] != MidiMessageValues.controlChange) {
      return false;
    }
    if (!connected || (_tone == null && !speakerOnly)) return false;
    final cc = data[3];
    final expected = _expected(cc);
    if (expected == null) return false;
    if ((expected - data[4]).abs() <= 1) return true;

    if (!store.phoneInCharge && !speakerOnly) {
      // the amp's own knob was turned: let it through and follow it
      scheduleMicrotask(_tweaked);
      return false;
    }
    // the phone is in charge: put the control back once the hand is off it
    _putBack[cc]?.cancel();
    _putBack[cc] = Timer(const Duration(milliseconds: 150), () {
      _putBack.remove(cc);
      final v = _expected(cc);
      if (v != null && connected && !_busy) {
        _control.sendBLEData(_control.createCCMessage(cc, v));
      }
    });
    return true;
  }

  void _onControlChanged() {
    final ch = device.selectedChannel;
    if (ch == _lastChannel) return;
    _lastChannel = ch;
    if (!_busy && connected) _followAmp();
    notifyListeners();
  }

  /// The PRESET button on the amp was pressed: show what it switched to.
  void _followAmp() {
    if (speakerOnly) {
      _load(untouched);
      return;
    }
    final ch = device.selectedChannel;
    final stored = _onAmp[ch];
    if (stored == null) {
      _tone = null;
      _capture();
      _saved = List.of(_bytes);
      return;
    }
    _tone = toneOnAmp(ch);
    _bytes = List.of(stored);
    _saved = List.of(stored);
    _preset.setupPresetFromNuxDataArray(_bytes);
  }

  @override
  void _onReady() {
    for (int i = 0; i < 7; i++) {
      _onAmp[i] = _storedBytes(i);
    }
    _forget();
    _rememberOriginals();
    _lastChannel = device.selectedChannel;
    if (_forPhone) _sendUsbMode();
    if (speakerOnly) {
      _speakerNow();
    } else if (_tone != null && !_isAmpOwn(_tone!)) {
      // something was already open in the app: the amp follows it
      final saved = _saved;
      _load(_bytes);
      _saved = saved;
    } else {
      _followAmp();
    }
    notifyListeners();
  }

  @override
  void _onLost() {
    for (final t in _putBack.values) {
      t.cancel();
    }
    _putBack.clear();
  }

  List<int>? _storedBytes(int ch) {
    final pieces = device.presets[ch].nuxDataPieces;
    if (pieces.isEmpty || pieces.any((p) => p.isEmpty)) return null;
    final all = pieces.expand((p) => p).toList();
    if (all.length <= masterIndex) return null;
    final bytes = List.filled(toneLength, 0);
    for (int i = 0; i < math.min(all.length, toneLength); i++) {
      bytes[i] = all[i];
    }
    return bytes;
  }

  // ---------------------------------------------------------- the amp's memory

  static bool _isAmpOwn(Tone t) => t.id.startsWith('amp-') || t.fromAmp;

  /// The tone stored under the amp's button position [ch]: one of ours if the
  /// sound matches, otherwise a nameless one.
  Tone? toneOnAmp(int ch) => (_known ??= List.generate(7, _recognise))[ch];

  /// What [toneOnAmp] found, until a tone or the amp's memory changes.
  List<Tone?>? _known;
  void _forget() => _known = null;
  final Expando<List<int>> _prints = Expando();

  Tone? _recognise(int ch) {
    final stored = _onAmp[ch];
    if (stored == null) return null;
    bool same(List<int> b) =>
        listEquals(stored, b) ||
        _alike(_prints[stored] ??= _fingerprint(stored),
            _prints[b] ??= _fingerprint(b));
    for (final t in store.all) {
      if (same(store.bytesFor(t)) || same(t.bytes)) return t;
    }
    return Tone(
        id: 'amp-$ch',
        title: 'Amp preset ${ch + 1}',
        part: _ampNameIn(stored),
        bytes: stored);
  }

  List<int> _fingerprint(List<int> bytes) => _peek(bytes, () {
        final out = <int>[];
        for (int slot = 0; slot < Slot.names.length; slot++) {
          final fx = effect(slot);
          if (!isOn(slot)) {
            out.add(-100);
            continue;
          }
          out.add(fx.nuxIndex * 10);
          out.addAll(fx.parameters.map((p) => p.midiValue));
        }
        out.add(bytes[masterIndex]);
        return out;
      });

  bool _sameSound(List<int> a, List<int> b) {
    if (listEquals(a, b)) return true;
    return _alike(_fingerprint(a), _fingerprint(b));
  }

  static bool _alike(List<int> x, List<int> y) {
    if (x.length != y.length) return false;
    for (int i = 0; i < x.length; i++) {
      if ((x[i] - y[i]).abs() > 1) return false;
    }
    return true;
  }

  /// Writes the tone playing now into the amp's button position [ch].
  Future<SaveResult> putOnAmp(int ch) async {
    if (!connected) return SaveResult.notConnected;
    if (_busy) return SaveResult.noAnswer;
    if (_delicate(_bytes) && channel != ch) return SaveResult.onlyThere;
    _busy = true;
    notifyListeners();
    try {
      final t = _tone;
      // the same knobs in Fretty, or the amp's copy would seem another tone
      if (t != null && !_isAmpOwn(t)) store.setTweak(t, _bytes);
      return await _write(ch, List.of(_bytes));
    } finally {
      _finishWrite();
    }
  }

  /// The seven quick tones onto the amp's seven button positions.
  Future<SaveResult> putQuickTonesOnAmp(void Function(int done) progress) async {
    if (!connected) return SaveResult.notConnected;
    if (_busy) return SaveResult.noAnswer;
    if (speakerOnly) _endSpeaker();
    _busy = true;
    notifyListeners();
    try {
      final quick = store.quick; // seven of them
      // back to front, so that the amp ends on the first one
      for (int i = quick.length - 1; i >= 0; i--) {
        final r = await _write(i, List.of(store.bytesFor(quick[i])));
        if (r != SaveResult.done) return r;
        _tone = quick[i];
        progress(quick.length - i);
      }
      // make every position reachable with the button
      device.communication.sendActiveChannels(List.filled(7, true));
      return SaveResult.done;
    } finally {
      _finishWrite();
    }
  }

  void _finishWrite() {
    _busy = false;
    _lastChannel = device.selectedChannel;
    notifyListeners();
  }

  Future<SaveResult> _write(int ch, List<int> bytes) async {
    if (device.selectedChannel != ch) {
      device.setSelectedChannel(ch,
          notifyBT: true, sendFullPreset: false, notifyUI: false);
      await _pause(400);
    }
    if (!_delicate(bytes)) _load(bytes); // otherwise it is what plays now
    await _sent();
    await _pause(300);
    if (!connected) return SaveResult.notConnected;

    device.presets[ch].resetNuxData();
    _control.saveNuxPreset();
    // the amp answers with what it now holds
    for (int i = 0; i < 60; i++) {
      await _pause(50);
      if (!connected) return SaveResult.notConnected;
      final stored = _storedBytes(ch);
      if (stored == null) continue;
      _onAmp[ch] = stored;
      _forget();
      _bytes = bytes;
      _saved = List.of(bytes);
      _preset.setupPresetFromNuxDataArray(bytes);
      return _sameSound(stored, bytes)
          ? SaveResult.done
          : SaveResult.different;
    }
    return SaveResult.noAnswer;
  }

  Future<void> _sent() {
    final done = Completer<void>();
    BLEMidiHandler.instance().onDataQueueEmpty(() {
      if (!done.isCompleted) done.complete();
    });
    return done.future.timeout(const Duration(seconds: 5), onTimeout: () {});
  }

  static Future<void> _pause(int ms) =>
      Future.delayed(Duration(milliseconds: ms));

  // ------------------------------------------------------------------ tuner

  Tuner get tuner => device as Tuner;

  @override
  void dispose() {
    _onLost();
    _control.incomingFilter = null;
    _control.removeListener(_onControlChanged);
    store.removeListener(_forget);
    _stopListening();
    super.dispose();
  }
}

/// Finding the amp and staying connected to it.
mixin _Connection on ChangeNotifier {
  final NuxDeviceControl _control = NuxDeviceControl.instance();

  ToneStore get store;
  void _onReady();
  void _onLost();

  late final NuxMightyLiteMk2 _spare =
      _control.deviceList.whereType<NuxMightyLiteMk2>().first;

  bool get _rightAmp => _control.device.presets.first is MightyMk2Preset;
  NuxDevice get device => _rightAmp ? _control.device : _spare;

  AmpStatus _status = AmpStatus.starting;
  AmpStatus get status => _status;
  bool get connected => _status == AmpStatus.connected;

  bool _ready = false; // bluetooth permission given and running
  bool _foreground = true;
  bool _asking = false; // the permission question is on screen
  bool _askedAgain = false;
  Timer? _retry;
  Timer? _giveUp;
  final List<StreamSubscription> _subs = [];

  void _set(AmpStatus s) {
    if (s == _status) return;
    _status = s;
    notifyListeners();
  }

  void _listenToConnection() {
    _subs.add(_control.connectStatus.listen(_onConnection));
    _subs.add(BLEMidiHandler.instance().status.listen(_onBluetooth));
  }

  void _stopListening() {
    _retry?.cancel();
    _giveUp?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
  }

  Future<void> start() async {
    if (_ready || _asking) return;
    _asking = true;
    try {
      await _start();
    } finally {
      _asking = false;
    }
  }

  Future<void> _start() async {
    AmpStatus? problem;
    await BLEMidiHandler.instance().initBle((error, _) {
      problem = switch (error) {
        BleError.unavailable => AmpStatus.noBluetooth,
        BleError.permissionDenied => AmpStatus.noPermission,
        BleError.scanPermissionDenied => AmpStatus.noPermission,
        BleError.locationServiceOff => AmpStatus.locationOff,
      };
    });
    _ready = BLEMidiHandler.instance().permissionGranted;
    if (problem != null) {
      _set(problem!);
    } else if (_status == AmpStatus.starting) {
      _set(BLEMidiHandler.instance().bleState == BleState.on
          ? AmpStatus.searching
          : AmpStatus.bluetoothOff);
    }
  }

  /// Look for the amp now.
  Future<void> search() async {
    if (_status == AmpStatus.connected || _status == AmpStatus.connecting) {
      return;
    }
    _retry?.cancel();
    if (!_ready || !BLEMidiHandler.instance().permissionGranted) {
      _ready = false;
      _status = AmpStatus.starting;
      return start();
    }
    if (BLEMidiHandler.instance().bleState != BleState.on) {
      _set(AmpStatus.bluetoothOff);
      return;
    }
    _set(AmpStatus.searching);
    if (!BLEMidiHandler.instance().isScanning) {
      BLEMidiHandler.instance().startScanning(false);
    }
  }

  void disconnect() {
    _retry?.cancel();
    _giveUp?.cancel();
    if (_ready) BLEMidiHandler.instance().disconnectDevice();
    _onLost();
    _set(AmpStatus.resting);
  }

  /// The person tapped to allow Bluetooth.
  Future<void> askPermission() async {
    _askedAgain = false;
    if (await Permission.bluetoothScan.isPermanentlyDenied ||
        await Permission.location.isPermanentlyDenied) {
      await openAppSettings();
    } else {
      await search();
    }
  }

  void appVisible(bool visible) {
    _foreground = visible;
    if (visible) {
      if (_status == AmpStatus.noPermission) {
        // look once after a trip to the phone's settings, never nag
        if (_askedAgain) return;
        _askedAgain = true;
      }
      if (_status != AmpStatus.resting) search();
    } else {
      _retry?.cancel();
    }
  }

  void _searchAgainSoon() {
    _retry?.cancel();
    if (!_foreground) return;
    // Android refuses more than five searches in half a minute
    _retry = Timer(const Duration(seconds: 4), () {
      if (_status != AmpStatus.resting) search();
    });
  }

  void _onBluetooth(MidiSetupStatus s) {
    if (_status == AmpStatus.resting &&
        s != MidiSetupStatus.deviceConnecting) {
      return;
    }
    switch (s) {
      case MidiSetupStatus.bluetoothOff:
        _giveUp?.cancel();
        _onLost();
        _set(AmpStatus.bluetoothOff);
      case MidiSetupStatus.deviceSearching:
        if (!connected && _status != AmpStatus.connecting) {
          _set(AmpStatus.searching);
        }
      case MidiSetupStatus.deviceIdle:
        if (!connected && _status != AmpStatus.connecting) {
          _set(AmpStatus.notFound);
          _searchAgainSoon();
        }
      case MidiSetupStatus.deviceConnecting:
        if (!connected) _waitForAmp();
      default:
        break;
    }
  }

  void _waitForAmp() {
    _set(AmpStatus.connecting);
    _giveUp?.cancel();
    _giveUp = Timer(const Duration(seconds: 15), () {
      if (_status != AmpStatus.connecting) return;
      BLEMidiHandler.instance().disconnectDevice();
      _set(AmpStatus.notFound);
      _searchAgainSoon();
    });
  }

  void _onConnection(DeviceConnectionState s) {
    switch (s) {
      case DeviceConnectionState.connectionBegin:
        if (!_rightAmp) {
          _giveUp?.cancel();
          _set(AmpStatus.otherAmp);
        } else {
          _waitForAmp();
        }
      case DeviceConnectionState.presetsLoaded:
        break;
      case DeviceConnectionState.connectionComplete:
        _giveUp?.cancel();
        if (!_rightAmp) return;
        _status = AmpStatus.connected;
        _onReady();
      case DeviceConnectionState.disconnected:
        _giveUp?.cancel();
        _onLost();
        if (_status == AmpStatus.resting) return;
        _set(AmpStatus.notFound);
        _searchAgainSoon();
    }
  }
}
