import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/packs/pack_selector_screen.dart';
import 'package:mindmeld/features/packs/packs_entry_banner.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:mindmeld/features/win/win_screen.dart';

/// Past puzzle dates to list, newest first: the first puzzle day up to the day before [now].
///
/// Days missing from [published] had no puzzle, or are kept out of the archive. Null means the published
/// list could not be read; which days are kept out is then unknown, so none is listed.
List<String> archiveDates(DateTime now, Set<String>? published) {
  if (published == null) return const [];
  final start = DateTime.parse('${ArchiveScreen.startDate}T00:00:00Z');
  return [
    for (var d = DateTime.utc(now.year, now.month, now.day - 1);
        !d.isBefore(start);
        d = d.subtract(const Duration(days: 1)))
      d.toIso8601String().substring(0, 10),
  ].where(published.contains).toList();
}

/// Archive screen — lists past daily puzzles for replay ("Practice" tab).
///
/// Uses the same [PuzzleScreen] with [isPractice] = true so that archive
/// plays do not affect the player's daily stats or streak — see
/// `AppPersistence`'s day-state/stats separation and
/// `flow_hardening_test.dart`'s "S24: practice mode does not affect daily
/// stats" for the proof this isolation holds.
class ArchiveScreen extends StatefulWidget {
  const ArchiveScreen({
    super.key,
    required this.lang,
    required this.today,
    this.active = true,
    this.payloadClient,
  });

  final String lang;

  /// The day being played; earlier days are listed.
  final DateTime today;

  /// Test override; defaults to the live [PayloadClient].
  final PayloadClient? payloadClient;

  /// Whether this tab is the currently-selected destination in the app
  /// shell's `IndexedStack`.
  ///
  /// [ArchiveScreen] is mounted eagerly at boot (all `IndexedStack` children
  /// build regardless of which index is selected) — but unlike a cheap
  /// single-row read, its own `_loadSolvedStates()` fires one SQLite query
  /// per available date (dozens once the game has been live a while, via
  /// `Future.wait`). Firing all of those unconditionally in `initState`
  /// means every app boot pays that cost immediately, racing Firebase/
  /// Analytics initialization on the SAME boot frame, real Vercel-production
  /// incident: this caused the app to hang before its first frame ever
  /// painted (`<flt-glass-pane>` never appeared) — see PLAN.md's
  /// spec-warmer-closeout.md WORKSTREAM 3/4 entry for the full incident.
  /// [active] defers the query until the player actually opens this tab;
  /// defaults to `true` so direct usages (tests, any non-tabbed embedding)
  /// still load immediately as before.
  final bool active;

