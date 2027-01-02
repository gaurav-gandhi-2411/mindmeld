import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/rival_state.dart';
import 'package:mindmeld/features/packs/pack_selector_screen.dart';
import 'package:mindmeld/features/social/deletion_status.dart';
import 'package:mindmeld/notifications/notification_client.dart';
import 'package:mindmeld/notifications/notification_service.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unfinished_deletion.dart';
import 'package:shared_preferences/shared_preferences.dart';

// js_interop, not html: html is false under --wasm (see main.dart).
import 'open_mail_stub.dart'
    // ignore: uri_does_not_exist
    if (dart.library.js_interop) 'open_mail_web.dart';

const String _kLangPref = 'selected_lang';
const String _kRivalEnabledPref = 'rival_enabled';
const String _kRivalTierPref = 'rival_tier';

/// URL shown in the privacy policy dialog.
///
/// url_launcher is not a current dependency; we show a selectable-text dialog
/// so the user can copy the URL. Tracked as a named constant for easy update.
const String _kPrivacyPolicyUrl =
    'https://gaurav-gandhi-2411.github.io/mindmeld-payloads/privacy.html';

/// Returns the currently selected language, defaulting to 'en'.
Future<String> loadSelectedLang() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getString(_kLangPref) ?? 'en';
}

/// Persists [lang] as the selected language — the write counterpart to
/// [loadSelectedLang].
///
/// Exposed publicly (not just via [_SettingsScreenState._setLang]) so
/// [OnboardingFlow]'s language toggle — a brand-new player choosing Hinglish
/// before ever reaching Settings — can persist the same pref without
/// duplicating the key.
Future<void> setSelectedLang(String lang) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_kLangPref, lang);
}

/// The `mailto:` link behind "Send feedback", with the version and edition in the subject.
Uri feedbackUri(String lang) {
  final edition = lang == 'hi-en' ? 'Hinglish' : 'English';
  final subject = 'Warmer feedback (version ${AppConfig.version}, $edition)';
  // Not queryParameters: that writes spaces as "+", which mail apps show as they are.
  return Uri(
    scheme: 'mailto',
    path: AppConfig.feedbackEmail,
    query: 'subject=${Uri.encodeComponent(subject)}',
  );
}

