import 'dart:async';
import 'dart:developer' as dev;
import 'dart:ui';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:intl/intl.dart';
import 'package:mindmeld/ads/consent_manager.dart';
import 'package:mindmeld/ads/rewarded_ad_service.dart';
import 'package:mindmeld/analytics/app_check_init.dart';
import 'package:mindmeld/analytics/firebase_exporter.dart';
import 'package:mindmeld/analytics/firebase_web_options.dart';
import 'package:mindmeld/analytics/goatcounter.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/core/ready_signal.dart';
import 'package:mindmeld/features/archive/archive_screen.dart';
import 'package:mindmeld/features/branding/heat_rings_mark.dart';
import 'package:mindmeld/features/onboarding/first_run.dart';
import 'package:mindmeld/features/onboarding/onboarding_flow.dart';
import 'package:mindmeld/features/onboarding/onboarding_screen.dart';
import 'package:mindmeld/features/puzzle/day_ready_bar.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:mindmeld/features/puzzle/wrong_date.dart';
import 'package:mindmeld/features/settings/settings_screen.dart';
import 'package:mindmeld/features/social/join_flow_screen.dart';
import 'package:mindmeld/features/social/social_home_screen.dart';
import 'package:mindmeld/features/stats/stats_screen.dart';
import 'package:mindmeld/features/win/win_screen.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/stubs/analytics_stub.dart' show AnalyticsEvent;
// dart.library.js_interop (not dart.library.html): html is FALSE under
// --wasm, which silently selected these stubs in every wasm production
// build — ?reset=1 / ?notif=1 / join links dead on live, all DDC-run tests
// green. js_interop is true for BOTH web compile targets, false on native.
import 'package:mindmeld/core/reset_stub.dart'
    // ignore: uri_does_not_exist
    if (dart.library.js_interop) 'package:mindmeld/core/reset_web.dart';
import 'package:mindmeld/social/deep_link_stub.dart'
    // ignore: uri_does_not_exist
    if (dart.library.js_interop) 'package:mindmeld/social/deep_link_web.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Test-only overrides for the app shell.
///
/// Pass a non-null instance to [WarmerApp] to:
///   - Skip network fetches by injecting a pre-built [PayloadClient]
///     (e.g. one backed by a [FileSystemAssetBundle] or mock HTTP).
///   - Pin the puzzle date so integration tests don't depend on wall-clock time.
///   - Override the language so tests don't depend on SharedPreferences state.
///   - Point persistence at an isolated SQLite file so tests don't share DB state.
///
/// All fields are optional.  The real app always uses `null` overrides so
/// production behaviour is fully preserved by default.
class AppOverrides {
  const AppOverrides({
    this.payloadClient,
    this.fixedDate,
    this.now,
    this.buildDate,
    this.skipOnboarding = false,
    this.lang,
    this.dbPath,
    this.hintGate,
    this.joinCode,
    this.socialService,
  });

  /// If non-null, [PuzzleScreen] uses this client instead of creating its own.
  final PayloadClient? payloadClient;

  /// If non-null, the app treats this as "today" instead of [DateTime.now()].
  /// Format: "yyyy-MM-dd".
  final String? fixedDate;

  /// If non-null, the clock to read instead of [DateTime.now], for tests in which the day changes.
  final DateTime Function()? now;

  /// Stands in for [AppConfig.buildDate]. A pinned date or clock without it turns the wrong-clock
  /// check off, as tests play on days long before any build.
  final String? buildDate;

  /// When true the onboarding gate is bypassed on first launch.
  final bool skipOnboarding;

  /// If non-null, overrides the language loaded from SharedPreferences.
  ///
  /// Use in integration tests to pin the language without touching prefs state.
  final String? lang;

  /// If non-null, [AppPersistence] is initialised at this path instead of the
  /// platform default documents directory.
  ///
  /// Use in integration tests to get a fresh, isolated SQLite database per test
  /// run so that won/gave-up state from one test cannot bleed into the next.
  final String? dbPath;

  /// If non-null, [PuzzleScreen] uses this hint gate instead of constructing
  /// one from [buildHintGate].
  ///
  /// Use in integration tests to bypass the ad flow entirely (e.g. inject an
  /// instant-grant gate so hints are revealed with zero delay).
  final HintGate? hintGate;

