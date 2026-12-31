/// Rewarded-ad gate abstraction used by the puzzle screen.
///
/// [HintGate] is the single interface both gates satisfy.  [buildHintGate] is
/// the factory the puzzle screen calls — it routes to [AdMobRewardedGate] when
/// [AppConfig.adsEnabledEffective] is true, otherwise to a [_NoAdGate] that
/// grants the hint at once.
///
/// ## Test injection
///
/// [AdMobRewardedGate] accepts an [AdLoader] function that production code
/// supplies as [defaultAdLoader].  Tests replace it with a lambda that either
/// throws (simulating load failure → free hint) or returns a [FakeLoadedAd]
/// (simulating successful load + reward).  This keeps google_mobile_ads
/// platform channels completely out of host tests.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/stubs/analytics_stub.dart';

// ---------------------------------------------------------------------------
// Result type
// ---------------------------------------------------------------------------

/// Outcome of a [HintGate.requestHint] call.
class HintGateResult {
  const HintGateResult({required this.granted, required this.fallback});

  /// True if the player is entitled to a hint (reward earned, or no ad to show).
  final bool granted;

  /// True when the hint was granted without a rewarded live ad.
  final bool fallback;
}

// ---------------------------------------------------------------------------
// Abstract interface
// ---------------------------------------------------------------------------

/// Contract that both the no-ad gate and real AdMob gate satisfy.
///
/// Puzzle screen calls [requestHint] and acts on [HintGateResult.granted].
abstract class HintGate {
  /// Show a rewarded ad, if any, and resolve with the grant outcome.
  ///
  /// Implementors MUST NOT throw — catch failures internally and return
  /// `granted: true, fallback: true` so the player always gets their hint.
  Future<HintGateResult> requestHint(BuildContext context);
}

// ---------------------------------------------------------------------------
// Ad loader injection point (decouples platform channel from unit tests)
// ---------------------------------------------------------------------------

/// A loaded ad handle returned by an [AdLoader].
///
/// The real implementation wraps [RewardedAd]; tests use [FakeLoadedAd].
abstract class LoadedAdHandle {
  /// Show the ad. Resolves true if the user earned a reward, false otherwise.
  Future<bool> show();
}

/// Function type injected into [AdMobRewardedGate] to load a rewarded ad.
///
/// Must complete with a [LoadedAdHandle] on success or throw on failure.
typedef AdLoader = Future<LoadedAdHandle> Function(String adUnitId);

// ---------------------------------------------------------------------------
// Production AdLoader implementation
// ---------------------------------------------------------------------------

/// Wraps a live [RewardedAd] returned by the google_mobile_ads SDK.
class _LiveRewardedAdHandle implements LoadedAdHandle {
  _LiveRewardedAdHandle(this._ad);

  final RewardedAd _ad;

  @override
  Future<bool> show() {
    final completer = Completer<bool>();

    _ad.fullScreenContentCallback = FullScreenContentCallback<RewardedAd>(
      onAdDismissedFullScreenContent: (ad) {
        ad.dispose();
        // If the user dismissed without earning, complete with false.
        if (!completer.isCompleted) completer.complete(false);
      },
      onAdFailedToShowFullScreenContent: (ad, error) {
        ad.dispose();
        if (!completer.isCompleted) {
          completer.completeError(
            Exception('RewardedAd show failed: ${error.message}'),
          );
        }
      },
    );

    _ad.show(
      // ignore: avoid_types_on_closure_parameters — SDK callback signature requires typed params
      onUserEarnedReward: (AdWithoutView ad, RewardItem reward) {
        // Complete with true on reward; dismiss callback will fire after.
        if (!completer.isCompleted) completer.complete(true);
      },
    );

    return completer.future;
  }
}

/// Production [AdLoader] that calls the real google_mobile_ads platform channel.
///
/// This is the only place in the codebase that calls [RewardedAd.load].
/// Tests never call this — they inject [FakeLoadedAd] via [AdMobRewardedGate].
Future<LoadedAdHandle> defaultAdLoader(String adUnitId) {
  final completer = Completer<LoadedAdHandle>();

  RewardedAd.load(
    adUnitId: adUnitId,
    request: const AdRequest(),
    rewardedAdLoadCallback: RewardedAdLoadCallback(
      onAdLoaded: (ad) => completer.complete(_LiveRewardedAdHandle(ad)),
      onAdFailedToLoad: (error) => completer.completeError(
        Exception('RewardedAd load failed: ${error.message}'),
      ),
    ),
  );

  return completer.future;
}

