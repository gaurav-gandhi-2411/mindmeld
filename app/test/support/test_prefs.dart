/// Saved preferences that are slow, unreadable, or that refuse a write, as on a busy or full device.
library;

// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';

class TestPrefsStore extends InMemorySharedPreferencesStore {
  TestPrefsStore._(super.data, {this.readDelay, this.refused}) : super.withData();

  final Duration? readDelay;
  final String? refused;

  /// While true, every read fails.
  bool failReads = false;

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) async {
    if (readDelay != null) await Future<void>.delayed(readDelay!);
    if (failReads) throw StateError('storage cannot be read');
    return super.getAllWithParameters(parameters);
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (key == 'flutter.$refused') throw StateError('storage is full');
    return super.setValue(valueType, key, value);
  }
}

/// Replaces the store behind SharedPreferences, holding [values]. Every read of it takes
/// [readDelay] (fake time, in a widget test), and writing the key [refused] fails.
TestPrefsStore useTestPrefs(
  Map<String, Object> values, {
  Duration? readDelay,
  String? refused,
}) {
  final store = TestPrefsStore._(
    {for (final e in values.entries) 'flutter.${e.key}': e.value},
    readDelay: readDelay,
    refused: refused,
  );
  SharedPreferencesStorePlatform.instance = store;
  return store;
}
