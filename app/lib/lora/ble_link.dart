import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:reticulum/reticulum.dart';

import 'lora_model.dart';

/// The Nordic UART service the RNode firmware exposes over BLE (the same
/// UUIDs as `BLEConnection` in RNS/Interfaces/RNodeInterface.py). The host
/// writes to RX and receives notifications on TX.
final Guid nusService = Guid('6E400001-B5A3-F393-E0A9-E50E24DCCA9E');
final Guid nusRx = Guid('6E400002-B5A3-F393-E0A9-E50E24DCCA9E');
final Guid nusTx = Guid('6E400003-B5A3-F393-E0A9-E50E24DCCA9E');

/// iOS: keeps the RNode link working in the background (`bluetooth-central`
/// in Info.plist). With state restoration iOS relaunches the app in the
/// background when the RNode sends data after the app was terminated. Must
/// run before any other Bluetooth call.
Future<void> enableBleBackground() async {
  if (!Platform.isIOS) return;
  try {
    await FlutterBluePlus.setOptions(restoreState: true);
  } on Object {
    // older plugin or no Bluetooth: the link still works in the foreground
  }
}

/// Scans for RNodes advertising the UART service. Emits the growing list.
Stream<List<LoraDevice>> scanBleRNodes({
  Duration timeout = const Duration(seconds: 8),
}) async* {
  if (!await FlutterBluePlus.isSupported) {
    yield const [];
    return;
  }
  await waitForBluetooth();
  await FlutterBluePlus.startScan(withServices: [nusService], timeout: timeout);
  try {
    await for (final results in FlutterBluePlus.scanResults) {
      yield [
        for (final r in results)
          LoraDevice(
            LoraKind.ble,
            r.device.remoteId.str,
            r.advertisementData.advName.isNotEmpty
                ? r.advertisementData.advName
                : (r.device.platformName.isNotEmpty
                      ? r.device.platformName
                      : r.device.remoteId.str),
            detail: '${r.rssi} dBm',
          ),
      ];
      if (!FlutterBluePlus.isScanningNow) break;
    }
  } finally {
    await FlutterBluePlus.stopScan();
  }
}

/// RNode over BLE (Nordic UART). RNode firmware requires an encrypted,
/// bonded connection: the first connection makes the OS ask for the PIN the
/// RNode shows on its display (put it in pairing mode first). On Android the
/// bond is requested explicitly; iOS pairs on first access to the encrypted
/// characteristics.
class BleRNodeLink implements RNodeLink {
  BleRNodeLink._(this._device, this._rx)
    : _noResponse = _rx.properties.writeWithoutResponse;

  final BluetoothDevice _device;
  final BluetoothCharacteristic _rx;

  /// RNode firmwares differ: some UART RX characteristics only allow writes
  /// with response (Android and iOS refuse the other kind outright).
  final bool _noResponse;
  final _data = StreamController<Uint8List>();
  final _closed = Completer<void>();
  StreamSubscription<Object?>? _valueSub;
  StreamSubscription<BluetoothConnectionState>? _stateSub;

  static Future<RNodeLink> open(String remoteId, String name) async {
    try {
      return await _open(remoteId);
    } on FlutterBluePlusException catch (e) {
      // its toString hides the useful part behind "code: null | null"
      throw StateError(describeBleError(e.function, e.code, e.description));
    } on PlatformException catch (e) {
      throw StateError(describeBleError(e.code, null, e.message));
    }
  }

