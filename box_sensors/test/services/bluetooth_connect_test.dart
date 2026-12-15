// Connect / disconnect of the three boxer devices, with a fake Bluetooth
// stack in place of the phone's (no phone, no sensors). Covers the fixes of
// 14/12/2026: connect only after the scan stops (A), Connect all while a scan
// is already running (B), single connect that fails is not shown connected
// (C), and the retry after a failed first connect (#18).
import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';

const _ids = {
  'BlueBoxer': '54:32:04:3F:E8:8E',
  'RedBoxer': 'F0:F5:BD:2C:11:E6',
  'BoxerServer': '11:22:33:44:55:66',
};

/// How the fake answers one connect request.
enum Answer { ok, gatt133, timeout }

/// Stands in for the phone's Bluetooth: advertises the three devices when a
/// scan starts and answers connects as [plan] says (default: ok).
final class FakeBle extends FlutterBluePlusPlatform {
  final _adapter = StreamController<BmBluetoothAdapterState>.broadcast();
  final _scan = StreamController<BmScanResponse>.broadcast();
  final _conn = StreamController<BmConnectionStateResponse>.broadcast();
  final _services = StreamController<BmDiscoverServicesResult>.broadcast();

  final Map<String, List<Answer>> plan = {};
  final connects = <String>[];
  final connectsWhileScanning = <String>[];
  bool scanning = false;

  String _name(DeviceIdentifier id) =>
      _ids.entries.firstWhere((e) => e.value == id.str).key;

  void _state(DeviceIdentifier id, BmConnectionStateEnum s, [int code = 0]) =>
      _conn.add(BmConnectionStateResponse(
        remoteId: id,
        connectionState: s,
        disconnectReasonCode: code,
        disconnectReasonString: code == 0 ? null : 'GATT_ERROR',
      ));

