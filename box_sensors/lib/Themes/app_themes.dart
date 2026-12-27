// lib/Themes/app_themes.dart
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';

/// SWITCH FOR THE OLD THEMES.
/// false: the menu shows only our 11 themes.
/// true:  the menu also shows the 68 ready themes of flex_color_scheme.
/// After changing it, build and install the app again.
const bool kShowOldThemes = false;

/// The colours of one theme, in light or in dark.
class AppColors {
  final Color primary; // top bar, buttons
  final Color onPrimary; // text on them
  final Color page;
  final Color card;
  final Color bar; // title rows, bottom menu

  const AppColors(
    this.primary,
    this.onPrimary,
    this.page,
    this.card,
    this.bar,
  );
}

class AppTheme {
  final String id; // saved in SharedPreferences
  final String label; // shown in the menu
  final AppColors? light;
  final AppColors? dark;
  final FlexScheme? old; // set only for the 68 old themes

  const AppTheme(this.id, this.label, {this.light, this.dark}) : old = null;

  AppTheme.old(FlexScheme scheme)
    : id = 'old_${scheme.name}',
      label = scheme.name,
      light = null,
      dark = null,
      old = scheme;

  AppColors? colors(Brightness b) => b == Brightness.dark ? dark : light;

  /// Null for an old theme: the package makes its own.
  ColorScheme? colorScheme(Brightness b) {
    final c = colors(b);
    if (c == null) return null;
    final isDark = b == Brightness.dark;
    final text = isDark ? const Color(0xFFF1EFF5) : const Color(0xFF1C1B1F);
    final subText = isDark ? const Color(0xFFC6C3CF) : const Color(0xFF45434C);
    return ColorScheme.fromSeed(
      seedColor: c.primary,
      brightness: b,
      // Without it the dialogs of the grey theme come out greenish or pink.
      dynamicSchemeVariant: id == 'graphite'
          ? DynamicSchemeVariant.monochrome
          : DynamicSchemeVariant.tonalSpot,
    ).copyWith(
      primary: c.primary,
      onPrimary: c.onPrimary,
      primaryContainer: c.bar,
      onPrimaryContainer: text,
      secondary: c.primary,
      onSecondary: c.onPrimary,
      secondaryContainer: c.card,
      onSecondaryContainer: text,
      surface: c.card,
      onSurface: text,
      onSurfaceVariant: subText,
      outline: subText,
      inversePrimary: c.bar,
      surfaceContainerHighest: c.bar,
      surfaceTint: c.primary,
    );
  }

  /// The four small squares in the menu, and the SYSTEM / LIGHT / DARK icons.
  FlexSchemeColor swatch(Brightness b) {
    final c = colors(b);
    if (c != null) {
      // Four steps from the main colour to the bar, so that no two look alike.
      Color step(double t) => Color.lerp(c.primary, c.bar, t)!;
      return FlexSchemeColor(
        primary: c.primary,
        primaryContainer: step(0.75),
        secondary: step(0.5),
        tertiary: step(0.25),
        secondaryContainer: c.bar,
      );
    }
    final data = FlexColor.schemes[old] ??
        FlexColor.schemes[FlexScheme.deepPurple]!;
    return b == Brightness.dark ? data.dark : data.light;
  }
}

