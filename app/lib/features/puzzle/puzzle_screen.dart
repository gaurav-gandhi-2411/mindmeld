import 'dart:async';
import 'dart:developer' as dev;
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:intl/intl.dart';
import 'package:mindmeld/ads/rewarded_ad_service.dart';
import 'package:mindmeld/analytics/firebase_exporter.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/error_kind.dart';
import 'package:mindmeld/core/hints.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/core/ready_signal.dart';
import 'package:mindmeld/core/rival_state.dart';
import 'package:mindmeld/features/branding/heat_rings_mark.dart';
import 'package:mindmeld/features/onboarding/first_run.dart';
import 'package:mindmeld/features/onboarding/onboarding_config.dart';
import 'package:mindmeld/features/packs/pack_selector_screen.dart';
import 'package:mindmeld/features/packs/packs_entry_banner.dart';
import 'package:mindmeld/iap/entitlements.dart';
import 'package:mindmeld/iap/iap_stub_adapter.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:mindmeld/stubs/analytics_stub.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'guess_tile.dart';

/// Minimum guesses before the "give up" option is unlocked.
const int _giveUpMinGuesses = 1;

/// Said wherever an older puzzle is shown because today's is missing.
/// The space inside the date does not break, so "Dec 28" stays on one line.
/// Once the date has passed the board's day, only the second sentence is still true.
String standInNotice(String date, {bool dayPassed = false}) =>
    '${dayPassed ? '' : "Today's puzzle isn't ready yet. "}'
    'This is the one from ${DateFormat('MMM\u00a0d').format(DateTime.parse(date))}, for practice.'
    '${dayPassed ? '' : ' Your streak is safe.'}';

/// Main puzzle screen: guess input, history, hints, give-up.
class PuzzleScreen extends StatefulWidget {
  const PuzzleScreen({
    super.key,
    required this.lang,
    required this.date,
    required this.onWin,
    required this.onLoss,
    this.onPayloadLoaded,
    this.onStandIn,
    this.onStandInFinished,
    this.onSaved,
    this.dayPassed = false,
    this.payloadClient,
    this.hintGate,
    this.iapGateway,
    this.isPractice = false,
    this.exporter,
    this.packId,
    this.packIdx,
    this.packTitle,
    this.isOnboarding = false,
    this.onSkip,
    this.rivalEnabled,
    this.active = true,
  })  : assert(packId == null || packIdx != null,
            'packIdx is required when packId is set'),
        assert(!isOnboarding || onSkip != null,
            'onSkip is required when isOnboarding is true');

  final String lang;
  final String date;
  final VoidCallback onWin;

  /// Called when the player exhausts the guess budget or gives up.
  final VoidCallback onLoss;

  /// Hands over the puzzle once it has loaded, before [onWin] or [onLoss] can fire, so that the
  /// result screen needs no second download.
  final ValueChanged<DailyPayload>? onPayloadLoaded;

  /// Daily mode: told at each load which older day stands in for [date], or null when none does.
  final ValueChanged<String?>? onStandIn;

  /// The stand-in had already been finished when it loaded; true when it was won.
  final ValueChanged<bool>? onStandInFinished;

  /// Called each time the game on the board has been saved.
  final VoidCallback? onSaved;

  /// The date has moved past [date], so this is no longer today's puzzle.
  final bool dayPassed;

  /// When true, wins and losses are not recorded to persistent stats.
  final bool isPractice;

  /// Themed-pack id (phase 6c). Non-null puts the screen into "pack mode":
  /// the puzzle is fetched via [PayloadClient.fetchPack], progress is
  /// persisted to the pack_progress store (never day_state/stats — see
  /// [AppPersistence] class doc), and [packIdx]/[packTitle] must also be set.
  final String? packId;

  /// 1-based puzzle index within [packId]'s pack. Required when [packId] is set.
  final int? packIdx;

  /// Themed-pack display name shown in the app bar (phase 6c).
  final String? packTitle;

  /// True when this screen is playing the dedicated first-session onboarding
  /// puzzle (first-session-hook wave) rather than a themed pack or the daily.
  ///
  /// Callers must also set [packId]/[packIdx] (to [kOnboardingPackId]/
  /// [kOnboardingPackIdx] — see onboarding_flow.dart) so the puzzle rides the
  /// existing pack-mode persistence/stats-isolation machinery unchanged.
  final bool isOnboarding;

  /// Called when the player taps "Skip to today's puzzle" during onboarding.
  /// Required when [isOnboarding] is true; unused otherwise.
  final VoidCallback? onSkip;

  /// Optional override for the payload client (used in tests/integration tests).
  /// When null, a default [PayloadClient] is constructed (production behaviour).
  final PayloadClient? payloadClient;

  /// Optional override for the hint gate (used in tests).
  ///
  /// When non-null, this gate is used directly instead of calling
  /// [buildHintGate]. Allows tests to inject [AdMobRewardedGate] with a
  /// fake [AdLoader] without touching dart-defines.
  final HintGate? hintGate;

  /// Optional IAP gateway override (used in tests).
  ///
  /// When non-null, entitlements are fetched from this gateway instead of
  /// building one from [AppConfig]. Allows tests to grant removeAds without
  /// touching dart-defines.
  final IapGateway? iapGateway;

  /// Optional analytics exporter override (used in tests).
  ///
  /// When null, [buildAnalyticsExporter] is called to construct the default
  /// exporter based on the ANALYTICS_ENABLED dart-define flag.
  final AnalyticsExporter? exporter;

  /// Whether the bot opponent is on, from the app shell, which hears of a change in Settings at
  /// once. Null (a pushed practice puzzle) reads the saved setting when the screen opens.
  final bool? rivalEnabled;

  /// False while the app shell shows another tab over this board.
  final bool active;

  @override
  State<PuzzleScreen> createState() => _PuzzleScreenState();
}