  /// If non-null, the app boots as if opened from `/join/{joinCode}`.
  final String? joinCode;

  /// If non-null, the Friends screens use this service instead of Firebase.
  final SocialService? socialService;
}

/// The build date the device's clock is checked against; null: no check, which takes a test
/// override. The real app has no overrides and is always checked.
@visibleForTesting
String? buildDateToCheck(AppOverrides? overrides) =>
    overrides?.buildDate ??
    (overrides?.fixedDate == null && overrides?.now == null ? AppConfig.buildDate : null);

/// Pref keys wiped by the `?reset=1` developer hook (web-only, used to
/// simulate a genuinely first-time user for cold-profile verification) — kept
/// as a top-level constant (rather than an inline list literal in [_init])
/// so tests can assert on its membership without needing to exercise the
/// `kIsWeb`-gated call path itself. See reset_hook_test.dart.
const List<String> kResetWipedPrefKeys = [
  kLegacyOnboardingDonePref,
  kOnboardingStateKey,
  kOnboardingGraduatedDateKey,
  'selected_lang',
  'rival_enabled',
  'rival_tier',
];

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppPersistence.instance.init(); // production: uses platform default path

  // Build the exporter synchronously (FirebaseExporter or _NoOpExporter
  // depending on the flag) so it's available as a WarmerApp constructor arg —
  // its async .init() (ring-buffer flush) is deferred below, same as Firebase.
  final exporter = buildAnalyticsExporter();

  // Render the first frame BEFORE awaiting Firebase/AppCheck/Crashlytics/ads.
  // Launch-1 wave finding: awaiting Firebase.initializeApp() here (it loads
  // several gstatic.com JS SDK modules on web — firestore/auth/analytics/
  // messaging/app-check, ~211KB combined) previously blocked runApp() itself,
  // directly costing real LCP once ANALYTICS_ENABLED=true started actually
  // exercising this path in production (measured: LCP 2635ms with --wasm
  // alone -> 3240ms once analytics was also enabled and eagerly awaited here
  // — see reports/renderer-decision-2026-07-12.md and
  // docs/known-limitations.md). None of what follows is needed for the first
  // frame — analytics events already queue in the local SQLite ring buffer
  // regardless (see firebase_exporter.dart's own flush-semantics doc), so
  // deferring this costs nothing functionally, only delays when the FIRST
  // flush/AdMob-load/Crashlytics-wiring happens by a few hundred ms.
  // Web only (no-op stubs on native), and before runApp: back writes the address Flutter first
  // saw into the bar, so /join/CODE and ?notif=1 must be gone by then, or a reload after back
  // would act on them again.
  final joinCode = kIsWeb ? extractJoinCode() : null;
  if (joinCode != null) clearJoinPath();
  final fromNotification = kIsWeb && hasNotifOpenParam();
  if (fromNotification) stripNotifOpenParam();
  runApp(WarmerApp(exporter: exporter, urlJoinCode: joinCode, fromNotification: fromNotification));
  unawaited(loadSelectedLang().then(goatCounter.visit));

  // On web, FirebaseOptions must be supplied explicitly (no google-services.json).
  // The placeholder values in firebase_web_options.dart must be replaced before
  // deploying a monetised web build. See docs/firebase-setup.md for instructions.
  // Skip Firebase init if the web config is still placeholder (pre-project-creation).
  final webConfigReady =
      !kIsWeb || firebaseWebOptions.apiKey != 'PLACEHOLDER';

  // Firebase init + Crashlytics error hooks — only when analyticsEnabled.
  // When analyticsEnabled=false (the default) zero Firebase calls are made,
  // keeping cold-start fast for non-monetised builds. Trade-off accepted:
  // a Flutter framework error thrown in the brief window between runApp()
  // and this block completing won't reach Crashlytics (it still surfaces in
  // the browser/device console) — an acceptable gap for a real LCP win on
  // every load, versus the previous zero-gap-but-blocking behaviour.
  if (AppConfig.analyticsEnabled && webConfigReady) {
    await Firebase.initializeApp(
      options: kIsWeb ? firebaseWebOptions : null,
    );
    await ensureAppCheckActivated();

    // Wire Flutter framework errors to Crashlytics.
    FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;

    // Wire platform/isolate errors (non-Flutter zone) to Crashlytics.
    PlatformDispatcher.instance.onError = (error, stack) {
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
      return true;
    };
  }

  await exporter.init(); // flush any queued events from previous sessions.

  // AdMob initialisation and UMP consent — only executed in monetised native builds.
  // adsEnabledEffective is false on web (google_mobile_ads is native-only),
  // so zero ad/UMP code paths execute on web regardless of dart-defines.
  if (AppConfig.adsEnabledEffective) {
    await MobileAds.instance.initialize();
    await ConsentManager.gatherConsent();
  }
}

