// lib/widgets/device_list_view.dart
import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/Themes/app_themes.dart';
import 'package:gap/gap.dart';
import 'package:box_sensors/utils/device_config.dart';
import 'package:box_sensors/utils/ui_utils.dart';
import 'package:box_sensors/services/rssi_signal_level.dart';

/// Your list of discovered & target devices, styled exactly as before.
class DeviceListView extends StatelessWidget {
  final List<String> devices;
  final Map<String, int> rssiValues;
  final double Function(int) calculateDistance;
  final Color Function(int) getRSSIColor;
  final void Function(String) onConnect;
  final Map<String, ValueNotifier<bool>> connectionNotifiers;
  final bool Function(String) isDeviceConnected;
  final void Function(String) onDisconnect;
  /// Settings allow other devices (#27): they get Connect/Disconnect too.
  final bool otherDevicesAllowed;
  /// Strong / Good / Weak with the smoothed RSSI (#17); null shows the old
  /// RSSI and distance in meters (Settings).
  final RssiSignalLevels? signalLevels;

  const DeviceListView({
    super.key,
    required this.devices,
    required this.rssiValues,
    required this.calculateDistance,
    required this.getRSSIColor,
    required this.onConnect,
    required this.connectionNotifiers,
    required this.isDeviceConnected,
    required this.onDisconnect,
    required this.otherDevicesAllowed,
    this.signalLevels,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DeviceColors.of(theme);

    return CustomScrollView(
      slivers: [
        SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            final deviceName = devices[index];
            final rssi = rssiValues[deviceName] ?? -60;
            final distance = calculateDistance(rssi);
            final signal = signalLevels;
            final level = signal?.level(deviceName);
            final circleColor = signal == null
                ? getRSSIColor(rssi)
                : UIUtils.signalLevelColor(level);
            final circleText = signal == null
                ? '$rssi'
                : '${signal.value(deviceName) ?? '–'}';
            final textColor = deviceName == DeviceConfig.redBoxer
                ? colors.red
                : deviceName == DeviceConfig.blueBoxer
                ? colors.blue
                : deviceName == DeviceConfig.boxerServer
                ? colors.green
                : theme.textTheme.bodyMedium?.color;

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Card(
                margin: const EdgeInsets.symmetric(vertical: 4.0),
                color: theme.cardColor,
                elevation: 6,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.0),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  // One row: icon over RSSI circle, name/distance, then
                  // Connect/Disconnect for our three devices. At least 48 high.
                  child: _connected(
                    deviceName,
                    (connected) => ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: () => _tap(context, deviceName),
                              child: Row(
                                children: [
                                  // Left column, 48 high like the row:
                                  // icon 20 over RSSI circle 26 (2 gap).
                                  Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        connected
                                            ? Icons.bluetooth_connected
                                            : Icons.bluetooth,
                                        size: 20,
                                        color: theme.colorScheme.primary,
                                      ),
                                      const Gap(2.0),
                                      CircleAvatar(
                                        backgroundColor: circleColor,
                                        radius: 13,
                                        // 12 bold; "-100" and below shrink
                                        // to stay inside the circle.
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 2,
                                          ),
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Text(
                                              circleText,
                                              style: const TextStyle(
                                                color: Colors.black,
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Gap(8.0),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // One line each, so a long name or
                                        // distance never makes a card taller.
                                        Text(
                                          deviceName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyLarge
                                              ?.copyWith(color: textColor),
                                        ),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: signal == null
                                              ? Text(
                                            'Distance: ${distance.toStringAsFixed(2)} meter(s)',
                                            style: DefaultTextStyle.of(
                                              context,
                                            ).style.copyWith(fontSize: 12),
                                          )
                                              : Text.rich(
                                            TextSpan(
                                              text: 'Signal: ',
                                              children: [
                                                TextSpan(
                                                  text: _signalWord(level),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            style: DefaultTextStyle.of(
                                              context,
                                            ).style.copyWith(fontSize: 12),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // Disconnect when connected, Connect when not.
                          // Other devices only when Settings allow them;
                          // else no button, so the name gets the width.
                          if (connected) ...[
                            const Gap(8.0),
                            ElevatedButton(
                              onPressed: () => onDisconnect(deviceName),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: theme.colorScheme.primary,
                                foregroundColor: theme.colorScheme.onPrimary,
                                elevation: 6,
                                shadowColor: theme.shadowColor,
                                surfaceTintColor:
                                    theme.colorScheme.primaryContainer,
                                fixedSize: _slotSize,
                                padding: _slotPadding,
                              ),
                              child: const Text('Disconnect', maxLines: 1),
                            ),
                          ] else if (connectionNotifiers.containsKey(
                                deviceName,
                              ) ||
                              otherDevicesAllowed) ...[
                            const Gap(8.0),
                            OutlinedButton(
                              onPressed: () => onConnect(deviceName),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: theme.colorScheme.primary,
                                side: BorderSide(
                                  color: theme.colorScheme.primary,
                                ),
                                fixedSize: _slotSize,
                                padding: _slotPadding,
                              ),
                              child: const Text('Connect', maxLines: 1),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }, childCount: devices.length),
        ),
      ],
    );
  }

  // The Connect/Disconnect slot: 48 high (touch target), narrow enough for the
  // distance at size 12 beside it on a 360 dp wide phone.
  static const _slotSize = Size(96, 48);
  // 6: the iPhone font needs 75 for "Disconnect", with 12 it lost its "t".
  static const _slotPadding = EdgeInsets.symmetric(horizontal: 6);

  // The word beside "Signal:" (#17); a dash before the first reading.
  static String _signalWord(SignalLevel? level) => switch (level) {
    SignalLevel.strong => 'Strong',
    SignalLevel.good => 'Good',
    SignalLevel.weak => 'Weak',
    null => '–',
  };

  // Another device while Settings do not allow it: a short note instead.
  void _tap(BuildContext context, String deviceName) {
    if (connectionNotifiers.containsKey(deviceName) || otherDevicesAllowed) {
      onConnect(deviceName);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Only Boxer devices can connect (see Settings).'),
        ),
      );
  }

  /// Builds [child] with whether [deviceName] is connected, rebuilding when
  /// its connection notifier changes.
  Widget _connected(String deviceName, Widget Function(bool) child) {
    final notifier = connectionNotifiers[deviceName];
    if (notifier == null) return child(isDeviceConnected(deviceName));
    return ValueListenableBuilder<bool>(
      valueListenable: notifier,
      builder: (context, isConn, _) =>
          child(isConn && isDeviceConnected(deviceName)),
    );
  }
}
