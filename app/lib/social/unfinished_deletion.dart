/// "Delete my data" that has not finished, as saved on this device, and the one running now.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:shared_preferences/shared_preferences.dart';

/// The group a running deletion is on (both 0 until the groups have been read), and whether it is
/// still waiting for an earlier request to end.
typedef DeletionProgress = ({int current, int total, bool waiting});

/// Saved before the first delete request and removed only when everything is deleted.
///
/// Counts only: no names, ids or codes.
class UnfinishedDeletion {
  const UnfinishedDeletion({required this.total, required this.done});

  /// Groups the player was in, and how many of them the server has confirmed.
  final int total;
  final int done;

  static const String _key = 'social_unfinished_deletion';

  /// Null when no deletion is running.
  static final ValueNotifier<DeletionProgress?> running = ValueNotifier(null);

  /// Goes up whenever the saved marker changes.
  static final ValueNotifier<int> changes = ValueNotifier(0);

  /// True while a deletion runs or is unfinished.
  static Future<bool> pending() async => running.value != null || await load() != null;

  /// Reloaded, because another tab may have changed it. An unreadable marker still counts.
  static Future<UnfinishedDeletion?> load() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return UnfinishedDeletion(total: json['total'] as int, done: json['done'] as int);
    } catch (_) {
      return const UnfinishedDeletion(total: 0, done: 0);
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode({'total': total, 'done': done}));
    changes.value++;
  }

  static Future<void> clear() async {
    await (await SharedPreferences.getInstance()).remove(_key);
    changes.value++;
  }
}
