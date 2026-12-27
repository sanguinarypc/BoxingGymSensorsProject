// lib/Themes/app_themes.dart
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:material_ui/material_ui.dart';

/// SWITCH FOR THE OLD THEMES.
/// false: the menu shows only our 12 themes.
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
  // Null: the same as in the other themes.
  final Color? text;
  final Color? subText;
  final DeviceColors? devices;
  final List<Color>? squares; // the four small squares in the menu

  const AppColors(
    this.primary,
    this.onPrimary,
    this.page,
    this.card,
    this.bar, {
    this.text,
    this.subText,
    this.devices,
    this.squares,
  });
}

/// The colours of our three devices in one theme.
class DeviceColors extends ThemeExtension<DeviceColors> {
  final Color blue;
  final Color red;
  final Color green;
  final Color endMatch; // the End Match button
  final Color blueButton; // under white text, who won
  final Color redButton;

  const DeviceColors({
    required this.blue,
    required this.red,
    required this.green,
    required this.endMatch,
    this.blueButton = const Color(0xFF1565C0),
    this.redButton = const Color(0xFFC62828),
  });

  static DeviceColors of(ThemeData theme) =>
      theme.extension<DeviceColors>() ?? usual(theme.brightness);

  static DeviceColors usual(Brightness b) => DeviceColors(
    blue: deviceBlue(b),
    red: deviceRed(b),
    green: deviceGreen(b),
    endMatch: b == Brightness.dark
        ? const Color(0xFFF2B8B5)
        : const Color(0xFFB3261E),
  );

  @override
  DeviceColors copyWith() => this;

  @override
  DeviceColors lerp(DeviceColors? other, double t) =>
      t < 0.5 ? this : other ?? this;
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
    final text =
        c.text ?? (isDark ? const Color(0xFFF1EFF5) : const Color(0xFF1C1B1F));
    final subText =
        c.subText ??
        (isDark ? const Color(0xFFC6C3CF) : const Color(0xFF45434C));
    // A theme with its own text colours also gets its own dialogs.
    final dialog = c.text == null ? null : c.card;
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
      surfaceContainerLow: dialog,
      surfaceContainer: dialog,
      surfaceContainerHigh: dialog,
      error: c.devices?.red,
      onError: c.devices == null ? null : c.card,
    );
  }

  /// The four small squares in the menu, and the SYSTEM / LIGHT / DARK icons.
  FlexSchemeColor swatch(Brightness b) {
    final c = colors(b);
    if (c?.squares case [final a, final b, final d, final e]) {
      return FlexSchemeColor(
        primary: a,
        tertiary: b,
        secondary: d,
        primaryContainer: e,
        secondaryContainer: c!.bar,
      );
    }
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

/// The device colours of the calm themes: Champion, Old School and Main Event.
const _calmLight = DeviceColors(
  blue: Color(0xFF1B438F),
  red: Color(0xFF8F1D26),
  green: Color(0xFF1D5429),
  endMatch: Color(0xFF8F1D26),
  blueButton: Color(0xFF1B438F),
  redButton: Color(0xFF8F1D26),
);
const _calmDark = DeviceColors(
  blue: Color(0xFFB3D2F8),
  red: Color(0xFFFABDB6),
  green: Color(0xFFACE0AF),
  endMatch: Color(0xFFFABDB6),
  blueButton: Color(0xFF1B438F),
  redButton: Color(0xFF8F1D26),
);

/// Our themes. Every text pair is at least 4.5:1 (test/themes).
const List<AppTheme> newThemes = [
  AppTheme(
    'deepPurple',
    'Deep Purple',
    light: AppColors(Color(0xFF4527A0), Color(0xFFFFFFFF), Color(0xFFF3F0FA), Color(0xFFFFFFFF), Color(0xFFD9CFF5)),
    dark: AppColors(Color(0xFFC4B0FF), Color(0xFF1E1140), Color(0xFF222029), Color(0xFF332F3F), Color(0xFF513D82)),
  ),
  // Calm blue and gold: every text pair is at least 7:1 (WCAG AAA), and none is
  // above 14:1, where the contrast starts to tire the eyes.
  AppTheme(
    'champion',
    'Champion',
    light: AppColors(
      Color(0xFF243A66), Color(0xFFFFFFFF), Color(0xFFF1EEE4), Color(0xFFFCFAF5), Color(0xFFE9DCB6),
      text: Color(0xFF242B3E),
      subText: Color(0xFF3B4257),
      devices: _calmLight,
      squares: [Color(0xFF243A66), Color(0xFF5A74AE), Color(0xFFB8933A), Color(0xFFD3B463)],
    ),
    dark: AppColors(
      Color(0xFFEBD292), Color(0xFF1E2436), Color(0xFF1D2333), Color(0xFF2A3146), Color(0xFF353F5C),
      text: Color(0xFFECEDF2),
      subText: Color(0xFFD3D7E3),
      devices: _calmDark,
      squares: [Color(0xFFEBD292), Color(0xFF6F84BC), Color(0xFFC2A04E), Color(0xFFC5CFEA)],
    ),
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
  // Green and copper, as calm and readable as Champion.
  AppTheme(
    'oldSchool',
    'Old School',
    light: AppColors(
      Color(0xFF1C473A), Color(0xFFFFFFFF), Color(0xFFECEFE8), Color(0xFFFAFAF6), Color(0xFFEFD9C6),
      text: Color(0xFF22302A),
      subText: Color(0xFF37433D),
      devices: _calmLight,
      squares: [Color(0xFF1C473A), Color(0xFF4F7F6D), Color(0xFFBE8559), Color(0xFFDDA880)],
    ),
    dark: AppColors(
      Color(0xFFEDC9AB), Color(0xFF2B211A), Color(0xFF1B2622), Color(0xFF273530), Color(0xFF2B4139),
      text: Color(0xFFEBEFEC),
      subText: Color(0xFFD3DDD8),
      devices: _calmDark,
      squares: [Color(0xFFEDC9AB), Color(0xFF5F8C7B), Color(0xFFC9966E), Color(0xFFB9D6CB)],
    ),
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
  // Aubergine and mint, as calm and readable as Champion.
  AppTheme(
    'mainEvent',
    'Main Event',
    light: AppColors(
      Color(0xFF532C5E), Color(0xFFFFFFFF), Color(0xFFF2EDF1), Color(0xFFFCFAFC), Color(0xFFC3E3DB),
      text: Color(0xFF30263A),
      subText: Color(0xFF41394B),
      devices: _calmLight,
      squares: [Color(0xFF532C5E), Color(0xFF8F6A9B), Color(0xFF4F9486), Color(0xFF8CC4B7)],
    ),
    dark: AppColors(
      Color(0xFFA9DFD2), Color(0xFF17302A), Color(0xFF261F2C), Color(0xFF352B3D), Color(0xFF483853),
      text: Color(0xFFF0EBF2),
      subText: Color(0xFFDAD2DE),
      devices: _calmDark,
      squares: [Color(0xFFA9DFD2), Color(0xFF8E6F9C), Color(0xFF5FA294), Color(0xFFD3BFDB)],
    ),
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

/// The usual colours of our three devices and of the swipe buttons, readable on
/// every background of our themes.
Color deviceBlue(Brightness b) =>
    b == Brightness.dark ? const Color(0xFF90C2FF) : const Color(0xFF0F55AE);
Color deviceRed(Brightness b) =>
    b == Brightness.dark ? const Color(0xFFFF9E95) : const Color(0xFFB71C1C);
Color deviceGreen(Brightness b) =>
    b == Brightness.dark ? const Color(0xFF86D28A) : const Color(0xFF1F6B25);
