import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mindmeld/core/payload_client.dart';

/// [AssetBundle] with no assets: every load throws, like a missing asset key.
class _EmptyAssetBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) async =>
      throw Exception('Asset not found: $key');

  @override
  Future<String> loadString(String key, {bool cache = true}) async =>
      throw UnimplementedError();

  @override
  Future<T> loadStructuredData<T>(
    String key,
    Future<T> Function(String value) parser,
  ) => throw UnimplementedError();
}

/// Builds a client whose network serves 200 only for [available] dates and
/// 404 for everything else; records requested URLs in [requests].
/// [manifest] is the body served for manifest.json (404 when null).
PayloadClient _client(
  Set<String> available,
  List<String> requests, {
  String? manifest,
}) {
  final bytes = File('assets/payloads/en/2026-06-12.json.gz').readAsBytesSync();
  final mock = MockClient((req) async {
    requests.add(req.url.path);
    if (req.url.path.endsWith('/manifest.json')) {
      return manifest == null
          ? http.Response('Not Found', 404)
          : http.Response(manifest, 200);
    }
    final date = req.url.pathSegments.last.replaceAll('.json.gz', '');
    return available.contains(date)
        ? http.Response.bytes(bytes, 200)
        : http.Response('Not Found', 404);
  });
  return PayloadClient(
    baseUrl: 'https://example.com/payloads',
    httpClient: mock,
    assetBundle: _EmptyAssetBundle(),
  );
}

/// Published-manifest JSON listing [dates] for [lang].
String _manifest(List<String> dates, {String lang = 'en'}) => jsonEncode({
  'v': 1,
  'langs': {
    lang: {
      'days': [
        for (final d in dates) {'date': d, 'file': '$lang/$d.json.gz'},
      ],
    },
  },
});

void main() {
  group('shiftDateBack', () {
    test('crosses month and year boundaries', () {
      expect(shiftDateBack('2027-01-01', 1), '2026-12-31');
      expect(shiftDateBack('2026-03-01', 1), '2026-02-28');
      expect(shiftDateBack('2028-03-01', 1), '2028-02-29');
      expect(shiftDateBack('2026-11-03', 14), '2026-10-20');
    });
  });

  group('PayloadClient lookback (B2)', () {
    test('today 200 is not a fallback', () async {
      final reqs = <String>[];
      final r = await _client({'2099-05-10'}, reqs).fetch('en', '2099-05-10');
      expect(r.isFallbackDate, isFalse);
      expect(r.servedDate, '2099-05-10');
      expect(reqs, hasLength(1));
    });

    test('today 404 steps back to yesterday', () async {
      final r = await _client({'2099-05-09'}, []).fetch('en', '2099-05-10');
      expect(r.isFallbackDate, isTrue);
      expect(r.servedDate, '2099-05-09');
      expect(r.requestedDate, '2099-05-10');
      expect(r.source, PayloadSource.network);
    });

    test('finds the Nth previous day', () async {
      final reqs = <String>[];
      final r = await _client({'2099-05-05'}, reqs).fetch('en', '2099-05-10');
      expect(r.servedDate, '2099-05-05');
      // The day itself, the manifest (404 here), then five steps back.
      expect(reqs, hasLength(7));
    });

    test('lookback crosses a year boundary', () async {
      final r = await _client({'2026-12-31'}, []).fetch('en', '2027-01-01');
      expect(r.servedDate, '2026-12-31');
    });

    test(
      'throws when nothing is available within the lookback window',
      () async {
        final reqs = <String>[];
        // 15 days back is outside the 14-day window.
        final c = _client({'2099-04-25'}, reqs);
        await expectLater(c.fetch('en', '2099-05-10'), throwsException);
        expect(reqs, hasLength(2 + kMaxPayloadLookbackDays));
      },
    );

    test('manifest covers a gap longer than the day-by-day window', () async {
      // The real outage: 2026-12-01..17 unpublished, 17 days after 11-30.
      final reqs = <String>[];
      final r = await _client(
        {'2026-11-30', '2026-12-18'},
        reqs,
        manifest: _manifest(['2026-11-29', '2026-11-30', '2026-12-18']),
      ).fetch('en', '2026-12-17');
      expect(r.servedDate, '2026-11-30');
      expect(r.isFallbackDate, isTrue);
      expect(reqs, hasLength(3));
    });

    test('never serves a date after the requested one', () async {
      final c = _client(
        {'2099-06-01'},
        [],
        manifest: _manifest(['2099-06-01']),
      );
      await expectLater(c.fetch('en', '2099-05-10'), throwsException);
    });

    for (final (name, body) in [
      ('malformed', '<html>'),
      ('missing this language', _manifest(['2099-05-01'], lang: 'hi-en')),
      ('stale (names a file that is gone)', _manifest(['2099-05-01'])),
    ]) {
      test('manifest $name: falls back to the day-by-day walk', () async {
        final r = await _client(
          {'2099-05-08'},
          [],
          manifest: body,
        ).fetch('en', '2099-05-10');
        expect(r.servedDate, '2099-05-08');
      });
    }

    test('network error does not step back', () async {
      final reqs = <String>[];
      final c = PayloadClient(
        baseUrl: 'https://example.com/payloads',
        httpClient: MockClient((req) async {
          reqs.add(req.url.path);
          throw const SocketException('offline');
        }),
        assetBundle: _EmptyAssetBundle(),
      );
      await expectLater(c.fetch('en', '2099-05-10'), throwsException);
      expect(reqs, hasLength(1));
    });

    test('HTTP 500 does not step back', () async {
      final reqs = <String>[];
      final c = PayloadClient(
        baseUrl: 'https://example.com/payloads',
        httpClient: MockClient((req) async {
          reqs.add(req.url.path);
          return http.Response('boom', 500);
        }),
        assetBundle: _EmptyAssetBundle(),
      );
      await expectLater(c.fetch('en', '2099-05-10'), throwsException);
      expect(reqs, hasLength(1));
    });
  });

  test('days marked archive: false are left out of the archive only', () async {
    final manifest = jsonEncode({
      'v': 1,
      'langs': {
        'en': {
          'days': [
            {'date': '2026-11-01'},
            {'date': '2026-11-02', 'archive': false},
            {'date': '2026-11-03', 'archive': true},
          ],
        },
      },
    });
    final client = _client({}, [], manifest: manifest);
    expect(await client.publishedDates('en', forArchive: true), {
      '2026-11-01',
      '2026-11-03',
    });
    expect(await client.publishedDates('en'), hasLength(3));
  });
}
