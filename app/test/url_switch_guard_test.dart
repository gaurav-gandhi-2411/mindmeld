/// Static guard: nothing in the app switches behaviour on the page address, as `?reset=1` (which
/// wiped all saved data) and `?notif=1` once did. The app is tested on the VM, where such a
/// web-only switch cannot run, so the source is read instead. This catches ordinary mistakes, not a
/// determined bypass.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// `location` counts only as code, so that the word can be written in a text or a comment.
final _address = RegExp(
  r'\bUri\s*\.\s*base\b|\b(?:window|document)\s*\.\s*location\b|\blocation\s*(?:\??\.(?=\w)|\[|=)'
  r'|\.URL\b|\.referrer\b|\bdocumentURI\b|\bbaseURI\b|\bdefaultRouteName\b',
);

/// The only uses allowed, file by file and to the letter: the path of a join link, the host name
/// that keeps local runs out of the statistics, and opening a mail link, which reads nothing.
const _allowed = {
  'lib/social/deep_link_web.dart': 'final path = Uri.parse(web.window.location.href).path;',
  'lib/analytics/goatcounter_send_web.dart': '.contains(web.window.location.hostname)',
  'lib/features/settings/open_mail_web.dart': 'web.window.location.href = mailto;',
};

void main() {
  test('the word location passes; reading the address does not', () {
    for (final text in ["const title = 'Saved location';", 'final a = 1; // keeps its location']) {
      expect(_address.hasMatch(text), isFalse, reason: text);
    }
    for (final code in [
      "location.href.contains('reset=1')",
      'location\n    .search',
      "location['href']",
      'final a = web.window.location;',
      'web.document.referrer',
    ]) {
      expect(_address.hasMatch(code), isTrue, reason: code);
    }
  });

  test('lib/ reads the page address only for the join path and the host name', () {
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      var code = file
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      final allowed = _allowed[path];
      if (allowed != null) code = code.replaceFirst(allowed, '');
      for (final match in _address.allMatches(code)) {
        offenders.add('$path: ${match.group(0)}');
      }
    }
    expect(offenders, isEmpty);
  });
}
