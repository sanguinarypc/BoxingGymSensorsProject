import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum DashboardKeyCheck { correct, wrong, notNeeded, noAnswer }

/// The secret key a dashboard asks for before it accepts a match.
///
/// Typed once by the owner in Settings and never part of the code. Kept in
/// SharedPreferences, not the database, so a database export never has it.
/// Each address has its own key, so a key is never sent to another server.
class DashboardKey {
  static String _name(String url) => 'dashboardKey:${url.trim()}';

  /// The key saved for [url], or an empty string.
  static Future<String> load(String url) async =>
      (await SharedPreferences.getInstance()).getString(_name(url)) ?? '';

  /// Saves the key of [url]; an empty [key] removes it.
  static Future<void> save(String url, String key) async {
    final prefs = await SharedPreferences.getInstance();
    if (key.isEmpty) {
      await prefs.remove(_name(url));
    } else {
      await prefs.setString(_name(url), key);
    }
  }

  static Map<String, String> headers(String key) => {
    if (key.isNotEmpty) 'X-Dashboard-Key': key,
  };

  /// Asks the server at [url] (…/api/data) if [key] is correct.
  static Future<DashboardKeyCheck> check(String url, String key) async {
    try {
      final response = await http
          .get(Uri.parse(url).resolve('key'), headers: headers(key))
          .timeout(const Duration(seconds: 5));
      // An older dashboard, which does not know about keys.
      if (response.statusCode == 404) return DashboardKeyCheck.notNeeded;
      if (response.statusCode != 200) return DashboardKeyCheck.noAnswer;
      final answer = jsonDecode(response.body) as Map<String, dynamic>;
      if (answer['required'] != true) return DashboardKeyCheck.notNeeded;
      return answer['valid'] == true
          ? DashboardKeyCheck.correct
          : DashboardKeyCheck.wrong;
    } catch (e) {
      debugPrint('Could not check the dashboard key: $e');
      return DashboardKeyCheck.noAnswer;
    }
  }
}
