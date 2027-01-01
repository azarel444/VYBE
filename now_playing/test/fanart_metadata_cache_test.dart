import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/artist_artwork_match.dart';
import 'package:now_playing/artist_image_validation.dart';
import 'package:now_playing/fanart_metadata_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Clearlogo credit fallback', () {
    Future<bool> known(String name) async =>
        const {'Real & Duo', 'Real & Duo, Guest'}.contains(name);

    const credit = 'Gorillaz & De La Soul';
    final logos = {
      'Gorillaz': Uint8List.fromList([1, 2]),
      'De La Soul': Uint8List.fromList([3, 4]),
    };
    test('Feel Good Inc. displays Gorillaz before joint lookup finishes', () async {
      final joint = Completer<Uint8List?>();
      final visible = Completer<Uint8List>();
      final lookup = resolveCreditLogo(credit,
          knownArtist: (name) async => logos.containsKey(name),
          exact: (name) => joint.future,
          lead: (name) async => logos[name],
          current: () => true,
          preview: visible.complete);
      expect(await visible.future.timeout(const Duration(seconds: 2)),
          same(logos['Gorillaz']));
      joint.complete(null);
      expect(await lookup, same(logos['Gorillaz']));
    });
    test('exact logo wins even when it arrives after the preview', () async {
      final joint = Completer<Uint8List?>();
      final visible = Completer<Uint8List>();
      final lookup = resolveCreditLogo(credit, knownArtist: known,
          exact: (_) => joint.future, lead: (name) async => logos[name],
          current: () => true, preview: visible.complete);
      await visible.future.timeout(const Duration(seconds: 2));
      final combined = Uint8List.fromList([5]);
      joint.complete(combined);
      expect(await lookup, same(combined));
    });
    test('offline credit lookup survives a failed search and hidden marks', () async {
      final image = await resolveCreditLogo('Gorillaz\u200e & De La Soul',
          knownArtist: known, exact: (_) async => throw Exception('offline'),
          lead: (name) async => logos[name], current: () => true,
          preview: (_) {});
      expect(image, same(logos['Gorillaz']));
    });
    test('late result cannot leak into the next track', () async {
      final pending = Completer<Uint8List?>();
      final started = Completer<void>();
      var active = true;
      final lookup = resolveCreditLogo(credit, knownArtist: known,
          exact: (_) async => null, current: () => active,
          lead: (_) { started.complete(); return pending.future; },
          preview: (_) => fail('stale logo'));
      await started.future;
      active = false;
      pending.complete(logos['Gorillaz']);
      expect(await lookup, isNull);
    });
    test('multi-artist lists work without an online name miss', () async {
      for (final credit in [
        'Justice, Tame Impala, G.T.A. & Grand Theft Auto VI',
        'Justice & Guest', 'Justice x Guest', 'Justice feat. Guest',
        'Justice (ft. Guest)', 'Justice; Guest', 'Justice / Guest',
        'Justice, Guest feat. Another', 'Justice | Guest',
      ]) {
        expect(await clearLogoLead(credit, known), 'Justice', reason: credit);
      }
    });
    test('whole acts remain intact and can themselves be the lead', () async {
      for (final name in ['Earth, Wind & Fire', 'Simon & Garfunkel',
          'Eli & Fur', 'Tyler, The Creator', 'Real & Duo', 'AC/DC']) {
        expect(await clearLogoLead(name, known), isNull, reason: name);
        expect(await clearLogoLead('$name feat. Singer', known), name);
      }
      expect(await clearLogoLead('Real & Duo, Guest', known), isNull);
      expect(await clearLogoLead('Real & Duo, Another', known), 'Real & Duo');
      expect(await clearLogoLead('Solo', known), isNull);
      expect(await clearLogoLead('', known), isNull);
      expect(leadArtistArtworkFallback('Justice, Another'), isNull);
    });
  });
  final noLogo = <Map<String, dynamic>>[
    {'name': 'Poolside', 'artistbackground': [{'url': 'https://assets.fanart.tv/bg.jpg'}]}
  ];
  final withLogo = <Map<String, dynamic>>[
    {...noLogo.single, 'hdmusiclogo': [{'url': 'https://assets.fanart.tv/logo.png'}]}
  ];

  group('Fanart.tv metadata freshness', () {
    test('newly approved logo appears after a negative result expires', () async {
      var now = DateTime.utc(2026, 12, 22);
      final cache = FanartMetadataCache(now: () => now);
      var calls = 0;
      Future<ArtistMetadata> load() async => ++calls == 1 ? noLogo : withLogo;
      expect(await cache.get('Poolside', load), noLogo);
      now = now.add(const Duration(seconds: 59));
      expect(await cache.get('Poolside', load), noLogo);
      expect(calls, 1);
      now = now.add(const Duration(seconds: 1));
      expect(await cache.get('Poolside', load), withLogo);
      expect(calls, 2);
      now = now.add(const Duration(minutes: 4));
      expect(await cache.get('Poolside', load), withLogo);
      expect(calls, 2);
      now = now.add(const Duration(minutes: 1));
      expect(await cache.get('Poolside', load), withLogo);
      expect(calls, 3);
    });

    test('logo-only metadata also expires for newly added fanart', () async {
      var now = DateTime.utc(2026, 12, 22);
      final cache = FanartMetadataCache(now: () => now);
      var calls = 0;
      final logoOnly = <Map<String, dynamic>>[
        {'hdmusiclogo': [{'url': 'https://assets.fanart.tv/logo.png'}]}
      ];
      Future<ArtistMetadata> load() async => ++calls == 1 ? logoOnly : withLogo;
      expect(await cache.get('artist', load), logoOnly);
      now = now.add(FanartMetadataCache.missingArtworkTtl);
      expect(await cache.get('artist', load), withLogo);
    });

    test('simultaneous fanart and clearlogo lookups share one request', () async {
      final cache = FanartMetadataCache();
      final pending = Completer<ArtistMetadata>();
      var calls = 0;
      Future<ArtistMetadata> load() {
        calls++;
        return pending.future;
      }
      final first = cache.get('artist', load);
      final second = cache.get('artist', load);
      expect(identical(first, second), isTrue);
      expect(calls, 1);
      pending.complete(withLogo);
      expect(await first, withLogo);
      expect(await second, withLogo);
    });

    test('failed response is not retained and next attempt can recover', () async {
      final cache = FanartMetadataCache();
      var calls = 0;
      Future<ArtistMetadata> load() async =>
          ++calls == 1 ? <Map<String, dynamic>>[{}] : withLogo;
      expect(await cache.get('artist', load), <Map<String, dynamic>>[{}]);
      expect(await cache.get('artist', load), withLogo);
      expect(calls, 2);
    });

    test('thrown request failure is retriable', () async {
      final cache = FanartMetadataCache();
      await expectLater(cache.get('artist', () async => throw StateError('offline')),
          throwsStateError);
      expect(await cache.get('artist', () async => withLogo), withLogo);
    });
  });

  test('legacy Fanart CDN HTTP URLs upgrade without allowing insecure strangers', () {
    expect(fanartImageUri('http://assets.fanart.tv/fanart/music/logo.png')?.toString(),
        'https://assets.fanart.tv/fanart/music/logo.png');
    expect(fanartImageUri('http://assets.fanart.tv:80/logo.png')?.scheme, 'https');
    expect(fanartImageUri('https://assets.fanart.tv/logo.png')?.scheme, 'https');
    expect(fanartImageUri('http://example.org/logo.png'), isNull);
    expect(fanartImageUri('file:///tmp/logo.png'), isNull);
    expect(fanartImageUri('https://user:pass@assets.fanart.tv/logo.png'), isNull);
  });

  group('Clearlogo integrity', () {
    Future<Uint8List> png(bool visible) async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      if (visible) canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(4, 4);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final bytes = data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      image.dispose();
      picture.dispose();
      return bytes;
    }

    test('rejects HTML and incomplete PNGs', () async {
      final html = Uint8List.fromList(utf8.encode('<html>CDN unavailable</html>'));
      expect(isCompleteLogoPng(html), isFalse);
      expect(await isUsableClearLogo(html), isFalse);
      final bytes = await png(true);
      expect(isCompleteLogoPng(bytes), isTrue);
      expect(await isUsableClearLogo(bytes), isTrue);
      expect(isCompleteLogoPng(Uint8List.sublistView(bytes, 0, bytes.length - 8)), isFalse);
      expect(await isUsableClearLogo(bytes, maxBytes: 1), isFalse);
    });

    test('rejects a blank transparent logo', () async {
      final bytes = await png(false);
      expect(isCompleteLogoPng(bytes), isTrue);
      expect(await isUsableClearLogo(bytes), isFalse);
    });
  });
}
