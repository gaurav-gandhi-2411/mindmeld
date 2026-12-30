/// Loose Hinglish spelling match: the app must fold words exactly as the generator does, and older
/// payloads must behave as before.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/normalize.dart';
import 'package:mindmeld/core/payload_codec.dart';

const _salt = '7ca5996a071e2723';

DailyPayload _payload({String lang = 'hi-en', bool withLoose = true}) {
  String h(String word) => PayloadCodec.hashWord(word, _salt);
  final json = jsonEncode({
    'v': 3,
    'lang': lang,
    'date': '2099-01-01',
    'model': 'test',
    'n': 10000,
    'salt': _salt,
    'words': {
      h('zindagi'): [2, 60000],
      h('ghar'): [3, 50000],
      h('gar'): [9, 40000],
    },
    'alt': {
      if (withLoose) h('~${looseFoldHiEn('zindagi')}'): [2, 60000],
      if (withLoose) h('~${looseFoldHiEn('ghar')}'): [3, 50000],
    },
    'hints': <Object>[],
    's': 'TbCpaqQ=',
  });
  return PayloadCodec.decode(Uint8List.fromList(gzip.encode(utf8.encode(json))));
}

void main() {
  test('folds every fixture word exactly as the generator does', () {
    final cases = jsonDecode(File('test/fixtures/loose_fold_fixture.json').readAsStringSync())
        as Map<String, dynamic>;
    expect(cases.length, greaterThan(600));
    expect({for (final word in cases.keys) word: looseFoldHiEn(word)}, equals(cases));
  });

  test('a loose spelling finds the word', () {
    expect(PayloadCodec.lookupWord('Jindagi', _payload())?.rank, 2);
  });

  test('an exact word always beats a loose match', () {
    expect(looseFoldHiEn('ghar'), looseFoldHiEn('gar'), reason: 'sanity: the two collide');
    expect(PayloadCodec.lookupWord('gar', _payload())?.rank, 9);
  });

  test('payloads without loose entries, and English, still reject the spelling', () {
    expect(PayloadCodec.lookupWord('jindagi', _payload(withLoose: false)), isNull);
    expect(PayloadCodec.lookupWord('jindagi', _payload(lang: 'en')), isNull);
  });

  test('typing the marker itself matches nothing', () {
    expect(PayloadCodec.lookupWord('~', _payload()), isNull);
  });
}