class WarmerApp extends StatelessWidget {
  const WarmerApp({
    super.key,
    this.overrides,
    this.exporter,
    this.urlJoinCode,
    this.fromNotification = false,
  });

  /// The code of the `/join/{code}` link the page was opened with.
  final String? urlJoinCode;

  /// The page was opened from a delivered daily notification (`?notif=1`).
  final bool fromNotification;

  /// Test-only overrides; null in production.
  final AppOverrides? overrides;

  /// Analytics exporter — passed down so [_AppShell] can call [onResume].
  ///
  /// When null a default [_NoOpExporter] is constructed (used in widget tests
  /// that call [WarmerApp] directly without going through [main]).
  final AnalyticsExporter? exporter;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Warmer',
      debugShowCheckedModeBanner: false,
      // The UI is English; this also sets the page's lang attribute to "en" in any browser.
      supportedLocales: const [Locale('en')],
      theme: buildWarmerTheme(Brightness.light),
      darkTheme: buildWarmerTheme(Brightness.dark),
      home: _AppShell(
        overrides: overrides,
        exporter: exporter,
        urlJoinCode: urlJoinCode,
        fromNotification: fromNotification,
      ),
    );
  }
}

/// Root shell: handles onboarding gate, language, win routing, and bottom nav.
class _AppShell extends StatefulWidget {
  const _AppShell({
    this.overrides,
    this.exporter,
    this.urlJoinCode,
    this.fromNotification = false,
  });

  final String? urlJoinCode;
  final bool fromNotification;
  final AppOverrides? overrides;
  final AnalyticsExporter? exporter;

