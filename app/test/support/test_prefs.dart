/// Saved preferences that are slow, or that refuse a write, as on a busy or full device.
library;

// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';

class _TestPrefsStore extends InMemorySharedPreferencesStore {
  _TestPrefsStore(super.data, {this.readDelay, this.refused}) : super.withData();

  final Duration? readDelay;
  final String? refused;

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) async {
    if (readDelay != null) await Future<void>.delayed(readDelay!);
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
void useTestPrefs(Map<String, Object> values, {Duration? readDelay, String? refused}) {
  SharedPreferencesStorePlatform.instance = _TestPrefsStore(
    {for (final e in values.entries) 'flutter.${e.key}': e.value},
    readDelay: readDelay,
    refused: refused,
  );
}
