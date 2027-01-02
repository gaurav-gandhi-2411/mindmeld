import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// A finished puzzle that has not reached the player's groups yet.
class UnpostedResult {
  const UnpostedResult({
    required this.date,
    required this.outcome,
    required this.guessesUsed,
    required this.par,
    required this.scoreVsPar,
    required this.lang,
    this.groups,
  });

  UnpostedResult.fromJson(Map<String, dynamic> json)
      : date = json['date'] as String,
        outcome = json['outcome'] as String,
        guessesUsed = json['guessesUsed'] as int,
        par = json['par'] as int,
        scoreVsPar = json['scoreVsPar'] as int,
        lang = json['lang'] as String,
        groups = (json['groups'] as List?)?.cast<String>().toList();

  /// The puzzle's day, `YYYY-MM-DD`. A group keeps one result per player and day.
  final String date;
  final String outcome;
  final int guessesUsed;
  final int par;
  final int scoreVsPar;
  final String lang;

  /// The groups that still need it. Null means every group the player is in when it is sent.
  final List<String>? groups;

  UnpostedResult withGroups(List<String>? groups) => UnpostedResult(
        date: date,
        outcome: outcome,
        guessesUsed: guessesUsed,
        par: par,
        scoreVsPar: scoreVsPar,
        lang: lang,
        groups: groups,
      );

  Map<String, dynamic> toJson() => {
        'date': date,
        'outcome': outcome,
        'guessesUsed': guessesUsed,
        'par': par,
        'scoreVsPar': scoreVsPar,
        'lang': lang,
        if (groups != null) 'groups': groups,
      };
}

/// Finished puzzles waiting on this device until Friends connects.
///
/// A result is saved here before Firebase is touched and removed only once every group it is for has
/// it, so a slow or failed load cannot lose it.
class UnpostedResults {
  static const String _key = 'social_unposted_results';
  static const String _todayKey = 'social_today_result';

  /// Only the latest are kept, so results that can never be posted do not pile up.
  static const int _max = 30;

  static Future<List<UnpostedResult>> load() async => _read(await _prefs());

  /// Keeps the first result of a day, like the server does.
  static Future<void> add(UnpostedResult result) async {
    final prefs = await _prefs();
    final all = _read(prefs);
    if (all.any((r) => r.date == result.date)) return;
    await _write(prefs, [...all.skip(max(0, all.length - _max + 1)), result]);
  }

  /// The result of the day last finished, kept for a group joined later that day: another date
  /// replaces it, the same date keeps the first. It is part of the solo game on this device: every
  /// player has it, and [clear] leaves it.
  static Future<void> keepToday(UnpostedResult result) async {
    final prefs = await _prefs();
    if (_readToday(prefs)?.date == result.date) return;
    await prefs.setString(_todayKey, jsonEncode(result.withGroups(null).toJson()));
  }

  /// [keepToday] for a waiting result dropped for want of a group, which may be an old one: it
  /// does not take the place of a later day.
  static Future<void> keepDropped(UnpostedResult result) async {
    final kept = _readToday(await _prefs());
    if (kept == null || kept.date.compareTo(result.date) < 0) await keepToday(result);
  }

  static Future<UnpostedResult?> today() async => _readToday(await _prefs());

  /// Saves [result] as waiting for [groupId] too, and returns what is now waiting for that day.
  static Future<UnpostedResult> addTarget(UnpostedResult result, String groupId) async {
    await add(result.withGroups([groupId]));
    await retarget(result.date, (groups) => groups == null ? null : {...groups, groupId}.toList());
    return (await load()).firstWhere((r) => r.date == result.date);
  }

  /// Changes which groups the result of [date] waits for, going by what is stored at this moment.
  /// With no group left it is removed.
  static Future<void> retarget(
    String date,
    List<String>? Function(List<String>? groups) change,
  ) async {
    final prefs = await _prefs();
    final all = <UnpostedResult>[];
    for (final r in _read(prefs)) {
      final groups = r.date == date ? change(r.groups) : r.groups;
      if (groups == null || groups.isNotEmpty) all.add(r.withGroups(groups));
    }
    await _write(prefs, all);
  }

  static Future<void> clear() async => (await _prefs()).remove(_key);

  /// Reloaded, because another tab may have changed the list.
  static Future<SharedPreferences> _prefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs;
  }

  static UnpostedResult? _readToday(SharedPreferences prefs) {
    final raw = prefs.getString(_todayKey);
    if (raw == null) return null;
    try {
      return UnpostedResult.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null; // unreadable: the next finished puzzle replaces it
    }
  }

  static List<UnpostedResult> _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      return [
        for (final r in jsonDecode(raw) as List)
          UnpostedResult.fromJson(r as Map<String, dynamic>),
      ];
    } catch (_) {
      return []; // unreadable: start again rather than fail every later post
    }
  }

  static Future<void> _write(SharedPreferences prefs, List<UnpostedResult> all) => all.isEmpty
      ? prefs.remove(_key)
      : prefs.setString(_key, jsonEncode([for (final r in all) r.toJson()]));
}
