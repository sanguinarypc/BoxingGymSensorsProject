// lib/Themes/theme_provider.dart
import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/Themes/app_themes.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeProvider extends ChangeNotifier {
  ThemeMode themeMode = ThemeMode.system;
  AppTheme _currentTheme = newThemes.first; // default: Deep Purple

  // Getter to expose the current theme
  AppTheme get currentTheme => _currentTheme;

  // Setter to change the theme and notify listeners
  void setTheme(AppTheme newTheme) {
    _currentTheme = newTheme;
    notifyListeners();
    // 2) Save the new theme in SharedPreferences
    saveTheme(newTheme);
  }

  void toggleThemeMode() {
    themeMode = themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    notifyListeners();
    // Also save after toggling
    saveThemeMode(themeMode);
  }

  // Minimal method for FlexThemeModeSwitch
  void setThemeMode(ThemeMode newMode) {
    themeMode = newMode;
    notifyListeners();
    // 3) Save the new theme mode
    saveThemeMode(newMode);
  }

  /// 4) Call this once early in `main()` to load user’s saved theme
  Future<void> initTheme() async {
    final prefs = await SharedPreferences.getInstance();

    // Load saved theme (e.g. "navy"). Versions up to 1.0.57 saved the name of
    // an old theme under 'flexScheme': the closest new one takes its place.
    final savedTheme = prefs.getString('appTheme') ??
        'old_${prefs.getString('flexScheme') ?? 'deepPurple'}';
    _currentTheme = themeById(savedTheme);

    // Load saved theme mode (e.g. "system", "light", "dark")
    final savedThemeMode = prefs.getString('themeMode') ?? 'system';
    switch (savedThemeMode) {
      case 'light':
        themeMode = ThemeMode.light;
        break;
      case 'dark':
        themeMode = ThemeMode.dark;
        break;
      default:
        themeMode = ThemeMode.system;
    }

    notifyListeners();
  }

  /// Save the user’s chosen theme as a string
  Future<void> saveTheme(AppTheme theme) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('appTheme', theme.id);
  }

  /// Save the user’s chosen theme mode
  Future<void> saveThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    String modeString = 'system';
    if (mode == ThemeMode.light) modeString = 'light';
    if (mode == ThemeMode.dark) modeString = 'dark';
    await prefs.setString('themeMode', modeString);
  }
}
