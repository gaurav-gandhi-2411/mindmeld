/// Static guard: nothing in the app switches behaviour on the page address's query or hash, as
/// `?reset=1` (which wiped all saved data) and `?notif=1` once did. The app is tested on the VM,
/// where such a web-only switch cannot run, so the source is read instead.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _readsAddress = RegExp(r'\blocation\.|\bUri\.base\b');
final _readsSwitch = RegExp(r'queryParameters|\.query\b|location\.(search|hash)|\bUri\.base\b');

void main() {
  test('no file in lib/ reads the query or hash of the page address', () {
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final code = file
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      if (_readsAddress.hasMatch(code) && _readsSwitch.hasMatch(code)) offenders.add(file.path);
    }
    expect(offenders, isEmpty);
  });
}
