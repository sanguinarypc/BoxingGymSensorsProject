// lib/screens/round_controls_card.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Shows only the buttons that work now: Start, or Pause, or Resume and End.
class RoundControlsCard extends StatefulWidget {
  final ThemeData theme;
  final bool isStartDisabled, isEndDisabled, isPauseDisabled, isResumeDisabled;
  final VoidCallback onStart, onEnd, onPause, onResume;

  const RoundControlsCard({
    super.key,
    required this.theme,
    required this.isStartDisabled,
    required this.isEndDisabled,
    required this.isPauseDisabled,
    required this.isResumeDisabled,
    required this.onStart,
    required this.onEnd,
    required this.onPause,
    required this.onResume,
  });

  /// After the buttons change, taps are ignored this long: the second tap of a
  /// double tap on Pause would land on Resume, which takes its place.
  static const tapGuard = Duration(milliseconds: 500);

  @override
  State<RoundControlsCard> createState() => _RoundControlsCardState();
}

enum _Buttons { start, pause, resumeEnd }

class _RoundControlsCardState extends State<RoundControlsCard> {
  Timer? _guard;

  static _Buttons _shown(RoundControlsCard card) => !card.isStartDisabled
      ? _Buttons.start
      : !card.isResumeDisabled
      ? _Buttons.resumeEnd
      : _Buttons.pause;

  @override
  void didUpdateWidget(RoundControlsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shown(oldWidget) == _shown(widget)) return;
    _guard?.cancel();
    _guard = Timer(RoundControlsCard.tapGuard, () => setState(() {}));
  }

  @override
  void dispose() {
    _guard?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final shown = _shown(widget);
    return Card(
      color: theme.cardColor,
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 4.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Round Controls',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                if (shown == _Buttons.pause)
                  const Expanded(
                    child: Text(
                      'Pause to end the match',
                      textAlign: TextAlign.end,
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
              child: IgnorePointer(
                ignoring: _guard?.isActive ?? false,
                child: Row(
                  children: switch (shown) {
                    _Buttons.start => [_main('Start Match', widget.onStart)],
                    _Buttons.pause => [
                      _main(
                        'Pause Match',
                        widget.isPauseDisabled ? null : widget.onPause,
                      ),
                    ],
                    _Buttons.resumeEnd => [
                      _main('Resume Match', widget.onResume, fontSize: 22),
                      const SizedBox(width: 24),
                      _end(),
                    ],
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static final _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
  );
  static const double _height = 96;

  Widget _main(String label, VoidCallback? onPressed, {double fontSize = 24}) {
    final theme = widget.theme;
    return Expanded(
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          minimumSize: const Size.fromHeight(_height),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          shape: _shape,
          backgroundColor: theme.colorScheme.primary,
          foregroundColor: theme.colorScheme.onPrimary,
          elevation: 6,
          shadowColor: theme.shadowColor,
          surfaceTintColor: theme.colorScheme.primaryContainer,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: fontSize),
        ),
      ),
    );
  }

  Widget _end() {
    // The dark theme's card needs a lighter red.
    final red = widget.theme.brightness == Brightness.dark
        ? const Color(0xFFF2B8B5)
        : const Color(0xFFB3261E);
    return OutlinedButton(
      onPressed: widget.isEndDisabled ? null : widget.onEnd,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(_height, _height),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        shape: _shape,
        side: BorderSide(color: red, width: 1.5),
        foregroundColor: red,
      ),
      child: const Text(
        'End\nMatch',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 16),
      ),
    );
  }
}
