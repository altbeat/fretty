import 'dart:async';

import 'package:mighty_plug_manager/bluetooth/ble_controllers/BLEController.dart';

class _Device extends BLEDevice {
  @override
  String get name => 'MIGHTY LITE BT MKII';
  @override
  String get id => '00:11';
  @override
  Stream<BleDeviceState> get state => const Stream.empty();
}

class _Found extends BLEScanResult {
  _Found(BLEDevice d) {
    device = d;
  }
  @override
  String get id => device.id;
  @override
  String get name => device.name;
}

/// Behaves like the amp at the other end of the Bluetooth link: keeps seven
/// presets, a live sound, and answers the questions the app asks.
class FakeAmp extends BLEController {
  FakeAmp() : super(const []);

  static final Map<int, int> ccToByte = {
    for (int i = 0; i <= 10; i++) i: i,
    for (int i = 0; i < 4; i++) 13 + i: 15 + i,
    for (int i = 0; i < 6; i++) 17 + i: 20 + i,
    for (int i = 0; i < 8; i++) 23 + i: 27 + i,
    for (int i = 0; i < 4; i++) 43 + i: 49 + i,
    for (int i = 0; i < 6; i++) 47 + i: 54 + i,
    for (int i = 0; i < 8; i++) 53 + i: 61 + i,
    for (int i = 0; i < 4; i++) 61 + i: 70 + i,
    for (int i = 0; i < 6; i++) 65 + i: 75 + i,
    73: 84,
  };

  List<List<int>> stored = List.generate(7, (i) {
    final b = List.filled(113, 0);
    b[5] = 0x41;
    b[2] = 0x41;
    b[3] = 1 + i;
    b[27] = 30 + i;
    b[28] = 60;
    b[9] = 1;
    b[78] = 50;
    b[80] = 100;
    b[6] = 0x41;
    b[7] = 0x41;
    b[8] = 0x41;
    b[84] = 50;
    return b;
  });
  late List<List<int>> factory = [for (final p in stored) List.of(p)];
  late List<int> live = List.of(stored[0]);
  int channel = 0;
  int? activeMask;
  int usbMode = 1, usbMix = 50, usbRec = 50, usbPlay = 50;

  /// What reaches the speaker and the laptop, following NUX's own diagram.
  bool get guitarHeard => usbMode & 7 != 2 && (usbMode & 7 != 1 || usbMix < 100);
  bool get anyEffect =>
      [2, 3, 5, 6, 7, 8, 9].any((head) => live[head] & 0x40 == 0);
  int writes = 0;
  bool switchedOn = true;
  bool deaf = false;
  Duration lag = const Duration(milliseconds: 1);

  BLEDevice? _device;
  StreamController<List<int>> _out = StreamController.broadcast();

  @override
  BLEDevice? get connectedDevice => _device;
  @override
  bool get isWriteReady => _device != null;
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future init(ScanResultsCallback callback) async {
    await super.init(callback);
    bleState = BleState.on;
    setMidiSetupStatus(MidiSetupStatus.deviceSearching);
    startScanning();
  }

  @override
  void startScanning() {
    setMidiSetupStatus(MidiSetupStatus.deviceSearching);
    Timer(const Duration(milliseconds: 20), () {
      if (_device != null) return;
      if (!switchedOn) {
        setMidiSetupStatus(MidiSetupStatus.deviceIdle);
        return;
      }
      onScanResults([_Found(_Device())], []);
      setMidiSetupStatus(MidiSetupStatus.deviceFound);
    });
  }

  @override
  void stopScanning() {}

  @override
  Future<BLEConnection?> connectToDevice(BLEDevice device) async {
    setMidiSetupStatus(MidiSetupStatus.deviceConnecting);
    _out = StreamController.broadcast();
    _device = device;
    live = List.of(stored[channel]);
    setMidiSetupStatus(MidiSetupStatus.deviceConnected);
    return null;
  }

  @override
  void disconnectDevice() {
    if (_device == null) return;
    _device = null;
    setMidiSetupStatus(MidiSetupStatus.deviceDisconnected);
  }

  @override
  void dispose() {}

  @override
  StreamSubscription<List<int>> registerDataListener(
          Function(List<int>) listener) =>
      _out.stream.listen(listener);

  void _say(List<int> m) => _out.add(m);

  /// Someone turns a knob on the amp itself.
  void turnKnob(int cc, int value) {
    live[ccToByte[cc]!] = value;
    _say([0x80, 0x80, 0xb0, cc, value]);
  }

  void tuner(int note, int string, int cents) {
    _say([0x80, 0x80, 0xb0, 113, note]);
    _say([0x80, 0x80, 0xb0, 114, string]);
    _say([0x80, 0x80, 0xb0, 115, cents]);
  }

  /// Someone presses the PRESET button.
  void pressPreset() {
    channel = (channel + 1) % 7;
    live = List.of(stored[channel]);
    _say([0x80, 0x80, 0xc0, channel]);
  }

  @override
  Future writeToCharacteristic(List<int> d, bool noResponse) async {
    await Future.delayed(lag);
    writes++;
    if (deaf) return;
    switch (d[2]) {
      case 0xb0:
        if (d[3] == 83) activeMask = d[4];
        if (d[3] == 86) usbRec = d[4];
        if (d[3] == 87) usbPlay = d[4];
        if (d[3] == 88) usbMode = d[4];
        if (d[3] == 89) usbMix = d[4];
        final at = ccToByte[d[3]];
        if (at != null) live[at] = d[4];
      case 0xc0:
        channel = d[3];
        live = List.of(stored[channel]);
      case 0xf0:
        _sysEx(d);
    }
  }

  static const _head = [0x80, 0x80, 0xf0, 0x43, 0x58, 0x70];
  static const _tail = [0x80, 0xf7];

  void _sysEx(List<int> d) {
    if (d[5] != 0x70) return;
    switch (d[6]) {
      case 0x0b: // a preset, in six pieces
        final b = [...stored[d[8]], 0];
        for (int i = 0; i < 6; i++) {
          _say([
            ..._head, 0x0b, 0, d[8], 0x60 | i, //
            ...b.sublist(i * 19, (i + 1) * 19), ..._tail
          ]);
        }
      case 0x0c:
        _say([..._head, 0x0c, 0, channel, 0x32, ..._tail]);
      case 0x09:
        _say([..._head, 0x09, 0, d[8], ...List.filled(14, 0), ..._tail]);
      case 0x75:
        if (d[8] == 50) {
          stored = [for (final p in factory) List.of(p)];
          live = List.of(stored[channel]);
        }
        if (d[8] == 48) stored[d[9]] = List.of(live); // save
    }
  }
}
