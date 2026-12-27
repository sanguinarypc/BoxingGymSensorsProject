// lib/widgets/match_result_sheet.dart
import 'package:box_sensors/Themes/app_themes.dart';
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/utils/device_config.dart';
import 'package:material_ui/material_ui.dart';

enum _Step { who, how, count, noWinner, walkover, confirm }

/// Asks who won and how, in a sheet from the bottom. Null when closed without
/// an answer. With [changeFrom] it changes a saved result: it also offers
/// misconduct (DQB, decided after the match) and asks to confirm.
Future<MatchResult?> showMatchResultSheet(
  BuildContext context, {
  required String subtitle,
  int blue = 0,
  int red = 0,
  bool walkover = false,
  MatchResult? changeFrom,
}) => showModalBottomSheet<MatchResult>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => MatchResultSheet(
    subtitle: subtitle,
    blue: blue,
    red: red,
    walkover: walkover,
    changeFrom: changeFrom,
  ),
);

class MatchResultSheet extends StatefulWidget {
  const MatchResultSheet({
    super.key,
    required this.subtitle,
    required this.blue,
    required this.red,
    required this.walkover,
    this.changeFrom,
  });

  final String subtitle;
  final int blue, red;
  final bool walkover;
  final MatchResult? changeFrom;

  @override
  State<MatchResultSheet> createState() => _MatchResultSheetState();
}

class _MatchResultSheetState extends State<MatchResultSheet> {
  static const _blue = DeviceConfig.blueBoxer, _red = DeviceConfig.redBoxer;
  static const _gap = SizedBox(height: 12);

  late _Step _step = widget.walkover ? _Step.walkover : _Step.who;
  String _winner = '';
  late MatchResult _picked;

  void _go(_Step step) => setState(() => _step = step);

  void _chooseWinner(String winner) {
    _winner = winner;
    _go(_Step.how);
  }

  void _finish(MatchResult result) {
    if (widget.changeFrom == null) {
      Navigator.of(context).pop(result);
    } else {
      _picked = result;
      _go(_Step.confirm);
    }
  }

