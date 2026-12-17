// lib/widgets/action_buttons_column.dart
import 'package:material_ui/material_ui.dart';
import 'package:gap/gap.dart';

/// The bottom buttons: Scan and Disconnect all in one row, then Connect all.
class ActionButtonsColumn extends StatelessWidget {
  final bool isScanning;
  final VoidCallback onScan;
  final ValueNotifier<int> connectedCountNotifier;
  final int maxCount;
  final VoidCallback onConnectAll;
  final VoidCallback onDisconnectAll;

  const ActionButtonsColumn({
    super.key,
    required this.isScanning,
    required this.onScan,
    required this.connectedCountNotifier,
    required this.maxCount,
    required this.onConnectAll,
    required this.onDisconnectAll,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Scan and Disconnect all side by side (outlined), then Connect all,
    // the main action, full width and nearest the thumb.
    return Column(
      children: [
        SizedBox(
          width: 300,
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onScan,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Scan'),
                  style: _outlined(theme, enabled: true),
                ),
              ),
              const Gap(8.0),
              Expanded(
                child: ValueListenableBuilder<int>(
                  valueListenable: connectedCountNotifier,
                  builder: (context, count, _) {
                    return OutlinedButton.icon(
                      onPressed: count > 0 ? onDisconnectAll : null,
                      icon: const Icon(Icons.bluetooth_disabled),
                      label: const Text('Disconnect all', maxLines: 1),
                      style: _outlined(theme, enabled: count > 0),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const Gap(16.0), // Space between the two rows.
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ValueListenableBuilder<int>(
              valueListenable: connectedCountNotifier,
              builder: (context, count, _) {
                return ElevatedButton.icon(
                  onPressed:
                      count < maxCount ? onConnectAll : null,
                  icon: SizedBox(
                    width: 40,
                    height: 40,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Icon(
                          Icons.smartphone,
                          size: 28,
                          color: theme.colorScheme.onPrimary,
                        ),
                        Positioned(
                          top: 2,
                          right: -2,
                          child: Icon(
                            Icons.bluetooth_connected,
                            size: 16,
                            color: theme.colorScheme.onPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  label:
                      const Text('Connect all Boxer Devices'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    foregroundColor: theme.colorScheme.onPrimary,
                    elevation: 6,
                    shadowColor: theme.shadowColor,
                    surfaceTintColor:
                        theme.colorScheme.primaryContainer,
                    fixedSize: const Size(300, 48),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
  }

  /// Outlined in the primary colour; grey when [enabled] is false.
  ButtonStyle _outlined(ThemeData theme, {required bool enabled}) {
    return OutlinedButton.styleFrom(
      foregroundColor: theme.colorScheme.primary,
      side: BorderSide(
        color: enabled ? theme.colorScheme.primary : theme.disabledColor,
      ),
      fixedSize: const Size.fromHeight(48),
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );
  }
}
