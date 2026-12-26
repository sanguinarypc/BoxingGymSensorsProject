// Connect / disconnect of the three boxer devices, with a fake Bluetooth
// stack in place of the phone's (no phone, no sensors). Covers the fixes of
// 14/12/2026: connect only after the scan stops (A), Connect all while a scan
// is already running (B), single connect that fails is not shown connected
// (C), and the retry after a failed first connect (#18).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _ids = {
  'BlueBoxer': '54:32:04:3F:E8:8E',
  'RedBoxer': 'F0:F5:BD:2C:11:E6',
  'BoxerServer': '11:22:33:44:55:66',
  'OtherPhone': 'AA:BB:CC:DD:EE:FF', // not a Boxer device (#27)
};

/// How the fake answers one connect request.
enum Answer { ok, gatt133, timeout }

/// Stands in for the phone's Bluetooth: advertises the three devices (and one
/// other device, OtherPhone) when a
/// scan starts and answers connects as [plan] says (default: ok).
final class FakeBle extends FlutterBluePlusPlatform {
  final _adapter = StreamController<BmBluetoothAdapterState>.broadcast();
  final _scan = StreamController<BmScanResponse>.broadcast();
  final _conn = StreamController<BmConnectionStateResponse>.broadcast();
  final _services = StreamController<BmDiscoverServicesResult>.broadcast();

  final _written = StreamController<BmCharacteristicData>.broadcast();
  final _names = StreamController<BmNameChanged>.broadcast();

  /// Devices whose system name is not the advertised one. An iPhone reads it
  /// from the board after it connects: "Arduino" for the BoxerServer.
  final systemNames = <String, String>{};

  final Map<String, List<Answer>> plan = {};
  final connects = <String>[];
  /// Connect requests the phone keeps open by itself (autoConnect).
  final autoConnects = <String>[];
  /// Connect requests cancelled before the device answered.
  final cancelled = <String>[];
  /// Devices that connect but show no services, as a board still starting.
  final noServices = <String>{};
  final _up = <String>{};
  final _pending = <String>{};
  /// Devices whose services the phone read (only then can it get data).
  final discovered = <String>[];
  /// Every command written to a device, as (device, text).
  final writes = <(String, String)>[];
  final connectsWhileScanning = <String>[];
  /// The settings of every scan the phone was asked to start.
  final scans = <BmScanSettings>[];
  bool scanning = false;

  String _name(DeviceIdentifier id) =>
      _ids.entries.firstWhere((e) => e.value == id.str).key;

  void _state(DeviceIdentifier id, BmConnectionStateEnum s, [int code = 0]) {
    _pending.remove(_name(id));
    s == BmConnectionStateEnum.connected
        ? _up.add(_name(id))
        : _up.remove(_name(id));
    _conn.add(BmConnectionStateResponse(
      remoteId: id,
      connectionState: s,
      disconnectReasonCode: code,
      disconnectReasonString: code == 0 ? null : 'GATT_ERROR',
    ));
  }

  /// The device has power again: an open connect request is answered.
  void comeBack(String device) {
    if (!_pending.contains(device)) return;
    _state(DeviceIdentifier(_ids[device]!), BmConnectionStateEnum.connected);
  }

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
  Stream<BmCharacteristicData> get onCharacteristicWritten => _written.stream;
  @override
  Stream<BmNameChanged> get onNameChanged => _names.stream;

  /// The iPhone connected and read the board's own name.
  void rename(String device, String systemName) {
    systemNames[device] = systemName;
    _names.add(BmNameChanged(
      remoteId: DeviceIdentifier(_ids[device]!),
      name: systemName,
    ));
  }