  @override
  State<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<_AppShell> with WidgetsBindingObserver {
  bool _initialised = false;

  /// Legacy static 4-page pager gate (see onboarding_screen.dart) — only ever
  /// set true via Settings > "Replay onboarding" now; never set by [_init].
  bool _showOnboarding = false;

  /// First-session-hook onboarding puzzle gate — resolved by [_init] via
  /// [resolveOnboardingGate].
  bool _showOnboardingPuzzle = false;
  String _lang = 'en';
  int _navIndex = 0;

  /// The Ember setting; held here so that a change in Settings shows at once everywhere.
  bool _rivalEnabled = true;
  bool _won = false;
  String? _wonSecret;
  DailyPayload? _wonPayload;
  bool _lost = false;
  String? _lostSecret;
  DailyPayload? _lostPayload;

  /// The day being played: the board, its result, the streak and group results all belong to it.
  /// Not [_today], which moves on at midnight while a game may still be going.
  late String _day = _today;

  /// When the app was last left; null while it is in front.
  DateTime? _leftAt;

  /// Looks for midnight passing while the app is in front.
  Timer? _dayCheck;

  /// Set once the date has passed [_day]: the languages with a game going on [_day]. Null: no bar.
  Set<String>? _goingPastDay;

  /// The daily puzzle the board has loaded, with the language and day it was loaded for.
  ({String lang, String date, DailyPayload payload})? _board;

  /// The older days standing in for [_day], by language. A stand-in's saved game and result
  /// belong to its own day, and [_day] stays unplayed.
  final Map<String, String> _standIns = {};

  /// A result has been shown since the board was last cleared, so a finished stand-in that the
  /// board loads again (after Back) stays on the board.
  bool _resultShown = false;

  String _playedDate(String lang) => _standIns[lang] ?? _day;

  void _noteStandIn(String lang, String? date) =>
      date == null ? _standIns.remove(lang) : _standIns[lang] = date;

  /// Join code extracted from a `/join/{code}` deep link on cold boot, or
  /// null. Consumed (cleared) once [JoinFlowScreen] is dismissed. Shown
  /// BEFORE onboarding, so a new player sees the invite they followed, then learns the game.
  String? _pendingJoinCode;

  /// The group just joined from a link, until the Friends tab has opened it.
  SocialGroup? _joinedGroup;

  AnalyticsExporter get _exporter =>
      widget.exporter ?? buildAnalyticsExporter();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    _dayCheck?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Flush queued events whenever the app returns to foreground.
      _exporter.onResume();
      final leftAt = _leftAt;
      _leftAt = null;
      if (_initialised && leftAt != null) unawaited(_startNewDay(_now().difference(leftAt)));
    } else {
      _leftAt ??= _now();
    }
  }

  /// Moves on to today's puzzle if the date has changed. A game that is going is kept through a
  /// break of less than an hour, so that looking away just after midnight does not end it; its
  /// guesses stay saved and it can be finished under Practice.
  Future<void> _startNewDay(Duration away) async {
    if (_day == _today || _clockWentBack) return;
    // Nothing was played on a day the clock had wrong.
    if (_isWrong(_day)) return _showToday();
    if (away < const Duration(hours: 1)) {
      for (final lang in AppConfig.supportedLangs) {
        final going = await _isGoing(_playedDate(lang), lang);
        if (!mounted) return;
        // The board stays, so the bar has to say that today's puzzle is there.
        if (going) return _checkDay();
      }
    }
    await _showToday();
  }

  Future<void> _showToday() async {
    if (_clockWentBack) return;
    setState(() {
      _day = _today;
      _goingPastDay = null;
      _standIns.clear();
      _clearResult();
    });
    await _deriveResultRouting(_lang);
  }

  /// A game with a guess or a hint used, not finished.
  Future<bool> _isGoing(String date, String lang) async {
    final state = await AppPersistence.instance.loadDayState(date, lang);
    return state != null &&
        !state.isFinished &&
        (state.guesses.isNotEmpty || state.hintsUsed > 0);
  }

  /// "yyyy-MM-dd" sorts as a date, so a clock set back does not count.
  bool get _dayHasPassed => _today.compareTo(_day) > 0;

  /// [date] is too old to be the real date: its puzzle is neither loaded nor shown.
  bool _isWrong(String date) {
    final build = buildDateToCheck(widget.overrides);
    return build != null && isDeviceDateWrong(date, build);
  }

  /// A clock set back while a good day is open: that day stays.
  bool get _clockWentBack => _isWrong(_today) && !_isWrong(_day);

  /// Brings the "Today's puzzle is ready" bar up to date. It changes nothing else on screen. A
  /// stand-in is saved under its own day, so one that is going does not count here.
  Future<void> _checkDay() async {
    final day = _day;
    Set<String>? going;
    if (_dayHasPassed) {
      going = {};
      for (final lang in AppConfig.supportedLangs) {
        if (await _isGoing(day, lang)) going.add(lang);
      }
    }
    if (!mounted || day != _day || (going == null && _goingPastDay == null)) return;
    setState(() => _goingPastDay = going);
  }

  /// Call inside setState: back from a result screen to the board.
  void _clearResult() {
    _resultShown = false;
    _won = false;
    _wonSecret = null;
    _wonPayload = null;
    _lost = false;
    _lostSecret = null;
    _lostPayload = null;
  }

  Future<void> _init() async {
    // Initialise persistence before reading any state so the DB is open when
    // PuzzleScreen._load() runs.  In tests, dbPath is a per-test temp file so
    // no won/gave-up state bleeds between test runs.
    await AppPersistence.instance.init(
      dbPath: widget.overrides?.dbPath,
    );

    // ?reset=1: wipe all local state to simulate a first-time user (web-only dev hook).
    if (kIsWeb && hasResetParam()) {
      await AppPersistence.instance.clearAll();
      final prefs = await SharedPreferences.getInstance();
      for (final key in kResetWipedPrefKeys) {
        await prefs.remove(key);
      }
      stripResetParam();
    }

    // First-run gate (first-session-hook wave): resolves whether a brand-new
    // player is routed to the onboarding puzzle before today's real daily.
    // See features/onboarding/first_run.dart for the full grandfather-check
    // resolution order (robust against the app's rename/migration history).
    final prefs = await SharedPreferences.getInstance();
    var showOnboardingPuzzle = false;
    var fireOnboardingStarted = false;
    if (widget.overrides?.skipOnboarding ?? false) {
      // Bypass entirely, but still write `done` so downstream logic (the
      // reset hook, a later boot without the override) is consistent with
      // having actually gone through onboarding.
      await markOnboardingPuzzleDone(prefs);
    } else {
      final gate = await resolveOnboardingGate(
        prefs: prefs,
        persistence: AppPersistence.instance,
      );
      showOnboardingPuzzle = gate.showOnboarding;
      fireOnboardingStarted = gate.fireStartedEvent;
    }

    // Honour the lang override so integration tests don't depend on whatever
    // lang was last written to SharedPreferences by a previous test.
    final lang =
        widget.overrides?.lang ?? await loadSelectedLang();

    final joinCode = widget.overrides?.joinCode ?? widget.urlJoinCode;

    // ?notif=1: a real click-through from a delivered daily notification
    // (phase 6b). Fire-and-forget so a slow/offline analytics write never
    // delays boot; the app already lands on today's puzzle with no special
    // routing needed.
    if (widget.fromNotification) {
      unawaited(_exporter.logEvent(AnalyticsEvent.notificationOpened));
    }

    if (fireOnboardingStarted) {
      unawaited(
        _exporter.logEvent(AnalyticsEvent.onboardingStarted, {'lang': lang}),
      );
    }

    if (mounted) {
      setState(() {
        _showOnboardingPuzzle = showOnboardingPuzzle;
        _lang = lang;
        _rivalEnabled = prefs.getBool('rival_enabled') ?? true;
        _pendingJoinCode = joinCode;
        _initialised = true;
      });
      // The database is read only when the bar has to appear or go.
      _dayCheck = Timer.periodic(const Duration(seconds: 30), (_) {
        // With the wrong-date message up, any change of date is looked at.
        if (_isWrong(_day)) {
          if (_day != _today) unawaited(_showToday());
          return;
        }
        if (_dayHasPassed != (_goingPastDay != null)) unawaited(_checkDay());
      });
    }

    // Restart routing: if today's puzzle was already finished in a previous
    // session, land on the appropriate result shell (win/loss) instead of the
    // live puzzle board. The tabbed nav stays mounted underneath (see build())
    // so this never removes the bottom NavigationBar the way a full-surface
    // swap used to.
    await _deriveResultRouting(lang);
  }

  /// Loads [_day]'s persisted state for [lang] and, if the puzzle is
  /// already finished, transitions `_won`/`_lost` via [_handleWin]/
  /// [_handleLoss]. No-op if the puzzle is still in progress or unstarted.
  ///
  /// Shared by [_init] (cold-start/restart routing) and [_onLangChanged]
  /// (re-deriving routing for the newly selected language).
  Future<void> _deriveResultRouting(String lang) async {
    if (_isWrong(_day)) return;
    final state = await AppPersistence.instance.loadDayState(_day, lang);
    if (!mounted || state == null || !state.isFinished) return;
    // A game saved under today is today's puzzle's; a stand-in never shows it.
    if (await _resultPayload() == null || _standIns.containsKey(lang)) return;
    await (state.won ? _handleWin() : _handleLoss());
  }

  /// Returns today's date as "yyyy-MM-dd", honouring [AppOverrides.fixedDate].
  String get _today =>
      widget.overrides?.fixedDate ??
      DateFormat('yyyy-MM-dd').format(_now());

  DateTime _now() => (widget.overrides?.now ?? DateTime.now)();

  Future<void> _handleWin() async {
    final payload = await _resultPayload();
    if (payload == null || !mounted) return;
    setState(() {
      _resultShown = true;
      _won = true;
      _wonSecret = PayloadCodec.decodeSecret(payload);
      _wonPayload = payload;
    });
  }

  Future<void> _handleLoss() async {
    final payload = await _resultPayload();
    if (payload == null || !mounted) return;
    setState(() {
      _resultShown = true;
      _lost = true;
      _lostSecret = PayloadCodec.decodeSecret(payload);
      _lostPayload = payload;
    });
  }

  /// The puzzle of [_day] for the result screen: the one the board has loaded, else a fresh download
  /// (at start-up, before the board has it). Null when there is none to show: the player then
  /// stays on the board, which offers Retry and then "View result".
  Future<DailyPayload?> _resultPayload() async {
    final board = _board;
    if (board != null && board.lang == _lang && board.date == _day) return board.payload;
    final lang = _lang;
    final day = _day;
    try {
      final client = widget.overrides?.payloadClient ?? PayloadClient();
      final result = await client.fetch(lang, day);
      _noteStandIn(lang, result.isFallbackDate ? result.servedDate : null);
      _board = (lang: lang, date: day, payload: result.payload);
      return result.payload;
    } catch (e, stack) {
      dev.log('Result puzzle load failed: $e', name: 'AppShell', error: e, stackTrace: stack);
      // A finished board leaves the loading screen up for the result screen, which is not coming.
      signalAppReady();
      return null;
    }
  }

  Future<void> _onLangChanged(String lang) async {
    setState(() {
      _lang = lang;
      _clearResult();
    });
    // Re-derive routing for the new lang: if its daily is already finished,
    // land on that lang's result screen; otherwise the live puzzle board
    // (already selected by the setState above) is correct as-is.
    await _deriveResultRouting(lang);
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialised) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HeatRingsMark(size: 72),
              SizedBox(height: WarmerSpacing.xl),
              CircularProgressIndicator(),
            ],
          ),
        ),
      );
    }

    // First, so someone who follows a friend's link sees the invite, not a tutorial.
    if (_pendingJoinCode != null) {
      void close() => setState(() => _pendingJoinCode = null);
      // Not a page on top of the app either: back does what the close button does.
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) => close(),
        child: JoinFlowScreen(
          code: _pendingJoinCode!,
          date: _today,
          lang: _lang,
          socialService: widget.overrides?.socialService,
          onDone: close,
          onJoined: (result) {
            // Said now: a new player goes through the tutorial before reaching Friends.
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(result.joinedMessage)));
            setState(() {
              _pendingJoinCode = null;
              _joinedGroup = result.group;
              _navIndex = 4;
            });
          },
        ),
      );
    }

    if (_showOnboardingPuzzle) {
      return OnboardingFlow(
        lang: _lang,
        today: _today,
        payloadClient: widget.overrides?.payloadClient,
        exporter: _exporter,
        onLangChanged: (lang) => setState(() => _lang = lang),
        onDone: () {
          setState(() {
            _showOnboardingPuzzle = false;
            if (!_clockWentBack) _day = _today;
            _goingPastDay = null;
          });
          // Fire-and-forget: today's daily may already be finished (unlikely
          // for a brand-new player, but harmless/idempotent if so).
          _deriveResultRouting(_lang);
        },
      );
    }

    if (_showOnboarding) {
      void close() => setState(() => _showOnboarding = false);
      // It stands in for the app rather than being a page on top of it, so back is told to close it.
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) => close(),
        child: OnboardingScreen(onDone: close),
      );
    }

    // The tabbed Scaffold is always the home surface — win/loss never replace
    // it wholesale (that used to strip the NavigationBar, making it
    // unreachable until the flag was cleared). Instead only the index-0
    // IndexedStack child swaps between the result shells and the live puzzle
    // board; NavigationBar stays mounted and reachable in every state.
    final day = _day;
    final lang = _lang;
    final playedDate = _playedDate(lang);
    final standInNote = _standIns[lang] == null
        ? null
        : standInNotice(playedDate, dayPassed: _goingPastDay != null);
    final Widget puzzleTab;
    if (_isWrong(day)) {
      puzzleTab = WrongDateMessage(
        date: day,
        onRetry: () {
          if (_day != _today) unawaited(_showToday());
        },
      );
    } else if (_won) {
      puzzleTab = _WinShell(
        lang: _lang,
        date: playedDate,
        note: standInNote,
        secret: _wonSecret ?? '',
        payload: _wonPayload,
        rivalEnabled: _rivalEnabled,
        exporter: _exporter,
        onClose: () => setState(() {
          _won = false;
          _wonSecret = null;
          _wonPayload = null;
        }),
      );
    } else if (_lost) {
      puzzleTab = _LossShell(
        lang: _lang,
        date: playedDate,
        note: standInNote,
        secret: _lostSecret ?? '',
        payload: _lostPayload,
        rivalEnabled: _rivalEnabled,
        exporter: _exporter,
        onClose: () => setState(() {
          _lost = false;
          _lostSecret = null;
          _lostPayload = null;
        }),
      );
    } else {
      puzzleTab = PuzzleScreen(
        key: ValueKey('puzzle-$_lang-$_day'),
        lang: _lang,
        onPayloadLoaded: (payload) => _board = (lang: _lang, date: _day, payload: payload),
        date: _day,
        onSaved: () => unawaited(_checkDay()),
        dayPassed: _goingPastDay != null,
        onStandIn: (date) {
          if (day == _day) _noteStandIn(lang, date);
        },
        onStandInFinished: (won) {
          if (_resultShown || day != _day || lang != _lang) return;
          unawaited(won ? _handleWin() : _handleLoss());
        },
        // The board reports a win after a short pause; by then the player may have moved on.
        onWin: () => day == _day && lang == _lang ? _handleWin() : null,
        onLoss: () => day == _day && lang == _lang ? _handleLoss() : null,
        payloadClient: widget.overrides?.payloadClient,
        hintGate: widget.overrides?.hintGate,
        exporter: _exporter,
        rivalEnabled: _rivalEnabled,
        active: _navIndex == 0,
      );
    }

    final going = _goingPastDay;
    final shell = Scaffold(
      body: IndexedStack(
        index: _navIndex,
        children: [
          puzzleTab,
          ArchiveScreen(
            lang: _lang,
            today: DateTime.parse(_day),
            active: _navIndex == 1,
            payloadClient: widget.overrides?.payloadClient,
          ),
          StatsScreen(
            lang: _lang,
            today: DateTime.parse(_day),
            active: _navIndex == 2,
            checkStreak: !_isWrong(_day),
            payloadClient: widget.overrides?.payloadClient,
          ),
          SettingsScreen(
            currentLang: _lang,
            onLangChanged: _onLangChanged,
            onReplayOnboarding: () => setState(() => _showOnboarding = true),
            onRivalEnabledChanged: (on) => setState(() => _rivalEnabled = on),
          ),
          SocialHomeScreen(
            date: _day,
            active: _navIndex == 4,
            socialService: widget.overrides?.socialService,
            takeJoinedGroup: () {
              final group = _joinedGroup;
              _joinedGroup = null;
              return group;
            },
          ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (going != null)
            DayReadyBar(
              day: day,
              lang: lang,
              going: going,
              onPlay: () {
                setState(() => _navIndex = 0);
                unawaited(_showToday());
              },
            ),
          NavigationBar(
            selectedIndex: _navIndex,
            onDestinationSelected: (i) => setState(() => _navIndex = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.grid_view), label: 'Puzzle'),
              NavigationDestination(
                  icon: Icon(Icons.history_edu_outlined), label: 'Practice'),
              NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Stats'),
              NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
              NavigationDestination(icon: Icon(Icons.groups), label: 'Friends'),
            ],
          ),
        ],
      ),
    );

    // Back (the browser's or the phone's): from another tab to Puzzle, and from Puzzle out of
    // the app. A pushed page closes first, by itself.
    return PopScope(
      canPop: _navIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _navIndex = 0);
      },
      child: shell,
    );
  }
}

