import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/services/rssi_signal_level.dart';

class UIUtils {
  /// Get a color based on the RSSI value.
  // Used to visually represent signal strength.
  static Color getRSSIColor(int rssi) {
    if (rssi >= -30) return Colors.blue; // Strongest signal
    if (rssi >= -55) return Colors.green;
    if (rssi >= -67) return Colors.lightGreen;
    if (rssi >= -80) return Colors.yellow;
    if (rssi >= -90) return Colors.orange;
    return Colors.red; // Weakest signal
  }

  /// The Connect screen's color for a signal word (#17); grey before the
  /// first reading.
  static Color signalLevelColor(SignalLevel? level) => switch (level) {
    SignalLevel.strong => Colors.green,
    SignalLevel.good => Colors.amber,
    SignalLevel.weak => Colors.red,
    null => Colors.grey,
  };
}