  @override
  Stream<BmBluetoothAdapterState> get onAdapterStateChanged => _adapter.stream;
  @override
  Stream<BmScanResponse> get onScanResponse => _scan.stream;
  @override
  Stream<BmConnectionStateResponse> get onConnectionStateChanged =>
      _conn.stream;
  @override
  Stream<BmDiscoverServicesResult> get onDiscoveredServices =>
      _services.stream;

  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async => true;
  @override
  Future<BmBluetoothAdapterState> getAdapterState(
    BmBluetoothAdapterStateRequest request,
  ) async => BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);

  @override
  Future<bool> startScan(BmScanSettings settings) async {
    scanning = true;
    // Each device advertises twice, as real scan results repeat.
    for (var i = 0; i < 2; i++) {
      Timer(Duration(milliseconds: 20 + 20 * i), () {
        if (!scanning) return;
        _scan.add(BmScanResponse(
          advertisements: [
            for (final e in _ids.entries)
              BmScanAdvertisement(
                remoteId: DeviceIdentifier(e.value),
                platformName: e.key,
                advName: e.key,
                connectable: true,
                txPowerLevel: null,
                appearance: null,
                manufacturerData: const {},
                serviceData: const {},
                serviceUuids: const [],
                rssi: -40,
              ),
          ],
          success: true,
          errorCode: 0,
          errorString: '',
        ));
      });
    }
    return true;
  }

  @override
  Future<bool> stopScan(BmStopScanRequest request) async {
    scanning = false;
    return true;
  }

  @override
  Future<bool> connect(BmConnectRequest request) async {
    final name = _name(request.remoteId);
    connects.add(name);
    if (scanning) connectsWhileScanning.add(name);
    final answers = plan[name];
    final answer =
        answers == null || answers.isEmpty ? Answer.ok : answers.removeAt(0);
    switch (answer) {
      case Answer.ok:
        Timer(const Duration(milliseconds: 30),
            () => _state(request.remoteId, BmConnectionStateEnum.connected));
      case Answer.gatt133:
        Timer(const Duration(milliseconds: 30),
            () => _state(request.remoteId, BmConnectionStateEnum.disconnected,
                133));
      case Answer.timeout:
        break; // Never answers: flutter_blue_plus gives up after 5 s.
    }
    return true;
  }

  @override
  Future<bool> disconnect(BmDisconnectRequest request) async {
    _state(request.remoteId, BmConnectionStateEnum.disconnected);
    return true;
  }

  @override
  Future<bool> discoverServices(BmDiscoverServicesRequest request) async {
    Timer(const Duration(milliseconds: 10), () {
      _services.add(BmDiscoverServicesResult(
        remoteId: request.remoteId,
        services: const [],
        success: true,
        errorCode: 0,
        errorString: '',
      ));
    });
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // One fake for all tests: flutter_blue_plus listens to the platform's
  // streams only once, the first time it is used.
  final ble = FakeBle();
  FlutterBluePlusPlatform.instance = ble;
  late BluetoothManager manager;
  const all = ['BlueBoxer', 'RedBoxer', 'BoxerServer'];

  setUp(() {
    ble.plan.clear();
    ble.connects.clear();
    ble.connectsWhileScanning.clear();
    manager = BluetoothManager();
  });

  tearDown(() async {
    if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
    await manager.disconnectAllDevices();
  });

  test('Connect all connects the three devices, after the scan stops', () async {
    await manager.connectAllBoxerDevices();

    for (final n in all) {
      expect(manager.isDeviceConnected(n), isTrue, reason: n);
    }
    expect(ble.connects..sort(), [...all]..sort()); // one connect each
    expect(ble.connectsWhileScanning, isEmpty); // fix A
  });

  test('Connect all retries a device whose first connect fails (133)',
      () async {
    ble.plan['BlueBoxer'] = [Answer.gatt133];

    await manager.connectAllBoxerDevices();

    for (final n in all) {
      expect(manager.isDeviceConnected(n), isTrue, reason: n);
    }
    expect(ble.connects.where((n) => n == 'BlueBoxer').length, 2);
  });

  test('Connect all works while another scan is still running', () async {
    // The Connect screen's own scan, as when the app has just started.
    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
    expect(FlutterBluePlus.isScanningNow, isTrue);

    await manager.connectAllBoxerDevices();

    for (final n in all) {
      expect(manager.isDeviceConnected(n), isTrue, reason: n); // fix B
    }
  });

  test('Single connect retries after a 5 s timeout', () async {
    ble.plan['BoxerServer'] = [Answer.timeout];

    await manager.connectToDeviceByName('BoxerServer');

    expect(manager.isDeviceConnected('BoxerServer'), isTrue);
    expect(ble.connects, ['BoxerServer', 'BoxerServer']);
    expect(ble.connectsWhileScanning, isEmpty);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('Single connect that fails 3 times is not shown connected', () async {
    ble.plan['RedBoxer'] = [Answer.gatt133, Answer.gatt133, Answer.gatt133];

    await manager.connectToDeviceByName('RedBoxer');

    expect(manager.isDeviceConnected('RedBoxer'), isFalse); // fix C
    expect(ble.connects, ['RedBoxer', 'RedBoxer', 'RedBoxer']);
  });

  test('Disconnect all disconnects the three, with no reconnect', () async {
    await manager.connectAllBoxerDevices();
    final before = ble.connects.length;

    await manager.disconnectAllDevices();
    // The auto reconnect would try after 1 s: wait past it.
    await Future.delayed(const Duration(milliseconds: 1500));

    for (final n in all) {
      expect(manager.isDeviceConnected(n), isFalse, reason: n);
    }
    expect(ble.connects.length, before);
  });

  test('Orange dot: a connected sensor not yet counting in a running round',
      () async {
    await manager.connectAllBoxerDevices();
    manager.setMatchInProgress(true);
    for (final n in all) {
      expect(manager.isDeviceJoining(n), isFalse, reason: 'before Start: $n');
    }

    await manager.sendMessageToAllConnectedDevices(
      '{"SensorSettings":{"RoundTime":"60000","BreakTime":"10000"}}',
    );
    await manager.sendMessageToAllConnectedDevices(
      '{"RoundStatusCommand":{"Command":1}}',
    );
    // No "Started" from the sensors yet: orange; the BoxerServer never is.
    expect(manager.isDeviceJoining('BlueBoxer'), isTrue);
    expect(manager.isDeviceJoining('RedBoxer'), isTrue);
    expect(manager.isDeviceJoining('BoxerServer'), isFalse);

    manager.setMatchInProgress(false); // out of the match: never orange
    expect(manager.isDeviceJoining('BlueBoxer'), isFalse);
  });

  test('Orange dot after a reconnect, until the sensor says "Joined"',
      () async {
    await manager.connectAllBoxerDevices();
    manager.setMatchInProgress(true);
    await manager.sendMessageToAllConnectedDevices(
      '{"SensorSettings":{"RoundTime":"60000","BreakTime":"10000"}}',
    );
    await manager.sendMessageToAllConnectedDevices(
      '{"RoundStatusCommand":{"Command":1}}',
    );
    manager.receiveForTest('BlueBoxer', '{"RoundState":"Started"}');
    manager.receiveForTest('RedBoxer', '{"RoundState":"Started"}');
    expect(manager.isDeviceJoining('BlueBoxer'), isFalse); // counting: green

    // It restarts (RST) and the phone connects it again by itself.
    ble._state(
      DeviceIdentifier(_ids['BlueBoxer']!),
      BmConnectionStateEnum.disconnected,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(manager.isDeviceConnected('BlueBoxer'), isFalse);
    for (var i = 0; i < 50 && !manager.isDeviceConnected('BlueBoxer'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(manager.isDeviceConnected('BlueBoxer'), isTrue);
    expect(manager.isDeviceJoining('BlueBoxer'), isTrue); // not counting yet
    expect(manager.isDeviceJoining('RedBoxer'), isFalse); // never dropped

    manager.receiveForTest('BlueBoxer', '{"RoundState":"Joined"}');
    expect(manager.isDeviceJoining('BlueBoxer'), isFalse); // green again
    manager.setMatchInProgress(false);
  });

  test('Commands go only to the Nordic UART RX, when the device has it', () {
    const rx = '6E400002-B5A3-F393-E0A9-E50E24DCCA9E';
    const clientFeatures = '00002b29-0000-1000-8000-00805f9b34fb';
    String id(String uuid) => uuid;

    expect(commandTargets([clientFeatures, rx], id), [rx]); // a sensor
    expect(commandTargets([clientFeatures], id), [clientFeatures]); // no RX
  });
}
