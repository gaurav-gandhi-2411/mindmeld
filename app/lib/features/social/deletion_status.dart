/// What Settings and the Friends tab show while "Delete my data" runs or is unfinished.
library;

import 'package:flutter/material.dart';

import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/error_kind.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unfinished_deletion.dart';

String deletionTitle(DeletionProgress progress) =>
    progress.waiting ? 'Waiting for another request…' : 'Deleting…';

/// "Group 2 of 5", or a plain wait when there are not several groups to count.
String deletionProgressText(DeletionProgress progress) {
  if (progress.waiting) return 'Deleting starts after it.';
  return progress.total > 1 && progress.current > 0
      ? 'Group ${progress.current} of ${progress.total}'
      : 'Please wait';
}

/// How far an unfinished deletion got. Claims only what the server confirmed, and does not say
/// that anything is still there: an unanswered request may yet go through.
String unfinishedDeletionText(int done, int total) {
  if (total == 0) {
    return 'Not finished: your profile, including any display name, may still be stored.';
  }
  if (done == 0) {
    return 'Not finished: no group is confirmed deleted yet (0 of $total). Your results and '
        'display name may still be stored.';
  }
  if (done >= total) {
    return 'Deleted from ${total == 1 ? 'your group' : 'all $total groups'}, but your profile, '
        'including your display name, may still be stored.';
  }
  return 'Deleted from $done of $total groups. Not finished: the rest, including your display '
      'name, may still be stored.';
}

String _resultText(DeleteMyDataResult result) => switch (result.status) {
      DeleteMyDataStatus.success => switch (result.total) {
          0 => 'Deleted your profile and any display name from our servers.',
          1 => 'Deleted your display name, and your place and results in 1 group.',
          final n => 'Deleted your display name, and your place and results in $n groups.',
        },
      DeleteMyDataStatus.notSignedIn =>
        "There's nothing to delete: no Play with Friends data was found for this device.",
      DeleteMyDataStatus.offline =>
        'Something went wrong, so nothing was deleted this time. Check your connection and '
            'try again.',
      DeleteMyDataStatus.unfinished => '${unfinishedDeletionText(result.done, result.total)} '
          'Tap "Delete my data" in Settings to finish.',
    };

/// Runs or continues the deletion and says how it ended. Does nothing while one is running, so a
/// double tap starts one.
Future<void> deleteAndReport(BuildContext context, SocialService service) async {
  if (UnfinishedDeletion.running.value != null) return;
  final messenger = ScaffoldMessenger.of(context);
  final result = await service.deleteMyData();
  messenger.showSnackBar(
    SnackBar(content: Text(_resultText(result)), duration: const Duration(seconds: 8)),
  );
}

/// Builds again whenever a deletion starts, moves on, stops or is forgotten, and when its parent
/// does. Reads only this device: no network, and nothing to show for a player who never deleted.
class DeletionStatus extends StatefulWidget {
  const DeletionStatus({super.key, required this.builder});

  final Widget Function(DeletionProgress? running, UnfinishedDeletion? unfinished) builder;

  @override
  State<DeletionStatus> createState() => _DeletionStatusState();
}

class _DeletionStatusState extends State<DeletionStatus> {
  final Listenable _changes =
      Listenable.merge([UnfinishedDeletion.running, UnfinishedDeletion.changes]);
  DeletionProgress? _running;
  UnfinishedDeletion? _unfinished;
  int _reads = 0;

  @override
  void initState() {
    super.initState();
    _changes.addListener(_update);
    _update();
  }

  @override
  void didUpdateWidget(DeletionStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  @override
  void dispose() {
    _changes.removeListener(_update);
    super.dispose();
  }

  Future<void> _update() async {
    final read = ++_reads;
    final running = UnfinishedDeletion.running.value;
    if (running != null) {
      setState(() => _running = running);
      return;
    }
    // Until the marker is read the last state stays up, so a finished one never shows again.
    var unfinished = _unfinished;
    try {
      unfinished = await UnfinishedDeletion.load();
    } catch (e) {
      // Storage cannot be read: keep what was known, and do not leave the spinner up.
      debugPrint('DeletionStatus: could not read the marker: ${errorKind(e)}');
    }
    if (!mounted || read != _reads) return;
    setState(() {
      _running = null;
      _unfinished = unfinished;
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(_running, _unfinished);
}

/// The Friends tab's card: nothing unless a deletion is running or unfinished.
class DeletionCard extends StatelessWidget {
  const DeletionCard({
    super.key,
    required this.running,
    required this.unfinished,
    required this.service,
    required this.onChanged,
  });

  final DeletionProgress? running;
  final UnfinishedDeletion? unfinished;
  final SocialService service;

  /// Called after the player has finished the deletion or kept their data.
  final VoidCallback onChanged;

  Future<void> _finish(BuildContext context) async {
    // Another tab may have finished or forgotten it: then this only catches up.
    if (await UnfinishedDeletion.load() != null && context.mounted) {
      await deleteAndReport(context, service);
    }
    onChanged();
  }

  Future<void> _keep(BuildContext context) async {
    if (UnfinishedDeletion.running.value != null) return;
    final messenger = ScaffoldMessenger.of(context);
    await service.keepMyData();
    messenger.showSnackBar(const SnackBar(
      content: Text('Stopped. What was already deleted stays deleted, and a request already '
          'sent may still go through.'),
    ));
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final running = this.running;
    final unfinished = this.unfinished;
    if (running == null && unfinished == null) return const SizedBox.shrink();
    return Card(
      // The side margins of a default card, so it lines up with the group cards.
      margin: const EdgeInsets.fromLTRB(
          WarmerSpacing.xs, WarmerSpacing.xs, WarmerSpacing.xs, WarmerSpacing.lg),
      child: Padding(
        padding: const EdgeInsets.all(WarmerSpacing.lg),
        child: running != null
            ? MergeSemantics(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: WarmerSpacing.md),
                      Text(deletionTitle(running), textAlign: TextAlign.center),
                      Text(deletionProgressText(running), textAlign: TextAlign.center),
                    ],
                  ),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(unfinishedDeletionText(unfinished!.done, unfinished.total)),
                  const SizedBox(height: WarmerSpacing.md),
                  FilledButton(
                    onPressed: () => _finish(context),
                    child: const Text('Finish deleting'),
                  ),
                  const SizedBox(height: WarmerSpacing.sm),
                  TextButton(
                    onPressed: () => _keep(context),
                    child: const Text('Keep my data'),
                  ),
                ],
              ),
      ),
    );
  }
}