/// A section's name. A real heading, so that a screen reader can jump to it, and not a disabled
/// row, whose faded text was hard to read.
class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            WarmerSpacing.lg, WarmerSpacing.md, WarmerSpacing.lg, WarmerSpacing.xs),
        child: Text(
          title,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(color: tokens.text2, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// Settings screen: language toggle, themed packs, replay onboarding, about.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.currentLang,
    required this.onLangChanged,
    required this.onReplayOnboarding,
    this.onRivalEnabledChanged,
    /// Optional notification service override for tests. When null
    /// [buildNotificationService] is used.
    this.notificationService,
    /// Optional social service override for tests (used by the "Delete my
    /// data" action). When null [buildSocialService] is used.
    this.socialService,
    this.remindersEnabled = AppConfig.remindersEnabled,
  });

  final String currentLang;
  final ValueChanged<String> onLangChanged;
  final VoidCallback onReplayOnboarding;

  /// Told when the bot opponent is switched on or off, so screens already open can follow.
  final ValueChanged<bool>? onRivalEnabledChanged;

  /// Optional notification service override; package-private for test injection.
  final NotificationService? notificationService;

  /// Optional social service override; package-private for test injection.
  final SocialService? socialService;

  /// Whether to show the daily-reminder toggle.
  final bool remindersEnabled;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late String _lang;

  bool _rivalEnabled = true;
  String _rivalTier = 'even';

  late final NotificationService _notifService;
  NotifPermission _notifPermission = NotifPermission.notDetermined;
  bool _notifSubscribedLocally = false;
  bool _notifBusy = false;

  late final SocialService _socialService;
  bool _openingDelete = false;

  @override
  void initState() {
    super.initState();
    _lang = widget.currentLang;
    _notifService = widget.notificationService ?? buildNotificationService();
    _socialService = widget.socialService ?? buildSocialService();
    _loadRivalSettings();
    _loadNotifState();
  }

  Future<void> _loadNotifState() async {
    final permission = await _notifService.currentPermission();
    final subscribed = await _notifService.isSubscribedLocally();
    if (mounted) {
      setState(() {
        _notifPermission = permission;
        _notifSubscribedLocally = subscribed;
      });
    }
  }

  /// Turning the Notifications toggle on/off. Denial at the browser level is
  /// never re-prompted — [NotificationService.optIn] already enforces this,
  /// but the honest subtitle text (see [_notifStatusText]) is what actually
  /// prevents the user from expecting a prompt that will never come.
  Future<void> _setNotifEnabled(bool value) async {
    setState(() => _notifBusy = true);
    try {
      if (value) {
        final result = await _notifService.optIn(lang: _lang);
        if (!mounted) return;
        final message = switch (result) {
          OptInResult.success => 'Reminders are on.',
          OptInResult.permissionDenied =>
            'Notifications are blocked in your browser settings.',
          OptInResult.iosNotInstalled =>
            'Add Warmer to your Home Screen first to enable reminders.',
          OptInResult.offlineOrError =>
            "Couldn't turn on reminders — check your connection and try again.",
          OptInResult.deletionUnfinished => kDeletionUnfinishedMessage,
        };
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      } else {
        await _notifService.optOut();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Reminders are off.')),
        );
      }
    } finally {
      await _loadNotifState();
      if (mounted) setState(() => _notifBusy = false);
    }
  }

  /// Honest state text for the Notifications section — never claims a state
  /// the app hasn't actually verified.
  String _notifStatusText(bool enabled) {
    if (_notifService.iosNotInstalled) {
      return 'Add to Home Screen to enable notifications';
    }
    if (_notifPermission == NotifPermission.denied) {
      return 'Notifications blocked in your browser settings';
    }
    return enabled ? 'On' : 'Off';
  }

  Future<void> _loadRivalSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _rivalEnabled = prefs.getBool(_kRivalEnabledPref) ?? true;
          _rivalTier = prefs.getString(_kRivalTierPref) ?? 'even';
        });
      }
    } catch (_) {
      // SharedPreferences not available in test environments without mock setup;
      // silently retain default values.
    }
  }

  Future<void> _setRivalEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kRivalEnabledPref, value);
    if (mounted) setState(() => _rivalEnabled = value);
    widget.onRivalEnabledChanged?.call(value);
  }

  Future<void> _setRivalTier(String tier) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRivalTierPref, tier);
    if (mounted) setState(() => _rivalTier = tier);
  }

  Future<void> _setLang(String lang) async {
    await setSelectedLang(lang);
    setState(() => _lang = lang);
    widget.onLangChanged(lang);
  }

  /// Opens the themed-pack selector.
  void _openPacks() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => PackSelectorScreen(lang: _lang)),
    );
  }

  /// Shows the privacy policy URL in a [SelectableText] dialog.
  ///
  /// url_launcher is not a current dependency; a dialog lets the user long-press
  /// to copy the URL on any platform without adding a new package.
  void _showPrivacyPolicyDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Privacy Policy'),
        content: const SelectableText(_kPrivacyPolicyUrl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  void _sendFeedback() {
    // Without a mail app the browser does nothing, and the page cannot tell.
    Clipboard.setData(const ClipboardData(text: AppConfig.feedbackEmail)).ignore();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Email address copied')));
    if (openMail(feedbackUri(widget.currentLang).toString())) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Send feedback'),
        content: const SelectableText(AppConfig.feedbackEmail),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  /// "Delete my data": confirms, then calls [SocialService.deleteMyData].
  ///
  /// See [SocialService.deleteMyData]'s doc comment for exactly what this
  /// deletes vs. leaves as accepted residual (documented in
  /// docs/privacy-policy.md). This action does NOT touch local-only
  /// gameplay data (guess history, streaks, pack progress) — those have no
  /// server-side copy and are unaffected either way.
  Future<void> _deleteMyData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete my data?'),
        content: const Text(
          'This removes your display name, your place in your groups and your '
          'results there from our servers. Groups you made stay, with their '
          'names, and so does the anonymous ID behind your account. Your '
          'guesses and streaks stay on this device. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!mounted) return;
    await deleteAndReport(context, _socialService);
  }

  /// A tap on the row. The marker is read again, because another tab may have changed it: nothing
  /// is deleted without the dialog unless the row said a deletion is unfinished and it still is.
  Future<void> _tapDelete({required bool saysUnfinished}) async {
    if (_openingDelete) return;
    _openingDelete = true;
    try {
      final unfinished = await UnfinishedDeletion.load() != null;
      if (!mounted) return;
      if (unfinished != saysUnfinished) setState(() {}); // the row catches up.
      if (unfinished && saysUnfinished) {
        await deleteAndReport(context, _socialService);
      } else {
        await _deleteMyData();
      }
    } finally {
      _openingDelete = false;
    }
  }

  /// The "Delete my data" row. An unfinished deletion continues on a tap, without asking again:
  /// the player confirmed it before, and the row says what the tap does.
  Widget _deleteRow() => DeletionStatus(
        builder: (running, unfinished) {
          if (running != null) {
            return MergeSemantics(
              child: Semantics(
                liveRegion: true,
                child: ListTile(
                  leading: const SizedBox.square(
                    dimension: WarmerSpacing.xl,
                    child: CircularProgressIndicator(),
                  ),
                  title: Text(deletionTitle(running)),
                  subtitle: Text(deletionProgressText(running)),
                ),
              ),
            );
          }
          return ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Delete my data'),
            subtitle: Text(unfinished == null
                ? 'Removes your name, your place in groups and your results from our servers'
                : '${unfinishedDeletionText(unfinished.done, unfinished.total)} Tap to finish.'),
            onTap: () => _tapDelete(saysUnfinished: unfinished != null),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          // Language
          const _SectionHeading('Language'),
          ...AppConfig.supportedLangs.map(
            // Merged, so that a screen reader names the radio button.
            (lang) => MergeSemantics(
              child: ListTile(
                title: Text(AppConfig.langLabels[lang] ?? lang),
                leading: Radio<String>(
                  value: lang,
                  // ignore: deprecated_member_use
                  groupValue: _lang,
                  // ignore: deprecated_member_use
                  onChanged: (v) {
                    if (v != null) _setLang(v);
                  },
                ),
                onTap: () => _setLang(lang),
              ),
            ),
          ),

          const Divider(),

          // Themed packs
          const _SectionHeading('Themed Packs'),
          ListTile(
            title: const Text('Themed Packs'),
            subtitle: const Text('Bollywood, Cricket & Indian Kitchen'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openPacks,
          ),

          const Divider(),

          // Privacy section
          //
          // "Privacy policy" — always visible.
          // Opens a dialog with a selectable URL (url_launcher is not a dep).
          ListTile(
            leading: const Icon(Icons.policy_outlined),
            title: const Text('Privacy policy'),
            onTap: _showPrivacyPolicyDialog,
          ),

          // "Delete my data" — always visible; deleteMyData() itself
          // degrades gracefully to a friendly "nothing to delete" message
          // for a player who has never used Play with Friends.
          _deleteRow(),

          // Onboarding + About
          ListTile(
            leading: const Icon(Icons.help_outline),
            title: const Text('How to play'),
            onTap: widget.onReplayOnboarding,
          ),
          ListTile(
            leading: const Icon(Icons.mail_outline),
            title: const Text('Send feedback'),
            subtitle: const Text(AppConfig.feedbackEmail),
            onTap: _sendFeedback,
          ),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('About'),
            subtitle: Text('Warmer v${AppConfig.version} — Semantic Daily Word Game'),
          ),

          const Divider(),

          // Race Ember
          const _SectionHeading('Race $kRivalName'),
          SwitchListTile(
            title: const Text('Enable $kRivalName'),
            subtitle: const Text("$kRivalName is the game's bot. Race it daily."),
            value: _rivalEnabled,
            onChanged: _setRivalEnabled,
          ),
          if (_rivalEnabled) ...[
            const _SectionHeading('Difficulty'),
            RadioListTile<String>(
              title: const Text('Chill'),
              subtitle: const Text('Easier — slower solver'),
              value: 'chill',
              // ignore: deprecated_member_use
              groupValue: _rivalTier,
              // ignore: deprecated_member_use
              onChanged: (v) {
                if (v != null) _setRivalTier(v);
              },
            ),
            RadioListTile<String>(
              title: const Text('Even'),
              subtitle: const Text('Matched — steady pace'),
              value: 'even',
              // ignore: deprecated_member_use
              groupValue: _rivalTier,
              // ignore: deprecated_member_use
              onChanged: (v) {
                if (v != null) _setRivalTier(v);
              },
            ),
            RadioListTile<String>(
              title: const Text('Sharp'),
              subtitle: const Text('Harder — fast solver'),
              value: 'sharp',
              // ignore: deprecated_member_use
              groupValue: _rivalTier,
              // ignore: deprecated_member_use
              onChanged: (v) {
                if (v != null) _setRivalTier(v);
              },
            ),
          ],

          // Notifications — real push delivery is web-only this phase
          // (native push out of scope, see spec-phase6b.md); the toggle
          // itself renders cross-platform since [NotificationService]
          // degrades gracefully everywhere.
          if (widget.remindersEnabled) ...[
            const Divider(),
            const _SectionHeading('Notifications'),
            SwitchListTile(
              title: const Text('Daily puzzle reminder'),
              subtitle: Text(
                _notifStatusText(_notifPermission == NotifPermission.granted &&
                    _notifSubscribedLocally),
              ),
              value: _notifPermission == NotifPermission.granted && _notifSubscribedLocally,
              onChanged: _notifBusy ? null : _setNotifEnabled,
            ),
          ],
        ],
      ),
    );
  }
}