  static const startDate = '2026-06-12';

  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends State<ArchiveScreen> {
  Map<String, DayState?>? _solvedStates;
  List<String> _dates = const [];

  /// The published list could not be read; [_solvedStates] is then null, so opening the tab again
  /// also retries.
  bool _listFailed = false;
  late final PayloadClient _client = widget.payloadClient ?? PayloadClient();

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_loadSolvedStates());
  }

  @override
  void didUpdateWidget(ArchiveScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lang != widget.lang || oldWidget.today != widget.today) {
      _solvedStates = null;
      _listFailed = false;
      if (widget.active) unawaited(_loadSolvedStates());
      return;
    }
    // Lazy first load: this screen mounts (and this callback can fire)
    // before the player ever opens the tab, so only load once it actually
    // becomes the visible destination (or was already active on mount, via
    // initState above) — never on an inactive rebuild.
    final becameActive = widget.active && !oldWidget.active;
    if (becameActive && _solvedStates == null) {
      unawaited(_loadSolvedStates());
    }
  }

  /// Loads each date's saved [DayState] (if any) so the list can show a
  /// solved/gave-up/unplayed indicator per puzzle. Archive plays are saved
  /// via the same `saveDayState` day-state store as the daily puzzle
  /// (keyed by date), just never routed through `recordWin`/`recordLoss` —
  /// see [PuzzleScreen.isPractice].
  Future<void> _loadSolvedStates() async {
    final lang = widget.lang;
    final today = widget.today;
    final published = await _client.publishedDates(lang, forArchive: true);
    final dates = archiveDates(today, published);
    // Parallel, not sequential — the date range only grows over the game's
    // lifetime, and awaiting one query at a time would make this screen's
    // load time scale linearly with how long the game has been live.
    final loaded = await Future.wait(
      dates.map(
        (date) => AppPersistence.instance.loadDayState(date, lang),
      ),
    );
    // A new language or day while loading starts its own load; drop this one.
    if (!mounted || lang != widget.lang || today != widget.today) return;
    setState(() {
      _dates = dates;
      _listFailed = published == null;
      _solvedStates = _listFailed ? null : Map.fromIterables(dates, loaded);
    });
  }

  void _retryList() {
    setState(() => _listFailed = false);
    unawaited(_loadSolvedStates());
  }

  Future<void> _playDate(BuildContext context, String date) async {
    DailyPayload? played;
    // A day already finished may have been the daily game or a practice one: the saved state does
    // not say which, so its result is not called practice. One finished from here was.
    // Read now, not from the list: the Puzzle tab may have finished the day since it loaded.
    // Not awaited here, so that a second tap cannot get in ahead of the page opening.
    final before = AppPersistence.instance.loadDayState(date, widget.lang);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (routeContext) => PuzzleScreen(
          lang: widget.lang,
          date: date,
          isPractice: true,
          payloadClient: _client,
          onPayloadLoaded: (payload) => played = payload,
          onWin: () => _showResult(routeContext, date, played!, won: true, before: before),
          onLoss: () => _showResult(routeContext, date, played!, won: false, before: before),
        ),
      ),
    );
    // Refresh solved-state after returning, in case this date was just played.
    unawaited(_loadSolvedStates());
  }

  /// Replaces the puzzle route with the win or loss screen, so that Back leads to the list. No
  /// streak, bot or group is passed in: a replayed day counts towards none of them.
  Future<void> _showResult(
    BuildContext routeContext,
    String date,
    DailyPayload payload, {
    required bool won,
    required Future<DayState?> before,
  }) async {
    final lang = widget.lang;
    final practised = !((await before)?.isFinished ?? false);
    final state = await AppPersistence.instance.loadDayState(date, lang);
    // The player may have gone back while the win was flashing.
    if (state == null || !routeContext.mounted || !ModalRoute.of(routeContext)!.isCurrent) return;
    final secret = PayloadCodec.decodeSecret(payload);
    final packName = practised ? AppConfig.practiceLabel : null;
    Navigator.of(routeContext).pushReplacement(
      MaterialPageRoute<void>(
        builder: (screenContext) => won
            ? WinScreen(
                secret: secret,
                guesses: state.guesses,
                lang: lang,
                date: date,
                onPlayAgain: () => Navigator.of(screenContext).pop(),
                parGuesses: payload.parGuesses,
                maxGuesses: payload.maxGuesses,
                hintsUsed: state.hintsUsed,
                packName: packName,
              )
            : LossScreen(
                secret: secret,
                guesses: state.guesses,
                lang: lang,
                date: date,
                onClose: () => Navigator.of(screenContext).pop(),
                parGuesses: payload.parGuesses,
                maxGuesses: payload.maxGuesses,
                hintsUsed: state.hintsUsed,
                gaveUp: state.gaveUp,
                packName: packName,
              ),
      ),
    );
  }

  void _openPacks(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PackSelectorScreen(lang: widget.lang),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dates = _dates;
    final colorScheme = Theme.of(context).colorScheme;
    final tokens =
        Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;
    return Scaffold(
      appBar: AppBar(title: const Text('Practice')),
      body: Column(
        children: [
          PacksEntryBanner(onTap: () => _openPacks(context)),
          Expanded(
            child: _listFailed
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(WarmerSpacing.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.cloud_off_outlined, size: 48, color: tokens.text3),
                          const SizedBox(height: WarmerSpacing.md),
                          Text(
                            "Couldn't load past puzzles. Check your connection and try again.",
                            textAlign: TextAlign.center,
                            style: TextStyle(color: tokens.text2),
                          ),
                          const SizedBox(height: WarmerSpacing.lg),
                          FilledButton(onPressed: _retryList, child: const Text('Retry')),
                        ],
                      ),
                    ),
                  )
                : _solvedStates == null
                ? const Center(child: CircularProgressIndicator())
                : dates.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(WarmerSpacing.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.history_outlined,
                            size: 48,
                            color: tokens.text3,
                          ),
                          const SizedBox(height: WarmerSpacing.md),
                          Text(
                            'No past puzzles available yet.\nCheck back tomorrow!',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: tokens.text2),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: dates.length,
                    itemBuilder: (ctx, i) {
                      final date = dates[i];
                      final dt = DateTime.parse(date);
                      final formatted = DateFormat('EEEE, MMM d').format(dt);
                      final puzzleNum =
                          dt
                              .difference(
                                DateTime.parse(ArchiveScreen.startDate),
                              )
                              .inDays +
                          1;
                      final state = _solvedStates?[date];
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: colorScheme.surfaceContainerHighest,
                          child: Text(
                            '#$puzzleNum',
                            style: TextStyle(fontSize: 12, color: tokens.text2),
                          ),
                        ),
                        title: Text('Puzzle #$puzzleNum'),
                        subtitle: Text(
                          state == null
                              ? formatted
                              : state.won
                              ? '$formatted · Solved in ${state.guesses.length + state.hintsUsed}'
                              : state.gaveUp
                              ? '$formatted · Not solved'
                              : '$formatted · In progress',
                        ),
                        trailing: state != null && state.won
                            ? Icon(Icons.check_circle, color: tokens.win.text)
                            : state != null && state.gaveUp
                            ? Icon(
                                Icons.remove_circle_outline,
                                color: tokens.text3,
                              )
                            : const Icon(Icons.chevron_right),
                        onTap: () => _playDate(ctx, date),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
