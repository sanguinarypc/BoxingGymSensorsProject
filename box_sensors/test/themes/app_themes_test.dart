import 'dart:math';

import 'package:box_sensors/Themes/app_themes.dart';
import 'package:box_sensors/Themes/theme_provider.dart';
import 'package:box_sensors/services/providers.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/widgets/header.dart';
import 'package:box_sensors/widgets/my_app.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the menu shows only our 14 themes', () {
    expect(kShowOldThemes, isFalse);
    expect(appThemes, hasLength(14));
    expect(appThemes.map((t) => t.id).toSet(), hasLength(14));
  });

  test('every old theme moves to a new one', () async {
    final ids = newThemes.map((t) => t.id).toSet();
    for (final old in FlexScheme.values) {
      expect(ids, contains(closestNewTheme(old.name)), reason: old.name);
    }
    for (final (old, now) in [
      ('deepPurple', 'deepPurple'),
      ('blue', 'navy'),
      ('shadYellow', 'amber'),
      ('greyLaw', 'slate'),
      ('unknown', 'deepPurple'),
    ]) {
      SharedPreferences.setMockInitialValues({
        'flexScheme': old,
        'themeMode': 'dark',
      });
      final provider = ThemeProvider();
      await provider.initTheme();
      expect(provider.currentTheme.id, now);
      expect(provider.themeMode, ThemeMode.dark);
      provider.dispose();
    }
    // The switch was on, an old theme was chosen, and the switch closed again.
    expect(themeById('old_red').id, 'plum');
  });

  test('the small squares of the menu do not look alike', () {
    for (final appTheme in newThemes) {
      for (final b in Brightness.values) {
        final c = appTheme.swatch(b);
        final squares = [c.primary, c.tertiary, c.secondary, c.primaryContainer];
        for (var i = 1; i < squares.length; i++) {
          expect(
            contrast(squares[i - 1], squares[i]),
            greaterThan(1.15),
            reason: '${appTheme.label} ${b.name} $i',
          );
        }
        // On the box of LIGHT (white) and of DARK (grey 850).
        final box = b == Brightness.dark ? Colors.grey[850]! : Colors.white;
        for (final square in squares) {
          expect(contrast(square, box), greaterThan(1.5),
              reason: '${appTheme.label} ${b.name} on its box');
        }
      }
    }
  });

  for (final appTheme in newThemes) {
    testWidgets('${appTheme.label}: every text can be read', (tester) async {
      final provider = ThemeProvider()..setTheme(appTheme);
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        provider.setThemeMode(mode);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [themeProviderProvider.overrideWith((ref) => provider)],
            child: const MyApp(
              overrideHome: Scaffold(
                appBar: Header(title: 'Box Sensors'),
                body: SizedBox(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final theme = Theme.of(tester.element(find.byType(Header)));
        final cs = theme.colorScheme;
        final devices = DeviceColors.of(theme);
        // These are made for the easiest reading (WCAG AAA).
        final least =
            {'champion', 'oldSchool', 'mainEvent'}.contains(appTheme.id)
            ? 7.0
            : 4.5;
        final small = theme.textTheme.bodySmall!.color!;
        final page = theme.scaffoldBackgroundColor, card = theme.cardColor;
        final dialog =
            theme.dialogTheme.backgroundColor ?? cs.surfaceContainerHigh;
        final menu = theme.drawerTheme.backgroundColor ?? cs.surfaceContainerLow;
        for (final (name, ink, paper) in [
          ('text on buttons', cs.onPrimary, cs.primary),
          ('BlueBoxer button', Colors.white, devices.blueButton),
          ('RedBoxer button', Colors.white, devices.redButton),
          (
            'bottom menu',
            Color.alphaBlend(small, cs.inversePrimary),
            cs.inversePrimary,
          ),
          for (final (where, paper) in [
            ('page', page),
            ('card', card),
            ('bar', cs.inversePrimary),
            ('dialog', dialog),
            ('menu', menu),
          ]) ...[
            ('text on $where', cs.onSurface, paper),
            ('small text on $where', cs.onSurfaceVariant, paper),
            ('theme colour on $where', cs.primary, paper),
          ],
          for (final (where, paper) in [('page', page), ('card', card)]) ...[
            ('BlueBoxer on $where', devices.blue, paper),
            ('RedBoxer on $where', devices.red, paper),
            ('BoxerServer on $where', devices.green, paper),
            ('error on $where', cs.error, paper),
            ('End Match on $where', devices.endMatch, paper),
          ],
        ]) {
          expect(
            contrast(ink, paper),
            greaterThanOrEqualTo(least),
            reason: '${mode.name}: $name',
          );
        }
        // The clock and battery of the phone on the coloured top bar.
        final darkIcons =
            SystemChrome.latestStyle?.statusBarIconBrightness ==
            Brightness.dark;
        expect(
          contrast(darkIcons ? Colors.black : Colors.white, cs.primary),
          greaterThanOrEqualTo(4.5),
          reason: '${mode.name}: phone clock',
        );
        // The Android buttons, over the page colour.
        expect(
          SystemChrome.latestStyle?.systemNavigationBarIconBrightness,
          mode == ThemeMode.dark ? Brightness.light : Brightness.dark,
        );
        expect(SystemChrome.latestStyle?.systemNavigationBarColor, page);
      }
    });
  }
}
