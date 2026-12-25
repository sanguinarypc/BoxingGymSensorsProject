// lib/models/match_result.dart
import 'package:box_sensors/utils/device_config.dart';

/// How a match was decided: World Boxing Competition Rules (March 2026),
/// rule 9. [code] is what the database keeps.
enum WinMethod {
  // No judges here: the punch count stands in for "win on points".
  punchCount('WP', 'by punch count'),
  accidentalFoul('WP-FOUL', 'after accidental foul'),
  knockout('KO', 'by knockout'),
  refereeStoppage('RSC', 'by referee stoppage'),
  injury('RSC-I', 'by injury stoppage'),
  abandonment('ABD', 'by abandonment'),
  disqualification('DSQ', 'by disqualification'),
  misconduct('DQB', 'after misconduct'),
  walkover('WO', 'by walkover'),
  // Nobody wins.
  doubleKnockout('DKO', 'double knockout', noWinner: true),
  bothDisqualified('BDSQ', 'both disqualified', noWinner: true),
  cancelled('NC', 'match cancelled', noWinner: true);

  const WinMethod(this.code, this.text, {this.noWinner = false});

  final String code;
  final String text;
  final bool noWinner;

  /// Won by the one with more punches.
  bool get byCount => this == punchCount || this == accidentalFoul;

  /// Null for games saved before the method was kept.
  static WinMethod? fromCode(Object? code) {
    for (final method in values) {
      if (method.code == code) return method;
    }
    return null;
  }
}

/// Who won a match and how.
class MatchResult {
  const MatchResult(this.winner, this.method);

  static const String draw = 'Draw';

  /// The winner by punches; equal punches are a draw.
  factory MatchResult.fromCounts(
    int blue,
    int red, [
    WinMethod method = WinMethod.punchCount,
  ]) => MatchResult(
    blue > red
        ? DeviceConfig.blueBoxer
        : red > blue
        ? DeviceConfig.redBoxer
        : draw,
    method,
  );

  /// From a row of the events table.
  factory MatchResult.fromEvent(Map<String, dynamic> event) => MatchResult(
    event['winner'] as String? ?? '',
    WinMethod.fromCode(event['winMethod']),
  );

  /// BlueBoxer, RedBoxer, [draw], or empty when nobody won.
  final String winner;
  final WinMethod? method;

  /// For the games list: "BlueBoxer by knockout".
  String get text {
    final how = method;
    if (how == null) return winner;
    if (how.noWinner) return 'None (${how.text})';
    if (winner == draw && how == WinMethod.punchCount) return draw;
    return '$winner ${how.text}';
  }

  /// For the match screen: "BlueBoxer wins by knockout".
  String get announcement {
    final how = method;
    if (how == null) return winner;
    if (how.noWinner) return 'No winner (${how.text})';
    return winner == draw ? text : '$winner wins ${how.text}';
  }
}
