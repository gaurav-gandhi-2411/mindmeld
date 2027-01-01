import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mindmeld/core/design_tokens.dart';

/// Says that a new day's puzzle is there while the board still shows [day]'s.
///
/// With a game going it has no button: a stray tap would leave that game, and with it the streak.
class DayReadyBar extends StatelessWidget {
  const DayReadyBar({
    super.key,
    required this.day,
    required this.lang,
    required this.going,
    required this.onPlay,
  });

  /// The day on the board, "yyyy-MM-dd".
  final String day;

  /// The language on the board.
  final String lang;

  /// The languages with a game going on [day].
  final Set<String> going;

  final VoidCallback onPlay;

  String get _message {
    const ready = "Today's puzzle is ready.";
    if (going.isEmpty) return ready;
    // The space inside the date does not break, so "Jan 1" stays on one line.
    final date = DateFormat('MMM\u00a0d').format(DateTime.parse(day));
    if (going.contains(lang)) return '$ready Finish this one first: it still counts for $date.';
    final other = going.first == 'hi-en' ? 'Hinglish' : 'English';
    return '$ready Your $other game still counts for $date.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<WarmerTokens>() ?? WarmerTokens.light;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: WarmerSpacing.lg, vertical: WarmerSpacing.sm),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                liveRegion: true,
                child: Text(
                  _message,
                  style: theme.textTheme.bodyMedium?.copyWith(color: tokens.text1),
                ),
              ),
            ),
            if (going.isEmpty) ...[
              const SizedBox(width: WarmerSpacing.md),
              FilledButton(onPressed: onPlay, child: const Text('Play')),
            ],
          ],
        ),
      ),
    );
  }
}
