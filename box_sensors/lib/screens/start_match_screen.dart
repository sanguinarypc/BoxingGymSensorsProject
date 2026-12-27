// lib/screens_widgets/start_match_screen.dart
import 'dart:async';
import 'dart:convert';
import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:box_sensors/services/providers.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/models/sensor_data.dart';
import 'package:box_sensors/screens_widgets/start_match_header.dart';
import 'package:box_sensors/state/timer_state.dart';
import 'package:box_sensors/widgets/round_controls_card.dart';
import 'package:box_sensors/widgets/display_row.dart'; // ← add this import
import 'package:box_sensors/widgets/match_data_table.dart';
import 'package:box_sensors/widgets/match_result_sheet.dart';
import 'package:box_sensors/utils/device_config.dart';

class StartMatchScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic>? match;

  const StartMatchScreen({super.key, this.match});

  @override
  ConsumerState<StartMatchScreen> createState() => _StartMatchScreenState();
}

class _StartMatchScreenState extends ConsumerState<StartMatchScreen> {
  late final DatabaseHelper dbHelper;
  Map<String, dynamic>? settings;
  late final Map<String, dynamic>? matchData;
  final List<DataRow> tableRows = [];

  final ValueNotifier<int> _countdownNotifier = ValueNotifier<int>(0);
  // Beep on 3, 2, 1 of the Get Ready countdown (sound loaded ahead). Each beep
  // stops and restarts it: the Honor reports "complete" ~1.7 s late, and a play
  // before that is ignored. ReleaseMode.stop keeps it loaded. Not lowLatency:
  // it never reports completion.
  final AudioPlayer _beep = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
  static final _beepSound = AssetSource('sounds/timetick.mp3');

  // Start was pressed on this screen. Until then the timer and the punches
  // still hold the previous match, which is not shown here.
  bool _started = false;
  // From Start until "Get Ready!" closes the timer still holds the previous match.
  bool _gettingReady = false;
  // Saved without a fight: the opponent did not show up.
  MatchResult? _walkover;
  bool _resultSheetOpen = false;

  static const int start = 1, pause = 2, resume = 3, end = 5;

  @override
  void initState() {
    super.initState();
    dbHelper = ref.read(databaseHelperProvider);
    matchData = widget.match;
    _loadSettings();
    // _loadHistory();
  }

  @override
  void dispose() {
    _keepScreenOn(false);
    _countdownNotifier.dispose();
    _beep.dispose();
    super.dispose();
  }

  /// On from Start to the end of the match, pauses and breaks too: a phone that
  /// locks itself can lose punches. Afterwards the phone's own setting applies.
  void _keepScreenOn(bool on) => unawaited(
    WakelockPlus.toggle(enable: on).catchError(
      (Object e, StackTrace st) => _captureSentryException(e, stackTrace: st),
    ),
  );

  /// Only call setState if still mounted.
  void _safeSetState(VoidCallback fn) {
    if (!mounted) return;
    setState(fn);
  }

  void _captureSentryException(Object error, {StackTrace? stackTrace}) {
    if (!Sentry.isEnabled) return;
    Sentry.captureException(error, stackTrace: stackTrace);
  }

  // … rest of your methods (_loadSettings, _showCountdown, etc.) stay unchanged …
  Future<void> _loadSettings() async {
    try {
      final fetched = await dbHelper.fetchSettings();
      settings = fetched;
      _safeSetState(() {});
    } catch (e, st) {
      _captureSentryException(e, stackTrace: st);
    }
  }

  Future<void> _loadMatchAndStart(BluetoothManager mgr) async {
    final timerState = ref.read(timerStateProvider);
    final current = widget.match;
    timerState.rounds = current?['rounds'] ?? 1;
    timerState.totalRounds = timerState.rounds;
    timerState.roundTime = ((current?['roundTime'] ?? 3) * 60);
    timerState.breakTime = current?['breakTime'] ?? 60;

    try {
      final eventId = await dbHelper.insertEvent(matchId: current?['id'] ?? 0);
      timerState.initialize(dbHelper, mgr, current?['id'], eventId);
      timerState.resetServerDataEarly();
    } catch (e, st) {
      _captureSentryException(e, stackTrace: st);
    }

    // must await to get a String
    final settingsJson = await _genSettingsJson();
    mgr.sendMessageToAllConnectedDevices(settingsJson);

    if (!mounted) return;
    _showCountdown(mgr);
  }

