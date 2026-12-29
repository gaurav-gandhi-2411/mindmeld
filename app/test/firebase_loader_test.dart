import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/social/firebase_loader.dart';
import 'package:mindmeld/social/social_service.dart';

void main() {
  const timeout = Duration(milliseconds: 50);

  test('callers during a load share it, and nothing is ready until it ends', () async {
    var starts = 0;
    var appExists = false;
    final signInRestored = Completer<bool>();
    final loader = FirebaseLoader(
      start: () {
        starts++;
        appExists = true; // the Firebase app exists before the saved sign-in is restored
        return signInRestored.future;
      },
      alreadyStarted: () => appExists,
      timeout: const Duration(seconds: 5),
    );

    final first = loader.load();
    await pumpEventQueue();
    final second = loader.load();
    expect(appExists, isTrue);
    expect(loader.isReady, isFalse);

    signInRestored.complete(true);
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(loader.isReady, isTrue);
    expect(await loader.load(), isTrue);
    expect(starts, 1);
  });

  test('a failed load is tried again, and never throws', () async {
    var starts = 0;
    final loader = FirebaseLoader(
      start: () async => ++starts == 1 ? throw StateError('offline') : true,
      alreadyStarted: () => false,
      timeout: timeout,
    );
    expect(await loader.load(), isFalse);
    expect(loader.isReady, isFalse);
    expect(await loader.load(), isTrue);
  });

  test('a load that never finishes times out, and the next call tries again', () async {
    var starts = 0;
    final loader = FirebaseLoader(
      start: () => ++starts == 1 ? Completer<bool>().future : Future.value(true),
      alreadyStarted: () => false,
      timeout: timeout,
    );
    expect(await Future.wait([loader.load(), loader.load()]), [false, false]);
    expect(starts, 1);
    expect(await loader.load(), isTrue);
    expect(starts, 2);
  });

  test('a load that finishes after the timeout still counts', () async {
    var starts = 0;
    final slow = Completer<bool>();
    final loader = FirebaseLoader(
      start: () {
        starts++;
        return slow.future;
      },
      alreadyStarted: () => false,
      timeout: timeout,
    );
    expect(await loader.load(), isFalse);
    slow.complete(true);
    await pumpEventQueue();
    expect(loader.isReady, isTrue);
    expect(await loader.load(), isTrue);
    expect(starts, 1);
  });

  test('every SocialService shares one loader', () {
    expect(SocialService().firebaseLoader, same(SocialService().firebaseLoader));
  });

  test('ready without loading when other code has started Firebase', () {
    final loader = FirebaseLoader(
      start: () async => fail('must not start'),
      alreadyStarted: () => true,
      timeout: timeout,
    );
    expect(loader.isReady, isTrue);
  });
}