  static Future<RNodeLink> _open(String remoteId) async {
    // iOS reports "unknown" right after launch: connecting then fails as if
    // Bluetooth were off.
    await waitForBluetooth();
    var device = BluetoothDevice.fromId(remoteId);
    // CoreBluetooth (iOS, macOS) connects only to a peripheral it has seen
    if (Platform.isIOS || Platform.isMacOS) {
      device = await _rediscover(device);
    }
    await device.connect(timeout: const Duration(seconds: 15), mtu: 247);
    try {
      if (Platform.isAndroid) {
        try {
          await device.createBond(timeout: 60);
        } on Object {
          // already bonded, or the user dismissed the dialog: the
          // characteristic access below fails with a clear error if needed
        }
      }
      final services = await device.discoverServices();
      final svc = services.firstWhere(
        (s) => s.uuid == nusService,
        orElse: () => throw StateError('not an RNode (no UART service)'),
      );
      final rx = svc.characteristics.firstWhere((c) => c.uuid == nusRx);
      final tx = svc.characteristics.firstWhere((c) => c.uuid == nusTx);
      final link = BleRNodeLink._(device, rx);
      link._valueSub = tx.onValueReceived.listen(
        (v) => link._data.add(Uint8List.fromList(v)),
      );
      link._stateSub = device.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected) link._finish();
      });
      await _enableNotify(tx);
      return link;
    } on Object {
      await device.disconnect();
      rethrow;
    }
  }

  /// The RNode's UART is encrypted: the first access makes iOS show the PIN
  /// dialog and fails while the user types it. Retry for up to a minute.
  static Future<void> _enableNotify(BluetoothCharacteristic tx) async {
    Object? last;
    for (var i = 0; i < 12; i++) {
      try {
        await tx.setNotifyValue(true);
        return;
      } on Object catch (e) {
        last = e;
        if (tx.device.isDisconnected) break;
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }
    throw last ?? StateError('could not subscribe to the RNode');
  }

  /// iOS only connects to peripherals it has seen in this app session; after
  /// a restart the saved id must be found by a short scan first.
  static Future<BluetoothDevice> _rediscover(BluetoothDevice device) async {
    if (device.isConnected) return device;
    final id = device.remoteId.str;
    final found = Completer<BluetoothDevice>();
    final sub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        if (r.device.remoteId.str == id && !found.isCompleted) {
          found.complete(r.device);
        }
      }
    });
    try {
      // by service, not by id: iOS only scans in the background for a
      // service UUID; the id is matched above
      await FlutterBluePlus.startScan(
        withServices: [nusService],
        timeout: const Duration(seconds: 8),
      );
      return await found.future.timeout(
        const Duration(seconds: 9),
        onTimeout: () =>
            throw StateError('RNode not found nearby: is it on and in range?'),
      );
    } finally {
      await sub.cancel();
      await FlutterBluePlus.stopScan();
    }
  }

  @override
  String get description => _device.platformName.isNotEmpty
      ? _device.platformName
      : _device.remoteId.str;

  @override
  Stream<Uint8List> get received => _data.stream;

  @override
  Future<void> get closed => _closed.future;

  @override
  Future<void> write(Uint8List bytes) async {
    // the characteristic carries at most MTU - 3 bytes per write
    final chunk = (_device.mtuNow - 3).clamp(20, 512);
    for (var i = 0; i < bytes.length; i += chunk) {
      final end = i + chunk > bytes.length ? bytes.length : i + chunk;
      await _rx.write(bytes.sublist(i, end), withoutResponse: _noResponse);
    }
  }

  void _finish() {
    if (_closed.isCompleted) return;
    _closed.complete();
    unawaited(_valueSub?.cancel());
    unawaited(_stateSub?.cancel());
    unawaited(_data.close());
  }

  @override
  Future<void> close() async {
    try {
      await _device.disconnect();
    } on Object {
      // already gone
    }
    _finish();
  }
}

/// Waits until the Bluetooth adapter is on (iOS starts in "unknown").
Future<void> waitForBluetooth() async {
  final state = await FlutterBluePlus.adapterState
      .where((s) => s != BluetoothAdapterState.unknown)
      .first
      .timeout(
        const Duration(seconds: 10),
        onTimeout: () => BluetoothAdapterState.unknown,
      );
  if (state == BluetoothAdapterState.on) return;
  throw StateError(switch (state) {
    BluetoothAdapterState.unauthorized =>
      Platform.isMacOS
          ? 'Bluetooth access is not allowed for Kestrel (System Settings > '
                'Privacy & Security > Bluetooth)'
          : 'Bluetooth access is not allowed for Kestrel (Settings > Kestrel)',
    BluetoothAdapterState.unavailable => 'Bluetooth is not available',
    _ => 'Bluetooth is off',
  });
}

/// A readable BLE error ("connect: Peripheral not found (code 3)").
String describeBleError(String function, int? code, String? description) {
  final what = (description == null || description.isEmpty)
      ? 'failed'
      : description;
  return 'BLE $function: $what${code == null ? '' : ' (code $code)'}';
}
