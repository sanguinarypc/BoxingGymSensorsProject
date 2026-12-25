// lib/screens/select_match_event_type_screen.dart
import 'package:material_ui/material_ui.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/services/data_distribution_service.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/services/providers.dart';
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/widgets/display_row.dart';
import 'package:box_sensors/widgets/match_result_sheet.dart';
import 'package:box_sensors/screens/rounds_of_match_screen.dart';
import 'package:box_sensors/utils/device_config.dart';

class SelectMatchEventTypeScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> match;
  const SelectMatchEventTypeScreen({super.key, required this.match});

  @override
  ConsumerState<SelectMatchEventTypeScreen> createState() =>
      _MatchEventTypesScreenState();
}

class _MatchEventTypesScreenState
    extends ConsumerState<SelectMatchEventTypeScreen> {
  late final DatabaseHelper dbHelper;
  late Future<List<Map<String, dynamic>>> _futureEvents;

  /// The "No answer" message, open until Retry, the X or leaving this screen.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _noAnswer;
  late ScaffoldMessengerState _messenger;

  @override
  void initState() {
    super.initState();
    dbHelper = ref.read(databaseHelperProvider);
    _futureEvents = _fetchEvents();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
    // Off when another tab or screen covers this one.
    if (!TickerMode.valuesOf(context).enabled) _closeNoAnswer();
  }

  @override
  void dispose() {
    _closeNoAnswer();
    super.dispose();
  }

  /// The message belongs to this screen: on others it would hide their own.
  void _closeNoAnswer() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_messenger.mounted) _noAnswer?.close();
  });

  Future<List<Map<String, dynamic>>> _fetchEvents() async {
    try {
      // 1️⃣ load the raw events
      final rawEvents = await dbHelper.fetchEventsByMatchId(widget.match['id']);

      // 2️⃣ for each sqflite‑returned map (which is read‑only), make a mutable copy
      final enriched = <Map<String, dynamic>>[];
      for (final event in rawEvents) {
        // copy into a new, modifiable map
        final copy = Map<String, dynamic>.from(event);

        // ✔️ pass the event id (a String) into getEventPunchCounts
        final counts = await dbHelper.getEventPunchCounts(copy['id'] as String);

        copy['punchCounts'] = counts;
        enriched.add(copy);
      }

      return enriched;
    } catch (e, st) {
      debugPrint('Error fetching events: $e\n$st');
      return [];
    }
  }

  /// Safely calls setState if the widget is still mounted.
  void _safeSetState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  /// Corrects who won or how: a wrong tap at the end of the match, or an
  /// official decision taken later (DQB).
  Future<void> _changeResult(Map<String, dynamic> event) async {
    final saved = MatchResult.fromEvent(event);
    final counts = event['punchCounts'] as Map<String, int>;
    final result = await showMatchResultSheet(
      context,
      subtitle: 'Now: ${saved.text.isEmpty ? 'No result' : saved.text}',
      blue: counts[DeviceConfig.blueBoxer] ?? 0,
      red: counts[DeviceConfig.redBoxer] ?? 0,
      walkover: saved.method == WinMethod.walkover,
      changeFrom: saved,
    );
    if (result == null) return;
    await dbHelper.updateEventResult(event['id'] as String, result);
    // Only this card changes: loading the list again would scroll it to the top.
    _safeSetState(() {
      event['winner'] = result.winner;
      event['winMethod'] = result.method?.code;
    });
    if (mounted) await _updateDashboard(event, ScaffoldMessenger.of(context));
  }

  /// Sends the saved result of [event] to the dashboard and tells how it went.
  Future<void> _updateDashboard(
    Map<String, dynamic> event,
    ScaffoldMessengerState messenger,
  ) async {
    final counts = event['punchCounts'] as Map<String, int>;
    final update = await DataDistributionService(dbHelper).updateResult(
      startedAt: event['timestamp'] as int,
      blue: counts[DeviceConfig.blueBoxer] ?? 0,
      red: counts[DeviceConfig.redBoxer] ?? 0,
      result: MatchResult.fromEvent(event),
    );
    if (!messenger.mounted) return;
    final noAnswer = update == DashboardUpdate.noAnswer;
    final stays =
        noAnswer && mounted && TickerMode.valuesOf(context).enabled;
    messenger.hideCurrentSnackBar();
    final message = messenger.showSnackBar(
      SnackBar(
        content: Text(switch (update) {
          DashboardUpdate.updated =>
            'Result changed.\nThe dashboard is updated too.',
          DashboardUpdate.notFound =>
            'Result changed on this phone.\nThis match is not on the dashboard.',
          DashboardUpdate.wrongKey =>
            'Result changed on this phone.\nWrong dashboard key.',
          DashboardUpdate.noAnswer =>
            'Result changed on this phone.\nNo answer from the dashboard.',
          DashboardUpdate.notUsed => 'Result changed.',
        }),
        duration: Duration(seconds: noAnswer ? 10 : 4),
        persist: stays,
        showCloseIcon: stays,
        // Retry and the X stay beside the text, on two lines.
        actionOverflowThreshold: 1,
        padding: stays ? const EdgeInsets.fromLTRB(16, 14, 0, 14) : null,
        action: noAnswer
            ? SnackBarAction(
                label: 'Retry',
                onPressed: () => _updateDashboard(event, messenger),
              )
            : null,
      ),
    );
    if (!stays) return;
    _noAnswer = message;
    message.closed.then((_) {
      if (_noAnswer == message) _noAnswer = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            DisplayRow(
              title: 'Game Events',
              actions: [
                IconButton(
                  icon: Icon(Icons.refresh, color: theme.colorScheme.onSurface),
                  onPressed: () {
                    _safeSetState(() {
                      _futureEvents = _fetchEvents();
                    });
                  },
                ),
                IconButton(
                  icon: Icon(
                    Icons.arrow_back,
                    color: theme.colorScheme.onSurface,
                  ),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            DisplayRow(
              fontSize: 14,
              title: '${widget.match['matchName']} Event',
            ),
            Expanded(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _futureEvents,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: Text(
                        "Error fetching events:\n${snapshot.error}",
                        style: TextStyle(color: theme.colorScheme.error),
                        textAlign: TextAlign.center,
                      ),
                    );
                  }
                  final events = snapshot.data ?? [];
                  if (events.isEmpty) {
                    return const Center(child: Text('No events found'));
                  }
                  return Scrollbar(
                    child: ListView.builder(
                      itemCount: events.length,
                      itemBuilder: (context, index) {
                        final event = events[index];
                        final date = DateTime.fromMillisecondsSinceEpoch(
                          event['timestamp'],
                        );
                        final formattedDate =
                            '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} '
                            '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}:${date.second.toString().padLeft(2, '0')}';
                        final counts =
                            event['punchCounts'] as Map<String, int>?;
                        final result = MatchResult.fromEvent(event);

                        return Card(
                          color: theme.cardColor,
                          margin: const EdgeInsets.symmetric(
                            vertical: 4,
                            horizontal: 12,
                          ),
                          elevation: 6,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: theme.colorScheme.outline,
                              width: 1,
                            ),
                          ),
                          child: ListTile(
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => RoundsOfMatchScreen(
                                    match: widget.match,
                                    eventId: event['id'],
                                  ),
                                ),
                              );
                            },
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Match Game played:',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ),
                                OutlinedButton(
                                  onPressed: () => _changeResult(event),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    side: BorderSide(
                                      color: theme.colorScheme.outline,
                                    ),
                                    foregroundColor: theme.colorScheme.primary,
                                  ),
                                  child: const Text(
                                    'Change result',
                                    style: TextStyle(fontSize: 14),
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Time played: $formattedDate',
                                  style: TextStyle(
                                    fontSize: 16,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                                RichText(
                                  text: TextSpan(
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: 'Winner:  ',
                                        style: TextStyle(
                                          color: theme.colorScheme.primary,
                                        ),
                                      ),
                                      TextSpan(
                                        text: result.text,
                                        style: TextStyle(
                                          color: theme.colorScheme.surfaceTint,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  result.method == WinMethod.walkover
                                      ? 'Finished: Not started'
                                      : event['finishedAtRound'] == null
                                      ? 'Finished: —'
                                      : 'Finished: Round ${event['finishedAtRound']} of ${widget.match['rounds']} · Time ${event['totalTime']}',
                                  style: TextStyle(
                                    fontSize: 16,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                                if (counts != null)
                                  Text(
                                    'Punches ➜ ${DeviceConfig.blueBoxer}: ${counts[DeviceConfig.blueBoxer] ?? 0} - '
                                    '${DeviceConfig.redBoxer}: ${counts[DeviceConfig.redBoxer] ?? 0}',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: theme.colorScheme.onSurface,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
