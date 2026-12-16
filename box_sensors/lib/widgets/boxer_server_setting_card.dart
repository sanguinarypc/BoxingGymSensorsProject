// lib/widgets/boxer_server_setting_card.dart
import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/services/providers.dart';

/// Turns the BoxerServer on or off. Off: the app does not connect to it and
/// sends it nothing; BlueBoxer and RedBoxer work as usual.
class BoxerServerSettingCard extends ConsumerWidget {
  const BoxerServerSettingCard({super.key});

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
                    'BoxerServer - Arduino IoT only',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  Text(
                    'When off, the app does not connect to the BoxerServer and '
                    'sends it nothing. BlueBoxer and RedBoxer work as usual.',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: bluetoothManager.boxerServerEnabled,
              onChanged: bluetoothManager.setBoxerServerEnabled,
            ),
          ],
        ),
      ),
    );
  }
}
