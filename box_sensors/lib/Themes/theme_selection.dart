// lib/Themes/theme_selection.dart
import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/services/providers.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';

class ThemeSelection extends ConsumerWidget {
  const ThemeSelection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeProvider = ref.watch(themeProviderProvider);
    final theme = Theme.of(context);
    final schemeData = FlexColor.schemes[themeProvider.currentScheme] ??
        FlexColor.schemes[FlexScheme.deepPurple]!;
    return Column(
      children: [
        // Theme mode options with centered title above icons.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Row #1: Title text.
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  Text(
                    'Theme Mode',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 0),
              // FCS 9 removed systemLightDark. Use its public option buttons
              // to preserve the existing SYSTEM / LIGHT / DARK order and style.
              Row(
                children: [
                  for (final mode in ThemeMode.values)
                    FlexThemeModeOptionButton(
                      flexSchemeColor: switch (mode) {
                        ThemeMode.system => FlexSchemeColor(
                            primary: schemeData.light.primary,
                            primaryContainer: schemeData.dark.primary,
                            secondary: schemeData.light.secondary,
                            secondaryContainer: schemeData.dark.secondary,
                          ),
                        ThemeMode.light => schemeData.light,
                        ThemeMode.dark => schemeData.dark,
                      },
                      backgroundColor: switch (mode) {
                        ThemeMode.system => Colors.grey[500],
                        ThemeMode.light => Colors.white,
                        ThemeMode.dark => Colors.grey[850],
                      },
                      label: mode.name.toUpperCase(),
                      selected: themeProvider.themeMode == mode,
                      onSelect: () => themeProvider.setThemeMode(mode),
                    ),
                ],
              ),
            ],
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Row with icon, label, and selected scheme name.
              Row(
                children: [
                  Icon(Icons.color_lens, color: theme.colorScheme.primary),
                  const SizedBox(width: 4),
                  Text(
                    'Theme:',
                    style: TextStyle(
                      fontSize: 16,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    themeProvider.currentScheme.toString().split('.').last,
                    style: TextStyle(
                      fontSize: 16,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 0),
              // A GridView showing all FlexScheme values.
              SizedBox(
                height: 140,
                child: GridView.count(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  shrinkWrap: true,
                  // Without it the list adds the height of the status bar here too.
                  padding: const EdgeInsets.only(top: 8),
                  children: FlexScheme.values.map((scheme) {
                    final schemeData = FlexColor.schemes[scheme] ??
                        FlexColor.schemes[FlexScheme.deepPurple]!;
                    return GestureDetector(
                      onTap: () => themeProvider.setScheme(scheme),
                      child: Container(
                        alignment: Alignment.center,
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _ColorBox(color: schemeData.light.primary),
                                const SizedBox(width: 4),
                                _ColorBox(color: schemeData.light.secondary),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _ColorBox(color: schemeData.dark.primary),
                                const SizedBox(width: 4),
                                _ColorBox(color: schemeData.dark.secondary),
                              ],
                            ),
                            const SizedBox(height: 6),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                scheme.toString().split('.').last,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ColorBox extends StatelessWidget {
  final Color color;
  const _ColorBox({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
      ),
    );
  }
}
