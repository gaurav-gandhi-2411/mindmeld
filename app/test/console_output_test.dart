/// The browser console must not get the account's id, a group's id, an invite code, a name, or the
/// text of an error: debugPrint runs in release web builds too.
library;

import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/error_kind.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/finish_game.dart';
import 'support/leave_client.dart';

const _uid = 'uid-Qx7SECRET';
const _groupId = 'gid-Zk3SECRET';
const _code = 'KQ7WXD';
const _name = 'Zorblatt';
const _groupName = 'Quibblers';
const _marker = 'MARKER-in-exception';

/// Names everything private in its text, as a Firebase error naming a path can.
const _thrown = '$_marker users/$_uid groups/$_groupId codes/$_code $_name $_groupName';

class _Client extends LeaveClient {
  _Client() {
    groups.clear();
    names.clear();
  }

  /// The method that throws, if any.
  String? failing;

  /// What it throws.
  Object error = StateError(_thrown);

  final thrownBy = <String>[];

  void _maybeThrow(String method) {
    if (failing != method) return;
    thrownBy.add(method);
    throw error;
  }

  @override
  String? get currentUid => _uid;

  @override
  Future<String> signInAnonymously() async {
    _maybeThrow('signInAnonymously');
    return _uid;
  }

  @override
  Future<void> setDisplayName({required String uid, required String displayName}) async =>
      _maybeThrow('setDisplayName');

  @override
  Future<SocialGroup> createGroup({required String uid, required String name}) async {
    _maybeThrow('createGroup');
    groups[_groupId] = [uid];
    names[_groupId] = name;
    return SocialGroup(id: _groupId, name: name, code: _code, createdBy: uid, memberUids: [uid]);
  }

  @override
  Future<String?> resolveCode(String code) async {
    _maybeThrow('resolveCode');
    return _groupId;
  }

  @override
  Future<SocialGroup?> previewGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async {
    _maybeThrow('previewGroup');
    return getGroup(groupId);
  }

  @override
  Future<void> joinGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async {
    _maybeThrow('joinGroup');
    groups[groupId] = [uid];
    names[groupId] = _groupName;
  }

  @override
  Future<List<SocialGroup>> myGroups(String uid) async {
    _maybeThrow('myGroups');
    return super.myGroups(uid);
  }

  @override
  Future<void> leaveGroup({required String groupId, required String uid}) async {
    _maybeThrow('leaveGroup');
    return super.leaveGroup(groupId: groupId, uid: uid);
  }

  @override
  Future<void> writeResult({
    required String groupId,
    required String date,
    required String uid,
    required String displayName,
    required String outcome,
    required int guessesUsed,
    required int par,
    required int scoreVsPar,
    required String lang,
  }) async {
    _maybeThrow('writeResult');
  }

  @override
  Future<void> deleteOwnProfile(String uid) async => _maybeThrow('deleteOwnProfile');
}

/// Create, join by code, post a result, leave, delete my data.
Future<void> _everyFlow(SocialService service) async {
  await service.createGroup(groupName: _groupName, displayName: _name, today: () => null);
  await service.previewGroupForCode(_code);
  await service.joinByCode(code: _code, displayName: _name, today: () => null);
  await service.myGroups();
  await service.finishGame(
    date: '2026-06-12',
    outcome: 'win',
    guessesUsed: 3,
    par: 5,
    scoreVsPar: -2,
    lang: 'en',
  );
  await service.leaveGroup(_groupId);
  await service.createGroup(groupName: _groupName, displayName: _name, today: () => null);
  await service.deleteMyData();
}

