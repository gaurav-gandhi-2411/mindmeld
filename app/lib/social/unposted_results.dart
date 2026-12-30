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
  });

  UnpostedResult.fromJson(Map<String, dynamic> json)
      : date = json['date'] as String,
        outcome = json['outcome'] as String,
        guessesUsed = json['guessesUsed'] as int,
        par = json['par'] as int,
        scoreVsPar = json['scoreVsPar'] as int,
        lang = json['lang'] as String;

  /// The puzzle's day, `YYYY-MM-DD`. A group keeps one result per player and day.
  final String date;
  final String outcome;
  final int guessesUsed;
  final int par;
  final int scoreVsPar;
  final String lang;

  Map<String, dynamic> toJson() => {
        'date': date,
        'outcome': outcome,
        'guessesUsed': guessesUsed,
        'par': par,
        'scoreVsPar': scoreVsPar,
        'lang': lang,
      };
}

/// Finished puzzles waiting on this device until Friends connects.
///
/// A result is saved here before Firebase is touched and removed only once every group has it, so
/// a slow or failed load cannot lose it.
class UnpostedResults {
  static const String _key = 'social_unposted_results';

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

  static Future<void> remove(String date) async {
    final prefs = await _prefs();
    await _write(prefs, _read(prefs).where((r) => r.date != date).toList());
  }

  static Future<void> clear() async => (await _prefs()).remove(_key);

  /// Reloaded, because another tab may have changed the list.
  static Future<SharedPreferences> _prefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs;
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
