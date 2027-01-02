import 'dart:async';

import 'package:flutter/material.dart';

import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/error_kind.dart';
import 'package:mindmeld/features/social/deletion_status.dart';
import 'package:mindmeld/features/social/display_name_dialog.dart';
import 'package:mindmeld/features/social/group_leaderboard_screen.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unfinished_deletion.dart';

/// "Play with friends" home: my groups list + create/join entry points.
///
/// Silent anonymous auth is NOT triggered just by opening this screen — only
/// by tapping Create or Join (the actual social action), per spec. A player
/// who has never used social features sees a gentle connect prompt here,
/// never a blocker; solo play is entirely unaffected either way.
class SocialHomeScreen extends StatefulWidget {
  const SocialHomeScreen({
    super.key,
    required this.date,
    this.socialService,
    this.active = true,
    this.takeJoinedGroup,
    this.today,
  });

  final String date;
  final SocialService? socialService;

  /// The date by the device clock when asked, or null if it is wrong. Without one, [date].
  final String? Function()? today;

  /// A group just joined from an invite link, to open once. Returns null after the first call.
  final SocialGroup? Function()? takeJoinedGroup;

  /// Whether this tab is the currently-selected destination in the app
  /// shell's [IndexedStack].
  ///
  /// [SocialHomeScreen] is mounted eagerly at boot (all `IndexedStack`
  /// children build regardless of which index is selected) and only ever
  /// loaded once in [initState] — mirrors the same staleness pattern fixed
  /// for [StatsScreen] (see its doc comment). Unlike stats, this screen
  /// already has a manual pull-to-refresh, but nothing re-triggered it on
  /// tab reactivation. [_SocialHomeScreenState.didUpdateWidget] reloads
  /// whenever [active] transitions false→true. Defaults to `true` for
  /// direct usages (tests).
  final bool active;

  @override
  State<SocialHomeScreen> createState() => _SocialHomeScreenState();
}

