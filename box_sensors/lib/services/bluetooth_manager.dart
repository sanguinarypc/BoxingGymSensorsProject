// lib/services/bluetooth_manager.dart
import 'dart:async'; // Required for asynchronous operations like Timers and Streams.
import 'dart:convert'; // Required for encoding and decoding data, e.g., UTF-8 and JSON.
import 'dart:io'
    show
        File,
        Platform; // Used to check the current operating system platform (e.g., Android, iOS).
import 'dart:math'; // Provides mathematical functions like pow (for power).

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kDebugMode, visibleForTesting;
import 'package:flutter/widgets.dart'; // For WidgetsBinding and AppLifecycleState
import 'package:flutter_blue_plus/flutter_blue_plus.dart'; // Main library for Bluetooth Low Energy (BLE) interactions.
import 'package:box_sensors/state/timer_state.dart'; // Custom class for managing timer states within the application.
import 'package:box_sensors/services/database_helper.dart'; // Custom class for SQLite database operations.
import 'package:sentry_flutter/sentry_flutter.dart'; // Sentry SDK for error reporting and performance monitoring.
import 'package:box_sensors/utils/device_config.dart';
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/models/sensor_data.dart';
import 'package:box_sensors/services/data_distribution_service.dart';
import 'package:box_sensors/services/match_keep_awake.dart';
import 'package:box_sensors/services/round_sync.dart';
import 'package:box_sensors/services/boxer_server_punch_queue.dart';
import 'package:box_sensors/services/rssi_signal_level.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

void _captureSentryException(Object error, {StackTrace? stackTrace}) {
  if (!Sentry.isEnabled) return;
  Sentry.captureException(error, stackTrace: stackTrace);
}

/// Where commands are written: only the Nordic UART RX characteristic of the
/// sensors and the BoxerServer; a device without it gets no commands (#27).
/// The other writable one on the sensors (2B29, GATT Client Supported
/// Features) is not for commands, and writing there first delays the
/// command by a write round trip (#19).
@visibleForTesting
List<T> commandTargets<T>(List<T> writable, String Function(T) uuid128) => [
  for (final c in writable)
    if (uuid128(c).toLowerCase() == '6e400002-b5a3-f393-e0a9-e50e24dcca9e') c,
];

// Manages all Bluetooth-related operations, including scanning, connecting,
// data transmission, and state management for connected devices.
// It uses ChangeNotifier to notify UI elements of state changes.
class BluetoothManager with ChangeNotifier {
  // Reference to the TimerState, used to interact with match and round timing logic.
  TimerState? _timerState;

  // Debounce timer to limit the frequency of UI updates, preventing performance issues from rapid notifications.
  Timer? _notifyDebounce; // ← debounce for ALL UI updates
  // Stores the ID of the currently active round. Null if no round is active.
  int? _currentRoundId;
  // Stores the relative round number (e.g. 1, 2, 3) for display.
  int _currentRoundNumber = 1;
  // Stores the ID of the currently active match. Null if no match is active.
  int? _currentMatchId;
  // Flag indicating whether a service discovery process is currently underway.
  final Set<String> _discoveringServices = {}; // Devices being discovered.
  // Flag to check if the BluetoothManager instance has been disposed, to prevent operations on a disposed object.
  bool _disposed = false; // For safety checks.
  // Flag to control whether the manager should automatically attempt to reconnect to a device if it disconnects.
  bool _shouldAutoReconnect = false; // To disable auto reconnect
  /// When true, we’ve already stopped scanning early.
  // Flag indicating that a multi-device scan was stopped prematurely (e.g., all target devices found).
  bool _didStopScan = false;

  // Broadcast stream controller for device disconnection events, emitting the name of the disconnected device.
  final StreamController<String?> _disconnectionStreamController =
      StreamController<String?>.broadcast();

  // Bluetooth properties.
  // Holds the specific BluetoothCharacteristic that can be written to for sending data to a connected device.
  BluetoothCharacteristic? writableCharacteristic;
  // Stores values read from device characteristics, keyed by their GUID. (Currently not extensively used).
  Map<Guid, String> readValues = {};
  // A set to store unique message strings, potentially for duplicate filtering. (Currently not extensively used).
  Set<String> uniqueMessages = {};
  // A list of SensorData objects.
  List<SensorData> sensorDataList = [];

  // Device connection maps.
  // Tracks the connection status (true for connected, false for disconnected) for specific named devices.
  Map<String, bool> connectedDevices = {
    DeviceConfig.blueBoxer: false,
    DeviceConfig.redBoxer: false,
    DeviceConfig.boxerServer: false,
  };
  // Maps device names to their corresponding BluetoothDevice objects when connected. Null if not connected.
  Map<String, BluetoothDevice?> connectedBluetoothDevices = {
    DeviceConfig.blueBoxer: null,
    DeviceConfig.redBoxer: null,
    DeviceConfig.boxerServer: null,
  };

  // ValueNotifiers for connection states.
  // Provides ValueNotifier<bool> for each device, allowing widgets to reactively update based on connection status changes.
  final Map<String, ValueNotifier<bool>> _deviceConnectionNotifiers = {
    DeviceConfig.blueBoxer: ValueNotifier<bool>(false),
    DeviceConfig.redBoxer: ValueNotifier<bool>(false),
    DeviceConfig.boxerServer: ValueNotifier<bool>(false),
  };

  // Overall connected devices count.
  // A ValueNotifier that holds the current count of connected devices.
  final ValueNotifier<int> _connectedDevicesCount = ValueNotifier<int>(0);

  // Notification subscriptions.
  // Stores active StreamSubscription objects for characteristic notifications, keyed by a unique device-characteristic identifier.
  final Map<String, StreamSubscription<List<int>>> _notificationSubscriptions =
      {};

  // Scan state and results.
  // List of discovered Bluetooth device names during a scan.
  List<String> availableDevices = [];
  // Flag indicating if a Bluetooth scan is currently active.
  bool isScanning = false;
  // Maps device names to their last known RSSI (Received Signal Strength Indicator) values.
  Map<String, int> rssiValues = {}; // For current RSSI values.
  // The same readings, smoothed into Strong / Good / Weak (#17).
  final RssiSignalLevels signalLevels = RssiSignalLevels();

  // Database helper.
  // Instance of DatabaseHelper to interact with the local SQLite database.
  // Database helper.
  // Instance of DatabaseHelper to interact with the local SQLite database.
  final DatabaseHelper dbHelper = DatabaseHelper();
  late final DataDistributionService _distributor;

  BluetoothManager() {
    _distributor = DataDistributionService(dbHelper);
    // One redraw once the Settings switches are read.
    Future.wait([
      _boxerServerSettingLoaded,
      _otherDevicesSettingLoaded,
      _distanceSettingLoaded,
    ]).then((_) => _safeNotifyListeners());
  }

  // BoxerServer on/off (Settings). Off: it is never connected, so nothing is
  // sent to it (every send needs a connection) and the phone's Bluetooth
  // serves only the two sensors. Kept in SharedPreferences, not the database.
  static const boxerServerEnabledKey = 'boxerServerEnabled';
  bool _boxerServerEnabled = true;
  bool get boxerServerEnabled => _boxerServerEnabled;
  late final Future<void> _boxerServerSettingLoaded = SharedPreferences
      .getInstance()
      .then((p) => _boxerServerEnabled = p.getBool(boxerServerEnabledKey) ?? true)
      .catchError((Object e) {
        debugPrint("BoxerServer setting not read, kept on: $e");
        return true;
      });

  /// Turns the BoxerServer on or off; off also disconnects it now.
  Future<void> setBoxerServerEnabled(bool enabled) async {
    await _boxerServerSettingLoaded;
    _boxerServerEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(boxerServerEnabledKey, enabled);
    debugPrint("BoxerServer ${enabled ? 'enabled' : 'disabled'} (Settings).");
    if (!enabled && connectedBluetoothDevices[DeviceConfig.boxerServer] != null) {
      // handleDisconnectDevice turns auto-reconnect off for every device;
      // Blue and Red must keep it.
      final autoReconnect = _shouldAutoReconnect;
      await handleDisconnectDevice(DeviceConfig.boxerServer);
      _shouldAutoReconnect = autoReconnect;
    }
    _safeNotifyListeners();
  }

  // Connect screen: the old distance in meters, or Strong / Good / Weak (#17,
  // Settings). Kept in SharedPreferences, not the database.
  static const showDistanceInMetersKey = 'showDistanceInMeters';
  bool _showDistanceInMeters = RssiSignalLevels.showDistanceInMetersByDefault;
  bool get showDistanceInMeters => _showDistanceInMeters;
  late final Future<void> _distanceSettingLoaded = SharedPreferences
      .getInstance()
      .then(
        (p) => _showDistanceInMeters =
            p.getBool(showDistanceInMetersKey) ??
            RssiSignalLevels.showDistanceInMetersByDefault,
      )
      .catchError((Object e) {
        debugPrint("Distance setting not read, kept default: $e");
        return RssiSignalLevels.showDistanceInMetersByDefault;
      });

