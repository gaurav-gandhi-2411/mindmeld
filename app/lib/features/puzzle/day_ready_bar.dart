import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mindmeld/core/design_tokens.dart';

/// The share of the screen's height the bar may take before its message scrolls.
const double _maxHeightShare = 0.3;

/// The bar's height is never capped below this: Play and a few lines of large text need it.
const double _minMaxHeight = 160;

/// Says that a new day's puzzle is there while the board still shows [day]'s.
///
/// With a game going on the board it has no button: a stray tap would leave that game, and with it
/// the streak. A game going only in the other language keeps the button and says what Play costs, so
/// that one forgotten guess there does not hide today's puzzle.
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

  /// Whether Play would cost a game: one is going, but not on this board.
  bool get _warns => going.isNotEmpty && !going.contains(lang);

  /// [cramped] is for where only the first two lines may show: what to do before Play is then said
  /// first, and shortly.
  String _message({bool cramped = false}) {
    const ready = "Today's puzzle is ready.";
    if (going.isEmpty) return ready;
    // The space inside the date does not break, so "Jan 1" stays on one line.
    final date = DateFormat('MMM\u00a0d').format(DateTime.parse(day));
    if (!_warns) return '$ready Finish this one first: it still counts for $date.';
    final other = going.first == 'hi-en' ? 'Hinglish' : 'English';
    if (cramped) return 'First finish $date $other, or it won\'t count once you tap Play. $ready';
    return '$ready Finish your $date $other game before you tap Play, or it won\'t count.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<WarmerTokens>() ?? WarmerTokens.light;
    final maxHeight = math.max(
      MediaQuery.sizeOf(context).height * _maxHeightShare,
      _minMaxHeight,
    );
    final bar = DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(top: BorderSide(color: tokens.hairline)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: WarmerSpacing.lg, vertical: WarmerSpacing.sm),
        child: LayoutBuilder(
          builder: (context, box) {
            // The long message and the button are cramped side by side on a narrow screen with
            // large text.
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            final stacked = _warns && box.maxWidth / textScale < 240;
            final message = _ScrollingMessage(
              thumbColor: tokens.text3,
              child: Semantics(
                container: true,
                liveRegion: true,
                child: Text(
                  _message(cramped: stacked),
                  style: theme.textTheme.bodyMedium?.copyWith(color: tokens.text1),
                ),
              ),
            );
            if (going.contains(lang)) return Row(children: [Expanded(child: message)]);
            final play = FilledButton(onPressed: onPlay, child: const Text('Play'));
            if (stacked) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(child: message),
                  const SizedBox(height: WarmerSpacing.sm),
                  Align(alignment: Alignment.centerRight, child: play),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: message),
                const SizedBox(width: WarmerSpacing.md),
                play,
              ],
            );
          },
        ),
      ),
    );
    return ConstrainedBox(constraints: BoxConstraints(maxHeight: maxHeight), child: bar);
  }
}

/// [child], scrolling with a scroll bar in view when there is not room for all of it.
class _ScrollingMessage extends StatefulWidget {
  const _ScrollingMessage({required this.thumbColor, required this.child});

  /// Set by hand: the theme's own is too faint to be seen on the bar, above all in the dark.
  final Color thumbColor;

  final Widget child;

  @override
  State<_ScrollingMessage> createState() => _ScrollingMessageState();
}

class _ScrollingMessageState extends State<_ScrollingMessage> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawScrollbar(
        controller: _controller,
        thumbVisibility: true,
        thumbColor: widget.thumbColor,
        thickness: WarmerSpacing.xs,
        radius: const Radius.circular(WarmerRadius.xs),
        child: SingleChildScrollView(controller: _controller, child: widget.child),
      );
}