class _SocialHomeScreenState extends State<SocialHomeScreen> {
  late final SocialService _service = widget.socialService ?? buildSocialService();
  List<SocialGroup>? _groups;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    final joined = widget.takeJoinedGroup?.call();
    if (joined != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openGroup(joined));
    }
  }

  @override
  void didUpdateWidget(SocialHomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reload on false→true activation (tab becomes visible again after
    // groups may have changed elsewhere in this session — e.g. joining via
    // a deep link, or a friend's win landing on this device). Unlike
    // StatsScreen, the group list itself isn't lang-scoped, so no
    // lang-change trigger is needed here.
    final becameActive = widget.active && !oldWidget.active;
    if (becameActive) _refresh();
  }

  /// Reloads the group list. A failed read comes back empty, so [keepIfEmpty] keeps the list
  /// already shown instead of replacing it with nothing.
  Future<void> _refresh({bool keepIfEmpty = false}) async {
    if (!_service.hasLocalIdentity) {
      final returning = widget.active && await _service.cachedDisplayName() != null;
      if (!mounted) return;
      // Null shows the spinner while Firebase loads, not "Connect to play with friends".
      setState(() => _groups = returning ? null : []);
      if (!returning) return;
      if (!await _service.resumeIdentity()) {
        if (mounted) setState(() => _groups = []);
        return;
      }
    }
    final groups = await _service.myGroups();
    if (!mounted || (keepIfEmpty && groups.isEmpty && (_groups?.isNotEmpty ?? false))) return;
    setState(() => _groups = groups);
  }

  String? Function() get _today => widget.today ?? () => widget.date;

  Future<String?> _resolveDisplayName() async {
    final cached = await _service.cachedDisplayName();
    if (cached != null) return cached;
    if (!mounted) return null;
    return promptValidatedName(context, maxLength: kDisplayNameMaxLength);
  }

  Future<void> _createGroup() async {
    final name = await promptValidatedName(
      context,
      title: 'Name your group',
      maxLength: kGroupNameMaxLength,
    );
    if (name == null) return;
    final displayName = await _resolveDisplayName();
    if (displayName == null) return;
    if (!mounted) return;

    setState(() => _busy = true);
    try {
      final result = await _service.createGroup(
        groupName: name,
        displayName: displayName,
        today: _today,
      );
      if (!mounted) return;

      switch (result.status) {
        case CreateGroupStatus.success:
          break;
        case CreateGroupStatus.rejectedName:
          // Defense-in-depth fallback: promptValidatedName already screens
          // both names client-side, so this should be unreachable in
          // practice — but the service enforces the same check
          // independently, and this keeps that path honest instead of
          // showing a misleading "connection" error.
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text(kNameRejectedMessage)),
          );
          return;
        case CreateGroupStatus.offline:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Couldn't create the group — check your connection and try again."),
            ),
          );
          return;
        case CreateGroupStatus.tooManyGroups:
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text(kGroupLimitMessage)));
          return;
        case CreateGroupStatus.tooManyCreated:
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text(kCreatedLimitMessage)));
          return;
        case CreateGroupStatus.deletionUnfinished:
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text(kDeletionUnfinishedMessage)));
          return;
      }
      final group = result.group;
      if (group == null) return; // unreachable given success above, but keeps this null-safe.
      await _refresh();
      if (!mounted) return;
      _showInviteSheet(group);
    } catch (e) {
      // SocialService.createGroup never throws by contract, but this
      // guarantees the button always leaves its loading state and no
      // failure is ever silent, regardless of cause.
      debugPrint('SocialHomeScreen._createGroup unexpected error: ${errorKind(e)}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Something went wrong creating the group. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinByCode() async {
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final controller = TextEditingController();
        return AlertDialog(
          title: const Text('Join a group'),
          content: TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Invite code'),
            onSubmitted: (code) => Navigator.pop(ctx, code.trim()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: const Text('Join'),
            ),
          ],
        );
      },
    );
    if (code == null || code.isEmpty) return;
    final displayName = await _resolveDisplayName();
    if (displayName == null) return;
    if (!mounted) return;

    setState(() => _busy = true);
    try {
      final result =
          await _service.joinByCode(code: code, displayName: displayName, today: _today);
      if (!mounted) return;

      switch (result.status) {
        case JoinCodeStatus.success:
          await _refresh();
          // Joined, but the group could not be read back: the list shows what there is.
          if (!mounted || result.group == null) return;
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(result.joinedMessage)));
          // Not awaited: the overlay must go now, not when the player comes back.
          unawaited(_openGroup(result.group!));
          break;
        case JoinCodeStatus.codeNotFound:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('That code doesn\'t match any group.')),
          );
          break;
        case JoinCodeStatus.rejectedName:
          // Defense-in-depth fallback: promptValidatedName (via
          // _resolveDisplayName) already screens the name client-side, so
          // this should be unreachable in practice.
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text(kNameRejectedMessage)),
          );
          break;
        case JoinCodeStatus.offline:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Couldn't join — check your connection and try again.")),
          );
          break;
        case JoinCodeStatus.tooManyGroups:
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text(kGroupLimitMessage)));
          break;
        case JoinCodeStatus.deletionUnfinished:
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text(kDeletionUnfinishedMessage)));
          break;
      }
    } catch (e) {
      debugPrint('SocialHomeScreen._joinByCode unexpected error: ${errorKind(e)}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Something went wrong joining the group. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showInviteSheet(SocialGroup group) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(WarmerSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('"${group.name}" is ready!', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: WarmerSpacing.md),
            Text('Code: ${group.code}', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: WarmerSpacing.xs),
            SelectableText(group.joinLink),
            const SizedBox(height: WarmerSpacing.lg),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                _openGroup(group);
              },
              child: const Text('View leaderboard'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openGroup(SocialGroup group) async {
    final left = await Navigator.of(context).push(MaterialPageRoute<bool>(
      builder: (_) => GroupLeaderboardScreen(
        group: group,
        date: widget.date,
        socialService: _service,
      ),
    ));
    if (!mounted) return;
    // After a leave: the spinner, not the group just left. Otherwise the list stays up.
    if (left == true) setState(() => _groups = null);
    await _refresh(keepIfEmpty: left != true);
  }

  @override
  Widget build(BuildContext context) => DeletionStatus(builder: _buildScreen);

  /// While a deletion runs or is unfinished there is only its card: no group can be opened (its
  /// board would promise to send a result that is blocked), created or joined.
  Widget _buildScreen(DeletionProgress? running, UnfinishedDeletion? unfinished) {
    final pending = running != null || unfinished != null;
    final card = DeletionCard(
      running: running,
      unfinished: unfinished,
      service: _service,
      onChanged: () {
        if (mounted) _refresh();
      },
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Play with friends')),
      body: Stack(
        children: [
          _groups == null
              ? ListView(
                  padding: const EdgeInsets.all(WarmerSpacing.lg),
                  children: [
                    card,
                    const Center(child: CircularProgressIndicator()),
                  ],
                )
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: _buildBody(context, card, pending: pending),
                ),
          // Visible loading overlay while a create/join is in flight — not
          // just a disabled button — so "nothing happens" can never be the
          // honest description of what the user sees.
          if (_busy)
            Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.35),
                child: const Center(
                  child: Card(
                    child: Padding(
                      padding: EdgeInsets.all(WarmerSpacing.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: WarmerSpacing.lg),
                          Text('Connecting…'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: !pending && _groups != null && _groups!.isNotEmpty
          ? FloatingActionButton(
              onPressed: _busy ? null : _joinByCode,
              tooltip: 'Join a group',
              child: const Icon(Icons.group_add),
            )
          : null,
    );
  }

  Widget _buildBody(BuildContext context, Widget card, {required bool pending}) {
    // A tile that cannot be opened looks it. Set here: ListTile's own disabled colour is too
    // faint to read.
    final tokens = Theme.of(context).extension<WarmerTokens>() ?? WarmerTokens.light;
    final off = pending ? TextStyle(color: tokens.text2) : null;
    final groups = _groups!;
    if (groups.isEmpty && !pending) {
      return ListView(
        padding: const EdgeInsets.all(WarmerSpacing.xl),
        children: [
          const SizedBox(height: 40),
          Icon(Icons.groups_outlined, size: 64, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: WarmerSpacing.lg),
          Text(
            'Connect to play with friends',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: WarmerSpacing.sm),
          const Text(
            'Compare daily results on a private leaderboard — no email or '
            'password needed.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: WarmerSpacing.xl),
          FilledButton.icon(
            onPressed: _busy ? null : _createGroup,
            icon: const Icon(Icons.add),
            label: const Text('Create a group'),
          ),
          const SizedBox(height: WarmerSpacing.md),
          OutlinedButton.icon(
            onPressed: _busy ? null : _joinByCode,
            icon: const Icon(Icons.group_add),
            label: const Text('Join a group'),
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.all(WarmerSpacing.lg),
      children: [
        card,
        for (final g in groups)
          Card(
            child: ListTile(
              enabled: !pending,
              leading: Icon(Icons.groups, color: pending ? tokens.text3 : null),
              title: Text(g.name, style: off),
              subtitle: Text(
                '${g.memberUids.length} member${g.memberUids.length == 1 ? '' : 's'}',
                style: off,
              ),
              onTap: () => _openGroup(g),
            ),
          ),
        if (!pending) ...[
          const SizedBox(height: WarmerSpacing.lg),
          Center(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _createGroup,
              icon: const Icon(Icons.add),
              label: const Text('Create another group'),
            ),
          ),
        ],
      ],
    );
  }
}