class _PuzzleScreenState extends State<PuzzleScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  late final PayloadClient _client;
  late final HintGate _hintGate;
  late final IapGateway _iapGateway;
  late final AnalyticsExporter _analytics;
  Entitlements _entitlements = Entitlements.empty;

  @override
  void initState() {
    super.initState();
    _client = widget.payloadClient ?? PayloadClient();
    _hintGate = widget.hintGate ?? buildHintGate();
    _iapGateway = widget.iapGateway ?? buildIapGateway();
    _analytics = widget.exporter ?? buildAnalyticsExporter();
    _load();
    _loadRivalSettings();
  }

  @override
  void didUpdateWidget(PuzzleScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Practice can play the day a stand-in is from, behind this board's back. Read it again, or
    // the next save would write the board's older guesses over that game.
    if (widget.active && !oldWidget.active && _fallbackDate != null) {
      unawaited(_inTurn(() async {
        final saved = await _loadState();
        if (mounted && saved != null) setState(() => _dayState = saved);
      }));
    }
  }

  DailyPayload? _payload;
  DayState? _dayState;
  String? _inputError;

  /// Set after the player typed the answer's English name; cleared by the next guess.
  String? _nudge;
  bool _loading = true;
  bool _loadFailed = false;

  /// Date (yyyy-MM-dd) of the older puzzle being shown when today's payload
  /// was missing (B2 lookback); null when today's own puzzle is served.
  /// It is then a practice game of that day: saved under it, counted nowhere.
  String? _fallbackDate;

  /// The day of the puzzle on the board.
  String get _date => _fallbackDate ?? widget.date;

  /// True from a hint tap until [kDoubleTapTimeout] after the hint is shown, so
  /// the second tap of a double tap does not buy a second hint.
  bool _hintBusy = false;
  Timer? _hintCooldown;
  bool _submitting = false;

  /// Completes when the guess, hint or give-up being saved is done; null when none is.
  Future<void>? _turn;
  bool _rivalEnabled = true;
  String _rivalTier = 'even';

  bool get _showRival => widget.rivalEnabled ?? _rivalEnabled;

  /// Whether the player has dismissed the onboarding-mode nudge shown under
  /// the input before their first guess. Local to this widget instance —
  /// intentionally not persisted, so switching onboarding language (which
  /// remounts this widget under a new key) shows it again.
  bool _nudgeDismissed = false;

  /// True when this screen is playing a themed-pack puzzle (phase 6c) rather
  /// than the daily puzzle.
  bool get _isPackMode => widget.packId != null;

  /// True when guess/hint/give-up outcomes must NOT be written to the daily
  /// stats/streak — practice mode, pack mode and a stand-in all qualify. Pack mode
  /// additionally routes state through pack_progress instead of day_state
  /// (see [_loadState]/[_saveState]).
  bool get _skipStatsWrites =>
      widget.isPractice || _isPackMode || _fallbackDate != null;

  /// Converts a persisted [PackPuzzleState] into the local [DayState] shape
  /// used by the rest of this widget, keyed by [widget.date] (the caller
  /// passes the pack's synthetic "{packId}-{NNN}" date string).
  DayState _fromPackState(PackPuzzleState p) => DayState(
        date: widget.date,
        lang: p.lang,
        guesses: p.guesses,
        hintsUsed: p.hintsUsed,
        won: p.won,
        gaveUp: p.gaveUp,
        revealedHints: p.revealedHints,
      );

  PackPuzzleState _toPackState(DayState d) => PackPuzzleState(
        packId: widget.packId!,
        idx: widget.packIdx!,
        lang: d.lang,
        guesses: d.guesses,
        hintsUsed: d.hintsUsed,
        won: d.won,
        gaveUp: d.gaveUp,
        revealedHints: d.revealedHints,
      );

  /// Loads persisted state via the pack_progress path in pack mode, or
  /// day_state otherwise.
  Future<DayState?> _loadState() async {
    if (_isPackMode) {
      final packState = await AppPersistence.instance
          .loadPackState(widget.packId!, widget.packIdx!, widget.lang);
      return packState == null ? null : _fromPackState(packState);
    }
    return AppPersistence.instance.loadDayState(_date, widget.lang);
  }

  /// Persists [state] via the pack_progress path in pack mode, or day_state
  /// otherwise. CRITICAL INVARIANT: pack mode never calls saveDayState.
  Future<void> _saveState(DayState state) async {
    if (_isPackMode) {
      await AppPersistence.instance.savePackState(_toPackState(state));
    } else {
      await AppPersistence.instance.saveDayState(state);
    }
    widget.onSaved?.call();
    final par = _payload?.parGuesses;
    if (state.isFinished && par != null && !_skipStatsWrites && !widget.isOnboarding) {
      // Here, not on the win/loss screen: that one downloads the puzzle again first, which can fail.
      final guessesUsed = state.guesses.length + state.hintsUsed;
      await buildSocialService().keepResult(UnpostedResult(
        date: widget.date,
        outcome: state.won ? 'win' : 'loss',
        guessesUsed: guessesUsed,
        par: par,
        scoreVsPar: guessesUsed - par,
        lang: widget.lang,
      ));
    }
  }

  /// The board of the daily game: not practice, a pack or the tutorial.
  bool get _isDaily => !widget.isPractice && !_isPackMode && !widget.isOnboarding;

  Future<void> _load() async {
    try {
      // Fetch payload and entitlements concurrently.
      final payloadFuture = widget.isOnboarding
          ? _client.fetchOnboarding(widget.lang)
          : _isPackMode
              ? _client.fetchPack(widget.packId!, widget.packIdx!, widget.lang)
              : _client.fetch(widget.lang, widget.date);
      final entitlementsFuture = _iapGateway.current();
      final payloadResult = await payloadFuture;
      final entitlements = await entitlementsFuture;
      final standIn = !_isPackMode && !widget.isOnboarding && payloadResult.isFallbackDate
          ? payloadResult.servedDate
          : null;
      // A replay asks for one particular day, so another day's puzzle is no answer to it.
      if (standIn != null && widget.isPractice) throw Exception('No puzzle for ${widget.date}');
      // Before the saved state is read: it is kept under the day of the puzzle.
      _fallbackDate = standIn;
      if (_isDaily) {
        // A stand-in means the day has no puzzle; the day's own, arriving later, takes that back.
        final db = AppPersistence.instance;
        unawaited(db.noteNoPuzzleDays(widget.lang,
            add: [if (standIn != null) widget.date],
            remove: standIn == null ? widget.date : null));
        // Now, so that the answer is in before a win needs it.
        unawaited(db.checkPublishedDays(
            widget.lang, DateTime.parse(widget.date), _client.publishedDates));
      }
      final existing = await _loadState();
      if (mounted) {
        widget.onStandIn?.call(standIn);
        widget.onPayloadLoaded?.call(payloadResult.payload);
        setState(() {
          _payload = payloadResult.payload;
          _entitlements = entitlements;
          _dayState = existing ??
              DayState(
                date: _date,
                lang: widget.lang,
                guesses: [],
                hintsUsed: 0,
                won: false,
                gaveUp: false,
              );
          _loading = false;
        });
        // A finished day goes on to its result screen, which signals instead: the board would only
        // flash by.
        if (!(existing?.isFinished ?? false)) signalAppReady();

        // The shell routes a finished day from the saved state of today, which a stand-in has
        // none of, so it is told here. It shows the result once, so Back can return to the board.
        if (standIn != null && existing != null && existing.isFinished) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onStandInFinished?.call(existing.won);
          });
        }

        // Already-finished-state redirect — pack mode only. Pack mode is a
        // pushed route (Navigator.push per puzzle) with no remount loop, and
        // its puzzle-list flow relies on this redirect to skip straight past
        // an already-solved pack puzzle. Daily mode must NOT redirect here:
        // the app shell (_AppShellState._deriveResultRouting) is the single
        // owner of daily win/loss routing, derived from this same recorded
        // day_state. If this fired in daily mode too, every remount of this
        // widget (e.g. tapping Back on the win screen swaps this widget back
        // into the index-0 IndexedStack slot) would re-fire onWin/onLoss and
        // immediately bounce the player back to the result screen, making
        // the bottom nav unreachable for the rest of the day. Gating this to
        // pack mode keeps onWin/onLoss idempotent per completion in daily
        // mode — they only fire from the active-transition paths below
        // (_submitGuess / _useHint / _giveUp).
        if (_isPackMode && existing != null && existing.won) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onWin();
          });
        } else if (_isPackMode &&
            existing != null &&
            existing.isFinished &&
            !existing.won) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onLoss();
          });
        } else if (existing == null && !_skipStatsWrites) {
          // Fresh start — fire puzzle_started and check day-2 return.
          final p = payloadResult.payload;
          await _analytics.logEvent(AnalyticsEvent.puzzleStarted, {
            'lang': widget.lang,
            'day': widget.date,
            'max_guesses': p.maxGuesses ?? 0,
            'par': p.parGuesses ?? 0,
          });
          final yesterdayState = await AppPersistence.instance
              .loadDayState(_yesterday(widget.date), widget.lang);
          if (yesterdayState != null) {
            await _analytics.logEvent(AnalyticsEvent.returningPlayer, {
              'lang': widget.lang,
              'day': widget.date,
              'days_since_last_play': 1,
            });
          }
        }
      }
    } catch (e, stack) {
      // The error can name files and addresses: the debug log gets it, the player does not.
      dev.log('Puzzle load failed: ${errorKind(e)}', name: 'PuzzleScreen', stackTrace: stack);
      if (e is NoPuzzleForDay && _isDaily) {
        unawaited(AppPersistence.instance.noteNoPuzzleDays(widget.lang, add: [widget.date]));
      }
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
        signalAppReady();
      }
    }
  }

  /// Re-attempts [_load] after a failed load — the "Retry" button's action.
  /// Resets [_loadFailed]/[_loading] first so the build method falls back to
  /// the loading spinner while the retry is in flight, mirroring the state
  /// [initState] starts in.
  Future<void> _retry() async {
    setState(() {
      _loadFailed = false;
      _loading = true;
    });
    await _load();
  }

  Future<void> _loadRivalSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _rivalEnabled = prefs.getBool('rival_enabled') ?? true;
          _rivalTier = prefs.getString('rival_tier') ?? 'even';
        });
      }
    } catch (_) {
      // SharedPreferences not available in test environments without mock setup;
      // silently retain default values (_rivalEnabled=true, _rivalTier='even').
    }
  }

  String _yesterday(String date) {
    final dt = DateTime.parse(date);
    return DateFormat('yyyy-MM-dd').format(dt.subtract(const Duration(days: 1)));
  }

  Future<void> _logRivalOutcome(
    DailyPayload payload,
    List<Guess> guesses,
    int hintsUsed, {
    required bool won,
  }) async {
    final rivalD = payload.rival?.forTier(_rivalTier);
    if (rivalD == null || !_showRival) return;
    final rivalS = RivalState.fromGuesses(
      guesses: guesses,
      tierData: rivalD,
      playerWon: won,
    );
    final outcomeStr = switch (rivalS.outcome) {
      RivalOutcome.playerWon => 'player_won',
      RivalOutcome.rivalWon => 'rival_won',
      RivalOutcome.tie => 'tie',
      _ => 'unknown',
    };
    await _analytics.logEvent(AnalyticsEvent.rivalOutcome, {
      'lang': widget.lang,
      'day': widget.date,
      'guesses_used': guesses.length + hintsUsed,
      'max_guesses': payload.maxGuesses ?? 0,
      'par': payload.parGuesses ?? 0,
      'outcome': outcomeStr,
      'rival_solve_at': rivalD.solveAt,
    });
  }

  /// Runs [action] once no other guess, hint or give-up is being saved. Each reads the board,
  /// saves for a moment and writes the board back, so two at once would undo one of them. An
  /// [action] must read [_dayState] itself, and check that the game is not over.
  Future<void> _inTurn(Future<void> Function() action) async {
    while (_turn != null) {
      await _turn;
    }
    if (!mounted) return;
    final done = Completer<void>();
    _turn = done.future;
    try {
      await action();
    } finally {
      _turn = null;
      done.complete();
    }
  }

  Future<void> _submitGuess() async {
    // Before any await: a phone browser opens the keyboard only in response to a gesture.
    // With a screen reader on, the browser takes focus off the field itself; if Flutter held on to
    // it, the field would ignore everything typed next.
    if (SemanticsBinding.instance.semanticsEnabled) {
      _focusNode.unfocus();
    } else {
      _focusNode.requestFocus();
    }
    if (_submitting) return;
    final raw = _controller.text.trim().toLowerCase();
    if (raw.isEmpty) {
      _selectRejected();
      return;
    }
    final previousNudge = _nudge;
    setState(() {
      _submitting = true;
      _nudge = null;
    });
    try {
      await _inTurn(() => _playGuess(raw, previousNudge));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// Selects a turned-away entry, so that the next key typed replaces it. With a screen reader
  /// on, the field has lost focus and would be entered again at an unknown place: cleared instead.
  void _selectRejected() {
    if (SemanticsBinding.instance.semanticsEnabled) {
      _controller.clear();
    } else {
      _controller.selection =
          TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
    }
  }

  /// Only called by [_submitGuess], in turn.
  Future<void> _playGuess(String raw, String? previousNudge) async {
    final payload = _payload!;
    final state = _dayState!;

    if (state.isFinished) return;

    // Vocab lookup first (needed for rank-based duplicate detection).
    final entry = PayloadCodec.lookupWord(raw, payload);

    // The answer's English name in the Hinglish edition: right idea, wrong language. Costs no
    // guess. A word that wins is never turned away.
    if (entry?.rank != 1 && PayloadCodec.isEnglishName(raw, payload)) {
      var nudge = 'Right idea! Now say it in Hindi.';
      if (previousNudge != null) {
        nudge = '"$raw" is English too. Say it in Hindi.';
        // A live region speaks only a change, so the same word again is worded differently.
        if (nudge == previousNudge) nudge = '"$raw" is still English. Say it in Hindi.';
      }
      setState(() {
        _nudge = nudge;
        _inputError = null;
        _controller.clear();
      });
      await _analytics.logEvent(AnalyticsEvent.nudgeShown, {'lang': widget.lang});
      return;
    }

    if (entry == null) {
      setState(() => _inputError = 'Not in word list');
      _selectRejected();
      await _analytics.logEvent(AnalyticsEvent.notInWordList, {'lang': widget.lang});
      return;
    }

    // Duplicate check: compare by resolved rank, not raw string.
    // A variant spelling that resolves to the same canonical word (same rank)
    // counts as a duplicate — ranks belong to the canonical word, not the typed
    // variant. This prevents e.g. 'gana' being accepted after 'gaana' was guessed.
    if (state.guesses.any((g) => g.rank == entry.rank)) {
      setState(() => _inputError = 'Already guessed that word');
      _selectRejected();
      return;
    }

    final band = bandForRank(entry.rank, payload.n);
    // word records what the player typed (display fidelity); rank/similarity
    // belong to the canonical word resolved by the lookup.
    final guess = Guess(
      word: raw,
      rank: entry.rank,
      similarity: entry.similarity,
      band: band,
    );

    final newGuesses = [...state.guesses, guess];
    final won = entry.rank == 1;

    // Budget check: effective usage = guesses + hints already used (newState
    // has same hintsUsed as state since this is a guess, not a hint).
    final maxG = _payload!.maxGuesses;
    final budgetExhausted =
        !won && maxG != null && (newGuesses.length + state.hintsUsed) >= maxG;

    final newState = state.copyWith(
      guesses: newGuesses,
      won: won,
      gaveUp: budgetExhausted, // budget exhaustion treated as a loss
    );

    await _saveState(newState);
    await _analytics.logEvent(AnalyticsEvent.guessMade, {
      'lang': widget.lang,
      'rank': entry.rank,
      'guess_number': newGuesses.length,
      'mode': widget.isOnboarding ? 'tutorial' : (_skipStatsWrites ? 'other' : 'daily'),
    });

    // Onboarding-only funnel events — fired alongside (not instead of) the
    // generic guess_made above. Daily-only events (puzzleStarted etc.)
    // already don't fire here since onboarding rides pack mode's
    // _skipStatsWrites gate below.
    if (widget.isOnboarding) {
      if (newGuesses.length == 1) {
        await _analytics.logEvent(AnalyticsEvent.onboardingFirstGuess, {
          'lang': widget.lang,
          'rank': entry.rank,
          'band': band.label,
        });
      }
      if (won) {
        await _analytics.logEvent(AnalyticsEvent.onboardingWon, {
          'lang': widget.lang,
          'guesses_used': newGuesses.length,
        });
      }
    }

    if (won && !_skipStatsWrites) {
      await AppPersistence.instance.recordWin(
        lang: widget.lang,
        guessCount: newGuesses.length + state.hintsUsed,
        today: DateTime.parse(widget.date),
      );
      await _analytics.logEvent(AnalyticsEvent.win, {
        'lang': widget.lang,
        'day': widget.date,
        'guesses_used': newGuesses.length + state.hintsUsed,
        'max_guesses': payload.maxGuesses ?? 0,
        'par': payload.parGuesses ?? 0,
      });
      await _logPuzzleCompleted('win');
      await _logRivalOutcome(payload, newGuesses, state.hintsUsed, won: true);
    }

    if (budgetExhausted && !_skipStatsWrites) {
      await AppPersistence.instance.recordLoss(lang: widget.lang, date: widget.date);
      await _analytics.logEvent(AnalyticsEvent.loss, {
        'lang': widget.lang,
        'day': widget.date,
        'guesses_used': newGuesses.length + state.hintsUsed,
        'max_guesses': payload.maxGuesses ?? 0,
        'par': payload.parGuesses ?? 0,
      });
      await _logPuzzleCompleted('loss_budget');
      await _logRivalOutcome(payload, newGuesses, state.hintsUsed, won: false);
    }

    // The player may have left while this was saving. Everything is stored by now.
    if (!mounted) return;
    setState(() {
      _dayState = newState;
      _inputError = null;
      _controller.clear();
    });

    if (won) {
      // Brief delay so the user sees the win flash before navigating.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (mounted) widget.onWin();
    } else if (budgetExhausted) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (mounted) widget.onLoss();
    }
  }

  Future<void> _useHint() async {
    if (_hintBusy) return;
    setState(() => _hintBusy = true);
    try {
      await _inTurn(_grantHint);
    } finally {
      if (mounted) {
        _hintCooldown = Timer(kDoubleTapTimeout, () => setState(() => _hintBusy = false));
      }
    }
  }

  /// The payload hints that are closer than anything [state] already has.
  List<({int rank, String word})> _usefulHints(DailyPayload payload, DayState state) =>
      usefulHints(
        hints: payload.hints,
        guesses: state.guesses,
        revealed: state.revealedHints,
        answer: PayloadCodec.decodeSecret(payload),
        lang: payload.lang,
      );

  /// Passes the hint gate, then reveals and saves the next hint. Only called by [_useHint], in
  /// turn, which holds [_hintBusy] for the whole call.
  Future<void> _grantHint() async {
    final payload = _payload!;
    final state = _dayState!;

    // Guard: puzzle already over (race condition with UI hide).
    if (state.isFinished) return;

    // Guard: daily frequency cap — product rule, applies in all modes.
    if (state.revealedHints.length >= AppConfig.maxHintsPerDay) return;

    // Guard: a guess saved since the tap may have left no hint closer. Nothing is charged, and the
    // button now says so.
    final useful = _usefulHints(payload, state);
    if (useful.isEmpty) return;

    // removeAds entitlement: skip the ad entirely — grant hint instantly
    // (still subject to the daily cap above).
    final HintGateResult result;
    if (_entitlements.removeAds) {
      result = const HintGateResult(granted: true, fallback: true);
    } else {
      result = await _hintGate.requestHint(context);
    }

    if (!result.granted) return;

    final hint = useful.first;
    final newRevealedHints = [
      ...state.revealedHints,
      RevealedHint(rank: hint.rank, word: hint.word),
    ];
    final newState = state.copyWith(
      hintsUsed: state.hintsUsed + 1,
      revealedHints: newRevealedHints,
    );

    await _saveState(newState);
    await _analytics.logEvent(AnalyticsEvent.hintUsed, {
      'lang': widget.lang,
      'day': _date,
      'hint_index': state.hintsUsed,
      'hint_rank': hint.rank,
      'guesses_used': newState.guesses.length + newState.hintsUsed,
      'max_guesses': payload.maxGuesses ?? 0,
      'par': payload.parGuesses ?? 0,
    });

    if (mounted) {
      setState(() => _dayState = newState);
    }

    // Check if this hint consumed the last budget slot.
    final maxG = payload.maxGuesses;
    if (maxG != null) {
      final effective = newState.guesses.length + newState.hintsUsed;
      if (effective >= maxG) {
        if (!_skipStatsWrites) {
          await AppPersistence.instance.recordLoss(lang: widget.lang, date: widget.date);
          // Pre-existing gap (found during the launch-1 analytics audit): this
          // budget-exhausted-via-hint path recorded the loss to local stats
          // but never reported it to analytics — only the guess-exhaustion
          // and explicit-give-up paths did. Fixed here.
          await _analytics.logEvent(AnalyticsEvent.loss, {
            'lang': widget.lang,
            'day': widget.date,
            'guesses_used': effective,
            'max_guesses': maxG,
            'par': payload.parGuesses ?? 0,
          });
          await _logPuzzleCompleted('loss_hint_exhausted');
        }
        final lostState = newState.copyWith(gaveUp: true);
        await _saveState(lostState);
        if (mounted) setState(() => _dayState = lostState);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (mounted) widget.onLoss();
      }
    }
  }

  Future<void> _giveUp() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Give up?'),
        content: Text(_skipStatsWrites
            ? 'The word will be revealed.'
            : 'The word will be revealed. This counts as a loss.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep trying'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Give up'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await _inTurn(_recordGiveUp);
  }

  /// Only called by [_giveUp], in turn.
  Future<void> _recordGiveUp() async {
    final state = _dayState!;
    // A guess that was still saving behind the dialog may have ended the game.
    if (state.isFinished) return;

    final payload = _payload!;
    final newState = state.copyWith(gaveUp: true);
    await _saveState(newState);
    if (!_skipStatsWrites) {
      await AppPersistence.instance.recordLoss(lang: widget.lang, date: widget.date);
      await _analytics.logEvent(AnalyticsEvent.loss, {
        'lang': widget.lang,
        'day': widget.date,
        'guesses_used': state.guesses.length + state.hintsUsed,
        'max_guesses': payload.maxGuesses ?? 0,
        'par': payload.parGuesses ?? 0,
        'gave_up': 1,
      });
      await _logPuzzleCompleted('loss_gave_up');
      await _logRivalOutcome(payload, state.guesses, state.hintsUsed, won: false);
    }
    if (!mounted) return;
    setState(() => _dayState = newState);
    widget.onLoss();
  }

  /// Fires [AnalyticsEvent.puzzleCompleted] for [outcome] on every daily-mode
  /// terminal state — win, budget exhausted via a guess or a hint, or
  /// explicit give-up — exactly as before this helper existed. Callers are
  /// all already gated by `!_skipStatsWrites`, so this never fires for
  /// practice/pack/onboarding play.
  ///
  /// Additionally checks whether this daily completion graduates a player
  /// who came from onboarding THAT SAME DAY (pref [kOnboardingGraduatedDateKey]
  /// equals [widget.date], set only on the onboarding-win graduation path —
  /// see onboarding_flow.dart): if so, also fires
  /// [AnalyticsEvent.dailyCompletedAfterOnboarding] and clears the pref so it
  /// can never double-fire on a later daily completion.
  Future<void> _logPuzzleCompleted(String outcome) async {
    await _analytics.logEvent(AnalyticsEvent.puzzleCompleted, {
      'lang': widget.lang,
      'day': widget.date,
      'outcome': outcome,
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      final graduatedDate = prefs.getString(kOnboardingGraduatedDateKey);
      if (graduatedDate != null && graduatedDate == widget.date) {
        await _analytics.logEvent(AnalyticsEvent.dailyCompletedAfterOnboarding, {
          'lang': widget.lang,
          'outcome': outcome,
        });
        await prefs.remove(kOnboardingGraduatedDateKey);
      }
    } catch (_) {
      // SharedPreferences not available in test environments without mock
      // setup (see _loadRivalSettings for the same pattern) — the daily
      // puzzle_completed event above has already fired regardless; this is
      // strictly additive, so silently skipping it here never breaks the
      // completion event itself.
    }
  }

  RivalState? get _rivalState {
    final payload = _payload;
    final state = _dayState;
    if (payload == null || state == null || !_showRival) return null;
    final rivalData = payload.rival;
    if (rivalData == null) return null;
    return RivalState.fromGuesses(
      guesses: state.guesses,
      tierData: rivalData.forTier(_rivalTier),
      playerWon: state.won,
      hintsUsed: state.hintsUsed,
    );
  }

  List<Guess> get _sortedGuesses {
    final guesses = List<Guess>.from(_dayState?.guesses ?? []);
    guesses.sort((a, b) => a.rank.compareTo(b.rank));
    return guesses;
  }

  Widget _buildRivalStrip(RivalState rivalState, BuildContext context) {
    final guessCount = rivalState.guessCount;
    final solveAt = rivalState.solveAt;

    String rivalLabel;
    TemperatureBand? rivalBand;
    if (rivalState.rivalSolved) {
      // "Overtaken" reaction: the rival has already solved but the player's
      // turn is still ongoing (_buildRivalStrip is only shown pre-isFinished,
      // so rivalSolved here always means "ahead of you right now", not a
      // stale final result).
      rivalLabel = '$kRivalName found it in $solveAt '
          '${solveAt == 1 ? 'guess' : 'guesses'} — catch up!';
    } else if (guessCount == 0) {
      rivalLabel = '$kRivalName ready…';
    } else {
      final step = rivalState.rivalCurrentStep;
      final label = step?.temperatureBand.label ?? '';
      rivalBand = step?.temperatureBand;
      rivalLabel = '$kRivalName: $label (best #${rivalState.rivalBestRank})';
    }

    final outcomeEmoji = switch (rivalState.outcome) {
      RivalOutcome.playerWon => ' 🏆',
      RivalOutcome.rivalWon => ' 🤖',
      RivalOutcome.tie => ' 🤝',
      RivalOutcome.racing => '',
    };

    final tokens = Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: WarmerSpacing.lg, vertical: WarmerSpacing.sm),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: tokens.hairline, width: 0.5),
          bottom: BorderSide(color: tokens.hairline, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          const Text('🤖', style: TextStyle(fontSize: 14)),
          const SizedBox(width: 6),
          if (rivalBand != null) ...[
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: heatForBand(context, rivalBand).base,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(rivalLabel,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: tokens.text2)),
          ),
          Text(
            'You $guessCount · $kRivalName ${rivalState.rivalSolved ? solveAt : '?'}$outcomeEmoji',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: tokens.text2),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressRow(DailyPayload payload, DayState state, BuildContext context) {
    if (state.guesses.isEmpty) return const SizedBox.shrink();
    return BestGuessRow(
      guess: state.guesses.reduce((a, b) => a.rank < b.rank ? a : b),
      vocabSize: payload.n,
    );
  }

  /// Empty-state nudge shown in place of the guess/hint list on a totally
  /// fresh puzzle (zero guesses, zero hints revealed, not yet finished) —
  /// otherwise that list renders as blank space with no guidance. Kept calm
  /// and restrained (muted icon/text colours, no accent) to match the rest
  /// of this screen's tone.
  Widget _buildEmptyGuessState(BuildContext context) {
    final tokens = Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(WarmerSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.explore_outlined, size: 40, color: tokens.text3),
            const SizedBox(height: WarmerSpacing.sm),
            Text(
              'Make your first guess above',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.text2),
            ),
          ],
        ),
      ),
    );
  }

  /// Pre-seeded example guess shown pinned above the guess list in onboarding
  /// mode, visible before the player's first input (spec: "the player
  /// immediately sees ... so I should think bigger/closer").
  ///
  /// Computed on the fly from [exampleWordFor]/[_payload] — deliberately NOT
  /// added to [DayState.guesses], so it never counts toward the guess budget
  /// or guess-count display. Reuses [GuessTile]'s visuals (wrapped, not
  /// forked) with a small "EXAMPLE" chip in the same style as [HintTile]'s
  /// "Hint" chip. Returns null if the word can't be resolved against the
  /// payload (defensive only — the authored onboarding payload always
  /// contains its own example word).
  Widget? _buildExampleTile(BuildContext context) {
    final payload = _payload;
    if (payload == null) return null;
    final word = exampleWordFor(widget.lang);
    final entry = PayloadCodec.lookupWord(word, payload);
    if (entry == null) return null;
    final band = bandForRank(entry.rank, payload.n);
    final guess = Guess(
      word: word,
      rank: entry.rank,
      similarity: entry.similarity,
      band: band,
    );
    final tokens = Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;

    return Padding(
      padding: const EdgeInsets.fromLTRB(WarmerSpacing.lg, WarmerSpacing.sm, WarmerSpacing.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: WarmerSpacing.sm, vertical: 2),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(WarmerRadius.xs),
              border: Border.all(color: tokens.hairline, width: 1),
            ),
            child: Text(
              'EXAMPLE',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                color: tokens.text2,
              ),
            ),
          ),
          const SizedBox(height: 2),
          GuessTile(guess: guess, vocabSize: payload.n),
        ],
      ),
    );
  }

  /// Onboarding-only row shown under the input, in place of the hint/give-up
  /// row (both hidden in onboarding mode): a dismissible one-line nudge
  /// before the player's first guess, then plain-language coaching for the
  /// latest guess's band for the first [kOnboardingCoachedGuesses] guesses,
  /// then nothing (feedback reverts to the normal terse band + rank).
  Widget _buildOnboardingCoachRow(DayState state, BuildContext context) {
    final tokens = Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;
    final guessCount = state.guesses.length;

    if (guessCount == 0) {
      if (_nudgeDismissed) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(WarmerSpacing.lg, WarmerSpacing.xs, WarmerSpacing.lg, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                kOnboardingNudge,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: tokens.text2),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 16),
              tooltip: 'Dismiss',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () => setState(() => _nudgeDismissed = true),
            ),
          ],
        ),
      );
    }

    if (guessCount > kOnboardingCoachedGuesses) return const SizedBox.shrink();

    final latestBand = state.guesses.last.band;
    return Padding(
      padding: const EdgeInsets.fromLTRB(WarmerSpacing.lg, WarmerSpacing.xs, WarmerSpacing.lg, 0),
      child: Text(
        coachingLineFor(latestBand),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: tokens.text2),
      ),
    );
  }

  String _formatDate() {
    try {
      // The puzzle on the board, which for a stand-in is not the day asked for.
      final dt = DateTime.parse(_date);
      return DateFormat('MMM d, yyyy').format(dt);
    } catch (_) {
      return widget.date;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _hintCooldown?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_loadFailed) {
      return Scaffold(
        // A practice or pack puzzle is a pushed page: without this, Retry was the only way on.
        appBar: Navigator.of(context).canPop() ? AppBar() : null,
        body: Center(
          child: Builder(builder: (ctx) {
            final tokens =
                Theme.of(ctx).extension<WarmerTokens>() ?? WarmerTokens.light;
            return Padding(
              padding: const EdgeInsets.all(WarmerSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.cloud_off_outlined, size: 48, color: tokens.text3),
                  const SizedBox(height: WarmerSpacing.md),
                  Text(
                    "Couldn't load the puzzle. Check your connection and try again.",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: tokens.text2),
                  ),
                  const SizedBox(height: WarmerSpacing.lg),
                  FilledButton(
                    onPressed: _retry,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            );
          }),
        ),
      );
    }

    final state = _dayState!;
    final payload = _payload!;
    final sorted = _sortedGuesses;
    final latestGuess = state.guesses.isEmpty ? null : state.guesses.last;
    final canGiveUp = state.guesses.length >= _giveUpMinGuesses;
    // Frequency cap: max [AppConfig.maxHintsPerDay] revealed hints per day.
    // This is a product rule — applies in stub and real-AdMob modes alike.
    final dailyCapReached =
        state.revealedHints.length >= AppConfig.maxHintsPerDay;

    // The displayed count is the effective remaining: bounded by both the
    // hints that would still help and the daily cap, so the label never promises
    // more hints than the player can get.
    final hintsLeft = math.min(
      _usefulHints(payload, state).length,
      AppConfig.maxHintsPerDay - state.revealedHints.length,
    );

    // Pinned hints sorted by rank ascending (rank 1 = secret = closest,
    // so lowest rank first gives the most-useful hint at the top).
    final pinnedHints = List<RevealedHint>.from(state.revealedHints)
      ..sort((a, b) => a.rank.compareTo(b.rank));

    return Scaffold(
      appBar: AppBar(
        title: Column(
          children: [
            widget.isOnboarding
                ? const Text('Learn to play')
                : _isPackMode
                    ? Text(widget.packTitle ?? 'Warmer')
                    : const WarmerWordmark(markSize: 20, fontSize: 18),
            Text(
              widget.isOnboarding
                  ? (widget.lang == 'hi-en' ? 'Hinglish' : 'English')
                  : _isPackMode
                      ? 'Puzzle #${widget.packIdx}  ·  ${widget.lang == 'hi-en' ? 'Hinglish' : 'English'}'
                      : '${_formatDate()}  ·  ${widget.lang == 'hi-en' ? 'Hinglish' : 'English'}',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        centerTitle: true,
        actions: widget.isOnboarding
            ? [
                TextButton(
                  onPressed: widget.onSkip,
                  child: const Text("Skip to today's puzzle"),
                ),
              ]
            : null,
      ),
      body: Column(
        children: [
          // Packs entry — pinned to the top of the primary daily play surface
          // so a new pack (e.g. Bollywood) is impossible to miss. Hidden in
          // practice/pack-play modes to avoid recursion into the same screen.
          if (!_isPackMode && !widget.isPractice)
            PacksEntryBanner(
              compact: true,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => PackSelectorScreen(lang: widget.lang),
                ),
              ),
            ),

          // B2: today's payload was missing, so an older puzzle is shown.
          if (_fallbackDate != null)
            Builder(builder: (ctx) {
              final tokens =
                  Theme.of(ctx).extension<WarmerTokens>() ?? WarmerTokens.light;
              return Padding(
                key: const Key('fallback-puzzle-label'),
                // Room below too, so that a second line does not sit on the next divider.
                padding: const EdgeInsets.symmetric(
                    horizontal: WarmerSpacing.lg, vertical: WarmerSpacing.sm),
                child: Text(
                  standInNotice(_fallbackDate!, dayPassed: widget.dayPassed),
                  style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(color: tokens.text2),
                ),
              );
            }),

          // "View result" — re-entry into the win/loss result screen (share
          // card, Copy & Share, Image) after tapping Back on it. Daily mode
          // only: pack mode already auto-redirects to the result screen on
          // remount (see the already-finished-state redirect comment in
          // _load() above), so this would be redundant there.
          if (!_isPackMode && state.isFinished)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  WarmerSpacing.lg, WarmerSpacing.sm, WarmerSpacing.lg, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: state.won ? widget.onWin : widget.onLoss,
                  icon: const Icon(Icons.replay_outlined, size: 18),
                  label: const Text('View result'),
                ),
              ),
            ),

          // Rival strip (shown during active play only, hidden after game
          // over; always hidden in onboarding mode — the onboarding puzzle
          // has no rival data anyway, but this is explicit for clarity).
          if (_rivalState != null && !state.isFinished && !widget.isOnboarding)
            _buildRivalStrip(_rivalState!, context),

          // Clue display (Phase 5 — shown from puzzle start until game over)
          if (payload.clue != null && payload.clue!.isNotEmpty && !state.isFinished)
            Builder(builder: (ctx) {
              final tokens =
                  Theme.of(ctx).extension<WarmerTokens>() ?? WarmerTokens.light;
              return Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(
                    WarmerSpacing.lg, WarmerSpacing.sm, WarmerSpacing.lg, 0),
                padding: const EdgeInsets.all(WarmerSpacing.lg),
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(WarmerRadius.lg),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _skipStatsWrites || widget.dayPassed ? 'CLUE' : "TODAY'S CLUE",
                      style: microLabel(tokens),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      payload.clue!,
                      style: Theme.of(ctx).textTheme.bodyLarge,
                    ),
                  ],
                ),
              );
            }),

          // Guess input
          if (!state.isFinished)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  WarmerSpacing.lg, WarmerSpacing.md, WarmerSpacing.lg, 0),
              child: Row(
                // Keeps the button beside the field when a message below it wraps.
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      decoration: InputDecoration(
                        labelText: 'Your guess',
                        hintText: 'Enter a word…',
                        errorText: _inputError,
                        helper: _nudge != null
                            ? Semantics(
                                liveRegion: true,
                                child: Text(
                                  _nudge!,
                                  style: TextStyle(
                                    // Not the accent: that is close to the error colour below the field.
                                    color: Theme.of(context).colorScheme.onSurface,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              )
                            : null,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      textInputAction: TextInputAction.done,
                      // Replaces the default, which drops focus and closes the keyboard.
                      onEditingComplete: () {},
                      onSubmitted: (_) => _submitGuess(),
                    ),
                  ),
                  const SizedBox(width: WarmerSpacing.sm),
                  // Counts as part of the field, so that tapping it does not drop focus.
                  TextFieldTapRegion(
                    child: FilledButton(
                      onPressed: _submitGuess,
                      child: const Text('Guess'),
                    ),
                  ),
                ],
              ),
            ),

          // Hint + give-up row — replaced by the onboarding nudge/coaching
          // row in onboarding mode (no hints/give-up there: a generous fixed
          // budget makes give-up unnecessary, and hints would undercut the
          // "teach by playing" design).
          if (!state.isFinished && widget.isOnboarding)
            _buildOnboardingCoachRow(state, context)
          else if (!state.isFinished)
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: WarmerSpacing.lg, vertical: WarmerSpacing.sm),
              child: Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: hintsLeft > 0 && !_hintBusy && !dailyCapReached
                        ? _useHint
                        : null,
                    icon: const Icon(Icons.lightbulb_outline, size: 18),
                    label: Text(
                      dailyCapReached
                          ? 'No more hints'
                          : hintsLeft > 0
                              ? 'Hint ($hintsLeft left)'
                              : 'No closer hint',
                    ),
                  ),
                  const SizedBox(width: WarmerSpacing.sm),
                  if (canGiveUp)
                    TextButton(
                      onPressed: _giveUp,
                      style: TextButton.styleFrom(
                        foregroundColor:
                            Theme.of(context).colorScheme.error,
                      ),
                      child: const Text('Give up'),
                    ),
                ],
              ),
            ),

          // Why the hint button is off. Also true when every hint has been shown.
          if (!state.isFinished && !widget.isOnboarding && !dailyCapReached && hintsLeft <= 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  WarmerSpacing.lg, 0, WarmerSpacing.lg, WarmerSpacing.sm),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    'No hint is closer than what you already have.',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: (Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light)
                              .text2,
                        ),
                  ),
                ),
              ),
            ),

          // Guess count + progress row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WarmerSpacing.lg),
            child: Row(
              children: [
                Builder(builder: (ctx) {
                  final tokens =
                      Theme.of(ctx).extension<WarmerTokens>() ?? WarmerTokens.light;
                  final maxG = payload.maxGuesses;
                  final used = state.guesses.length + state.hintsUsed;
                  if (maxG != null) {
                    final remaining = maxG - used;
                    return Text(
                      '$used/$maxG · $remaining left',
                      style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                            color: remaining <= 3
                                ? Theme.of(ctx).colorScheme.error
                                : tokens.text2,
                          ),
                    );
                  }
                  return Text(
                    '$used guess${used == 1 ? '' : 'es'}',
                    style: Theme.of(ctx)
                        .textTheme
                        .labelMedium
                        ?.copyWith(color: tokens.text2),
                  );
                }),
                const Spacer(),
                if (latestGuess != null)
                  Text(
                    'Latest: ${latestGuess.word} (#${latestGuess.rank})',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
              ],
            ),
          ),
          _buildProgressRow(payload, state, context),

          // Pre-seeded example guess (onboarding mode only) — pinned above
          // the scrollable guess list, always visible, never scrolled away.
          if (widget.isOnboarding) ...[
            _buildExampleTile(context) ?? const SizedBox.shrink(),
          ],

          const Divider(),

          // Combined scrollable: pinned hint tiles first, then guess history.
          // A truly fresh puzzle (no guesses, no hints revealed, not yet
          // finished) renders an empty-state nudge instead of blank space —
          // the already-finished zero-guess give-up case is excluded so its
          // existing (distinct) rendering is untouched. Onboarding mode never
          // shows the generic empty-state nudge: the pre-seeded example tile
          // above already fills that role.
          if (!widget.isOnboarding &&
              state.guesses.isEmpty &&
              state.revealedHints.isEmpty &&
              !state.isFinished)
            Expanded(child: _buildEmptyGuessState(context))
          else
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: WarmerSpacing.lg),
                // Header items: hint section label + one HintTile per revealed hint
                // + separator divider; guess tiles follow immediately after.
                itemCount: (pinnedHints.isEmpty ? 0 : pinnedHints.length + 2) +
                    sorted.length,
                itemBuilder: (ctx, i) {
                  // ── Pinned-hints header ─────────────────────────────────────
                  if (pinnedHints.isNotEmpty) {
                    // Index 0: section label
                    if (i == 0) {
                      return Padding(
                        padding: const EdgeInsets.only(top: WarmerSpacing.xs, bottom: 2),
                        child: Text(
                          'Hints revealed',
                          style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      );
                    }
                    // Indices 1 … pinnedHints.length: one HintTile each.
                    if (i <= pinnedHints.length) {
                      return HintTile(
                        hint: pinnedHints[i - 1],
                        vocabSize: payload.n,
                      );
                    }
                    // Index pinnedHints.length + 1: separator divider.
                    if (i == pinnedHints.length + 1) {
                      return const Divider(height: 12);
                    }
                  }
                  // ── Guess tiles ──────────────────────────────────────────────
                  final guessOffset = pinnedHints.isEmpty ? 0 : pinnedHints.length + 2;
                  final g = sorted[i - guessOffset];
                  final isLatest = latestGuess != null && g.word == latestGuess.word;
                  return GuessTile(
                    guess: g,
                    vocabSize: payload.n,
                    isHighlighted: isLatest,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