void main() {
  late List<String> printed;
  late DebugPrintCallback original;

  setUp(() {
    // A player who has used Friends, so that posting and deleting go to the server.
    SharedPreferences.setMockInitialValues({'social_display_name': _name});
    printed = [];
    original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => printed.add(message ?? '');
  });

  tearDown(() => debugPrint = original);

  void expectNothingPrivate() {
    final all = printed.join('\n');
    for (final private in [_uid, _groupId, _code, _name, _groupName, _marker]) {
      expect(all, isNot(contains(private)));
    }
  }

  SocialService serviceFor(_Client client) =>
      SocialService(client: client, firebaseInitializer: () async => true);

  test('success prints the steps and nothing private', () async {
    await _everyFlow(serviceFor(_Client()));

    expect(printed, contains('SocialService: [2/4] signInAnonymously() done.'));
    expect(printed, contains('SocialService: [4/4] group created.'));
    expectNothingPrivate();
  });

  for (final (method, line) in [
    ('signInAnonymously', 'signInAnonymously() FAILED'),
    ('setDisplayName', '[3/4] profile write FAILED'),
    ('createGroup', 'createGroup FAILED'),
    ('resolveCode', 'previewGroupForCode failed'),
    ('previewGroup', 'previewGroupForCode failed'),
    ('joinGroup', 'joinByCode failed'),
    ('myGroups', 'myGroups failed'),
    ('writeResult', 'writeResult failed'),
    ('leaveGroup', 'leaveGroup FAILED'),
    ('deleteOwnProfile', 'deleteMyData FAILED'),
  ]) {
    test('a failure of $method prints its kind only', () async {
      final client = _Client()..failing = method;

      await _everyFlow(serviceFor(client));

      expect(client.thrownBy, isNotEmpty);
      expect(printed, contains(allOf(contains(line), endsWith(': StateError'))));
      expectNothingPrivate();
    });
  }

  test("a Firebase failure prints its code, not its message", () async {
    final client = _Client()
      ..failing = 'createGroup'
      ..error = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: _thrown,
      );

    await _everyFlow(serviceFor(client));

    expect(printed, contains('SocialService: [4/4] createGroup FAILED: permission-denied'));
    expectNothingPrivate();
  });

  test('errorKind is the code of a Firebase error, else the type', () {
    expect(errorKind(FirebaseException(plugin: 'auth', code: 'network-request-failed')),
        'network-request-failed');
    expect(errorKind(const FormatException(_thrown)), 'FormatException');
  });

  // The real client cannot run here, so the source of every print is read too. This catches
  // ordinary mistakes, not a determined bypass: only plain string literals may be printed, with
  // the interpolations listed for that file.
  test('lib/ prints plain text and the listed values only', () {
    var calls = 0;
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      final allowed = {r'${errorKind(e)}', ...?_alsoAllowed[path]};
      final code = file
          .readAsStringSync()
          .replaceAll('\r\n', '\n')
          .split('\n')
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      for (final call in _printCall.allMatches(code)) {
        calls++;
        final arguments = _plainArguments.matchAsPrefix(code, call.end);
        if (arguments == null) {
          final line = code.substring(call.start).split('\n').first;
          offenders.add('$path: not a plain literal: $line');
          continue;
        }
        for (final value in _interpolation.allMatches(arguments.group(0)!)) {
          if (!allowed.contains(value.group(0))) offenders.add('$path: ${value.group(0)}');
        }
      }
      // Ways round the pattern above: passing debugPrint on, or another name for log().
      if (_tearOff.hasMatch(code)) offenders.add('$path: debugPrint passed as a value');
      if (_otherLogImport.hasMatch(code)) offenders.add('$path: dart:developer not "as dev"');
      // The details are checked where they are written, so they must be written in the call.
      if (_reportedElsewhere.hasMatch(code)) offenders.add('$path: reportError of a value');
    }
    expect(calls, greaterThan(40), reason: 'the pattern must still find the calls');
    expect(offenders, isEmpty);
  });
}

/// What may be printed in one file besides `${errorKind(e)}`.
const _alsoAllowed = {
  'lib/analytics/firebase_exporter.dart': {
    r'$name', // an analytics event name
    r'$id', // a row of the local analytics buffer
  },
  'lib/core/persistence.dart': {r'${errorKind(e2)}', r'$migratedStats', r'${unflushed.length}'},
  'lib/notifications/notification_service.dart': {r'$permission', r'${token != null}'},
};

// FlutterErrorDetails is what FlutterError.reportError prints.
final _printCall = RegExp(
  r'(?<![\w.])(?:debugPrint|debugPrintStack|print|dev\.log|FlutterErrorDetails)\s*\(',
);
final _reportedElsewhere = RegExp(
  r'\bFlutterError\s*\.\s*reportError\b(?!\s*\(\s*(?:const\s+)?FlutterErrorDetails\s*\()',
);

const _literal = r'''(?:'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*")''';
// A message or named text made of literals, or the stack trace of a catch.
const _argument = '(?:(?:(?:name|label|exception|library):\\s*)?$_literal(?:\\s*$_literal)*'
    '|(?:stackTrace|stack):\\s*(?:stack|st2?)\\b)';
final _plainArguments = RegExp('\\s*$_argument(?:\\s*,\\s*$_argument)*\\s*,?\\s*\\)');

final _interpolation = RegExp(r'(?<!\\)\$(\{[^}]*\}|\w+)');
final _tearOff = RegExp(r'^(?!import).*\bdebugPrint\b(?!\s*\()', multiLine: true);
final _otherLogImport = RegExp(r'''import\s+['"]dart:developer['"](?!\s+as dev;)''');