  /// The device lost its power.
  void drop(String device) => _state(
        DeviceIdentifier(_ids[device]!),
        BmConnectionStateEnum.disconnected,
      );

  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async => true;
  @override
  Future<BmBluetoothAdapterState> getAdapterState(
    BmBluetoothAdapterStateRequest request,
  ) async => BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);

  @override
  Future<bool> startScan(BmScanSettings settings) async {
    scanning = true;
    scans.add(settings);
    // Each device advertises twice, as real scan results repeat.
    for (var i = 0; i < 2; i++) {
      Timer(Duration(milliseconds: 20 + 20 * i), () {
        if (!scanning) return;
        _scan.add(BmScanResponse(
          advertisements: [
            for (final e in _ids.entries)
              BmScanAdvertisement(
                remoteId: DeviceIdentifier(e.value),
                platformName: systemNames[e.key] ?? e.key,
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
    if (_up.contains(name)) return false; // already connected
    connects.add(name);
    _pending.add(name);
    if (request.autoConnect) autoConnects.add(name);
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
    final name = _name(request.remoteId);
    if (_pending.contains(name)) cancelled.add(name);
    if (!_pending.contains(name) && !_up.contains(name)) return false;
    _state(request.remoteId, BmConnectionStateEnum.disconnected);
    return true;
  }

  // Each device has the Nordic UART service with its RX characteristic,
  // where the phone writes commands (no notify one: nothing to subscribe).
  static final _uart = Guid('6e400001-b5a3-f393-e0a9-e50e24dcca9e');
  static final _rx = Guid('6e400002-b5a3-f393-e0a9-e50e24dcca9e');

  @override
  Future<bool> discoverServices(BmDiscoverServicesRequest request) async {
    discovered.add(_name(request.remoteId));
    Timer(const Duration(milliseconds: 10), () {
      _services.add(BmDiscoverServicesResult(
        remoteId: request.remoteId,
        services: [
          if (!noServices.contains(_name(request.remoteId)))
          BmBluetoothService(
            remoteId: request.remoteId,
            primaryServiceUuid: null,
            serviceUuid: _uart,
            characteristics: [
              BmBluetoothCharacteristic(
                remoteId: request.remoteId,
                primaryServiceUuid: null,
                serviceUuid: _uart,
                characteristicUuid: _rx,
                instanceId: 0,
                descriptors: const [],
                properties: BmCharacteristicProperties(
                  broadcast: false,
                  read: false,
                  writeWithoutResponse: false,
                  write: true,
                  notify: false,
                  indicate: false,
                  authenticatedSignedWrites: false,
                  extendedProperties: false,
                  notifyEncryptionRequired: false,
                  indicateEncryptionRequired: false,
                ),
              ),
            ],
          ),
        ],
        success: true,
        errorCode: 0,
        errorString: '',
      ));
    });
    return true;
  }

  // Records the command and answers "written" (a write with response).
  @override
  Future<bool> writeCharacteristic(BmWriteCharacteristicRequest request) async {
    writes.add((_name(request.remoteId), utf8.decode(request.value)));
    Timer(const Duration(milliseconds: 5), () {
      _written.add(BmCharacteristicData(
        remoteId: request.remoteId,
        primaryServiceUuid: request.primaryServiceUuid,
        serviceUuid: request.serviceUuid,
        characteristicUuid: request.characteristicUuid,
        instanceId: request.instanceId,
        value: request.value,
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
  // As main.dart: an open request to one device never holds the others.
  FlutterBluePlus.setOperationQueueMode(OperationQueueMode.perDevice);
  late BluetoothManager manager;
  const all = ['BlueBoxer', 'RedBoxer', 'BoxerServer'];

  setUp(() {
    ble.plan.clear();
    ble.connects.clear();
    ble.discovered.clear();
    ble.connectsWhileScanning.clear();
    ble.writes.clear();
    ble.systemNames.clear();
    ble.autoConnects.clear();
    ble.cancelled.clear();
    ble.noServices.clear();
    SharedPreferences.setMockInitialValues({}); // BoxerServer on (default)
    manager = BluetoothManager();
  });

  tearDown(() async {
    if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
    await manager.disconnectAllDevices();
    // An open BoxerServer request is withdrawn within a second.
    for (var i = 0; i < 60 && ble._pending.isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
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

  test('No scan asks for location: Android 12+ would refuse it', () async {
    // The manifest declares ACCESS_FINE_LOCATION only up to Android 11.
    ble.scans.clear();
    await manager.startScan(timeout: const Duration(milliseconds: 100));
    await manager.connectToDeviceByName('BlueBoxer');
    await manager.disconnectAllDevices();
    await manager.connectAllBoxerDevices();

    expect(ble.scans, hasLength(3));
    expect(ble.scans.map((s) => s.androidUsesFineLocation),
        everyElement(isFalse));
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

  group('iPhone renames the BoxerServer to "Arduino" once connected', () {
    test('It reconnects by itself after a power cut in a match', () async {
      await manager.connectAllBoxerDevices();
      manager.setMatchInProgress(true);
      addTearDown(() => manager.setMatchInProgress(false));
      ble.rename('BoxerServer', 'Arduino');
      await pumpEventQueue();
      ble.connects.clear();

      ble.drop('BoxerServer');
      await pumpEventQueue();
      expect(manager.isDeviceConnected('BoxerServer'), isFalse);
      await Future.delayed(const Duration(milliseconds: 1500));

      expect(ble.connects, ['BoxerServer']);
      expect(manager.isDeviceConnected('BoxerServer'), isTrue);
    });

    test('Connect all still finds it', () async {
      ble.systemNames['BoxerServer'] = 'Arduino';

      await manager.connectAllBoxerDevices();

      expect(manager.isDeviceConnected('BoxerServer'), isTrue);
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('Its own card still finds it, listed as BoxerServer', () async {
      ble.systemNames['BoxerServer'] = 'Arduino';

      await manager.startScan(timeout: const Duration(milliseconds: 100));
      expect(manager.availableDevices, contains('BoxerServer'));
      expect(manager.availableDevices, isNot(contains('Arduino')));
      await manager.connectToDeviceByName('BoxerServer');

      expect(manager.isDeviceConnected('BoxerServer'), isTrue);
    });
  });

  // 26/12/2026, Honor: the app cancelled its connect to the BoxerServer every
  // 5 s, once at the very moment the board answered. The phone kept a link
  // nobody owned and did not link the board again until its Bluetooth was
  // turned off and on.
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    group('BoxerServer away in a match, ${platform.name}', () {
      const away = Duration(milliseconds: 8000); // past the old 5 s limit

      Future<bool> connected(String name, {int seconds = 5}) async {
        for (var i = 0; i < seconds * 20; i++) {
          if (manager.isDeviceConnected(name)) return true;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        return false;
      }

      setUp(() async {
        debugDefaultTargetPlatformOverride = platform;
        await manager.connectAllBoxerDevices();
        manager.setMatchInProgress(true);
        ble.connects.clear();
      });
      tearDown(() {
        manager.setMatchInProgress(false);
        debugDefaultTargetPlatformOverride = null;
      });

      test('One request stays open, never cancelled, until it is back',
          () async {
        ble.plan['BoxerServer'] = [Answer.timeout];
        ble.drop('BoxerServer');
        await Future<void>.delayed(away);

        expect(ble.connects, ['BoxerServer']);
        expect(ble.cancelled, isEmpty);
        expect(ble.autoConnects,
            platform == TargetPlatform.android ? ['BoxerServer'] : isEmpty);

        ble.comeBack('BoxerServer');
        expect(await connected('BoxerServer'), isTrue);

        // A second power cut in the same match. On Android the request of the
        // first time may still be in force and is replaced: two answers.
        ble.plan['BoxerServer'] = [Answer.timeout, Answer.timeout];
        ble.drop('BoxerServer');
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(manager.isDeviceConnected('BoxerServer'), isFalse);
        ble.comeBack('BoxerServer');
        expect(await connected('BoxerServer'), isTrue);
      }, timeout: const Timeout(Duration(seconds: 40)));

      test('RedBoxer reconnects at once meanwhile', () async {
        ble.plan['BoxerServer'] = [Answer.timeout];
        ble.drop('BoxerServer');
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        ble.drop('RedBoxer');
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(manager.isDeviceConnected('RedBoxer'), isTrue);
        expect(manager.isDeviceConnected('BoxerServer'), isFalse);
      });

      test('Its own card tapped meanwhile does not cancel the request',
          () async {
        ble.plan['BoxerServer'] = [Answer.timeout];
        ble.drop('BoxerServer');
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        final tap = manager.connectToDeviceByName('BoxerServer');
        await Future<void>.delayed(const Duration(seconds: 6));
        ble.comeBack('BoxerServer');
        await tap;
        expect(await connected('BoxerServer'), isTrue);
        expect(ble.cancelled, isEmpty);
      }, timeout: const Timeout(Duration(seconds: 40)));

      test('Connect all at the moment it drops: all three connect', () async {
        // The tapped connect waits behind BlueBoxer (5 s) when the BoxerServer
        // is due for its own reconnect.
        ble.plan['BlueBoxer'] = [Answer.timeout];
        ble.drop('BlueBoxer');
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        ble.drop('BoxerServer');
        await manager.connectAllBoxerDevices();
        for (final n in all) {
          expect(await connected(n, seconds: 8), isTrue, reason: n);
        }
      }, timeout: const Timeout(Duration(seconds: 50)));

      test('Turned off in Settings: the request is withdrawn', () async {
        ble.plan['BoxerServer'] = [Answer.timeout];
        ble.drop('BoxerServer');
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(ble.connects, ['BoxerServer']);
        await manager.setBoxerServerEnabled(false);
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        expect(ble.cancelled, ['BoxerServer']);
        ble.comeBack('BoxerServer');
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(manager.isDeviceConnected('BoxerServer'), isFalse);
        expect(ble.connects, ['BoxerServer']);
      });

      test('Request refused by the phone: asked again', () async {
        ble.plan['BoxerServer'] = [Answer.gatt133];
        ble.drop('BoxerServer');
        expect(await Future<bool>.delayed(const Duration(milliseconds: 100),
            () => manager.isDeviceConnected('BoxerServer')), isFalse);
        expect(await connected('BoxerServer'), isTrue);
        expect(ble.connects.length, greaterThan(1));
      });

      test('Back but with no services: dropped and connected again',
          () async {
        ble.noServices.add('BoxerServer');
        ble.drop('BoxerServer');
        await Future<void>.delayed(const Duration(milliseconds: 1600));
        expect(manager.isDeviceConnected('BoxerServer'), isFalse);
        ble.noServices.clear(); // it has finished starting
        expect(await connected('BoxerServer', seconds: 10), isTrue);
        expect(ble.connects.length, greaterThan(1));
      });
    });
  }

  test('A phone where autoConnect never links: a direct request does',
      () async {
    BluetoothManager.autoConnectLimit = const Duration(seconds: 2);
    addTearDown(() =>
        BluetoothManager.autoConnectLimit = const Duration(seconds: 90));
    await manager.connectAllBoxerDevices();
    manager.setMatchInProgress(true);
    ble.plan['BoxerServer'] = [Answer.timeout]; // the autoConnect one
    ble.drop('BoxerServer');
    await Future<void>.delayed(const Duration(seconds: 6));
    expect(manager.isDeviceConnected('BoxerServer'), isTrue);
    expect(ble.autoConnects, ['BoxerServer']);
    manager.setMatchInProgress(false);
  });

  group('Distance in meters switch in Settings (#17)', () {
    test('Starts off (signal word) with nothing stored', () async {
      await pumpEventQueue();
      expect(manager.showDistanceInMeters, isFalse);
    });

    test('Stored on: the Connect screen shows meters', () async {
      SharedPreferences.setMockInitialValues({
        BluetoothManager.showDistanceInMetersKey: true,
      });
      manager = BluetoothManager();
      await pumpEventQueue();
      expect(manager.showDistanceInMeters, isTrue);
    });

    test('On and off again: kept each time, redraws, connections untouched',
        () async {
      await manager.connectAllBoxerDevices();
      final connectsBefore = ble.connects.length;
      var redraws = 0;
      manager.addListener(() => redraws++);
      final prefs = await SharedPreferences.getInstance();

      await manager.setShowDistanceInMeters(true);
      expect(manager.showDistanceInMeters, isTrue);
      expect(prefs.getBool(BluetoothManager.showDistanceInMetersKey), isTrue);

      await manager.setShowDistanceInMeters(false);
      expect(manager.showDistanceInMeters, isFalse);
      expect(prefs.getBool(BluetoothManager.showDistanceInMetersKey), isFalse);

      expect(redraws, greaterThanOrEqualTo(2));
      for (final n in all) {
        expect(manager.isDeviceConnected(n), isTrue, reason: n);
      }
      expect(ble.connects.length, connectsBefore);
    });
  });

  group('BoxerServer turned off in Settings', () {
    test('Connect all leaves it out, and nothing is sent to it', () async {
      SharedPreferences.setMockInitialValues({
        BluetoothManager.boxerServerEnabledKey: false,
      });
      manager = BluetoothManager();

      await manager.connectAllBoxerDevices();
      expect(manager.isDeviceConnected('BlueBoxer'), isTrue);
      expect(manager.isDeviceConnected('RedBoxer'), isTrue);
      expect(manager.isDeviceConnected('BoxerServer'), isFalse);
      expect(manager.boxerServerEnabled, isFalse);

      await manager.sendMessageToAllConnectedDevices(
        '{"RoundStatusCommand":{"Command":1}}',
      );
      expect({for (final (to, _) in ble.writes) to}, {'BlueBoxer', 'RedBoxer'});

      // A single connect by name is refused too.
      await manager.connectToDeviceByName('BoxerServer');
      expect(ble.connects, isNot(contains('BoxerServer')));
      expect(manager.isDeviceConnected('BoxerServer'), isFalse);
    });

    test('Off while connected: it is disconnected and stays so; the sensors '
        'still reconnect', () async {
      await manager.connectAllBoxerDevices();
      expect(manager.isDeviceConnected('BoxerServer'), isTrue);

      await manager.setBoxerServerEnabled(false);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(BluetoothManager.boxerServerEnabledKey), isFalse);
      // The auto reconnect would try after 1 s: wait past it.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(manager.isDeviceConnected('BoxerServer'), isFalse);
      expect(ble.connects.where((n) => n == 'BoxerServer'), hasLength(1));

      // RedBoxer restarts in a match: the phone still connects it again.
      manager.setMatchInProgress(true);
      ble._state(
        DeviceIdentifier(_ids['RedBoxer']!),
        BmConnectionStateEnum.disconnected,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      for (var i = 0; i < 50 && !manager.isDeviceConnected('RedBoxer'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(manager.isDeviceConnected('RedBoxer'), isTrue);
      expect(manager.isDeviceConnected('BoxerServer'), isFalse);
      manager.setMatchInProgress(false);
    });

    test('On again: Connect all connects it', () async {
      SharedPreferences.setMockInitialValues({
        BluetoothManager.boxerServerEnabledKey: false,
      });
      manager = BluetoothManager();
      await manager.setBoxerServerEnabled(true);

      await manager.connectAllBoxerDevices();
      for (final n in all) {
        expect(manager.isDeviceConnected(n), isTrue, reason: n);
      }
    });
  });

  // #33: iOS suspends a quiet app in the background; Android does not.
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    test('Match in the background, quiet, on ${platform.name}', () async {
      final binding = TestWidgetsFlutterBinding.instance;
      final ios = platform == TargetPlatform.iOS;
      List<(String, String)> asked() =>
          ble.writes.where((w) => w.$2.contains('Resend')).toList();
      Future<void> wait(int ms) =>
          Future<void>.delayed(Duration(milliseconds: ms));
      debugDefaultTargetPlatformOverride = platform;
      try {
        await manager.connectAllBoxerDevices();
        manager.setMatchInProgress(true);
        await manager.sendMessageToAllConnectedDevices(
          '{"RoundStatusCommand":{"Command":1}}',
        );
        manager.receiveForTest('BlueBoxer', '{"RoundState":"Started"}');
        manager.receiveForTest(
          'BlueBoxer',
          'Punch Count: 1 Timestamp: 00:00:01 Device: BlueBoxer '
              '| Sensor millivolts: 900',
        );
        await wait(4500);
        expect(asked(), isEmpty, reason: 'on screen');

        binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await wait(1500);
        expect(asked().take(1), [
          if (ios) ('BlueBoxer', '{"Resend":{"From":2}}'),
        ]);

        await manager.sendMessageToAllConnectedDevices(
          '{"RoundStatusCommand":{"Command":2}}',
        );
        final before = asked().length;
        await wait(4500);
        expect(asked().length, before, reason: 'match paused');

        await manager.sendMessageToAllConnectedDevices(
          '{"RoundStatusCommand":{"Command":3}}',
        );
        await wait(1500);
        expect(asked().length > before, ios, reason: 'resumed');

        manager.setMatchInProgress(false);
        final atEnd = asked().length;
        await wait(4500);
        expect(asked().length, atEnd, reason: 'match over');
      } finally {
        manager.setMatchInProgress(false);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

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

  // #25: the Start reaches the two sensors at different moments (0.004 s to
  // 0.43 s apart in the tests of 15/12). Each sensor that says "Started" gets
  // the phone's round time once, so both run on the phone's clock.
  test('After "Started" a sensor gets the phone round time, once (#25)',
      () async {
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 40 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }

    Map<String, dynamic> command(String text) =>
        (jsonDecode(text) as Map<String, dynamic>)['RoundStatusCommand']
            as Map<String, dynamic>;

    await manager.connectAllBoxerDevices();
    manager.setMatchInProgress(true);
    await manager.sendMessageToAllConnectedDevices(
      '{"SensorSettings":{"RoundTime":"60000","BreakTime":"10000"}}',
    );
    // A "Started" before any round (a stray one) asks for nothing.
    ble.writes.clear();
    manager.receiveForTest('RedBoxer', '{"RoundState":"Started"}');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(ble.writes, isEmpty, reason: 'no round yet');

    await manager.sendMessageToAllConnectedDevices(
      '{"RoundStatusCommand":{"Command":1}}',
    );
    final startId = command(ble.writes.last.$2)['Id'];
    ble.writes.clear();

    // Red answers "Started" 300 ms after the Start was sent.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    manager.receiveForTest('RedBoxer', '{"RoundState":"Started"}');
    await until(() => ble.writes.isNotEmpty);
    expect(ble.writes, hasLength(1));
    final (to, text) = ble.writes.single;
    expect(to, 'RedBoxer');
    final sent = command(text);
    expect(sent['Command'], 1);
    expect(sent['Id'], startId, reason: 'the same round: only its clock moves');
    expect(sent['Paused'], isFalse);
    expect(sent['ElapsedMs'], inInclusiveRange(300, 1000));

    // Its answer "Running", a late "Joined" (it brought the time already)
    // and anything from the BoxerServer ask for nothing more.
    ble.writes.clear();
    manager.receiveForTest('RedBoxer', '{"RoundState":"Running","NextPunch":1}');
    manager.receiveForTest('BlueBoxer', '{"RoundState":"Joined"}');
    manager.receiveForTest('BoxerServer', '{"RoundState":"Started"}');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(ble.writes, isEmpty);
    manager.setMatchInProgress(false);
  });

  // #25 (β): the sensor set its clock somewhere between the moment the phone
  // built the round time and its answer "Running". A late answer means the
  // time may be off by that much: it is sent again (at most 3 times).
  group('The round time after "Started" is sent again if answered late', () {
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 40 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }

    int elapsed(String text) =>
        ((jsonDecode(text) as Map<String, dynamic>)['RoundStatusCommand']
                as Map<String, dynamic>)['ElapsedMs']
            as int;

    List<String> toRed() =>
        [for (final (to, text) in ble.writes) if (to == 'RedBoxer') text];

    Future<void> startRound() async {
      await manager.connectAllBoxerDevices();
      manager.setMatchInProgress(true);
      await manager.sendMessageToAllConnectedDevices(
        '{"SensorSettings":{"RoundTime":"60000","BreakTime":"10000"}}',
      );
      await manager.sendMessageToAllConnectedDevices(
        '{"RoundStatusCommand":{"Command":1}}',
      );
      ble.writes.clear();
      manager.receiveForTest('RedBoxer', '{"RoundState":"Started"}');
      await until(() => toRed().length == 1);
    }

    const running = '{"RoundState":"Running","NextPunch":1}';

    test('late answer: again; quick answer: done', () async {
      await startRound();

      await Future<void>.delayed(const Duration(milliseconds: 250));
      manager.receiveForTest('RedBoxer', running); // 250 ms: too late
      await until(() => toRed().length == 2);
      expect(toRed(), hasLength(2));
      expect(elapsed(toRed()[1]) - elapsed(toRed()[0]), greaterThan(240));

      manager.receiveForTest('RedBoxer', running); // at once: set well
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(toRed(), hasLength(2), reason: 'a quick answer ends it');
      manager.setMatchInProgress(false);
    });

    test('at most 3 times, even if every answer is late', () async {
      await startRound();

      for (var i = 0; i < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        manager.receiveForTest('RedBoxer', running);
        await until(() => toRed().length > i + 1);
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(toRed(), hasLength(3));
      manager.setMatchInProgress(false);
    });
  });

  test('Fast punches still show: the table redraws every 300 ms (Ε5)',
      () async {
    manager.setMatchInProgress(true);
    final shown = <int>[]; // punches in the table at each redraw
    manager.addListener(() => shown.add(manager.sensorDataList.length));

    // A punch every 100 ms for 1.2 s, as in a fast burst: a wait for 300 ms
    // of quiet never ends, and the table stayed frozen ~10 s on the phone.
    for (var n = 1; n <= 12; n++) {
      manager.receiveForTest(
        'BlueBoxer',
        'Punch Count: $n Timestamp: 00:01:${(n * 7).toString().padLeft(2, '0')} '
            'Device: BlueBoxer | Sensor millivolts: 900',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(manager.sensorDataList, hasLength(12));
    expect(shown, hasLength(inInclusiveRange(3, 5)),
        reason: 'about one redraw per 300 ms while the punches go on');

    // The last punch shows too, no later than 300 ms after it.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(shown.last, 12);
    manager.setMatchInProgress(false);
  });

  test('A punch that arrives just after End is not counted (#24, choice A)',
      () async {
    await manager.connectAllBoxerDevices();
    manager.setMatchInProgress(true);
    String punch(int n) =>
        'Punch Count: $n Timestamp: 00:00:5$n Device: BlueBoxer | '
        'Sensor millivolts: 900';
    manager.receiveForTest('BlueBoxer', punch(1));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(manager.sensorDataList, hasLength(1));

    // End, as the End button does it: the command leaves for the sensors and
    // the match closes at once, without waiting (start_match_screen.dart).
    ble.writes.clear();
    const end = '{"RoundStatusCommand":{"Command":5}}';
    unawaited(manager.sendMessageToAllConnectedDevices(end));
    manager.setMatchInProgress(false);

    // The punch the sensor still held for its peak (timed before End) is
    // sent at End and reaches the phone ~30 ms later.
    await Future<void>.delayed(const Duration(milliseconds: 30));
    manager.receiveForTest('BlueBoxer', punch(2));
    await Future<void>.delayed(const Duration(milliseconds: 500));

    expect(manager.sensorDataList, hasLength(1),
        reason: 'after End nothing counts, even a punch timed before it');
    expect(
      [for (final (to, what) in ble.writes) if (to == 'BoxerServer') what],
      [end],
      reason: 'the BoxerServer gets the End command and no late punch',
    );
  });

  group('Other Bluetooth devices (Settings, #27)', () {
    const other = 'OtherPhone';
    Future<void> waitUntil(bool Function() done) async {
      for (var i = 0; i < 50 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }

    test('Off (default): another device is not connected', () async {
      expect(manager.otherDevicesAllowed, isFalse);

      await manager.connectToDeviceByName(other);

      expect(ble.connects, isNot(contains(other)));
      expect(manager.isDeviceConnected(other), isFalse);
    });

    test('On: it connects, but gets no commands, sends no data and is not '
        'reconnected; Connect all leaves it out', () async {
      await manager.setOtherDevicesAllowed(true);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(BluetoothManager.otherDevicesAllowedKey), isTrue);

      await manager.connectAllBoxerDevices();
      expect(ble.connects, isNot(contains(other)));

      await manager.connectToDeviceByName(other);
      expect(manager.isDeviceConnected(other), isTrue);
      expect(ble.discovered, isNot(contains(other))); // no data from it

      await manager.sendMessageToAllConnectedDevices(
        '{"RoundStatusCommand":{"Command":1}}',
      );
      expect({for (final (to, _) in ble.writes) to}, {...all});

      expect(manager.connectedDevicesCount.value, 3); // the Boxer devices only

      // It drops by itself: the phone does not connect it again, even with
      // the app on screen (where a sensor would be reconnected).
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() =>
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused));
      ble._state(
        DeviceIdentifier(_ids[other]!),
        BmConnectionStateEnum.disconnected,
      );
      // The auto reconnect would try after 1 s: wait past it.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(manager.isDeviceConnected(other), isFalse);
      expect(ble.connects.where((n) => n == other), hasLength(1));
    });

    test('Start Match disconnects it, none connects during the match, and the '
        'sensors still reconnect', () async {
      await manager.setOtherDevicesAllowed(true);
      await manager.connectAllBoxerDevices();
      await manager.connectToDeviceByName(other);
      expect(manager.isDeviceConnected(other), isTrue);

      manager.setMatchInProgress(true);
      await waitUntil(() => !manager.isDeviceConnected(other));
      expect(manager.isDeviceConnected(other), isFalse);
      for (final n in all) {
        expect(manager.isDeviceConnected(n), isTrue, reason: n);
      }

      await manager.connectToDeviceByName(other);
      expect(manager.isDeviceConnected(other), isFalse);
      expect(ble.connects.where((n) => n == other), hasLength(1));

      // RedBoxer restarts in the match: the phone still connects it again.
      ble._state(
        DeviceIdentifier(_ids['RedBoxer']!),
        BmConnectionStateEnum.disconnected,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await waitUntil(() => manager.isDeviceConnected('RedBoxer'));
      expect(manager.isDeviceConnected('RedBoxer'), isTrue);
      manager.setMatchInProgress(false);
    });

    test('A match that starts while it is connecting: it is dropped',
        () async {
      await manager.setOtherDevicesAllowed(true);
      final connecting = manager.connectToDeviceByName(other);
      // The fake answers 30 ms after the connect request: start the match
      // in between.
      while (!ble.connects.contains(other)) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      manager.setMatchInProgress(true); // before the device answers

      await connecting;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(manager.isDeviceConnected(other), isFalse);
      manager.setMatchInProgress(false);
    });

    test('Turned off while connected: it is disconnected', () async {
      await manager.setOtherDevicesAllowed(true);
      await manager.connectToDeviceByName(other);
      expect(manager.isDeviceConnected(other), isTrue);

      await manager.setOtherDevicesAllowed(false);

      expect(manager.isDeviceConnected(other), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(BluetoothManager.otherDevicesAllowedKey), isFalse);
    });
  });

  test('Commands go only to the Nordic UART RX, when the device has it', () {
    const rx = '6E400002-B5A3-F393-E0A9-E50E24DCCA9E';
    const clientFeatures = '00002b29-0000-1000-8000-00805f9b34fb';
    String id(String uuid) => uuid;

    expect(commandTargets([clientFeatures, rx], id), [rx]); // a sensor
    expect(commandTargets([clientFeatures], id), isEmpty); // no RX: none (#27)
  });
}
