// lib/widgets/other_bluetooth_devices_card.dart
import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/services/providers.dart';

/// Allows other Bluetooth devices (not BlueBoxer, RedBoxer, BoxerServer) to
/// connect, for testing. Off by default (#27).
class OtherBluetoothDevicesCard extends ConsumerWidget {
  const OtherBluetoothDevicesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    // Hidden (another tab) it does not listen to each Bluetooth update (Ε3).
    final bluetoothManager = Visibility.of(context)
        ? ref.watch(bluetoothManagerProvider)
        : ref.read(bluetoothManagerProvider);

    return Card(
      color: theme.cardColor,
      elevation: 6,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.outline, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Other Bluetooth devices',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  Text(
                    'When off, only BlueBoxer, RedBoxer and BoxerServer can '
                    'connect. When on, other devices can connect for testing: '
                    'they never get commands, and they are disconnected when '
                    'a match starts.',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: bluetoothManager.otherDevicesAllowed,
              onChanged: bluetoothManager.setOtherDevicesAllowed,
            ),
          ],
        ),
      ),
    );
  }
}
