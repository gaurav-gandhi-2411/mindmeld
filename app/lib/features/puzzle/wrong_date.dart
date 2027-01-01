/// A device clock set back would open an old day's puzzle, some of which are kept out of the
/// archive. No such day is newer than the build, so the build date shows that the clock is wrong,
/// with no request to any server.
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/ready_signal.dart';

/// True when [today] is more than one day before [buildDate], both "yyyy-MM-dd". The day of slack
/// is for a player west of UTC, whose date can be one behind the build's. A [buildDate] that is
/// malformed or earlier than [AppConfig.defaultBuildDate] counts as the default.
bool isDeviceDateWrong(String today, String buildDate) {
  final floor = _parseDay(AppConfig.defaultBuildDate)!;
  final given = _parseDay(buildDate);
  final build = given != null && given.isAfter(floor) ? given : floor;
  final earliest = build.subtract(const Duration(days: 1));
  return today.compareTo(earliest.toIso8601String().substring(0, 10)) < 0;
}

/// Null unless [day] is a real date written "yyyy-MM-dd".
DateTime? _parseDay(String day) {
  final parsed = DateTime.tryParse('${day}T00:00:00Z');
  // Month 13 parses as the next January, so the date has to read back as it was written.
  return parsed != null && parsed.toIso8601String().substring(0, 10) == day ? parsed : null;
}

/// Shown in place of the board while the device says it is [date].
class WrongDateMessage extends StatefulWidget {
  const WrongDateMessage({super.key, required this.date, required this.onRetry});

  /// "yyyy-MM-dd".
  final String date;

  /// Looks at the clock again.
  final VoidCallback onRetry;

  @override
  State<WrongDateMessage> createState() => _WrongDateMessageState();
}

class _WrongDateMessageState extends State<WrongDateMessage> {
  @override
  void initState() {
    super.initState();
    signalAppReady();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<WarmerTokens>() ?? WarmerTokens.light;
    // The spaces inside the date do not break.
    final date = DateFormat('MMM\u00a0d,\u00a0y').format(DateTime.parse(widget.date));
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(WarmerSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    "Your device's date looks wrong",
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(color: tokens.text1),
                  ),
                ),
                const SizedBox(height: WarmerSpacing.md),
                Text(
                  "It says $date. Set the right date to play today's puzzle.",
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(color: tokens.text2),
                ),
                const SizedBox(height: WarmerSpacing.xl),
                FilledButton(onPressed: widget.onRetry, child: const Text('Try again')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
