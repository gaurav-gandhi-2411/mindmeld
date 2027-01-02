// ignore_for_file: avoid_classes_with_only_static_members

/// Application-wide configuration constants.
///
/// Set at build time with --dart-define: ANALYTICS_ENABLED, GOATCOUNTER_CODE,
/// REMINDERS_ENABLED, BUILD_DATE. Everything is off by default, so a plain `flutter run` or
/// `flutter test` sends nothing.
class AppConfig {
  /// Analytics integration. When true real remote analytics would be sent.
  static const bool analyticsEnabled = bool.fromEnvironment('ANALYTICS_ENABLED');

  /// GoatCounter site code; empty means nothing is sent. To switch analytics on, put the code in
  /// [defaultValue] (docs/analytics.md).
  static const String goatCounterCode =
      String.fromEnvironment('GOATCOUNTER_CODE', defaultValue: '');

  /// Whether the app offers daily reminders (win-screen card and Settings
  /// toggle). Off because nothing sends them: the sender's credentials were
  /// for a deleted Firebase project. Turn on only once delivery works
  /// (docs/spec-phase-c.md section 6).
  static const bool remindersEnabled =
      bool.fromEnvironment('REMINDERS_ENABLED');

  // ---------------------------------------------------------------------------
  // Play URL — used in share card (viral loop) on all platforms.
  // ---------------------------------------------------------------------------

  /// Public play URL appended to the share card so recipients can immediately
  /// start playing. Included on all platforms (native + web).
  static const String playUrl = 'https://playwarmer.vercel.app/';

  /// Heads the result screen and share text of a replayed past puzzle, as a pack's name does.
  static const String practiceLabel = 'Practice';

  /// Shown in Settings and in the feedback subject; a test holds it equal to pubspec.yaml.
  static const String version = '1.0.0';

  /// Used when the build passes no BUILD_DATE, or a malformed one. Must be at least two days after
  /// the last day hidden from the archive (2026-12-30).
  static const String defaultBuildDate = '2027-01-01';

  /// The day the app was built, "yyyy-MM-dd" (UTC). A device date before it is a wrong clock.
  static const String buildDate =
      String.fromEnvironment('BUILD_DATE', defaultValue: defaultBuildDate);

  static const String feedbackEmail = 'gauravgandhi429@gmail.com';

  // ---------------------------------------------------------------------------
  // Hint cap
  // ---------------------------------------------------------------------------

  /// The most hints one puzzle gives: a day's puzzle in each language, or a pack puzzle. At
  /// this many the hint button is disabled.
  static const int maxHintsPerDay = 5;

  // ---------------------------------------------------------------------------
  // Base URL
  // ---------------------------------------------------------------------------

  /// Base URL for fetching daily payloads.
  /// Override with an environment variable or build arg in production.
  /// Points to the GitHub Pages host serving {lang}/{yyyy-MM-dd}.json.gz.
  static const String payloadBaseUrl =
      'https://gaurav-gandhi-2411.github.io/mindmeld-payloads';

  // ---------------------------------------------------------------------------
  // Language config
  // ---------------------------------------------------------------------------

  /// Languages supported in Phase 1.
  static const List<String> supportedLangs = ['en', 'hi-en'];

  /// Human-readable labels for each language key.
  static const Map<String, String> langLabels = {
    'en': 'English',
    'hi-en': 'Hinglish',
  };

  // ---------------------------------------------------------------------------
  // Temperature band thresholds — see [TemperatureBand] in models.dart
  // ---------------------------------------------------------------------------

  /// These are multipliers of vocab size n, applied by [bandForRank].
  /// Actual thresholds are max(floor, n * fraction).
  static const int scorchingFloor = 50;
  static const double scorchingFraction = 0.001;

  static const int hotFloor = 500;
  static const double hotFraction = 0.01;

  /// Floor added alongside scorching's/hot's existing floors (same max(floor,
  /// fraction) shape) to fix a band-calibration bug: for small vocabs (e.g.
  /// hi-en, n~10,495) hot's 500-rank floor already consumes most of the
  /// un-floored n*0.05=525 warm ceiling, squeezing Warm down to a 24-rank
  /// sliver (0.23% of vocab) versus EN's healthy 2,200-rank/4.0% Warm band at
  /// n=55,000. A floor of 900 (original fix, commit 894f63e) left EN's own
  /// thresholds byte-for-byte unchanged (55,000 * 0.05 = 2,750 >> 900, so the
  /// floor never binds there) while giving hi-en a ~400-rank/3.8% Warm band.
  /// The floor was later widened 900 -> 1050 after a threshold-boundary grid
  /// search (generator/evals/finetune/optimize_band_thresholds.py) against
  /// the shipped model's bake-off checkpoint found this the only candidate
  /// that clears a strict zero-regression gate: +4 fixed / 0 broken, Near/Far
  /// confusion-matrix rows byte-identical before/after, Warm recall 8.3% ->
  /// 13.1% (directionally real, not CI-significant at n=84 mid-tier
  /// records). EN remains untouched by the same margin (2,750 >> 1050). See
  /// docs/known-limitations.md #18,
  /// generator/evals/finetune/data/calibration_threshold_report.md, and
  /// PLAN.md.
  static const int warmFloor = 1050;
  static const double warmFraction = 0.05;
  static const double coldFraction = 0.25;
}