/// Intermediate widget that loads day state from persistence for the win screen.
class _WinShell extends StatefulWidget {
  const _WinShell({
    required this.lang,
    required this.date,
    required this.secret,
    required this.onClose,
    required this.rivalEnabled,
    this.note,
    this.payload,
    this.exporter,
  });

  final String lang;
  final String date;
  final String secret;
  final VoidCallback onClose;
  final bool rivalEnabled;

  /// Set for a stand-in puzzle, which has no streak and is not posted to Friends.
  final String? note;
  final DailyPayload? payload;
  final AnalyticsExporter? exporter;

  @override
  State<_WinShell> createState() => _WinShellState();
}

class _WinShellState extends State<_WinShell> {
  DayState? _dayState;
  PlayerStats? _stats;
  String _rivalTier = 'even';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = await AppPersistence.instance
        .loadDayState(widget.date, widget.lang);
    final stats = await AppPersistence.instance.loadStats(widget.lang);
    final prefs = await SharedPreferences.getInstance();
    final rivalTier = prefs.getString('rival_tier') ?? 'even';
    if (mounted) {
      setState(() {
        _dayState = state;
        _stats = stats;
        _rivalTier = rivalTier;
      });
      signalAppReady();
    }

    // Fire-and-forget: writes to every group the player belongs to (no-op
    // for solo/offline/signed-out players — see SocialService.hasLocalIdentity).
    // Never awaited so the win screen never blocks on a network round-trip.
    final par = widget.payload?.parGuesses;
    if (widget.note == null && state != null && par != null) {
      final guessesUsed = state.guesses.length + state.hintsUsed;
      buildSocialService().writeResultToAllGroups(
        date: widget.date,
        outcome: 'win',
        guessesUsed: guessesUsed,
        par: par,
        scoreVsPar: guessesUsed - par,
        lang: widget.lang,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_dayState == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final payload = widget.payload;
    final rivalData = payload?.rival?.forTier(_rivalTier);
    return WinScreen(
      secret: widget.secret,
      guesses: _dayState!.guesses,
      lang: widget.lang,
      date: widget.date,
      note: widget.note,
      onPlayAgain: widget.onClose,
      parGuesses: payload?.parGuesses,
      maxGuesses: payload?.maxGuesses,
      rivalSolveAt: widget.rivalEnabled ? rivalData?.solveAt : null,
      hintsUsed: _dayState!.hintsUsed,
      currentStreak: widget.note == null ? _stats?.currentStreak ?? 0 : 0,
      exporter: widget.exporter,
    );
  }
}

/// Intermediate widget that loads day state from persistence for the loss screen.
class _LossShell extends StatefulWidget {
  const _LossShell({
    required this.lang,
    required this.date,
    required this.secret,
    required this.onClose,
    required this.rivalEnabled,
    this.note,
    this.payload,
    this.exporter,
  });

