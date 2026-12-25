// lib/widgets/signal_distance_setting_card.dart
import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/services/providers.dart';

/// The Connect screen shows each device's signal as Strong / Good / Weak, or,
/// switched on, the old distance in meters (#17).
class SignalDistanceSettingCard extends ConsumerWidget {
  const SignalDistanceSettingCard({super.key});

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
                    'Distance in meters',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  Text(
                    'When off, the Connect screen shows each device\'s signal '
                    'as Strong, Good or Weak. When on, it shows the old '
                    'estimated distance in meters, which is not reliable '
                    'indoors.',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: bluetoothManager.showDistanceInMeters,
              onChanged: bluetoothManager.setShowDistanceInMeters,
            ),
          ],
        ),
      ),
    );
  }
}