// ---------------------------------------------------------------------------
// AdMobRewardedGate
// ---------------------------------------------------------------------------

/// Timeout before granting the hint anyway if the ad has not loaded.
const Duration _kAdLoadTimeout = Duration(seconds: 8);

/// Implements [HintGate] using the real AdMob rewarded-ad SDK.
///
/// ## Fallback behaviour
///
/// If the ad fails to load, times out (> 8 s), or fails to show, the gate
/// grants the hint without one.
/// [HintGateResult.fallback] is true in that case and an `ad_watched`
/// analytics event is logged with `{fallback: true}`.
///
/// ## Test injection
///
/// Supply a custom [adLoader] to bypass the real SDK:
/// ```dart
/// // Exercises the fallback path:
/// AdMobRewardedGate(adLoader: (_) async => throw Exception('no fill'));
///
/// // Exercises the happy path:
/// AdMobRewardedGate(adLoader: (_) async => FakeLoadedAd(rewarded: true));
/// ```
class AdMobRewardedGate implements HintGate {
  AdMobRewardedGate({AdLoader? adLoader}) : _adLoader = adLoader ?? defaultAdLoader;

  final AdLoader _adLoader;

  AnalyticsStub get _analytics => AnalyticsStub(AppPersistence.instance);

  @override
  Future<HintGateResult> requestHint(BuildContext context) async {
    LoadedAdHandle? handle;

    try {
      handle = await _adLoader(AppConfig.admobRewardedAdUnitId)
          .timeout(_kAdLoadTimeout);
    } catch (_) {
      // Load failed or timed out — the player gets the hint.
      if (!context.mounted) {
        return const HintGateResult(granted: false, fallback: true);
      }
      return _fallback();
    }

    try {
      final rewarded = await handle.show();
      if (!context.mounted) {
        return const HintGateResult(granted: false, fallback: true);
      }
      if (!rewarded) {
        // Dismissed without reward — still give the hint.
        return _fallback();
      }
      await _logAdWatched(fallback: false);
      return const HintGateResult(granted: true, fallback: false);
    } catch (_) {
      if (!context.mounted) {
        return const HintGateResult(granted: false, fallback: true);
      }
      return _fallback();
    }
  }

  Future<HintGateResult> _fallback() async {
    await _logAdWatched(fallback: true);
    return const HintGateResult(granted: true, fallback: true);
  }

  Future<void> _logAdWatched({required bool fallback}) async {
    await _analytics.logEvent(AnalyticsEvent.adWatched, {'fallback': fallback});
  }
}

// ---------------------------------------------------------------------------
// No-ad gate
// ---------------------------------------------------------------------------

/// Used when ads are off: the hint is granted at once, with no UI.
class _NoAdGate implements HintGate {
  const _NoAdGate();

  @override
  Future<HintGateResult> requestHint(BuildContext context) async =>
      const HintGateResult(granted: true, fallback: true);
}

// ---------------------------------------------------------------------------
// Factory
// ---------------------------------------------------------------------------

/// Construct the appropriate [HintGate] for the current build configuration.
///
/// - [AppConfig.adsEnabledEffective] = true  → [AdMobRewardedGate]
/// - [AppConfig.adsEnabledEffective] = false → [_NoAdGate]
///
/// The optional [adLoader] lets tests inject a fake without touching
/// dart-defines.
HintGate buildHintGate({AdLoader? adLoader}) {
  // adsEnabledEffective is false on web — web always gets the no-ad gate.
  // google_mobile_ads is a native-only plugin; it must not be invoked on web.
  if (AppConfig.adsEnabledEffective) {
    return AdMobRewardedGate(adLoader: adLoader);
  }
  return const _NoAdGate();
}

// ---------------------------------------------------------------------------
// Fake ad handle (public — used in unit tests)
// ---------------------------------------------------------------------------

/// A [LoadedAdHandle] that immediately resolves with [rewarded].
///
/// Use this in tests to inject into [AdMobRewardedGate] without a platform
/// channel:
/// ```dart
/// final gate = AdMobRewardedGate(
///   adLoader: (_) async => const FakeLoadedAd(rewarded: true),
/// );
/// ```
class FakeLoadedAd implements LoadedAdHandle {
  const FakeLoadedAd({required this.rewarded});

  final bool rewarded;

  @override
  Future<bool> show() async => rewarded;
}