  final String lang;
  final String date;
  final String secret;
  final VoidCallback onClose;
  final bool rivalEnabled;

  /// Set for a stand-in puzzle, which has no streak and is not posted to Friends.
  final String? note;
  final DailyPayload? payload;
  final AnalyticsExporter? exporter;

  @override
  State<_LossShell> createState() => _LossShellState();
}

class _LossShellState extends State<_LossShell> {
  DayState? _dayState;
  String _rivalTier = 'even';
  bool _streakEnded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = await AppPersistence.instance
        .loadDayState(widget.date, widget.lang);
    final streakEnded = widget.note == null &&
        await AppPersistence.instance.streakEndedOn(widget.lang, widget.date);
    final prefs = await SharedPreferences.getInstance();
    final rivalTier = prefs.getString('rival_tier') ?? 'even';
    if (mounted) {
      setState(() {
        _dayState = state;
        _rivalTier = rivalTier;
        _streakEnded = streakEnded;
      });
      signalAppReady();
    }

    // Fire-and-forget (see _WinShellState._load for the matching win path).
    final par = widget.payload?.parGuesses;
    if (widget.note == null && state != null && par != null) {
      final guessesUsed = state.guesses.length + state.hintsUsed;
      buildSocialService().writeResultToAllGroups(
        date: widget.date,
        outcome: 'loss',
        guessesUsed: guessesUsed,
        par: par,
        scoreVsPar: guessesUsed - par,
        lang: widget.lang,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_dayState == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final payload = widget.payload;
    final rivalData = payload?.rival?.forTier(_rivalTier);
    // Budget exhaustion also saves gaveUp=true; LossScreen tells the two apart.
    final gaveUp = _dayState!.gaveUp;
    return LossScreen(
      secret: widget.secret,
      guesses: _dayState!.guesses,
      lang: widget.lang,
      date: widget.date,
      note: widget.note,
      onClose: widget.onClose,
      parGuesses: payload?.parGuesses,
      maxGuesses: payload?.maxGuesses,
      rivalSolveAt: widget.rivalEnabled ? rivalData?.solveAt : null,
      hintsUsed: _dayState!.hintsUsed,
      gaveUp: gaveUp,
      streakEnded: _streakEnded,
      exporter: widget.exporter,
    );
  }
}
