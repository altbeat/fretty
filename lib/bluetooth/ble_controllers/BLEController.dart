import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../devices/NuxConstants.dart';

enum MidiSetupStatus {
  bluetoothOff,
  deviceIdle,
  deviceSearching,
  deviceFound,
  deviceConnecting,
  deviceConnected,
  deviceDisconnected,
  unknown
}

enum BleState { off, on }

enum BleDeviceState { disconnected, connecting, connected, disconnecting }

enum BleError {
  unavailable,
  permissionDenied,
  locationServiceOff,
  scanPermissionDenied
}

typedef ScanResultsCallback = void Function(
    List<BLEScanResult> nuxDevices, List<BLEScanResult> controllerDevices);

abstract class BLEScanResult {
  String get id;
  String get name;

  late BLEDevice _device;

  @protected
  set device(BLEDevice val) => _device = val;
  BLEDevice get device => _device;
}

abstract class BLEDevice {
  String get name;
  String get id;

  ///Returns a stream telling the connection state of a device
  ///Used only for MIDI foot controllers and not for amps
  Stream<BleDeviceState> get state;
}

/// Ble connection class used for MIDI foot controllers only
/// Not needed for amps
class BLEConnection {
  final Stream<List<int>> _dataStream;
  Stream<List<int>> get data => _dataStream;

  BLEConnection(this._dataStream);
}

abstract class BLEController {
  static const String midiServiceGuid = "03b80e5a-ede8-4b33-a751-6ce34ec4c700";
  static const String midiCharacteristicGuid =
      "7772e5db-3868-4112-a1a9-f2669d106bf3";

  MidiSetupStatus _currentStatus = MidiSetupStatus.unknown;
  final StreamController<MidiSetupStatus> _status =
      StreamController.broadcast();
  Stream<MidiSetupStatus> get status => _status.stream;

  BleState _bleState = BleState.off;
  @protected
  set bleState(BleState state) => _bleState = state;
  BleState get bleState => _bleState;

  @protected
  set currentStatus(MidiSetupStatus val) => _currentStatus = val;
  MidiSetupStatus get currentStatus => _currentStatus;

  BLEDevice? get connectedDevice;
  final StreamController<bool> _scanStatus = StreamController.broadcast();
  Stream<bool> get isScanningStream => _scanStatus.stream;

  bool _isScanning = false;
  bool get isScanning => _isScanning;

  ListQueue<List<int>> dataQueue = ListQueue<List<int>>();

  @protected
  late List<String> Function() deviceListProvider;

  @protected
  late ScanResultsCallback onScanResults;

  @protected
  List<String> forcedDevices;

  BLEController(this.forcedDevices);

  void setAmpDeviceIdProvider(List<String> Function() provider) {
    deviceListProvider = provider;
  }

  Future init(ScanResultsCallback callback) async {
    onScanResults = callback;
  }

  Future<bool> isAvailable();

  void startScanning();
  void stopScanning();

  Future<BLEConnection?> connectToDevice(BLEDevice device);
  void disconnectDevice();

  StreamSubscription<List<int>> registerDataListener(
      Function(List<int>) listener);

  bool _sending = false;

  void sendData(List<int> data) {
    if (data[2] == MidiMessageValues.controlChange && dataQueue.isNotEmpty) {
      //only the newest value of a control matters, drop the waiting older one
      dataQueue.removeWhere((element) =>
          element[2] == MidiMessageValues.controlChange &&
          element[3] == data[3]);
    }

    dataQueue.addLast(data);
    if (!_sending) _queueSender();
  }

  ///Drops waiting settings of a tone that is about to be replaced, and nothing
  ///else: channel changes, USB settings and questions stay in line.
  void clearToneMessages(int lastToneCC) {
    dataQueue.removeWhere((m) =>
        m[2] == MidiMessageValues.controlChange && m[3] <= lastToneCC);
  }

  void clearDataQueue() {
    dataQueue.clear();
  }

  VoidCallback? _onQueueEmpty;

  void onDataQueueEmpty(VoidCallback onQueueEmpty) {
    if (dataQueue.isEmpty && !_sending) {
      onQueueEmpty.call();
    } else {
      _onQueueEmpty = onQueueEmpty;
    }
  }

  void dispose();

  //A message leaves the queue before it is written. It used to stay there until
  //the write finished, so a newer message arriving meanwhile could be removed
  //in its place and never reach the amp.
  void _queueSender() async {
    _sending = true;
    try {
      while (dataQueue.isNotEmpty) {
        if (connectedDevice == null || !isWriteReady) {
          dataQueue.clear();
          break;
        }
        final data = dataQueue.removeFirst();
        bool noResponse = true;
        if (Platform.isAndroid &&
            data[2] == MidiMessageValues.sysExStart &&
            data[6] == SyxMsg.kSYX_MODULELINK) {
          noResponse = false;
          await Future.delayed(const Duration(milliseconds: 100));
        }
        for (int attempt = 0; attempt < 10; attempt++) {
          if (connectedDevice == null || !isWriteReady) break;
          try {
            await writeToCharacteristic(data, noResponse);
            break;
          } catch (e) {
            debugPrint(e.toString());
            await Future.delayed(const Duration(milliseconds: 20));
          }
        }
        if (Platform.isAndroid) {
          await Future.delayed(const Duration(milliseconds: 10));
        }
      }
    } finally {
      _sending = false;
    }
    final callback = _onQueueEmpty;
    _onQueueEmpty = null;
    callback?.call();
  }

  @protected
  void setMidiSetupStatus(MidiSetupStatus status) {
    _currentStatus = status;
    _status.add(status);
  }

  @protected
  void setScanningStatus(bool scanning) {
    _isScanning = scanning;
    _scanStatus.add(scanning);
  }

  bool get isWriteReady;
  Future writeToCharacteristic(List<int> data, bool noResponse);
}