  /// Shows the old distance in meters (true) or the signal word (false).
  Future<void> setShowDistanceInMeters(bool show) async {
    await _distanceSettingLoaded;
    _showDistanceInMeters = show;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showDistanceInMetersKey, show);
    debugPrint("Connect screen shows ${show ? 'distance' : 'signal word'} (Settings).");
    _safeNotifyListeners();
  }

  /// BlueBoxer, RedBoxer or BoxerServer; any other device is "other" (#27).
  static bool isBoxerDevice(String deviceKey) =>
      DeviceConfig.allDevices.contains(deviceKey);

  // Other Bluetooth devices on/off (Settings, #27). Off (default): only the
  // three Boxer devices connect. On: others connect too, for testing; they
  // get no commands, send no data, are not reconnected, and are disconnected
  // when a match starts. Kept in SharedPreferences, not the database.
  static const otherDevicesAllowedKey = 'otherDevicesAllowed';
  bool _otherDevicesAllowed = false;
  bool get otherDevicesAllowed => _otherDevicesAllowed;
  late final Future<void> _otherDevicesSettingLoaded = SharedPreferences
      .getInstance()
      .then(
        (p) => _otherDevicesAllowed = p.getBool(otherDevicesAllowedKey) ?? false,
      )
      .catchError((Object e) {
        debugPrint("Other devices setting not read, kept off: $e");
        return false;
      });

  /// Allows other Bluetooth devices or not; off also disconnects them now.
  Future<void> setOtherDevicesAllowed(bool allowed) async {
    await _otherDevicesSettingLoaded;
    _otherDevicesAllowed = allowed;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(otherDevicesAllowedKey, allowed);
    debugPrint("Other devices ${allowed ? 'allowed' : 'not allowed'} (Settings).");
    _safeNotifyListeners();
    if (!allowed) await _disconnectOtherDevices();
  }

  // Disconnects every connected device that is not a Boxer device (#27).
  Future<void> _disconnectOtherDevices() async {
    for (final key in [...connectedBluetoothDevices.keys]) {
      if (!isBoxerDevice(key) && connectedBluetoothDevices[key] != null) {
        debugPrint("Disconnecting other device $key.");
        await handleDisconnectDevice(key);
      }
    }
  }

  // Getters.
  // Provides read-only access to the current round ID.
  int? get currentRoundId => _currentRoundId;
  // Provides read-only access to the current match ID.
  int? get currentMatchId => _currentMatchId;
  // Provides read-only access to the stream of device disconnection events.
  Stream<String?> get disconnectionStream =>
      _disconnectionStreamController.stream;
  // Getter for the connection status of 'BlueBoxer'.
  bool get isConnectedDevice1 =>
      connectedDevices[DeviceConfig.blueBoxer] ?? false;
  // Getter for the connection status of 'RedBoxer'.
  bool get isConnectedDevice2 =>
      connectedDevices[DeviceConfig.redBoxer] ?? false;
  // Getter for the connection status of 'BoxerServer'.
  bool get isConnectedDevice3 =>
      connectedDevices[DeviceConfig.boxerServer] ?? false;
  // Getter for the map of device connection ValueNotifiers.
  Map<String, ValueNotifier<bool>> get deviceConnectionNotifiers =>
      _deviceConnectionNotifiers;
  // Getter for the ValueNotifier representing the count of connected devices.
  ValueNotifier<int> get connectedDevicesCount => _connectedDevicesCount;

  // Regular expressions.
  // Regex to extract device name (e.g., "BlueBoxer") from a message string.
  static final RegExp _deviceRegex = RegExp(r'Device:\s*(\S+)');
  // Regex to extract punch count (e.g., "123" or "1:23") from a message string.
  static final RegExp _punchCountRegex = RegExp(r'Punch Count:\s*([\d:]+)');
  // Regex to extract timestamp (e.g., "10:30:05") from a message string.
  static final RegExp _timestampRegex = RegExp(r'Timestamp:\s*([\d:]+)');
  // Regex to extract sensor value in millivolts (e.g., "500") from a message string.
  static final RegExp _sensorValueRegex = RegExp(r'Sensor millivolts:\s*(\d+)');

  // Generic helper function to extract a value from a string using a provided RegExp.
  // Returns the first captured group if a match is found, otherwise null.
  String? _extractValue(String message, RegExp regex) {
    final match = regex.firstMatch(message);
    return match?.group(1);
  }

  // Extracts the device name from a message string using _deviceRegex. Defaults to "UnknownDevice".
  String _extractDevice(String message) =>
      _extractValue(message, _deviceRegex) ?? "UnknownDevice";
  // Extracts the punch count from a message string using _punchCountRegex.
  String? _extractPunchCount(String message) =>
      _extractValue(message, _punchCountRegex);
  // Extracts the timestamp from a message string using _timestampRegex.
  String? _extractTimestamp(String message) =>
      _extractValue(message, _timestampRegex);
  // Extracts the sensor value from a message string using _sensorValueRegex.
  String? _extractSensorValue(String message) =>
      _extractValue(message, _sensorValueRegex);

  /// Clears the internal table data. In bluetooth_manager.dart
  // Clears all SensorData, effectively resetting the displayed message table.
  void clearTable() {
    sensorDataList.clear(); // Empties the list of SensorData objects.
    _safeNotifyListeners(); // Notifies listeners of the change.
  }

  /// Returns a unique key for a device.
  // Generates a consistent key for a BluetoothDevice, preferring its platform name
  // but falling back to remoteId if the name is empty or "unknown".
  String getDeviceKey(BluetoothDevice device) {
    // A Boxer device goes by the name it advertises: once connected, an iPhone
    // replaces the platform name with the one stored in the board, which is
    // "Arduino" for the BoxerServer.
    final advName = device.advName.trim();
    if (isBoxerDevice(advName)) return advName;
    final platformName = device.platformName
        .trim(); // Gets and trims the advertised name.
    if (platformName.isEmpty || platformName.toLowerCase() == 'unknown') {
      // If name is unreliable.
      return device.remoteId.toString(); // Use the unique remote ID.
    }
    return platformName; // Use the platform name.
  }

  /// Sets the TimerState.
  // Allows injecting a TimerState instance for coordination.
  void setTimerState(TimerState timerState) {
    debugPrint('setTimerState(...) called with timerState=$timerState');
    _timerState = timerState;
  }

  /// Sets current round ID.
  // Updates the manager's record of the current round ID.
  void setCurrentRoundId(int roundId) {
    _currentRoundId = roundId;
    _safeNotifyListeners(); // Notifies UI listeners about the change.
  }

  /// Sets current round number (1, 2, 3...).
  void setCurrentRoundNumber(int number) {
    _currentRoundNumber = number;
    _safeNotifyListeners();
  }

  /// Sets current match ID.
  // Updates the manager's record of the current match ID.
  void setCurrentMatchId(int? matchId) {
    _currentMatchId = matchId;
    _safeNotifyListeners(); // Notifies UI listeners about the change.
  }

  /// Controls auto reconnect.
  // Enables or disables the automatic reconnection feature.
  void setAutoReconnect(bool value) {
    _shouldAutoReconnect = value;
  }

  /// Updates the overall connected devices count.
  // Recalculates and updates the count of currently connected devices.
  void _updateConnectedDevicesCount() {
    // Only the Boxer devices: Connect all is for them (#27).
    int count = connectedDevices.entries
        .where((e) => e.value && isBoxerDevice(e.key))
        .length; // Counts the connected Boxer devices.
    _connectedDevicesCount.value = count; // Updates the ValueNotifier.
  }

  // Checks if a device with the given name is currently connected.
  bool isDeviceConnected(String deviceName) =>
      connectedDevices[deviceName] ??
      false; // Returns true if connected, false otherwise or if name not found.

  /// A sensor that is connected during a running round but is not counting
  /// yet: it missed the start or came back, and has not answered "Started"
  /// or "Joined". Shown orange, not green (#21).
  bool isDeviceJoining(String deviceName) =>
      deviceName != DeviceConfig.boxerServer &&
      _matchInProgress &&
      isDeviceConnected(deviceName) &&
      _roundSync.canJoin &&
      (!_startedThisRound.contains(deviceName) ||
          _droppedSinceStarted.contains(deviceName));

  /// Safely notifies listeners.
  // Calls notifyListeners() only if the manager instance has not been disposed.
  void _safeNotifyListeners() {
    if (!_disposed) notifyListeners();
  }

  /// At most one rebuild every 300 ms. A call while one is pending does not
  /// restart the wait (that froze the punch table ~10 s in fast bursts, Ε5):
  /// the pending rebuild shows this change too.
  void _scheduleUIUpdate() {
    if (_notifyDebounce != null) return;
    _notifyDebounce = Timer(const Duration(milliseconds: 300), () {
      // Sets a new timer.
      _notifyDebounce = null; // Clears the timer reference.
      _safeNotifyListeners(); // Notifies listeners after the delay.
    });
  }

  // Initiates a Bluetooth scan for nearby BLE devices.
  Future<void> startScan({
    Duration? timeout, // Optional duration for how long the scan should run.
    String filterKeyword =
        'Boxer', // Optional keyword to filter devices by name.
  }) async {
    if (isScanning) {
      // If a scan is already in progress.
      debugPrint("Scan already in progress");
      return; // Do not start a new scan.
    }

    if (DeviceConfig.isIntegrationTest) {
      debugPrint("🚧 INTEGRATION_TEST: Skipping Bluetooth Scan.");
      return;
    }

    isScanning = true; // Set scanning state to true.
    availableDevices.clear(); // Clear previously found devices.
    rssiValues.clear(); // Clear previous RSSI values.
    signalLevels.clear();
    _safeNotifyListeners(); // Notify UI about the start of scanning (initial update).

    try {
      // Ensure Bluetooth adapter is turned on before starting scan.
      await FlutterBluePlus.adapterState
          .where((state) => state == BluetoothAdapterState.on)
          .first; // Waits for the first 'on' state.

      // Listen to the stream of scan results.
      final subscription = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          // Process each scan result.
          final device = r.device;
          // Determine device display name (platform name or remote ID if name is empty).
          final displayName = getDeviceKey(device);

          // Apply name filter if a keyword is provided.
          if (filterKeyword.isNotEmpty &&
              !displayName.toLowerCase().contains(
                filterKeyword.toLowerCase(),
              )) {
            continue; // Skip this device if it doesn't match the filter.
          }
          // Add unique devices to the availableDevices list.
          if (!availableDevices.contains(displayName)) {
            availableDevices.add(displayName);
            debugPrint(
              "Discovered device: $displayName added to availableDevices",
            );
          }
          rssiValues[displayName] =
              r.rssi; // Store the RSSI value for the discovered device.
          signalLevels.add(displayName, r.rssi);
        }
        // Debounced UI update instead of immediate notifyListeners()
        _scheduleUIUpdate(); // Schedule a UI update to reflect new devices/RSSI values.
      });

      // Automatically cancel the scan result subscription when the scan completes.
      FlutterBluePlus.cancelWhenScanComplete(subscription);

      // Start the BLE scan.
      await FlutterBluePlus.startScan(
        timeout:
            timeout ??
            const Duration(
              seconds: 4,
            ), // Use provided timeout or default to 4 seconds.
        androidScanMode: AndroidScanMode
            .lowLatency, // Use low latency scan mode on Android for faster discovery.
      );
      // Wait until the scan is no longer active.
      await FlutterBluePlus.isScanning.where((val) => val == false).first;
      debugPrint("Scan finished");
    } catch (e) {
      // Catch any errors during the scan process.
      debugPrint("Error scanning for devices: $e");
      _captureSentryException(e); // Report error to Sentry.
    } finally {
      // This block executes regardless of errors.
      isScanning = false; // Ensure scanning state is reset.
      _safeNotifyListeners(); // Notify UI about the end of scanning (final update).
    }
  }

  /// Mimics a scanForDevices call.
  // A convenience method to start a scan with a default 4-second timeout.
  Future<void> scanForDevices() async {
    await startScan(timeout: const Duration(seconds: 4));
  }

  /// Calculate distance from RSSI using log-distance path loss model.
  // Estimates the distance to a BLE device based on its RSSI.
  // txPower: The transmitter power level at 1 meter (calibrated value).
  // n: The path loss exponent (environment dependent, 2.0 for free space).
  double calculateDistance(int rssi, {int txPower = -59, double n = 2.0}) {
    return pow(10, ((txPower - rssi) / (10 * n))).toDouble();
  }

  /// Update the RSSI for connected devices.
  // Periodically reads and updates the RSSI values for all currently connected devices.
  Future<void> updateRSSIForConnectedDevices() async {
    // Create a set of device names from connected devices that are not null.
    final deviceNames = connectedBluetoothDevices.entries
        .where(
          (entry) => entry.value != null,
        ) // Filter for non-null (connected) devices.
        .map((entry) => entry.key) // Get the device names.
        .toSet(); // Convert to a Set to avoid duplicates and for efficient lookup.

    for (final deviceName in deviceNames) {
      // Iterate over the names of connected devices.
      final connectedDevice = connectedBluetoothDevices[deviceName];
      if (connectedDevice != null) {
        // If the device object exists.
        try {
          final rssi = await connectedDevice
              .readRssi(); // Read the current RSSI from the device.
          rssiValues[deviceName] = rssi; // Update the stored RSSI value.
          signalLevels.add(deviceName, rssi);
          debugPrint("Updated RSSI for $deviceName: $rssi");
        } catch (e) {
          // Handle errors during RSSI read.
          debugPrint("Error reading RSSI for $deviceName: $e");
          _captureSentryException(e); // Report error to Sentry.
        }
      }
    }
    _scheduleUIUpdate(); // Schedule a UI update to reflect new RSSI values.
  }

  /// Disconnect all devices.
  // Iterates through all known devices and disconnects them if they are currently connected.
  Future<void> disconnectAllDevices() async {
    // A copy: another device that connects meanwhile adds a key (#27).
    for (final deviceName in [...connectedBluetoothDevices.keys]) {
      // Iterate over all potential device names.
      if (connectedBluetoothDevices[deviceName] != null) {
        // If the device is mapped (implies connected or was recently).
        await handleDisconnectDevice(
          deviceName,
        ); // Call the specific disconnect handler.
      }
    }
    _safeNotifyListeners(); // Notify UI after attempting all disconnections.
  }

  /// Disconnect a device and cancel its notification subscriptions.
  // Handles the disconnection logic for a single specified device.
  Future<void> handleDisconnectDevice(String deviceName) async {
    final BluetoothDevice? device =
        connectedBluetoothDevices[deviceName]; // Get the BluetoothDevice object.
    if (device != null) {
      // Proceed if the device is known.
      // Temporarily disable auto-reconnect for this intentional disconnect;
      // another device's disconnect leaves the sensors' as it is (#27).
      if (isBoxerDevice(deviceName)) setAutoReconnect(false);
      try {
        await device.disconnect(); // Send disconnect command.
        // Wait for the connection state to confirm disconnection.
        await device.connectionState.firstWhere(
          (state) => state == BluetoothConnectionState.disconnected,
          orElse: () => BluetoothConnectionState
              .disconnected, // Fallback if stream ends before emitting 'disconnected'.
        );
      } catch (e, stackTrace) {
        // Handle errors during the disconnect call.
        debugPrint("Error disconnecting $deviceName: $e");
        _captureSentryException(
          e,
          stackTrace: stackTrace,
        ); // Report error to Sentry.
      }
      // Clear the connection and update states.
      connectedBluetoothDevices[deviceName] = null; // Remove device object.
      connectedDevices[deviceName] = false; // Set connection status to false.
      _deviceConnectionNotifiers[deviceName]?.value =
          false; // Update the ValueNotifier.

      // Cancel any notification subscriptions for this device.
      // Identify all notification subscriptions associated with the disconnecting device.
      final keysToRemove = _notificationSubscriptions.keys
          .where(
            (key) => key.startsWith(deviceName),
          ) // Filter by device name prefix.
          .toList();
      for (final key in keysToRemove) {
        // Iterate and cancel each subscription.
        await _notificationSubscriptions[key]?.cancel();
        _notificationSubscriptions.remove(key); // Remove from the map.
        debugPrint("Cancelled notification subscription for $key.");
      }
      _safeNotifyListeners(); // Notify UI of the disconnection.
    }
  }

  /// Connect to a device by name using scan results.
  // Attempts to find a device by its name via scanning and then connect to it.
  Future<void> connectToDeviceByName(String deviceName) async {
    // 1️⃣ Tell the world we’re scanning
    isScanning = true;
    _safeNotifyListeners();

    if (DeviceConfig.isIntegrationTest) {
      debugPrint(
        "🚧 INTEGRATION_TEST: Skipping connectToDeviceByName ($deviceName).",
      );
      isScanning = false;
      _safeNotifyListeners();
      return;
    }

    try {
      // 2️⃣ Wait for the adapter to be powered on
      await FlutterBluePlus.adapterState
          .where(
            (s) => s == BluetoothAdapterState.on,
          ) // Waits for the adapter to be on.
          .first;
      debugPrint("Starting single-device scan for $deviceName (3s)…");

      // 3️⃣ Listen for scan results
      // Subscribe to scan results to find the specific device.
      // Only the first hit counts (scan results repeat), and the connect
      // waits for the scan to stop: Huawei/Honor phones time out a connect
      // made while scanning (flutter_blue_plus README).
      BluetoothDevice? target;
      // Stop a running scan first, or startScan cancels our listener too.
      if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
      final scanSubscription = FlutterBluePlus.scanResults.listen(
        (results) {
          for (var result in results) {
            // The same key as the list: a device with no name is shown
            // by its address (#27).
            if (target == null && getDeviceKey(result.device) == deviceName) {
              // If the target device is found.
              target = result.device;
              debugPrint("Stopping scan for $deviceName early.");
              FlutterBluePlus.stopScan(); // Stop scan as device is found.
              break; // Exit loop.
            }
          }
        },
        onError: (err) => debugPrint("Scan error (single device): $err"),
      ); // Handle errors in the scan stream.
      FlutterBluePlus.cancelWhenScanComplete(scanSubscription);

      // 4️⃣ Kick off the scan
      // Start scan with a short timeout for finding a specific device.
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 3),
        androidScanMode: AndroidScanMode.lowLatency,
      );
      // 5️⃣ Wait for scan to finish
      // Waits for the scan to complete.
      await FlutterBluePlus.isScanning.where((val) => val == false).first;
      debugPrint("Single-device scan for $deviceName ended.");

      final device = target;
      if (device != null) {
        debugPrint("Found $deviceName; connecting…");
        try {
          // connectToDevice reports a failed connect without throwing: check
          // the result, and retry like connectAllBoxerDevices (#18).
          for (var attempt = 1;
              attempt <= 3 && !isDeviceConnected(deviceName);
              attempt++) {
            await connectToDevice(device); // Attempt connection.
          }
          if (isDeviceConnected(deviceName)) {
            _deviceConnectionNotifiers[deviceName]?.value =
                true; // Update connection notifier.
            _safeNotifyListeners();
            debugPrint("Connected to $deviceName successfully.");
          } else {
            debugPrint("Connection attempt for $deviceName did not succeed.");
          }
        } catch (e, st) {
          // Handle connection failure.
          debugPrint("Failed to connect to $deviceName: $e");
          _captureSentryException(e, stackTrace: st); // Report to Sentry.
        }
      }
    } finally {
      // 6️⃣ Always clear the scanning flag, even if we errored
      isScanning = false; // Resets the scanning flag.
      _safeNotifyListeners(); // Notifies listeners.
    }
  }

  // Attempts to connect to all predefined "Boxer" devices.
  Future<void> connectAllBoxerDevices() async {
    isScanning = true;
    _safeNotifyListeners();

    if (DeviceConfig.isIntegrationTest) {
      debugPrint("🚧 INTEGRATION_TEST: Skipping connectAllBoxerDevices.");
      isScanning = false;
      _safeNotifyListeners();
      return;
    }

    _didStopScan = false; // ← reset at the top; flag for early scan stop.
    await _boxerServerSettingLoaded;
    final targetDevices = {
      DeviceConfig.blueBoxer,
      DeviceConfig.redBoxer,
      if (_boxerServerEnabled) DeviceConfig.boxerServer,
    }; // Set of target device names.

    // wait for adapter on…
    await FlutterBluePlus.adapterState
        .where(
          (s) => s == BluetoothAdapterState.on,
        ) // Waits for the Bluetooth adapter to be on.
        .first;

    // Huawei/Honor phones time out a connect made while scanning (see the
    // flutter_blue_plus README, "connecting while scanning"): find the
    // targets first, stop the scan, then connect.
    final found = <String, BluetoothDevice>{};
    Timer? stopTimer;
    // A scan still running (e.g. the Connect screen's own) must stop first:
    // startScan stops it and cancels every cancelWhenScanComplete listener,
    // ours included, so nothing would be found.
    if (FlutterBluePlus.isScanningNow) await FlutterBluePlus.stopScan();
    // Listen to scan results.
    final subscription = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        // Iterate through each scan result.
        final name = getDeviceKey(r.device); // Gets the device name.
        // Skips if the device is not a target device or is already connected.
        if (!targetDevices.contains(name) ||
            isDeviceConnected(name) ||
            _connecting.contains(name) ||
            found.containsKey(name)) {
          continue;
        }

        debugPrint("Queued connect attempt for $name");
        found[name] = r.device;
        // Stop when every missing target is found, or 3 s after the first.
        stopTimer ??= Timer(const Duration(seconds: 3), FlutterBluePlus.stopScan);
        if (targetDevices.every(
          (n) => isDeviceConnected(n) || found.containsKey(n),
        )) {
          FlutterBluePlus.stopScan();
        }
      }
    });
    // Ensures the subscription is cancelled when the scan completes.
    FlutterBluePlus.cancelWhenScanComplete(subscription);

    // Starts the scan with a 15-second timeout.
    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 15));
    // Waits for the scan to complete.
    await FlutterBluePlus.isScanning.where((v) => v == false).first;
    stopTimer?.cancel();
    debugPrint("Multi‑device scan ended or timed out.");

    // The connects themselves still run one at a time (_connectOneAtATime).
    await Future.wait(
      found.entries.map(
        (e) => _connectAndMaybeStop(e.value, e.key, targetDevices),
      ),
    );

    // final summary…
    // Checks which target devices were not connected.
    final notConnected = targetDevices.where((n) => !isDeviceConnected(n));
    debugPrint(
      notConnected.isNotEmpty
          ? "Some devices not connected: $notConnected" // Prints names of devices not connected.
          : "All devices connected successfully!", // Prints success message if all connected.
    );
    isScanning = false; // Resets the scanning flag.
    _safeNotifyListeners(); // Notifies listeners.
  }

  /// Helper that actually does the async connect + stopScan guard
  // Internal helper to connect to a device and stop the scan if all target devices are connected.
  Future<void> _connectAndMaybeStop(
    BluetoothDevice device, // The device to connect to.
    String name, // The name of the device.
    Set<String>
    targetDevices, // The set of all target device names for the current multi-connect operation.
  ) async {
    debugPrint("Attempting to connect to $name…");
    try {
      // Up to 3 tries: a connect sometimes times out, and the scan does not
      // offer the same device again (#18).
      for (var attempt = 1; attempt <= 3; attempt++) {
        await connectToDevice(device); // Calls the main connection logic.
        if (isDeviceConnected(name)) break;
      }
      debugPrint(
        isDeviceConnected(name)
            ? "Connected to $name successfully."
            : "Connection attempt for $name did not succeed.",
      );

      // Checks if all target devices are now connected.
      final allConnected = targetDevices.every(isDeviceConnected);
      if (allConnected && !_didStopScan) {
        // If all are connected and scan hasn't been stopped yet.
        _didStopScan = true; // ← flip your class‐level flag
        debugPrint("All targets connected → stopping scan early.");
        await FlutterBluePlus.stopScan(); // Stops the Bluetooth scan.
      }
    } catch (e, st) {
      // Handles connection errors.
      debugPrint("Failed to connect to $name: $e");
      _captureSentryException(e, stackTrace: st); // Reports error to Sentry.
    }
  }

  // Devices with a reconnect loop running, so a device never gets two.
  final Set<String> _reconnecting = {};

  // Set by TimerState from Start Match until the match ends.
  bool _matchInProgress = false;
  void setMatchInProgress(bool value) {
    _matchInProgress = value;
    if (!value) _roundSync.clear();
    value ? _keepAwake.start() : _keepAwake.stop();
    // No other devices during a match: they are disconnected at its start.
    if (value) unawaited(_disconnectOtherDevices());
  }

  // iPhone only: the match goes on in the background (#33). Only the sensors
  // are asked: the BoxerServer does not answer.
  late final MatchKeepAwake _keepAwake = MatchKeepAwake(
    needed: () {
      final app = WidgetsBinding.instance.lifecycleState;
      return (app == AppLifecycleState.paused ||
              app == AppLifecycleState.hidden) &&
          !_roundSync.isPaused;
    },
    connected: () => const [DeviceConfig.blueBoxer, DeviceConfig.redBoxer]
        .where((name) => connectedBluetoothDevices[name] != null),
    ask: _askForNewPunches,
  );

  // The running round as the phone sent it, for a sensor that rejoins (#19).
  final RoundSync _roundSync = RoundSync();

  /// Reconnects a device that dropped (#6). During a match it keeps trying
  /// every second until the match ends; outside a match it tries 8 times in
  /// about 2 minutes.
  Future<void> _reconnectWithRetries(
    BluetoothDevice device,
    String deviceKey,
  ) async {
    if (!isBoxerDevice(deviceKey)) return; // other devices: never (#27)
    if (!_reconnecting.add(deviceKey)) return;
    const idleDelays = [1, 2, 4, 8, 15, 30, 30, 30]; // seconds
    var attempt = 0;
    final isServer = deviceKey == DeviceConfig.boxerServer;
    try {
      // Android may still hold the request that connected it last time.
      if (isServer) await _releaseLink(device);
      while (true) {
        final inMatch = _matchInProgress;
        if (!inMatch && attempt >= idleDelays.length) {
          debugPrint("Gave up reconnecting to $deviceKey after $attempt attempts.");
          return;
        }
        await Future.delayed(
          Duration(seconds: inMatch ? 1 : idleDelays[attempt]),
        );
        if (_disposed || !_shouldAutoReconnect) return; // user disconnected
        if (connectedBluetoothDevices[deviceKey] != null) return; // back
        if (deviceKey == DeviceConfig.boxerServer && !_boxerServerEnabled) {
          return; // turned off in Settings
        }
        // Outside a match only while the app is on screen, as before.
        if (!inMatch &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          continue;
        }
        // A tapped connect is running: two requests at once block each other.
        if (isServer && _connecting.contains(deviceKey)) continue;
        attempt++;
        debugPrint(
          "Reconnect attempt $attempt to $deviceKey${inMatch ? ' (match)' : ''}...",
        );
        if (isServer) {
          final wait = _boxerServerWait = _waitForBoxerServer(
            device,
            autoConnect: attempt.isOdd,
          );
          try {
            if (!await wait) {
              debugPrint("Stopped waiting for $deviceKey.");
              return;
            }
          } finally {
            _boxerServerWait = null;
          }
          if (!device.isConnected) continue; // not linked: ask again
        }
        await connectToDevice(device);
        if (connectedBluetoothDevices[deviceKey] != null) {
          debugPrint("Reconnected to $deviceKey after $attempt attempt(s).");
          // It missed an End Match while away and may still be counting (#3).
          if (!_matchInProgress && deviceKey != DeviceConfig.boxerServer) {
            await _sendMessageToDevice(
              device,
              deviceKey,
              jsonEncode({
                'RoundStatusCommand': {'Command': 5},
              }),
            );
          } else if (_matchInProgress) {
            // A sensor that missed the round start (it was off or restarted)
            // joins the running round; one already in it keeps its punches
            // (#19). Queued on the device in order: settings, join, resend.
            // The join is built after the settings are sent, so its time is
            // the round's time when it leaves.
            if (deviceKey != DeviceConfig.boxerServer) {
              final settings = _roundSync.joinSettings();
              if (settings != null) {
                await _sendMessageToDevice(device, deviceKey, settings);
              }
              final join = _roundSync.joinCommand(
                nextPunch: (_highestPunch[deviceKey] ?? 0) + 1,
              );
              if (join != null) {
                await _sendMessageToDevice(device, deviceKey, join);
              }
            }
            // Ask for the punches sent while it was away (#6 level 3).
            await _requestResend(deviceKey);
          }
          return;
        }
      }
    } catch (e, stackTrace) {
      debugPrint("Reconnection to $deviceKey failed: $e");
      _captureSentryException(e, stackTrace: stackTrace);
    } finally {
      _reconnecting.remove(deviceKey);
    }
  }

  // The open request for a BoxerServer that is away, if any.
  Future<bool>? _boxerServerWait;

  /// Asks the phone once for the BoxerServer and leaves the request open until
  /// the board is back: it takes 32-37 s to start. A request cancelled every
  /// 5 s can be cancelled just as the board answers; Android then keeps a link
  /// that no app owns and never links the board again until its Bluetooth is
  /// turned off and on (Honor, 26/12/2026).
  /// It is also outside [_connectChain], so the sensors never wait for it.
  /// On Android [autoConnect] is the way meant for a device that comes back,
  /// but some phones refuse it or never link (flutter_blue_plus #921, #1309):
  /// so it takes turns with a direct request, which Android ends after 30 s.
  /// True = linked, or this request ended and another one is due.
  /// False = no longer wanted; outside a match it waits 2 minutes.
  Future<bool> _waitForBoxerServer(
    BluetoothDevice device, {
    required bool autoConnect,
  }) async {
    if (device.isConnected) return true; // the phone linked it by itself
    // The answer: the first change after the current state, "disconnected".
    final answer = device.connectionState.skip(1).first;
    // An iPhone keeps a direct request open for as long as it is asked to.
    final auto =
        autoConnect && defaultTargetPlatform == TargetPlatform.android;
    final request = device.connect(
      license: License.nonprofit,
      autoConnect: auto, // returns at once
      mtu: null, // asked by connectToDevice, once linked
      timeout: const Duration(days: 1),
    );
    final answered = (auto ? request.then((_) => answer) : request)
        .then((_) => true)
        .catchError((Object e) {
          debugPrint("BoxerServer request ended: $e");
          return true;
        });
    var idleSeconds = 0;
    final asked = Stopwatch()..start();
    while (true) {
      final isAnswered = await Future.any([
        answered,
        Future.delayed(const Duration(seconds: 1), () => false),
      ]);
      if (isAnswered) {
        if (!device.isConnected) await _releaseLink(device);
        return true;
      }
      if (_matchInProgress) {
        idleSeconds = 0;
      } else if (WidgetsBinding.instance.lifecycleState ==
          AppLifecycleState.resumed) {
        idleSeconds++;
      }
      if (_disposed ||
          !_shouldAutoReconnect ||
          !_boxerServerEnabled ||
          idleSeconds >= 120) {
        await _releaseLink(device); // withdraw the request
        return false;
      }
      if (auto && asked.elapsed >= autoConnectLimit) {
        await _releaseLink(device);
        return true;
      }
    }
  }

  /// Longer than the BoxerServer needs to start (about 40 s).
  @visibleForTesting
  static Duration autoConnectLimit = const Duration(seconds: 90);

  /// Ends a link or an open connect request; harmless when there is none.
  Future<void> _releaseLink(BluetoothDevice device) async {
    try {
      await device.disconnect(queue: false);
    } catch (e) {
      debugPrint("Error disconnecting ${getDeviceKey(device)}: $e");
    }
  }

  // Devices with a connect in progress: scan results arrive many times a
  // second, so one device must never be connected twice at once (#18).
  final Set<String> _connecting = {};

  /// Connect to a device (one connect at a time per device).
  Future<void> connectToDevice(BluetoothDevice device) async {
    final deviceKey = getDeviceKey(device);
    // The BoxerServer is already asked for: a second request, with its 5 s
    // limit, would cancel the open one.
    final wait = _boxerServerWait;
    if (deviceKey == DeviceConfig.boxerServer && wait != null) {
      await wait.timeout(const Duration(seconds: 5), onTimeout: () => false);
      return;
    }
    if (!_connecting.add(deviceKey)) return; // already connecting
    try {
      await _connectToDevice(device);
    } finally {
      _connecting.remove(deviceKey);
    }
  }

  // The BLE queue is per device (main.dart), but connects still run one at a
  // time: parallel connects time out on Android and leave ghost links (#16).
  Future<void> _connectChain = Future.value();

  Future<void> _connectOneAtATime(BluetoothDevice device) {
    // Already linked (_waitForBoxerServer): only its MTU is left to ask.
    if (device.isConnected) return device.connect(license: License.nonprofit);
    final next = _connectChain.then(
      (_) => device.connect(
        license: License.nonprofit,
        timeout: const Duration(seconds: 5),
      ),
    );
    _connectChain = next.catchError((_) {});
    return next;
  }

  // Core logic for connecting to a Bluetooth device, handling reconnection, MTU requests, and service discovery.
  Future<void> _connectToDevice(BluetoothDevice device) async {
    final deviceKey = getDeviceKey(device); // Gets a unique key for the device.
    // Every connect passes here: a BoxerServer turned off is never connected.
    if (deviceKey == DeviceConfig.boxerServer) {
      await _boxerServerSettingLoaded;
      if (!_boxerServerEnabled) {
        debugPrint("BoxerServer is off in Settings: not connecting.");
        return;
      }
    }
    // Another device: only when Settings allow it, never in a match (#27).
    final isBoxer = isBoxerDevice(deviceKey);
    if (!isBoxer) {
      await _otherDevicesSettingLoaded;
      if (!_otherDevicesAllowed || _matchInProgress) {
        debugPrint("$deviceKey is not a Boxer device: not connecting.");
        return;
      }
      connectedDevices.putIfAbsent(deviceKey, () => false); // to show it
    } else {
      _shouldAutoReconnect = true; // allow auto‑reconnect for this new connection
    }

    // Verify actual connection state
    // Checks if the device is already considered connected.
    if (connectedBluetoothDevices[deviceKey] != null) {
      // Verifies if the device is truly connected at the system level.
      bool reallyConnected = await _isReallyConnected(
        connectedBluetoothDevices[deviceKey]!,
      );
      if (reallyConnected) {
        // If truly connected, no need to proceed.
        debugPrint("Device $deviceKey is already connected.");
        return;
      } else {
        // If not truly connected, clear the stale reference.
        // Clear stale reference
        connectedBluetoothDevices[deviceKey] = null;
      }
    }

    try {
      // FBP requires a license argument. Attempts to connect to the device with a timeout.
      await _connectOneAtATime(device);
      // Turned off, or a match started, while it was connecting (#27).
      if (!isBoxer && (!_otherDevicesAllowed || _matchInProgress)) {
        await device.disconnect();
        return;
      }
      connectedBluetoothDevices[deviceKey] =
          device; // Stores the connected device object.
      // A new connection: search its writable characteristics again.
      _writableCharacteristics.remove(device.remoteId.str);
      _updateDeviceConnectionStatus(
        deviceKey,
        true,
      ); // Updates the connection status.
      _safeNotifyListeners(); // Notifies listeners.
      // No fixed wait here (there was 1 s until #23): connect() already
      // waited for its MTU exchange, and the BLE calls run one at a time.

      // Listen for disconnection events.
      late final StreamSubscription<BluetoothConnectionState>
      disconnectionSubscription;
      // Subscribes to the device's connection state stream.
      disconnectionSubscription = device.connectionState.listen((
        connectionState,
      ) {
        if (connectionState == BluetoothConnectionState.disconnected) {
          // If the device disconnects.
          // Clean up notification subs on unexpected disconnect
          // Finds notification subscriptions related to this device.
          final toRemove = _notificationSubscriptions.keys
              .where(
                (k) => k.startsWith(deviceKey),
              ) // Filters by device key prefix.
              .toList();
          for (final charKey in toRemove) {
            // Iterates and cancels/removes subscriptions.
            _notificationSubscriptions[charKey]?.cancel();
            _notificationSubscriptions.remove(charKey);
            debugPrint(
              "Cancelled notification subscription for $charKey on disconnect.",
            );
          }

          _updateDeviceConnectionStatus(
            deviceKey,
            false,
          ); // Updates connection status to disconnected.
          connectedBluetoothDevices[deviceKey] =
              null; // Clears the device object.
          _disconnectionStreamController.add(
            deviceKey,
          ); // Adds device key to disconnection stream.
          disconnectionSubscription
              .cancel(); // Cancels this disconnection listener.
          _safeNotifyListeners(); // Notifies listeners.
          _reconnectWithRetries(device, deviceKey);
        }
      });

      // Another device is only connected: no services read, so it sends no
      // data and gets no commands (#27).
      if (!isBoxer) return;

      if (Platform.isAndroid) {
        // The larger MTU was already asked by connect() (flutter_blue_plus,
        // mtu: 512 by default; the sensors answer 247). The Bluetooth spec
        // allows that request once per connection, so no second one (#23).
        debugPrint('MTU of $deviceKey: ${device.mtuNow}');
        // Sensors: a short connection interval (11.25–15 ms instead of about
        // 50 ms), so commands reach them sooner and with less difference
        // between them, and a reconnect is ready sooner (#20, #21).
        if (deviceKey != DeviceConfig.boxerServer) {
          try {
            await device.requestConnectionPriority(
              connectionPriorityRequest: ConnectionPriority.high,
            );
          } catch (e, stackTrace) {
            debugPrint('Error requesting connection priority: $e');
            _captureSentryException(e, stackTrace: stackTrace);
          }
        }
      }
      // Discovers services and characteristics on the connected device.
      if (!await discoverServices(deviceKey)) {
        // Linked but it does not answer, e.g. a board still starting: shown
        // connected it would get no data, so connect again.
        debugPrint("$deviceKey does not answer: disconnecting to try again.");
        await _releaseLink(device);
        connectedBluetoothDevices[deviceKey] = null;
        _updateDeviceConnectionStatus(deviceKey, false);
        // Android drops the radio link about 4 s after this; connecting sooner
        // joins the same bad link again (flutter_blue_plus #1342).
        if (defaultTargetPlatform == TargetPlatform.android) {
          await Future.delayed(const Duration(seconds: 5));
        }
      }
    } catch (e, stackTrace) {
      // Handles general connection errors.
      debugPrint(
        "Error connecting to device: $e",
      ); // Corrected string interpolation
      _updateDeviceConnectionStatus(
        deviceKey,
        false,
      ); // Updates connection status to disconnected.
      _safeNotifyListeners(); // Notifies listeners.
      _captureSentryException(
        e,
        stackTrace: stackTrace,
      ); // Reports error to Sentry.
      // Linked, but the MTU was not answered: do not leave the link behind.
      if (device.isConnected) await _releaseLink(device);
    }
  }

  /// Helper method to check if a device is really connected.
  // Verifies the actual connection state of a BluetoothDevice object.
  Future<bool> _isReallyConnected(BluetoothDevice device) async {
    try {
      // Reads the current connection state from the device.
      final state = await device.connectionState.first;
      return state ==
          BluetoothConnectionState.connected; // Returns true if connected.
    } catch (e) {
      // Catches errors (e.g., if device is no longer accessible).
      return false; // Returns false on error.
    }
  }

  // Updates the connection status for a device in internal maps and notifiers.
  void _updateDeviceConnectionStatus(String deviceName, bool status) {
    // Warns if the device name is not registered.
    if (!connectedDevices.containsKey(deviceName)) {
      debugPrint("Warning: $deviceName is not registered in connectedDevices.");
      return;
    }
    // Updates status only if it has changed.
    if (connectedDevices[deviceName] != status) {
      connectedDevices[deviceName] =
          status; // Updates the main connection status map.
      debugPrint('$deviceName connection status updated to: $status');
      if (!status) {
        _droppedSinceStarted.add(deviceName);
        _clockSent.remove(deviceName); // its rejoin brings the time (#19)
      }
      _deviceConnectionNotifiers[deviceName]?.value =
          status; // Updates the ValueNotifier for this device.
      _updateConnectedDevicesCount(); // Updates the total connected devices count.
      _safeNotifyListeners(); // Notifies listeners of the change.
    }
  }

  /// Discover services of one connected device and subscribe to its
  /// notifiable characteristics.
  // Discovers the services of the device that just connected, and only that
  // one, so a device is never skipped while another is being discovered (#18).
  // False = it has no services or failed to answer.
  Future<bool> discoverServices(String deviceName) async {
    if (!_discoveringServices.add(deviceName)) {
      debugPrint("⏳ Service discovery for $deviceName already in progress.");
      return true;
    }
    debugPrint("🔄 discoverServices($deviceName) called");
    try {
      final BluetoothDevice? connectedDevice =
          connectedBluetoothDevices[deviceName];
      if (connectedDevice == null) {
        // Skips if device object is null.
        debugPrint("⚠️ Device $deviceName is null. Skipping.");
        return false;
      }
      debugPrint("🔍 Discovering services for device: $deviceName");
      try {
        // Discovers services for the current device.
        List<BluetoothService> servicesList = await connectedDevice
            .discoverServices();
        debugPrint(
          "📡 Discovered ${servicesList.length} services for $deviceName",
        );
        for (var service in servicesList) {
          // Iterates through discovered services.
          for (var characteristic in service.characteristics) {
            // Iterates through characteristics of each service.
            if (characteristic.properties.notify) {
              // Checks if the characteristic supports notifications.
              // Creates a unique key for the characteristic subscription.
              String charKey = '$deviceName-${characteristic.uuid}';
              // Skips if already subscribed to this characteristic.
              if (_notificationSubscriptions.containsKey(charKey)) {
                debugPrint(
                  "⚠️ Listener already exists for $charKey, skipping.",
                );
                continue;
              }
              debugPrint(
                "✅ Subscribing to characteristic ${characteristic.uuid} for $deviceName.",
              );
              // Enables notifications for the characteristic.
              // Returns once the sensor confirmed the subscription (descriptor
              // write response), so no extra wait is needed after it (#21).
              await characteristic.setNotifyValue(true);
              // Listens to the characteristic's value stream.
              var subscription = characteristic.lastValueStream.listen(
                (value) => _handleNotification(
                  value,
                  deviceName,
                ), // Handles incoming notification data.
                onError: (error, stackTrace) {
                  // Handles errors in the notification stream.
                  debugPrint(
                    "❌ Error in notification stream for $deviceName: $error",
                  );
                  debugPrint(stackTrace.toString());
                  _captureSentryException(
                    error,
                    stackTrace: stackTrace,
                  ); // Reports error to Sentry.
                },
              );
              // Stores the subscription.
              _notificationSubscriptions[charKey] = subscription;
              debugPrint(
                "👂 Active Listeners Count: ${_notificationSubscriptions.length}",
              );
            }
          }
        }
        return servicesList.isNotEmpty;
      } catch (e, stackTrace) {
        // Handles errors during service discovery for a specific device.
        debugPrint("❌ Error discovering services for $deviceName: $e");
        _captureSentryException(
          e,
          stackTrace: stackTrace,
        ); // Reports error to Sentry.
        return false;
      }
    } finally {
      _discoveringServices.remove(deviceName);
    }
  }

  /// Process incoming notifications.
  // Decodes, parses, and processes data received from BLE characteristic notifications.
  // Punch numbers each sensor sent in this round (it numbers them 1, 2, 3...
  // and starts again at every round start or reset). #6 level 3: the sensor
  // keeps its punches, and the phone asks again for the ones it missed.
  final Map<String, Set<int>> _receivedPunches = {};
  final Map<String, int> _highestPunch = {};
  // Sensors that said "Started"/"Reset" in this round: only their stored
  // punches belong to it, so only they are asked to resend.
  final Set<String> _startedThisRound = {};
  // Sensors that dropped and have not said "Started"/"Joined"/"Running" since:
  // orange after a reconnect, while _startedThisRound still holds them for
  // the resend asked right after the join (#21).
  final Set<String> _droppedSinceStarted = {};
  // When a resend was asked and its "Done" has not come yet, per sensor.
  final Map<String, DateTime> _resendPending = {};

  void _resetPunchNumbers(String device) {
    _receivedPunches.remove(device);
    _highestPunch.remove(device);
    _resendPending.remove(device);
  }

  /// The lowest punch number not received yet in this round.
  int _firstMissing(String device) {
    final received = _receivedPunches[device] ?? const <int>{};
    final highest = _highestPunch[device] ?? 0;
    for (var n = 1; n <= highest; n++) {
      if (!received.contains(n)) return n;
    }
    return highest + 1;
  }

  /// Records a punch number; false = already received (a resent duplicate).
  /// A gap means punches sent while the phone was away: ask for them again.
  bool _registerPunch(String deviceStr, String punchCount) {
    final number = int.tryParse(punchCount);
    if (number == null) return true;
    final received = _receivedPunches.putIfAbsent(deviceStr, () => <int>{});
    if (!received.add(number)) {
      debugPrint("Duplicate punch #$number from $deviceStr ignored.");
      return false;
    }
    final highest = _highestPunch[deviceStr] ?? 0;
    if (number > highest) {
      _highestPunch[deviceStr] = number;
      if (number > highest + 1) {
        debugPrint(
          "⚠️ $deviceStr: punches #${highest + 1}–#${number - 1} missing, "
          "round $_currentRoundNumber.",
        );
        _requestResend(deviceStr);
      }
    }
    return true;
  }

  /// Asks a sensor to send again its punches from the first missing one.
  Future<void> _requestResend(String device) async {
    if (!_startedThisRound.contains(device)) return;
    final pending = _resendPending[device];
    if (pending != null &&
        DateTime.now().difference(pending) < const Duration(seconds: 10)) {
      return; // one already running
    }
    final bt = connectedBluetoothDevices[device];
    if (bt == null) return;
    final from = _firstMissing(device);
    _resendPending[device] = DateTime.now();
    debugPrint("Asking $device to resend punches from #$from.");
    await _sendMessageToDevice(
      bt,
      device,
      jsonEncode({
        'Resend': {'From': from},
      }),
    );
  }

  /// Asks [device] for punches after the last one the phone has. It answers
  /// at once, also in a break: the punches, if any, and "Done".
  Future<void> _askForNewPunches(String device) async {
    final bt = connectedBluetoothDevices[device];
    if (bt == null || !_startedThisRound.contains(device)) return;
    _resendPending[device] = DateTime.now();
    await _sendMessageToDevice(
      bt,
      device,
      jsonEncode({
        'Resend': {'From': (_highestPunch[device] ?? 0) + 1},
      }),
    );
  }

  /// The sensor sent all it had from #from to #to: what is still missing is lost.
  void _onResendDone(String device, int from, int to) {
    _resendPending.remove(device);
    final received = _receivedPunches[device] ?? const <int>{};
    final missing = [
      for (var n = from; n <= to; n++)
        if (!received.contains(n)) n,
    ];
    if (missing.isEmpty) {
      debugPrint("✅ $device: resend #$from–#$to done, no punch lost.");
    } else {
      debugPrint(
        "⚠️ $device: ${missing.length} punch(es) lost "
        "(#${missing.first}–#${missing.last}), round $_currentRoundNumber.",
      );
    }
  }

  // The sensor counts in this round: its dot is green, not orange (#21).
  void _markCounting(String deviceName) {
    final added = _startedThisRound.add(deviceName);
    if (_droppedSinceStarted.remove(deviceName) || added) {
      _safeNotifyListeners();
    }
  }

  // The Start reaches the two sensors at different moments (up to 0.43 s
  // apart, 15/12/2026). So a sensor that says "Started" gets the phone's
  // round time at once: both then run on the phone's clock (#25). Same round
  // id: the sensor only sets its clock (firmware joinRound) and answers
  // "Running". Not the BoxerServer: it has no round clock.
  //
  // It set its clock somewhere between the moment the time was built here
  // and its "Running": that round trip bounds the error. Answered later than
  // _clockBoundMs (the phone was busy, 16/12/2026: 0.44 s), it is sent again,
  // at most _clockMaxTries times (#25 β, as Cristian's algorithm and NTP's
  // minimum-delay filter: trust the quickest round trip).
  static const _clockBoundMs = 100;
  static const _clockMaxTries = 3;
  // Sensor → (when its round time was built, how many times it was sent).
  final Map<String, ({int builtAt, int tries})> _clockSent = {};

  void _sendClockAfterStart(String deviceName, {int tries = 1}) {
    if (deviceName == DeviceConfig.boxerServer) return;
    final device = connectedBluetoothDevices[deviceName];
    final builtAt = DateTime.now().millisecondsSinceEpoch;
    final clock = _roundSync.joinCommand(
      nextPunch: (_highestPunch[deviceName] ?? 0) + 1,
    );
    if (device == null || clock == null) return;
    _clockSent[deviceName] = (builtAt: builtAt, tries: tries);
    _sendMessageToDevice(device, deviceName, clock).catchError((
      e,
      stackTrace,
    ) {
      debugPrint("Error sending the round time to $deviceName: $e");
      _captureSentryException(e, stackTrace: stackTrace);
    });
  }

  // The sensor's "Running" after the round time above (#25 β).
  void _onClockAnswer(String deviceName) {
    final sent = _clockSent.remove(deviceName);
    if (sent == null) return;
    final roundTrip = DateTime.now().millisecondsSinceEpoch - sent.builtAt;
    if (roundTrip <= _clockBoundMs) {
      debugPrint("Clock of $deviceName set within $roundTrip ms (#25).");
    } else if (sent.tries >= _clockMaxTries) {
      debugPrint(
        "Clock of $deviceName set within $roundTrip ms, "
        "after ${sent.tries} tries (#25).",
      );
    } else {
      debugPrint(
        "Clock of $deviceName: answer after $roundTrip ms, sending it again (#25).",
      );
      _sendClockAfterStart(deviceName, tries: sent.tries + 1);
    }
  }

  /// A message as if [deviceName] had sent it (tests only).
  @visibleForTesting
  void receiveForTest(String deviceName, String message) =>
      _handleNotification(utf8.encode(message), deviceName);

  // Test punches (debug app only, off by default): at each round Start, punches
  // made inside the app as if the sensors sent them, 250 per boxer in 55 s.
  // They take the same path as real ones (grid, web dashboard, BoxerServer).
  // On:  adb shell run-as com.sanguinarypc.box_sensors.debug touch app_flutter/test_punches_on
  // Off: adb shell run-as com.sanguinarypc.box_sensors.debug rm app_flutter/test_punches_on
  int _testPunchesGen = 0;
  Future<void> _startTestPunches() async {
    if (!kDebugMode) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      if (!File('${dir.path}/test_punches_on').existsSync()) return;
    } on Exception {
      return; // No app folder (e.g. in unit tests): the switch counts as off.
    }
    final gen = ++_testPunchesGen;
    final count = {'BlueBoxer': 0, 'RedBoxer': 0};
    final sw = Stopwatch()..start();
    void hit(String d) {
      final c = count[d] = count[d]! + 1;
      final s = sw.elapsed.inSeconds;
      final ts =
          "00:${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}";
      _handleNotification(
        utf8.encode('Punch Count: $c Timestamp: $ts Device: $d | Sensor millivolts: 900'),
        d,
      );
    }

    void step() {
      if (gen != _testPunchesGen || _disposed || count['BlueBoxer']! >= 250) return;
      hit('BlueBoxer');
      hit('RedBoxer');
      Timer(const Duration(milliseconds: 220), step);
    }

    Timer(const Duration(milliseconds: 500), step);
  }

  void _handleNotification(List<int> value, String deviceName) async {
    if (_disposed) return; // Exits if the manager is disposed.
    _keepAwake.heard();
    try {
      final decodedMessage = utf8.decode(
        value,
      ); // Decodes the byte list to a UTF-8 string.
      debugPrint("📩 Received notification from $deviceName: $decodedMessage");
      try {
        // Attempts to parse the message as JSON (e.g., for "RoundState" messages).
        final dynamic parsed = json.decode(decodedMessage);
        if (parsed is Map<String, dynamic>) {
          // The sensor restarts its punch numbers at a round start or reset;
          // its own message comes in order with its punches (#16).
          final state = parsed["RoundState"];
          if (state == "Started" || state == "Reset") {
            _resetPunchNumbers(deviceName);
            // Counting now: its dot turns from orange to green (#21).
            _markCounting(deviceName);
          }
          if (state == "Started") _sendClockAfterStart(deviceName);
          if (state == "Running") _onClockAnswer(deviceName);
          // Joined the running round late, numbering on from our punches, or
          // was in it all along (#19): keep the punch numbers we have.
          if (state == "Joined" || state == "Running") {
            _markCounting(deviceName);
          }
          if (parsed["Resend"] == "Done") {
            _onResendDone(
              deviceName,
              (parsed["From"] as num?)?.toInt() ?? 1,
              (parsed["To"] as num?)?.toInt() ?? 0,
            );
          }
        }
        if (parsed is Map<String, dynamic> &&
            parsed["RoundState"] == "Completed") {
          // If it's a "RoundState: Completed" message.
          _timerState?.endMatch(); // Ends the match via TimerState.
        }
      } catch (jsonError) {
        // Ignore JSON parsing errors for messages not in JSON format.
      }
      // Extracts data fields from the message string using regex.
      final punchCount = _extractPunchCount(decodedMessage);
      final timestamp = _extractTimestamp(decodedMessage);
      String extractedDevice = _extractDevice(decodedMessage);
      // Uses the deviceName from the notification source if regex extraction fails.
      final deviceStr = (extractedDevice == "UnknownDevice")
          ? deviceName
          : extractedDevice;
      final sensorValue = _extractSensorValue(decodedMessage);

      // Proceeds if all required data fields are successfully extracted.
      if (punchCount != null && timestamp != null && sensorValue != null) {
        // Determines the "opposite" device (e.g., if BlueBoxer sent, opposite is RedBoxer).
        String oppositeDevice = (deviceStr == DeviceConfig.blueBoxer)
            ? DeviceConfig.redBoxer
            : DeviceConfig.blueBoxer;
        // Creates a SensorData object.
        final newData = SensorData(
          device: deviceStr,
          punchBy: oppositeDevice,
          punchCount: punchCount.toString(),
          timestamp: timestamp,
          sensorValue: sensorValue,
        );

        // After End Match a late punch must not go into the finished match (#3).
        if (!_matchInProgress) {
          debugPrint("Ignored punch from $deviceStr: no match in progress.");
          return;
        }
        // A resent punch counts only if we asked for it in this round.
        if (decodedMessage.endsWith("| Resend") &&
            !_resendPending.containsKey(deviceStr)) {
          debugPrint("Ignored resent punch from $deviceStr: not asked for.");
          return;
        }
        if (!_registerPunch(deviceStr, punchCount)) return;
        sensorDataList.add(newData); // Adds the new data to the internal list.
        _scheduleUIUpdate(); // ← debounce rapid‐fire notifications

        final localRoundId = _currentRoundId; // Gets the current round ID.
        final localMatchId = _currentMatchId; // Gets the current match ID.
        // always insert into messages; matchId can be null (will be stored as NULL)
        // Sends data to BoxerServer (if applicable) and inserts into the database.
        _sendDataAndInsertToDatabase(
          deviceStr,
          oppositeDevice,
          punchCount,
          timestamp,
          sensorValue,
          localRoundId ?? 0, // Uses 0 if round ID is null.
          localMatchId,
        );
      }
    } catch (e, stackTrace) {
      // Handles errors during notification processing.
      if (!_disposed) {
        // Checks if not disposed before logging.
        debugPrint("❌ 🔴 Error processing notification from $deviceName: $e");
        debugPrint(stackTrace.toString());
        _captureSentryException(
          e,
          stackTrace: stackTrace,
        ); // Reports error to Sentry.
      }
    }
  }

  /// Send data and insert into the database concurrently.
  // Manages sending data to the BoxerServer (if a match is active) and inserting data into the local database.
  void _sendDataAndInsertToDatabase(
    String deviceStr,
    String oppositeDevice,
    String punchCount,
    String timestamp,
    String sensorValue,
    int roundId,
    int? matchId,
  ) {
    // Always insert into messages (with matchId == null storing as NULL)
    final futures = <Future<void>>[
      // List to hold asynchronous operations.
      // Adds the database insertion operation to the list.
      _distributor.saveToDatabase(
        deviceStr: deviceStr,
        oppositeDevice: oppositeDevice,
        punchCount: punchCount,
        timestamp: timestamp,
        sensorValue: sensorValue,
        roundId: roundId,
        matchId: matchId,
      ),
    ];

    // Only send to server if match is active
    if (matchId != null) {
      // If a match is currently active (matchId is not null).
      // Adds the operation to send data to BoxerServer to the list.
      futures.add(
        _sendDataToBoxerServer(
          deviceStr,
          oppositeDevice,
          punchCount,
          timestamp,
          sensorValue,
        ),
      );
      // Also send to the new Web Dashboard
      futures.add(
        _distributor.sendToWebServer(
          deviceStr: deviceStr,
          oppositeDevice: oppositeDevice,
          punchCount: punchCount,
          timestamp: timestamp,
          sensorValue: sensorValue,
          roundId: _currentRoundNumber,
        ),
      );
    }

    // fire both off concurrently
    Future.wait(futures); // Executes all operations in the list concurrently.
  }

  /// Bulk-load a bunch of historical rows from the 'messages' table.
  ///
  /// Internally converts each DB row into SensorData and *debounces* the UI
  /// rebuilds to at most one every 300 ms.
  // Loads message history from the database, optionally filtered by match ID.
  Future<void> loadHistory({int? matchId}) async {
    // 1) Read the raw message maps from SQLite.
    //    If you want *all* messages, call fetchMessages();
    //    if only for a match, call fetchMessagesByMatchId(matchId).
    // Fetches messages from the database.
    final List<Map<String, dynamic>> history = matchId == null
        ? await dbHelper
              .fetchMessages() // Fetches all messages if matchId is null.
        : await dbHelper.fetchMessagesByMatchId(
            matchId,
          ); // Fetches messages for a specific match.

    // 2) For each DB row, build a SensorData object and push it.
    for (final msg in history) {
      // Iterates through fetched messages.
      // Creates a SensorData object from the message data.
      final data = SensorData.fromMap(msg);

      // Add to the internal list used by the UI.
      sensorDataList.add(data); // Adds the SensorData to the internal list.

      // ← instead of notifyListeners(), debounce via your existing helper
      _scheduleUIUpdate(); // Schedules a debounced UI update.
    }

    // 3) One final immediate build so UI definitely ends up up‑to‑date.
    _safeNotifyListeners(); // Ensures a final UI update.
  }

  /// Helper function to send data to BoxerServer.
  // Prepares and sends data to the 'BoxerServer' device if it's connected.
  Future<void> _sendDataToBoxerServer(
    String deviceStr,
    String oppositeDevice,
    String punchCount,
    String timestamp,
    String sensorValue,
  ) async {
    // Checks if BoxerServer is connected.
    if (!isDeviceConnected(DeviceConfig.boxerServer)) {
      debugPrint(
        "❌ 🔴 BoxerServer not connected. Skipping sendDataToBoxerServer.",
      );
      return; // Exits if BoxerServer is not connected.
    }
    try {
      // Calls the main method to send data specifically to BoxerServer.
      await sendDataToBoxerServer(
        deviceStr: deviceStr,
        oppositeDevice: oppositeDevice,
        punchCount: punchCount,
        timestamp: timestamp,
        sensorValue: sensorValue,
      );
    } catch (e, stackTrace) {
      // Handles errors during sending.
      debugPrint("➡️ ❌ 🔴 Error sending data to BoxerServer: $e");
      _captureSentryException(
        e,
        stackTrace: stackTrace,
      ); // Reports error to Sentry.
    }
  }

  // Sends a message to a connected device.
  // Prioritizes using a cached writable characteristic, falls back to service discovery if needed.
  Future<void> sendMessageToConnectedDevice(String message) async {
    final trimmedMessage = message.trim(); // Trims whitespace from the message.
    // Refuses to send empty or "[]" messages.
    if (trimmedMessage.isEmpty || trimmedMessage == "[]") {
      debugPrint("Refusing to send empty/bracket message.");
      return;
    }
    // If a writable characteristic is already cached.
    if (writableCharacteristic != null) {
      try {
        final dataToSend = utf8.encode(
          trimmedMessage,
        ); // Encodes the message to UTF-8 bytes.
        // Writes data to the cached characteristic.
        await writableCharacteristic!.write(dataToSend, withoutResponse: false);
        debugPrint("Message sent via cached characteristic: $trimmedMessage");
        return; // Exits after successful send.
      } catch (e, stackTrace) {
        // Handles errors sending via cached characteristic.
        debugPrint("Error sending message via cached characteristic: $e");
        _captureSentryException(
          e,
          stackTrace: stackTrace,
        ); // Reports error to Sentry.
        debugPrint("Falling back to service discovery.");
        // No return here, will fall through to service discovery.
      }
    } else {
      // If no cached characteristic.
      debugPrint(
        "No cached writable characteristic found. Falling back to service discovery.",
      );
    }

    // Fallback: find the first available connected device.
    BluetoothDevice? fallbackDevice;
    String fallbackDeviceName = "";
    for (final entry in connectedBluetoothDevices.entries) {
      // Iterates through connected devices; never another device (#27).
      if (entry.value != null && isBoxerDevice(entry.key)) {
        // If a device is found.
        fallbackDevice = entry.value;
        fallbackDeviceName = entry.key;
        break; // Uses the first one found.
      }
    }

    // If no connected device is available for fallback.
    if (fallbackDevice == null) {
      debugPrint("No connected devices available for fallback.");
      return;
    }

    // Attempts to send the message to the fallback device via service discovery.
    try {
      await _sendMessageToDevice(
        fallbackDevice,
        fallbackDeviceName,
        trimmedMessage,
      );
    } catch (e, stackTrace) {
      // Handles errors during fallback send.
      debugPrint("Error sending message via service discovery: $e");
      _captureSentryException(
        e,
        stackTrace: stackTrace,
      ); // Reports error to Sentry.
    }
  }

  // Writable characteristics found on each device, so a send (e.g. every punch)
  // does not search the device's services again. Forgotten when the device
  // connects again and when a write fails, so the next send searches anew.
  final Map<String, List<BluetoothCharacteristic>> _writableCharacteristics =
      {};

  // Sends a message to a specific device by discovering its writable characteristics.
  Future<void> _sendMessageToDevice(
    BluetoothDevice device, // The target Bluetooth device.
    String deviceName, // The name of the target device.
    String message, // The message string to send.
  ) async {
    final cacheKey = device.remoteId.str;
    try {
      var writable = _writableCharacteristics[cacheKey];
      if (writable == null) {
        final services = await device
            .discoverServices(); // Discovers services on the device.
        writable = [
          for (final service in services)
            for (final characteristic in service.characteristics)
              if (characteristic.properties.write) characteristic,
        ];
        for (final characteristic in writable) {
          debugPrint(
            "Discovered writable characteristic ${characteristic.uuid} on $deviceName",
          );
        }
        writable = commandTargets(writable, (c) => c.uuid.str128);
        if (writable.isNotEmpty) _writableCharacteristics[cacheKey] = writable;
      }
      final List<Future<void>> writeFutures =
          []; // List to hold write operations.
      for (final characteristic in writable) {
        // Adds the write operation to the list of futures.
        writeFutures.add(
          characteristic
              .write(
                utf8.encode(message),
                withoutResponse: false,
              ) // Writes the message.
              .then(
                // On successful write.
                (_) => debugPrint(
                  "Message sent to $deviceName via ${characteristic.uuid}: $message",
                ),
              )
              .catchError((error, stackTrace) {
                // On write error: search the device again on the next send.
                _writableCharacteristics.remove(cacheKey);
                debugPrint(
                  "Error sending message via ${characteristic.uuid} on $deviceName: $error",
                );
                _captureSentryException(
                  error,
                  stackTrace: stackTrace,
                ); // Reports error to Sentry.
              }),
        );
      }
      // If no writable characteristics were found.
      if (writeFutures.isEmpty) {
        debugPrint(
          "No writable characteristics found on $deviceName to send message.",
        );
      } else {
        // If writable characteristics were found, wait for all writes to complete.
        await Future.wait(writeFutures);
      }
    } catch (e, stackTrace) {
      // Handles errors during service discovery or message sending.
      debugPrint("Error in _sendMessageToDevice for $deviceName: $e");
      _captureSentryException(
        e,
        stackTrace: stackTrace,
      ); // Reports error to Sentry.
    }
  }

  // Sends a message to all currently connected Bluetooth devices.
  Future<void> sendMessageToAllConnectedDevices(String message) async {
    // Refuses to send empty or "[]" messages.
    if (message.trim().isEmpty || message.trim() == "[]") {
      debugPrint("Refusing to send empty/bracket message.");
      return;
    }
    // Round start/reset get a round id; the round state is kept (#19).
    // Plain round Start only (not the join command with an Id).
    if (message.contains('"Command":1}')) _startTestPunches();
    final trimmedMessage = _roundSync.onSend(message.trim());
    // Start (1) / Reset (4): a new round with new punch numbers. Nothing of the
    // old round is in flight then (sensors are idle), unlike at End (#16).
    if (RegExp(r'"Command":[14]\b').hasMatch(trimmedMessage)) {
      _receivedPunches.clear();
      _highestPunch.clear();
      _resendPending.clear();
      _startedThisRound.clear();
      _clockSent.clear();
      }
    List<Future<void>> sendFutures = []; // List to hold send operations.
    for (var entry in connectedBluetoothDevices.entries) {
      // Iterates through connected devices map.
      final deviceName = entry.key;
      final BluetoothDevice? device = entry.value;
      if (device != null && isBoxerDevice(deviceName)) {
        // If the device object exists (is connected); others get nothing (#27).
        // Pause/resume reach the sensors as the round state with the phone's
        // time (#20); the BoxerServer gets the plain command, as before.
        final state = deviceName == DeviceConfig.boxerServer
            ? null
            : _roundSync.stateCommand(
                trimmedMessage,
                nextPunch: (_highestPunch[deviceName] ?? 0) + 1,
              );
        // It carries the phone's time itself: its "Running" is no answer to
        // an earlier round time (#25 β).
        if (state != null) _clockSent.remove(deviceName);
        final toSend = state ?? trimmedMessage;
        // Adds the send operation to the list.
        sendFutures.add(
          _sendMessageToDevice(device, deviceName, toSend).catchError((
            e,
            stackTrace,
          ) {
            // Handles errors for individual device sends.
            debugPrint("Error sending message to $deviceName: $e");
            _captureSentryException(
              e,
              stackTrace: stackTrace,
            ); // Reports error to Sentry.
          }),
        );
      } else {
        // If device object is null.
        debugPrint("Device $deviceName is not connected.");
      }
    }
    // If no devices were available to send to.
    if (sendFutures.isEmpty) {
      debugPrint("No connected devices available to send the message.");
      return;
    }
    await Future.wait(
      sendFutures,
    ); // Waits for all send operations to complete.
  }

  // Sends structured data specifically to the 'BoxerServer' device.
  Future<void> sendDataToBoxerServer({
    required String deviceStr,
    required String oppositeDevice,
    required String punchCount,
    required String timestamp,
    required String sensorValue,
  }) async {
    // Creates a map of the data to be sent.
    final dataMap = {
      "deviceStr": deviceStr,
      "oppositeDevice": oppositeDevice,
      "punchCount": punchCount,
      "timestamp": timestamp,
      "sensorValue": sensorValue,
    };
    final dataMessage = jsonEncode(
      dataMap,
    ); // Encodes the map to a JSON string.
    debugPrint("Sending data to BoxerServer (JSON): $dataMessage");
    // Waits its turn: commands to the BoxerServer go ahead of it (#29).
    _boxerServerPunches.add(dataMessage);
  }

  // The BoxerServer punch queue hands each punch here, one at a time (#29).
  late final BoxerServerPunchQueue _boxerServerPunches =
      BoxerServerPunchQueue(_writeToBoxerServer);

  Future<void> _writeToBoxerServer(String dataMessage) async {
    final boxerServerDevice =
        connectedBluetoothDevices[DeviceConfig
            .boxerServer]; // Gets the BoxerServer device object.
    if (boxerServerDevice == null) {
      // If BoxerServer is not connected.
      debugPrint("🚀 ❌ BoxerServer is not connected. Cannot send data.");
      return;
    }
    try {
      // Sends the JSON message to the BoxerServer device.
      await _sendMessageToDevice(
        boxerServerDevice,
        DeviceConfig.boxerServer,
        dataMessage,
      );
      debugPrint("📤 ➡️ Data sent to BoxerServer successfully.");
    } catch (e, stackTrace) {
      // Handles errors during sending.
      debugPrint("❌ Error sending data to BoxerServer: $e");
      _captureSentryException(
        e,
        stackTrace: stackTrace,
      ); // Reports error to Sentry.
    }
  }

  /// Sends a System Event to the Web Server (e.g. Round Start/End) to ensure
  /// the dashboard logs the round even if no punches occurred.
  /// [timestamp] is optional; if provided, it's used as the visual timestamp
  /// (e.g. "03:00:00"). If null, current epoch is used (as string).
  Future<void> sendSystemEvent(
    int roundId,
    String eventType, {
    String? timestamp,
    MatchResult? result,
  }) async {
    await _distributor.sendToWebServer(
      deviceStr: 'System',
      oppositeDevice: 'System',
      punchCount: '0',
      timestamp: timestamp ?? DateTime.now().millisecondsSinceEpoch.toString(),
      sensorValue: eventType,
      roundId: roundId,
      result: result,
    );
  }

  /// Clears the data on the Web Server (Dashboard).
  Future<void> resetServerData() async {
    await _distributor.resetServerData();
  }

  @override
  // Called when the BluetoothManager instance is being disposed.
  // Cleans up resources like timers, the stream controller, and subscriptions.
  void dispose() {
    _notifyDebounce?.cancel(); // Cancels any active UI debounce timer.
    _keepAwake.stop();
    try {
      _disconnectionStreamController
          .close(); // Closes the disconnection stream controller.
      // Cancels all active notification subscriptions.
      _notificationSubscriptions.forEach((_, subscription) {
        subscription.cancel();
      });
      _notificationSubscriptions.clear(); // Clears the map of subscriptions.
    } catch (e, stackTrace) {
      // Handles errors during resource cleanup.
      debugPrint("Error during BluetoothManager dispose: $e");
      _captureSentryException(
        e,
        stackTrace: stackTrace,
      ); // Reports error to Sentry.
    }
    // Disposes all device connection ValueNotifiers.
    _deviceConnectionNotifiers.forEach((_, notifier) => notifier.dispose());
    // Disposes the connected devices count ValueNotifier.
    _connectedDevicesCount.dispose();
    _disposed = true; // Sets the disposed flag to true.
    super
        .dispose(); // Calls the dispose method of the superclass (ChangeNotifier).
  }
}
