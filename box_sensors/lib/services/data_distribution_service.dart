import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/services/dashboard_key.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/utils/device_config.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// What happened to a changed result on the dashboard.
enum DashboardUpdate { updated, notFound, wrongKey, noAnswer, notUsed }

/// Handles the distribution of sensor data to external systems (Web Server)
/// and internal storage (SQLite Database).
class DataDistributionService {
  final DatabaseHelper _dbHelper;

  DataDistributionService(this._dbHelper);

  void _captureSentryException(Object error, {StackTrace? stackTrace}) {
    if (!Sentry.isEnabled) return;
    Sentry.captureException(error, stackTrace: stackTrace);
  }

  /// Inserts data into the database for StartMatch mode.
  Future<void> saveToDatabase({
    required String deviceStr,
    required String oppositeDevice,
    required String punchCount,
    required String timestamp,
    required String sensorValue,
    required int roundId,
    required int? matchId,
  }) async {
    try {
      await _dbHelper.insertMessage(
        deviceStr,
        oppositeDevice,
        punchCount,
        timestamp,
        sensorValue,
        roundId,
        matchId,
      );
    } catch (e, stackTrace) {
      debugPrint("❌ 💾 🔴 Error inserting message into DB: $e");
      _captureSentryException(e, stackTrace: stackTrace);
    }
  }

  /// Our own live dashboard shows only the matches of its owner: without the
  /// key, the app (as downloaded from the store) sends nothing to it.
  bool _isPrivate(String url, String key) =>
      key.isEmpty && url.trim() == DeviceConfig.webServerUrl;

  /// Sends data to the external Web Dashboard via HTTP POST.
  Future<void> sendToWebServer({
    required String deviceStr,
    required String oppositeDevice,
    required String punchCount,
    required String timestamp,
    required String sensorValue,
    required int roundId,
    MatchResult? result,
  }) async {
    try {
      final settings = await _dbHelper.fetchSettings();
      final url =
          settings?['webServerUrl'] as String? ?? DeviceConfig.webServerUrl;
      final key = await DashboardKey.load(url);
      if (_isPrivate(url, key)) return;
      final uri = Uri.parse(url);
      final body = jsonEncode({
        "deviceStr": deviceStr,
        "oppositeDevice": oppositeDevice,
        "punchCount": punchCount,
        "timestamp": timestamp,
        "sensorValue": sensorValue,
        "roundId": roundId,
        // Who won and how, when the user chose it (MatchEnd only).
        if (result != null) ...{
          "winner": result.winner,
          "winMethod": result.method?.code,
        },
      });

      debugPrint("🌐 Sending data to Web Server ($uri): $body");

      // Retry a lost message: 5 s timeout per try, then 2 retries after 1 s and 2 s.
      // The server ignores a message it has already stored, so a retry never
      // counts a punch twice.
      const retryDelays = [Duration(seconds: 1), Duration(seconds: 2)];
      // A try with no reply in time may still have reached the server (#31).
      var mayHaveArrived = false;
      for (var attempt = 0; ; attempt++) {
        try {
          final response = await http
              .post(
                uri,
                headers: {
                  "Content-Type": "application/json",
                  ...DashboardKey.headers(key),
                },
                body: body,
              )
              .timeout(const Duration(seconds: 5));

          if (response.statusCode == 200 || response.statusCode == 201) {
            debugPrint("✅ 🌐 Data sent to Web Server successfully.");
            return;
          }
          debugPrint(
            "⚠️ 🌐 Web Server returned status ${response.statusCode}: ${response.body}",
          );
          // A rejected request (4xx, except "too many requests") fails again.
          final code = response.statusCode;
          if (code >= 400 && code < 500 && code != 429) return;
        } catch (e) {
          if (e is TimeoutException) mayHaveArrived = true;
          debugPrint("❌ 🌐 Send attempt ${attempt + 1} failed: $e");
        }

        if (attempt >= retryDelays.length) {
          debugPrint(
            mayHaveArrived
                ? "⚠️ 🌐 Gave up after ${attempt + 1} attempts: no reply in time, the server may still have stored it: $body"
                : "❌ 🌐 Gave up after ${attempt + 1} attempts: the server did not store it: $body",
          );
          return;
        }
        await Future.delayed(retryDelays[attempt]);
      }
    } catch (e) {
      debugPrint("❌ 🌐 Error sending specific data to Web Server: $e");
      // Optional: report to Sentry if critical
    }
  }

  /// Changes who won, and how, in a match the dashboard already has. It finds
  /// the match by [startedAt] (the event's timestamp) and its punches.
  Future<DashboardUpdate> updateResult({
    required int startedAt,
    required int blue,
    required int red,
    required MatchResult result,
  }) async {
    try {
      final settings = await _dbHelper.fetchSettings();
      final url =
          settings?['webServerUrl'] as String? ?? DeviceConfig.webServerUrl;
      final key = await DashboardKey.load(url);
      if (_isPrivate(url, key)) return DashboardUpdate.notUsed;
      final response = await http
          .post(
            Uri.parse(url).resolve('result'),
            headers: {
              "Content-Type": "application/json",
              ...DashboardKey.headers(key),
            },
            body: jsonEncode({
              "startedAt": startedAt,
              "blue": blue,
              "red": red,
              "winner": result.winner,
              "winMethod": result.method?.code,
            }),
          )
          .timeout(const Duration(seconds: 5));
      return switch (response.statusCode) {
        200 => DashboardUpdate.updated,
        401 => DashboardUpdate.wrongKey,
        404 => DashboardUpdate.notFound,
        _ => DashboardUpdate.noAnswer,
      };
    } catch (e) {
      debugPrint("❌ 🌐 Error changing the result on the Web Server: $e");
      return DashboardUpdate.noAnswer;
    }
  }

  /// Sends a request to the Web Server to clear/reset the dashboard data.
  Future<void> resetServerData() async {
    try {
      // Append ?action=clear to the base URL
      final settings = await _dbHelper.fetchSettings();
      final url =
          settings?['webServerUrl'] as String? ?? DeviceConfig.webServerUrl;
      final key = await DashboardKey.load(url);
      if (_isPrivate(url, key)) return;
      final baseUri = Uri.parse(url);
      final uri = baseUri.replace(
        queryParameters: {...baseUri.queryParameters, 'action': 'clear'},
      );

      debugPrint("🧹 Requesting Web Server Reset: $uri");
      // Same 5 s limit as sendToWebServer: the match start waits for this.
      final response = await http
          .get(uri, headers: DashboardKey.headers(key))
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        debugPrint("✅ 🧹 Web Server data cleared successfully.");
      } else {
        debugPrint(
          "⚠️ 🧹 Failed to clear Web Server data. Status: ${response.statusCode}",
        );
      }
    } catch (e) {
      debugPrint("❌ 🧹 Error resetting Web Server data: $e");
    }
  }
}