/// Our themes. Every text pair is at least 4.5:1 (test/themes).
const List<AppTheme> newThemes = [
  AppTheme(
    'deepPurple',
    'Deep Purple',
    light: AppColors(Color(0xFF4527A0), Color(0xFFFFFFFF), Color(0xFFF3F0FA), Color(0xFFFFFFFF), Color(0xFFD9CFF5)),
    dark: AppColors(Color(0xFFC4B0FF), Color(0xFF1E1140), Color(0xFF222029), Color(0xFF332F3F), Color(0xFF513D82)),
  ),
  AppTheme(
    'indigo',
    'Indigo',
    light: AppColors(Color(0xFF303F9F), Color(0xFFFFFFFF), Color(0xFFF1F2FA), Color(0xFFFFFFFF), Color(0xFFD3D8F3)),
    dark: AppColors(Color(0xFFB4BEFF), Color(0xFF111A4A), Color(0xFF1F2129), Color(0xFF2E303E), Color(0xFF3E4985)),
  ),
  AppTheme(
    'navy',
    'Navy',
    light: AppColors(Color(0xFF0D3B66), Color(0xFFFFFFFF), Color(0xFFEFF3F7), Color(0xFFFFFFFF), Color(0xFFCADAE9)),
    dark: AppColors(Color(0xFF9CCBF5), Color(0xFF06263F), Color(0xFF1D2226), Color(0xFF2A3239), Color(0xFF33506C)),
  ),
  AppTheme(
    'teal',
    'Teal',
    light: AppColors(Color(0xFF00595C), Color(0xFFFFFFFF), Color(0xFFECF4F4), Color(0xFFFFFFFF), Color(0xFFBFDEDE)),
    dark: AppColors(Color(0xFF6FD6D6), Color(0xFF003334), Color(0xFF1B2223), Color(0xFF263334), Color(0xFF295456)),
  ),
  AppTheme(
    'forest',
    'Forest',
    light: AppColors(Color(0xFF1B5E20), Color(0xFFFFFFFF), Color(0xFFEFF5EF), Color(0xFFFFFFFF), Color(0xFFC8DFC9)),
    dark: AppColors(Color(0xFF8FD694), Color(0xFF0A330E), Color(0xFF1B231C), Color(0xFF273428), Color(0xFF29572C)),
  ),
  AppTheme(
    'olive',
    'Olive',
    light: AppColors(Color(0xFF4A5200), Color(0xFFFFFFFF), Color(0xFFF5F5EA), Color(0xFFFFFFFF), Color(0xFFDDE0B8)),
    dark: AppColors(Color(0xFFCBD46A), Color(0xFF292D00), Color(0xFF21221A), Color(0xFF303225), Color(0xFF4B5126)),
  ),
  AppTheme(
    'amber',
    'Amber',
    light: AppColors(Color(0xFF7A4100), Color(0xFFFFFFFF), Color(0xFFFBF3EA), Color(0xFFFFFFFF), Color(0xFFF2D6B5)),
    dark: AppColors(Color(0xFFFFBE73), Color(0xFF402000), Color(0xFF24201C), Color(0xFF373028), Color(0xFF61492E)),
  ),
  AppTheme(
    'espresso',
    'Espresso',
    light: AppColors(Color(0xFF4E342E), Color(0xFFFFFFFF), Color(0xFFF6F1EF), Color(0xFFFFFFFF), Color(0xFFDCCBC5)),
    dark: AppColors(Color(0xFFE3BFB3), Color(0xFF38211B), Color(0xFF26201D), Color(0xFF3A2F2B), Color(0xFF6E4234)),
  ),
  AppTheme(
    'plum',
    'Plum',
    light: AppColors(Color(0xFF7B1F5C), Color(0xFFFFFFFF), Color(0xFFFAF0F6), Color(0xFFFFFFFF), Color(0xFFF0CCE1)),
    dark: AppColors(Color(0xFFFFAEDB), Color(0xFF470A33), Color(0xFF271E25), Color(0xFF3C2C37), Color(0xFF763762)),
  ),
  AppTheme(
    'slate',
    'Slate',
    light: AppColors(Color(0xFF37474F), Color(0xFFFFFFFF), Color(0xFFF1F4F5), Color(0xFFFFFFFF), Color(0xFFCFD8DC)),
    dark: AppColors(Color(0xFFB5C9D3), Color(0xFF1B282E), Color(0xFF1C2224), Color(0xFF283337), Color(0xFF2E5261)),
  ),
  AppTheme(
    'graphite',
    'Graphite',
    light: AppColors(Color(0xFF2B2B2B), Color(0xFFFFFFFF), Color(0xFFF2F2F2), Color(0xFFFFFFFF), Color(0xFFD6D6D6)),
    dark: AppColors(Color(0xFFD6D6D6), Color(0xFF1A1A1A), Color(0xFF212121), Color(0xFF313131), Color(0xFF4D4D4D)),
  ),
];

/// What the menu shows.
final List<AppTheme> appThemes = [
  ...newThemes,
  if (kShowOldThemes)
    for (final scheme in FlexScheme.values) AppTheme.old(scheme),
];

/// The new theme closest in colour to an old one, for phones that had it saved.
String closestNewTheme(String oldName) => switch (oldName) {
  'indigo' || 'indigoM3' || 'ebonyClay' || 'shadBlue' => 'indigo',
  'blue' ||
  'blueM3' ||
  'brandBlue' ||
  'deepBlue' ||
  'bigStone' ||
  'bahamaBlue' ||
  'blueWhale' ||
  'sanJuanBlue' ||
  'flutterDash' => 'navy',
  'hippieBlue' || 'aquaBlue' || 'blumineBlue' || 'cyanM3' || 'tealM3' => 'teal',
  'green' ||
  'money' ||
  'jungle' ||
  'mallardGreen' ||
  'dellGenoa' ||
  'greenM3' ||
  'shadGreen' => 'forest',
  'wasabi' || 'verdunHemlock' || 'limeM3' || 'yellowM3' => 'olive',
  'gold' ||
  'mango' ||
  'amber' ||
  'vesuviusBurn' ||
  'damask' ||
  'orangeM3' ||
  'deepOrangeM3' ||
  'shadOrange' ||
  'shadYellow' => 'amber',
  'espresso' || 'purpleBrown' || 'sepia' || 'shadStone' => 'espresso',
  'sakura' ||
  'mandyRed' ||
  'red' ||
  'redWine' ||
  'barossa' ||
  'rosewood' ||
  'redM3' ||
  'pinkM3' ||
  'purpleM3' ||
  'shadRed' ||
  'shadRose' => 'plum',
  'greyLaw' || 'outerSpace' || 'shark' || 'shadSlate' => 'slate',
  'blackWhite' ||
  'greys' ||
  'materialHc' ||
  'shadGray' ||
  'shadNeutral' ||
  'shadZinc' => 'graphite',
  _ => 'deepPurple',
};

/// The saved theme, or the closest one that the menu shows.
AppTheme themeById(String id) {
  for (final theme in appThemes) {
    if (theme.id == id) return theme;
  }
  final closest = id.startsWith('old_')
      ? closestNewTheme(id.substring(4))
      : 'deepPurple';
  return newThemes.firstWhere((theme) => theme.id == closest);
}

/// The colours of our three devices and of the swipe buttons, readable on
/// every background of the 11 themes.
Color deviceBlue(Brightness b) =>
    b == Brightness.dark ? const Color(0xFF90C2FF) : const Color(0xFF0F55AE);
Color deviceRed(Brightness b) =>
    b == Brightness.dark ? const Color(0xFFFF9E95) : const Color(0xFFB71C1C);
Color deviceGreen(Brightness b) =>
    b == Brightness.dark ? const Color(0xFF86D28A) : const Color(0xFF1F6B25);