  Future<void> _showCountdown(BluetoothManager mgr) async {
    if (!mounted || settings == null) return;
    final int totalSecs = settings!['secondsBeforeRoundBegins'] ?? 5;
    _countdownNotifier.value = totalSecs;
    unawaited(_beep.setSource(_beepSound).catchError((_) {}));

    showDialog(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      // Back must not close it: the pop below would then close the app's own
      // screen instead.
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
          title: Row(
            children: [
              Icon(Icons.hourglass_top, color: Theme.of(ctx).colorScheme.primary),
              const SizedBox(width: 8),
              const Text(
                'Get Ready!',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Starting in…',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              ValueListenableBuilder<int>(
                valueListenable: _countdownNotifier,
                builder: (_, v, _) => Text(
                  '$v',
                  style: TextStyle(
                    fontSize: 48,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(ctx).colorScheme.primary,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              ValueListenableBuilder<int>(
                valueListenable: _countdownNotifier,
                builder: (_, v, _) {
                  final progress = (totalSecs - v) / totalSecs;
                  return LinearProgressIndicator(
                    value: progress,
                    backgroundColor: Theme.of(
                      ctx,
                    ).colorScheme.surfaceContainerHighest,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      Theme.of(ctx).colorScheme.primary,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );

    // wait briefly for the dialog to mount
    await Future.delayed(const Duration(milliseconds: 10));

    for (int i = totalSecs - 1; i >= 0; i--) {
      await Future.delayed(const Duration(seconds: 1));
      if (!mounted) return;
      _countdownNotifier.value = i;
      if (i >= 1 && i <= 3) {
        unawaited(_beep.stop().then((_) => _beep.resume()).catchError((_) {}));
      }
    }

    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      _gettingReady = false;
      ref.read(timerStateProvider).startCountdown(() {
        final startJson = _genRoundJson(start);
        mgr.sendMessageToAllConnectedDevices(startJson);
      });
    }
  }

  /// End Match (only in a pause): asks who won and how, then ends the match.
  Future<void> _askResultAndEnd(BluetoothManager mgr) async {
    if (_resultSheetOpen) return;
    final timer = ref.read(timerStateProvider);
    int punches(String boxer) =>
        mgr.sensorDataList.where((m) => m.punchBy == boxer).length;

    _resultSheetOpen = true;
    final result = await showMatchResultSheet(
      context,
      subtitle: 'The match is paused at ${timer.fightTime}',
      blue: punches(DeviceConfig.blueBoxer),
      red: punches(DeviceConfig.redBoxer),
    );
    _resultSheetOpen = false;
    if (result == null || !mounted || !timer.isPaused) return;

    mgr.sendMessageToAllConnectedDevices(_genRoundJson(end));
    timer.endMatchManually(result);
  }

  /// The opponent did not show up: saves the winner of a match never played.
  /// Nothing is sent to the sensors.
  Future<void> _askWalkover() async {
    final result = await showMatchResultSheet(
      context,
      subtitle: 'The match will not be played',
      walkover: true,
    );
    if (result == null || !mounted) return;
    try {
      await dbHelper.insertEvent(
        matchId: widget.match?['id'] ?? 0,
        result: result,
      );
      _safeSetState(() => _walkover = result);
      if (mounted) unawaited(_sendWalkover(result));
    } catch (e, st) {
      _captureSentryException(e, stackTrace: st);
    }
  }

  /// The dashboard drops the previous match, as with Start, and shows the winner.
  Future<void> _sendWalkover(MatchResult result) async {
    final bluetoothManager = ref.read(bluetoothManagerProvider);
    await bluetoothManager.resetServerData();
    await bluetoothManager.sendSystemEvent(
      1,
      'MatchEnd',
      timestamp: '00:00:00',
      result: result,
    );
  }

  String _statusText(TimerState t) {
    if (_walkover case final walkover?) return walkover.announcement;
    if (!_started || _gettingReady) return 'Round 1: 0s left';
    if (t.isEndMatch) {
      return t.result?.announcement ??
          "Match Ended – total rounds ${t.totalRounds}";
    }
    final clock = t.isInBreak
        ? "Break time ${t.countdown}s left"
        : "Round ${t.round}: ${t.countdown}s left";
    return t.isPaused ? 'Paused – $clock' : clock;
  }

  String _genRoundJson(int cmd) => jsonEncode({
    'RoundStatusCommand': {'Command': cmd},
  });

  Future<String> _genSettingsJson() async {
    final s = await dbHelper.fetchSettings();
    return jsonEncode({
      'SensorSettings': {
        'FsrSensitivity': s!['fsrSensitivity'].toString(),
        'FsrThreshold': s['fsrThreshold'].toString(),
        'RoundTime': ((widget.match?['roundTime'] ?? s['roundTime']) * 60000)
            .toString(),
        'BreakTime': ((widget.match?['breakTime'] ?? s['breakTime']) * 1000)
            .toString(),
      },
    });
  }

  @override
  Widget build(BuildContext context) {
    // The screen itself listens to almost nothing: each part below listens
    // only to what it shows, so a clock tick redraws one line of text and not
    // the whole screen, which kept Dart busy ~200 ms every second (#26 B).
    final bluetoothManager = ref.read(bluetoothManagerProvider);
    final timerState = ref.read(timerStateProvider);
    final canPop = ref.watch(
      timerStateProvider.select((t) => !t.isStartButtonDisabled || t.isEndMatch),
    );
    final theme = Theme.of(context);

    // The match ended by itself ("Completed" from a sensor) while the user was
    // being asked who won: nothing left to answer.
    ref.listen(timerStateProvider.select((t) => t.isEndMatch), (_, ended) {
      if (ended) _keepScreenOn(false);
      if (ended && _resultSheetOpen) {
        Navigator.of(context, rootNavigator: true).pop();
      }
    });

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, result) {},
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Consumer(
                builder: (context, ref, _) {
                  ref.watch(
                    timerStateProvider.select(
                      (t) => (t.isEndMatch, t.isStartButtonDisabled),
                    ),
                  );
                  return StartMatchHeader(
                    matchName: matchData?['matchName'],
                    timerState: timerState,
                    theme: theme,
                  );
                },
              ),
              Container(
                height: 24,
                alignment: Alignment.center,
                // The only part redrawn on every clock tick.
                child: Consumer(
                  builder: (context, ref, _) {
                    final text = ref.watch(timerStateProvider.select(_statusText));
                    return Text(
                      text,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    );
                  },
                ),
              ),
              Consumer(
                builder: (context, ref, _) {
                  final (startOff, endOff, pauseOff, resumeOff) = ref.watch(
                    timerStateProvider.select(
                      (t) => (
                        t.isStartButtonDisabled,
                        t.isEndButtonDisabled,
                        t.isPauseButtonDisabled,
                        t.isResumeButtonDisabled,
                      ),
                    ),
                  );
                  return RoundControlsCard(
                    theme: theme,
                    isStartDisabled: startOff,
                    isEndDisabled: endOff,
                    isPauseDisabled: pauseOff,
                    isResumeDisabled: resumeOff,
                    onStart: () async {
                      _keepScreenOn(true);
                      try {
                        bluetoothManager.clearTable();
                        _safeSetState(() {
                          tableRows.clear();
                          _started = true;
                          _gettingReady = true;
                          _walkover = null;
                        });
                        await _loadSettings();
                        await _loadMatchAndStart(bluetoothManager);
                      } catch (e, st) {
                        _captureSentryException(e, stackTrace: st);
                      }
                    },
                    onEnd: () => _askResultAndEnd(bluetoothManager),
                    // The clock stops/starts at once; the screen is redrawn only
                    // after the commands have left for the sensors (#26).
                    onPause: () {
                      final json = _genRoundJson(pause);
                      final timer = ref.read(timerStateProvider);
                      final sent = bluetoothManager.sendMessageToAllConnectedDevices(json);
                      timer.pauseTimer(redraw: false);
                      timer.redrawAfter(sent);
                    },
                    onResume: () {
                      final json = _genRoundJson(resume);
                      final timer = ref.read(timerStateProvider);
                      final sent = bluetoothManager.sendMessageToAllConnectedDevices(json);
                      timer.resumeTimer();
                      timer.redrawAfter(sent);
                    },
                  );
                },
              ),

              // DATA TABLE
              Expanded(
                child: Consumer(
                  builder: (context, ref, child) {
                    // Watch the manager directly for updates (debounced by manager)
                    final manager = ref.watch(bluetoothManagerProvider);
                    final msgs = _started
                        ? manager.sensorDataList
                        : const <SensorData>[];

                    final blue = msgs
                        .where((m) => m.punchBy == DeviceConfig.blueBoxer)
                        .length;
                    final red = msgs
                        .where((m) => m.punchBy == DeviceConfig.redBoxer)
                        .length;

                    return Column(
                      children: [
                        DisplayRow(
                          fontSize: 14,
                          title:
                              'Punches ➜ ${DeviceConfig.blueBoxer}: $blue - ${DeviceConfig.redBoxer}: $red',
                        ),
                        Expanded(
                          child: MatchDataTable(
                            rows: msgs,
                            tableWidthProvider: () {
                              final w =
                                  MediaQuery.of(context).size.width * 0.95;
                              return w < 350 ? 350 : w;
                            },
                            emptyAction: _started || _walkover != null
                                ? null
                                : _walkoverButton(theme),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _walkoverButton(ThemeData theme) => Padding(
    padding: const EdgeInsets.only(top: 48),
    child: Column(
      children: [
        const Text('Opponent did not show up?'),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _askWalkover,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(180, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            side: BorderSide(color: theme.colorScheme.outline, width: 1.5),
            foregroundColor: theme.colorScheme.onSurface,
          ),
          child: const Text('Walkover', style: TextStyle(fontSize: 16)),
        ),
      ],
    ),
  );
}