  void _byCount(WinMethod method) =>
      _finish(MatchResult.fromCounts(widget.blue, widget.red, method));

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: switch (_step) {
          _Step.who => _who(),
          _Step.walkover => _walkover(),
          _Step.how => _list('How did $_winner win?', [
            _row('Knockout', 'Counted out (KO)', WinMethod.knockout),
            _row(
              'Referee stoppage',
              'Referee stopped the match (RSC)',
              WinMethod.refereeStoppage,
            ),
            _row('Injury', 'Could not continue (RSC-I)', WinMethod.injury),
            _row(
              'Gave up',
              'Boxer or corner gave up (ABD)',
              WinMethod.abandonment,
            ),
            _row(
              'Disqualification',
              '$_loser was disqualified (DSQ)',
              WinMethod.disqualification,
            ),
            if (widget.changeFrom != null)
              _row(
                'Misconduct',
                '$_loser, by official decision (DQB)',
                WinMethod.misconduct,
              ),
          ]),
          _Step.count => _list('Why did the match stop?', [
            _row('Stopped early', 'Winner by punch count', WinMethod.punchCount),
            _row(
              'Accidental foul',
              'Injury, winner by punch count',
              WinMethod.accidentalFoul,
            ),
          ]),
          _Step.noWinner => _list('Why is there no winner?', [
            _row(
              'Double knockout',
              'Both boxers counted out (DKO)',
              WinMethod.doubleKnockout,
            ),
            _row(
              'Both disqualified',
              'Both boxers lose (BDSQ)',
              WinMethod.bothDisqualified,
            ),
            _row(
              'Match cancelled',
              'Stopped for another reason, no result',
              WinMethod.cancelled,
            ),
          ]),
          _Step.confirm => _confirm(widget.changeFrom!),
        },
      ),
    ),
  );

  String get _loser => _winner == _blue ? _red : _blue;

  List<Widget> _who() => [
    _title('Who won?'),
    _subtitle(widget.subtitle),
    ..._boxers(_chooseWinner),
    _outlined(
      'By punch count',
      () => _go(_Step.count),
      detail: '$_blue ${widget.blue} – $_red ${widget.red}',
    ),
    _gap,
    _outlined('No winner', () => _go(_Step.noWinner)),
    const SizedBox(height: 24),
    _back(
      widget.changeFrom == null ? 'Back to match' : 'Cancel',
      () => Navigator.of(context).pop(),
    ),
  ];

  List<Widget> _walkover() => [
    _title('Who won by walkover?'),
    _subtitle(widget.subtitle),
    ..._boxers((winner) => _finish(MatchResult(winner, WinMethod.walkover))),
    _gap,
    _back(
      widget.changeFrom == null ? 'Back' : 'Cancel',
      () => Navigator.of(context).pop(),
    ),
  ];

  List<Widget> _list(String title, List<Widget> rows) => [
    _title(title),
    const SizedBox(height: 8),
    for (final (i, row) in rows.indexed) ...[
      if (i > 0) const Divider(height: 1),
      row,
    ],
    _gap,
    _back('Back', () => _go(_Step.who)),
  ];

  List<Widget> _confirm(MatchResult from) => [
    _title('Change result?'),
    const SizedBox(height: 16),
    const Text('From'),
    _result(from),
    const SizedBox(height: 16),
    const Text('To'),
    _result(_picked),
    const SizedBox(height: 16),
    const Text('Punches, round and time stay the same.'),
    const SizedBox(height: 16),
    _filled('Change result', () => Navigator.of(context).pop(_picked)),
    _gap,
    _back('Cancel', () => Navigator.of(context).pop()),
  ];

  Widget _result(MatchResult result) => Text(
    result.text.isEmpty ? 'No result' : result.text,
    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
  );

  Widget _title(String text) => Text(
    text,
    textAlign: TextAlign.center,
    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
  );

  Widget _subtitle(String text) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 16),
    child: Text(text, textAlign: TextAlign.center),
  );

  List<Widget> _boxers(ValueChanged<String> onPick) => [
    _filled(_blue, () => onPick(_blue), color: DeviceColors.of(Theme.of(context)).blueButton),
    _gap,
    _filled(_red, () => onPick(_red), color: DeviceColors.of(Theme.of(context)).redButton),
    _gap,
  ];

  static final _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  );
  static const _size = Size.fromHeight(56);
  static const _label = TextStyle(fontSize: 18, fontWeight: FontWeight.w500);

  Widget _filled(String text, VoidCallback onPressed, {Color? color}) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: _size,
        shape: _shape,
        backgroundColor: color ?? scheme.primary,
        foregroundColor: color == null ? scheme.onPrimary : Colors.white,
      ),
      child: Text(text, style: _label),
    );
  }

  Widget _outlined(String text, VoidCallback onPressed, {String? detail}) {
    final scheme = Theme.of(context).colorScheme;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: detail == null ? _size : const Size.fromHeight(64),
        shape: _shape,
        side: BorderSide(color: scheme.outline, width: 1.5),
        foregroundColor: scheme.onSurface,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, style: _label),
          if (detail != null) Text(detail, style: const TextStyle(fontSize: 14)),
        ],
      ),
    );
  }

  Widget _back(String text, VoidCallback onPressed) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: _size,
        shape: _shape,
        backgroundColor: scheme.surfaceContainerHighest,
        foregroundColor: scheme.onSurface,
      ),
      child: Text(text, style: _label),
    );
  }

  Widget _row(String title, String detail, WinMethod method) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    minTileHeight: 64,
    title: Text(title, style: _label),
    subtitle: Text(detail, style: const TextStyle(fontSize: 14)),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => method.byCount
        ? _byCount(method)
        : _finish(MatchResult(method.noWinner ? '' : _winner, method)),
  );
}
