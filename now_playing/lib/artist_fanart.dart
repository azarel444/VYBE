import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'fanart_metadata_cache.dart';
import 'artist_catalog.dart';
import 'artist_image_validation.dart';
import 'package:path_provider/path_provider.dart';
import 'portable_media_cache.dart';
import 'net.dart' show waitForMusicBrainz, noteMusicBrainzResponse;
import 'vybe_link_artist_art_cache.dart';

/// Fanart.tv client. Receives the development credential from app settings.
/// Production builds must use a server-side proxy instead.
class ArtistFanartCache {
  final Map<String, Uint8List?> _memory = {};
  final Map<String, Future<Uint8List?>> _inFlight = {};
  final Map<String, List<String>> _artistIds = {};
  final Set<String> _confirmedNameMisses = {};

  /// True only when a completed MusicBrainz search could not verify an
  /// exact artist with this whole name. Do not split a recognized duo.
  bool confirmedArtistNameMiss(String artist) =>
      _confirmedNameMisses.contains(artist.toLowerCase().trim());
  Future<bool> isKnownLogoArtist(String name) async {
    final key = name.toLowerCase().trim();
    // An online alias for a collaboration is not proof of a single act.
    // The exact logo lookup still wins when that alias has an image.
    return ArtistCatalog.instance.containsName(key);
  }

  String lastStatus = 'Not checked';
  static String diagnostics = 'No fanart lookup recorded yet';
  static String clearLogoDiagnostics = 'No clearlogo lookup recorded yet';
  static String get artworkDiagnostics => '$diagnostics\n\n$clearLogoDiagnostics';
  final Map<String, String> _requestDetails = {};

  final Map<String, Uint8List> _logoMemory = {};
  final Map<String, Future<List<String>>> _artistIdInFlight = {};
  final _metadataCache = FanartMetadataCache();
  final Map<String, Future<Uint8List?>> _logoInFlight = {};

  static String _normalizeArtist(String name) => name.toLowerCase().trim()
      .replaceAll(RegExp(r'[-‐‑‒–—_]'), ' ')
      .replaceAll(RegExp(r'\s*&\s*'), ' and ')
      .replaceAll(RegExp(r'[.\u2018\u2019]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceFirst(RegExp(r'^the '), '')
      .trim();

  /// Resolve the artist ID independently of image downloads. Both artwork
  /// paths share this Future instead of making the clearlogo wait for fanart
  /// bytes (which can take tens of seconds on a slow CDN).
  Future<List<String>> _artistIdsFor(
      String artist, Directory folder, String encodedName) {
    final key = artist.toLowerCase().trim();
    final cached = _artistIds[key];
    if (cached != null && cached.isNotEmpty) {
      return Future<List<String>>.value(cached);
    }
    final pending = _artistIdInFlight[key];
    if (pending != null) return pending;
    final lookup = _resolveArtistIds(artist, folder, encodedName);
    _artistIdInFlight[key] = lookup;
    lookup.then((_) {
      if (identical(_artistIdInFlight[key], lookup)) {
        _artistIdInFlight.remove(key);
      }
    }, onError: (Object _) {
      if (identical(_artistIdInFlight[key], lookup)) {
        _artistIdInFlight.remove(key);
      }
    });
    return lookup;
  }


  /// A recording or media session can use an artist's previous stage name
  /// while MusicBrainz returns their current canonical name. Validate aliases
  /// against the artist's MusicBrainz record, never just a fuzzy search hit.
  static bool _hasMatchingArtistAlias(
      Map<dynamic, dynamic> artist, String normalizedRequestedName) {
    final aliases = artist['aliases'];
    if (aliases is! List) return false;
    for (final entry in aliases) {
      if (entry is! Map) continue;
      final alias = entry['name']?.toString() ?? '';
      final type = entry['type']?.toString().toLowerCase().trim() ?? '';
      if (_normalizeArtist(alias) == normalizedRequestedName &&
          type != 'search hint') {
        return true;
      }
    }
    return false;
  }

  Future<List<String>> _resolveArtistIds(
      String artist, Directory folder, String encodedName) async {
    final key = artist.toLowerCase().trim();
    final file = File('${folder.path}/$encodedName.ids.json');
    final ids = <String>[];
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          ids.addAll(decoded.whereType<String>().where((id) =>
              RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id)).take(2));
        }
      }
    } catch (_) {}
    if (ids.isNotEmpty) {
      _artistIds[key] = List.of(ids);
      return ids;
    }

    // The built-in catalog carries Wikidata's cross-linked MusicBrainz
    // IDs. Use one unambiguous identity before contacting MusicBrainz.
    // Persisted IDs still win; existing verified image caches are unchanged.
    final catalogArtist = await ArtistCatalog.instance.lookup(artist);
    if (catalogArtist != null && catalogArtist.musicBrainzIds.length == 1) {
      final verified = List<String>.of(catalogArtist.musicBrainzIds);
      _confirmedNameMisses.remove(key);
      _artistIds[key] = verified;
      return verified;
    }

    var completedSearch = false;
    var aliasLookupFailed = false;
    final wanted = _normalizeArtist(artist);
    final possibleAliasIds = <String>[];

    Future<void> search(String term) async {
      final data = await _json(Uri.https('musicbrainz.org', '/ws/2/artist/', {
        'query': 'artist:"${term.replaceAll('"', '')}"',
        'fmt': 'json', 'limit': '15',
      }));
      final artists = data['artists'];
      if (artists is! List) return; // HTTP errors are not verified artist misses.
      completedSearch = true;
      for (final candidate in artists) {
        if (candidate is! Map) continue;
        final candidateId = candidate['id']?.toString() ?? '';
        final candidateName = candidate['name']?.toString() ?? '';
        if (!RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(candidateId)) continue;
        if (_normalizeArtist(candidateName) == wanted ||
            _hasMatchingArtistAlias(candidate, wanted)) {
          if (!ids.contains(candidateId)) ids.add(candidateId);
        } else if (!possibleAliasIds.contains(candidateId) &&
            possibleAliasIds.length < 4) {
          // Search also returns candidates matched through an artist alias,
          // but the search record may omit its aliases. Check the top few
          // candidates using full MusicBrainz artist data before accepting.
          possibleAliasIds.add(candidateId);
        }
      }
    }

    try {
      await search(artist);
    } catch (_) {}

    // Usually a single lookup verifies a former artist name such as Mos Def
    // (now Yasiin Bey). Do this only after primary-name matching fails so
    // ordinary artist lookups aren't slowed down.
    Future<void> verifyAliases() async {
      for (final candidateId in possibleAliasIds) {
        if (ids.length >= 2) break;
        try {
          final record = await _json(Uri.https(
              'musicbrainz.org', '/ws/2/artist/$candidateId', {
            'inc': 'aliases', 'fmt': 'json',
          }));
          if (record['id']?.toString() != candidateId) aliasLookupFailed = true;
          if (record['id']?.toString() == candidateId &&
              _hasMatchingArtistAlias(record, wanted) &&
              !ids.contains(candidateId)) {
            ids.add(candidateId);
            break;
          }
        } catch (_) {
          // A failed alias lookup cannot establish identity or a miss.
          // Continue checking other candidates, never guess from a fuzzy name.
          aliasLookupFailed = true;
        }
      }
    }

    if (ids.isEmpty) await verifyAliases();

    if (ids.isEmpty && wanted != key) {
      possibleAliasIds.clear();
      try { await search(wanted); } catch (_) {}
      if (ids.isEmpty) await verifyAliases();
    }
    if (ids.isEmpty) {
      if (completedSearch && !aliasLookupFailed) {
        _confirmedNameMisses.add(key);
      } else {
        _confirmedNameMisses.remove(key);
      }
      return const <String>[];
    }
    _confirmedNameMisses.remove(key);
    final verified = ids.take(2).toList();
    _artistIds[key] = verified;
    unawaited(file.writeAsString(jsonEncode(verified)).then((_) {},
        onError: (Object _) {}));
    return verified;
  }

  Future<List<Map<String, dynamic>>> _artistMetadata(
      String artist, String projectKey, String personalKey,
      List<String> ids) {
    final cacheKey = '${artist.toLowerCase().trim()}|$projectKey|$personalKey|${ids.take(2).join(',')}';
    return _metadataCache.get(cacheKey, () => Future.wait(ids.take(2).map((id) async {
      try {
        return await _json(Uri.https('webservice.fanart.tv',
            '/v3/music/$id', {
          'api_key': projectKey,
          if (personalKey.isNotEmpty) 'client_key': personalKey,
        }));
      } catch (_) {
        return <String, dynamic>{};
      }
    })));
  }

  /// A responsive CDN must not be held hostage by a slower candidate.
  Future<Uint8List?> _firstAvailableImage(List<Uri> urls,
      {Future<bool> Function(Uint8List)? validate}) async {
    if (urls.isEmpty) return null;
    final result = Completer<Uint8List?>();
    var remaining = urls.length;
    for (final uri in urls) {
      unawaited(() async {
        try {
          final image = await _bytes(uri);
          if (image != null && image.isNotEmpty && !result.isCompleted &&
              (validate == null || await validate(image)) && !result.isCompleted) {
            result.complete(image);
          }
        } catch (_) {
          // A failed or invalid candidate must not block other URLs.
        } finally {
          remaining--;
          if (remaining == 0 && !result.isCompleted) result.complete(null);
        }
      }());
    }
    return result.future;
  }

  Future<bool> _isUsableClearLogo(Uint8List bytes) =>
      isUsableClearLogo(bytes, maxBytes: 6 * 1024 * 1024);

  /// Drive and the main window are separate Flutter engines. Publish a
  /// complete file atomically rather than exposing a half-written PNG.
  Future<void> _saveClearLogoFile(File file, Uint8List bytes) async {
    final temp = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.online-writing');
    try {
      await file.parent.create(recursive: true);
      await temp.writeAsBytes(bytes, flush: false);
      await temp.rename(file.path);
    } catch (_) {
      // A persistent cache failure must not discard a validated in-memory logo.
    } finally {
      try { if (await temp.exists()) await temp.delete(); } catch (_) {}
    }
  }

  /// Return existing fanart immediately; never consult MusicBrainz or Fanart.tv.
  /// Called before the optional full local-artwork index scan after reinstall.
  Future<Uint8List?> getCachedFanart(String artist) async {
    final key = artist.toLowerCase().trim();
    if (key.isEmpty) return null;
    final memory = _memory[key];
    if (memory != null && memory.isNotEmpty) return memory;
    try {
      final folder = Directory('${(await getApplicationSupportDirectory()).path}/artist_fanart');
      final name = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
      final file = File('${folder.path}/$name.jpg');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) {
          _memory[key] = bytes;
          lastStatus = 'Internal fanart cache hit';
          return bytes;
        }
      }
      final legacy = await LinkArtistArtworkCache.readChanged(key, 'fanart', null);
      if (legacy != null) {
        _memory[key] = legacy.bytes;
        unawaited(LinkArtistArtworkCache.save(key, 'fanart', legacy.bytes));
        lastStatus = 'Restored existing VYBE Connect artwork';
        return legacy.bytes;
      }
      final restored = await PortableMediaCache.get('fanart', key);
      if (restored != null && restored.isNotEmpty) {
        // Show the preserved artwork immediately; refill the fast private
        // cache separately without waiting for a disk write.
        _memory[key] = restored;
        unawaited(folder.create(recursive: true)
            .then((_) => file.writeAsBytes(restored, flush: false))
            .then((_) {}, onError: (Object _) {}));
        lastStatus = 'Persistent music-folder fanart cache hit';
        return restored;
      }
    } catch (e) {
      lastStatus = 'Cached fanart read failed: $e';
    }
    return null;
  }

  /// Same cache-only lookup for transparent clearlogos. Do not make network
  /// requests or rescan the user's music library before displaying a hit.
  Future<Uint8List?> getCachedClearLogo(String artist) async {
    final key = artist.toLowerCase().trim();
    if (key.isEmpty) return null;
    final memory = _logoMemory[key];
    if (memory != null && memory.isNotEmpty) return memory;
    File? file;
    try {
      final folder = Directory('${(await getApplicationSupportDirectory()).path}/artist_fanart');
      final name = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
      file = File('${folder.path}/$name.clearlogo.png');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (await _isUsableClearLogo(bytes)) {
          _logoMemory[key] = bytes;
          lastStatus = 'Internal clearlogo cache hit';
          return bytes;
        }
      }
    } catch (_) {
      // A single damaged or inaccessible cache entry cannot block the
      // other offline sources or the subsequent network lookup.
    }
    try {
      final legacy = await LinkArtistArtworkCache.readChanged(key, 'clearlogo', null);
      if (legacy != null && await _isUsableClearLogo(legacy.bytes)) {
        _logoMemory[key] = legacy.bytes;
        if (file != null) unawaited(_saveClearLogoFile(file, legacy.bytes));
        lastStatus = 'Restored existing VYBE Connect artwork';
        return legacy.bytes;
      }
    } catch (_) {}
    try {
      final restored = await PortableMediaCache.get('clearlogo', key);
      if (restored != null && await _isUsableClearLogo(restored)) {
        _logoMemory[key] = restored;
        if (file != null) unawaited(_saveClearLogoFile(file, restored));
        lastStatus = 'Persistent artwork-folder clearlogo cache hit';
        return restored;
      }
    } catch (_) {}
    return null;
  }

  Future<Uint8List?> get(String artist, String projectKey,
      {String personalKey = '', bool cacheChecked = false}) {
    final key = artist.toLowerCase().trim();
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = _getUnshared(artist, projectKey,
        personalKey: personalKey, cacheChecked: cacheChecked);
    _inFlight[key] = future;
    future.whenComplete(() { _inFlight.remove(key); });
    return future;
  }

  Future<Uint8List?> _getUnshared(String artist, String projectKey,
      {String personalKey = '', bool cacheChecked = false}) async {
    final watch = Stopwatch()..start();
    final stages = <String>[];
    void record(String stage) => stages.add('$stage: ${watch.elapsedMilliseconds} ms elapsed');
    void report(String status) {
      lastStatus = status;
      diagnostics = 'Artist: $artist\nStatus: $status\n${stages.join('\n')}\nTotal: ${watch.elapsedMilliseconds} ms';
    }
    final cacheKey = artist.toLowerCase().trim();
    if (_memory[cacheKey] != null) { record('Memory cache hit'); report('Cached artwork'); return _memory[cacheKey]; }
    try {
      record('Memory cache miss');
      final folder = Directory('${(await getApplicationSupportDirectory()).path}/artist_fanart');
      await folder.create(recursive: true);
      final name = base64Url.encode(utf8.encode(cacheKey)).replaceAll('=', '');
      final file = File('${folder.path}/$name.jpg');
      if (!cacheChecked) {
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            _memory[cacheKey] = bytes;
            record('Disk cache hit');
            report('Loaded cached image');
            return bytes;
          }
        }
        final restored = await PortableMediaCache.get('fanart', cacheKey);
        if (restored != null && restored.isNotEmpty) {
          _memory[cacheKey] = restored;
          unawaited(file.writeAsBytes(restored, flush: false).then((_) {},
              onError: (Object _) {}));
          report('Restored artist fanart from saved artwork folder');
          return restored;
        }
      }
      if (projectKey.trim().isEmpty) {
        report('Missing project API key; no downloaded art found');
        return null;
      }
      record('Disk cache miss');
      // Shared ID resolution finishes independently from the fanart image
      // download so clearlogo retrieval can run simultaneously.
      final ids = await _artistIdsFor(artist, folder, name);
      if (ids.isEmpty) {
        report('No verified MusicBrainz artist ID available');
        return null;
      }
      record('Matched ${ids.length} MusicBrainz artist IDs');
      final responses = await _artistMetadata(
          artist, projectKey, personalKey, ids);
      record('Fanart.tv metadata completed (${responses.length} requests): ${_requestDetails['webservice.fanart.tv'] ?? 'unknown'}');
      Uint8List? bytes;
      var noBackground = 0;
      var lookupFailures = 0;
      final urls = <Uri>[];
      for (final response in responses) {
        if (response.isEmpty) { lookupFailures++; continue; }
        final images = response['artistbackground'];
        if (images is! List || images.isEmpty) { noBackground++; continue; }
        for (final entry in images.take(3)) {
          if (entry is! Map || entry['url'] is! String) continue;
          final uri = fanartImageUri(entry['url']);
          if (uri != null && !urls.contains(uri)) {
            urls.add(uri);
          }
        }
      }
      // Request the first two image candidates together, so a slow/broken
      // image CDN does not block the usable image behind it. Preserve the
      // existing sequential fallback for remaining candidates.
      record('Found ${urls.length} background URLs');
      if (urls.isNotEmpty) {
        // First valid image wins; do not wait for a slower CDN download when
        // another verified background is already available.
        bytes = await _firstAvailableImage(urls.take(3).toList());
        record('First available artist image downloaded');
        if (bytes == null && urls.length > 3) {
          bytes = await _firstAvailableImage(urls.skip(3).take(3).toList());
        }
      }
      record('Image download attempts completed');
      if (bytes == null || bytes.isEmpty) {
        report('No usable background across ${ids.take(2).length} artist IDs '
            '($noBackground without images, $lookupFailures request failures)');
        return null;
      }
      _memory[cacheKey] = bytes;
      // Show downloaded artwork before the potentially slow persistent SAF
      // backup finishes, preserving both app-private and selected-folder copies.
      unawaited(file.writeAsBytes(bytes, flush: false).then((_) {},
          onError: (Object _) {}));
      unawaited(PortableMediaCache.put('fanart', cacheKey, bytes));
      record('Background available (${bytes.length} bytes), cache saving separately');
      report('Downloaded artist background');
      return bytes;
    } catch (e) { report('Artwork request failed: ${e.runtimeType}'); return null; }
  }


  /// Load additional artist backgrounds for a randomized slideshow. The first
  /// image remains managed by get(), preserving existing fallback behavior.
  Future<List<Uint8List>> getGallery(String artist, String projectKey,
      {String personalKey = '', int maxImages = 10}) async {
    final key = artist.toLowerCase().trim();
    if (key.isEmpty) return [];
    final folder = Directory('${(await getApplicationSupportDirectory()).path}/artist_fanart');
    await folder.create(recursive: true);
    final name = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
    final result = <Uint8List>[];
    final first = await get(artist, projectKey, personalKey: personalKey);
    if (first == null) return result;
    result.add(first);
    // Restore all previously downloaded gallery images from disk first.
    // This works without internet, and avoids requiring a Fanart.tv lookup
    // before an offline slideshow can start.
    for (var i = 1; i < maxImages; i++) {
      final cached = File('${folder.path}/$name.gallery.$i.jpg');
      try {
        final bytes = await cached.exists()
            ? await cached.readAsBytes()
            : await PortableMediaCache.get('fanart_gallery', '$key:$i');
        if (bytes != null && bytes.isNotEmpty) {
          if (!await cached.exists()) await cached.writeAsBytes(bytes);
          result.add(bytes);
        }
      } catch (_) {}
    }
    if (result.length >= maxImages) return result;
    // Reuse the same verified IDs and short-lived metadata as the foreground
    // clearlogo/first-background lookup; aliases and failures behave consistently.
    if (projectKey.isEmpty) return result;
    final ids = await _artistIdsFor(artist, folder, name);
    if (ids.isEmpty) return result;
    final urls = <Uri>[];
    final responses = await _artistMetadata(artist, projectKey, personalKey, ids);
    for (final data in responses) {
      final backgrounds = data['artistbackground'];
      if (backgrounds is! List) continue;
      for (final entry in backgrounds) {
        if (entry is! Map) continue;
        final uri = fanartImageUri(entry['url']);
        if (uri != null && !urls.contains(uri)) urls.add(uri);
      }
    }
    // Skip the first URL, which the existing get() method normally caches.
    // Cached gallery images are reusable without another download.
    for (var i = 1; i < urls.length && result.length < maxImages; i++) {
      final file = File('${folder.path}/$name.gallery.$i.jpg');
      Uint8List? bytes;
      try {
        bytes = await file.exists() ? await file.readAsBytes() : await _bytes(urls[i]);
        if (bytes != null && bytes.isNotEmpty) {
          if (!await file.exists()) await file.writeAsBytes(bytes);
          await PortableMediaCache.put('fanart_gallery', '$key:$i', bytes);
          result.add(bytes);
        }
      } catch (_) {}
    }
    return result;
  }

  /// Download Fanart.tv HD music clearlogo, with a persistent offline cache.
  Future<Uint8List?> getClearLogo(String artist, String projectKey,
      {String personalKey = '', bool cacheChecked = false}) {
    final key = artist.toLowerCase().trim();
    if (key.isEmpty) return Future<Uint8List?>.value(null);
    final cached = _logoMemory[key];
    if (cached != null && cached.isNotEmpty) return Future<Uint8List?>.value(cached);
    final requestKey = '$key|$projectKey|$personalKey';
    final pending = _logoInFlight[requestKey];
    if (pending != null) return pending;
    final future = _getClearLogo(artist, projectKey,
        personalKey: personalKey, cacheChecked: cacheChecked);
    _logoInFlight[requestKey] = future;
    void clear() {
      if (identical(_logoInFlight[requestKey], future)) {
        _logoInFlight.remove(requestKey);
      }
    }
    future.then<void>((_) => clear(), onError: (Object _, StackTrace __) => clear());
    return future;
  }

  Future<Uint8List?> _getClearLogo(String artist, String projectKey,
      {String personalKey = '', bool cacheChecked = false}) async {
    final key = artist.toLowerCase().trim();
    try {
      if (!cacheChecked) {
        final existing = await getCachedClearLogo(artist);
        if (existing != null) return existing;
      }
      if (projectKey.isEmpty) {
        clearLogoDiagnostics = 'Clearlogo: $artist — online artwork key unavailable';
        return null;
      }
      final folder = Directory('${(await getApplicationSupportDirectory()).path}/artist_fanart');
      await folder.create(recursive: true);
      final name = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
      final file = File('${folder.path}/$name.clearlogo.png');
      final ids = await _artistIdsFor(artist, folder, name);
      if (ids.isEmpty) {
        clearLogoDiagnostics = 'Clearlogo: $artist — no verified MusicBrainz artist ID; will retry';
        return null;
      }
      final responses = await _artistMetadata(
          artist, projectKey, personalKey, ids);
      final urls = <Uri>[];
      // Prefer HD logos across artist records, then legacy logos as fallback.
      for (final category in <String>['hdmusiclogo', 'musiclogo']) {
        for (final data in responses) {
          final entries = data[category];
          if (entries is! List) continue;
          for (final entry in entries) {
            if (entry is! Map) continue;
            final uri = fanartImageUri(entry['url']);
            if (uri != null && !urls.contains(uri)) urls.add(uri);
          }
        }
      }
      if (urls.isEmpty) {
        clearLogoDiagnostics = 'Clearlogo: $artist — ${responses.every((data) => data.isEmpty) ? 'Fanart.tv lookup unavailable' : 'no logo returned by Fanart.tv API'}; will retry';
        return null;
      }
      for (var offset = 0; offset < urls.length; offset += 3) {
        // Limit concurrent CDN downloads even for artists with many logos.
        final image = await _firstAvailableImage(
            urls.skip(offset).take(3).toList(), validate: _isUsableClearLogo);
        if (image != null) {
          _logoMemory[key] = image;
          clearLogoDiagnostics = 'Clearlogo: $artist — downloaded and validated (${image.length} bytes)';
          unawaited(_saveClearLogoFile(file, image));
          unawaited(PortableMediaCache.put('clearlogo', key, image));
          return image;
        }
      }
      clearLogoDiagnostics = 'Clearlogo: $artist — ${urls.length} candidate(s), no decodable download; will retry';
    } catch (error) {
      clearLogoDiagnostics = 'Clearlogo: $artist — lookup failed (${error.runtimeType}); will retry';
    }
    return null;
  }

  Future<Map<String, dynamic>> _json(Uri uri) async {
    if (uri.host == 'musicbrainz.org') await waitForMusicBrainz();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      req.headers.set(HttpHeaders.userAgentHeader, 'VYBE/1.9 (music artwork; contact via app publisher)');
      final res = await req.close().timeout(const Duration(seconds: 6));
      _requestDetails[uri.host] = 'HTTP ${res.statusCode}';
      if (uri.host == 'musicbrainz.org') {
        noteMusicBrainzResponse(res.statusCode, res.headers.value('retry-after'));
      }
      if (res.statusCode != 200) return {};
      // Artists with large discographies can legitimately exceed 500 KB.
      // Bound the response while streaming, before allocating a large string.
      final limit = uri.host == 'webservice.fanart.tv' ? 4 * 1024 * 1024 : 512 * 1024;
      final data = BytesBuilder(copy: false);
      await res.forEach((chunk) {
        if (data.length + chunk.length > limit) {
          throw const FormatException('Artwork metadata response too large');
        }
        data.add(chunk);
      }).timeout(const Duration(seconds: 8));
      final json = jsonDecode(utf8.decode(data.takeBytes()));
      if (json is! Map<String, dynamic>) { _requestDetails[uri.host] = 'Unexpected JSON structure'; return {}; }
      _requestDetails[uri.host] = 'HTTP 200, JSON parsed';
      return json;
    } catch (e) {
      _requestDetails[uri.host] = '${e.runtimeType}';
      rethrow;
    } finally { client.close(force: true); }
  }

  Future<Uint8List?> _bytes(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return null;
      final out = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 10))) {
        out.add(chunk);
        if (out.length > 6 * 1024 * 1024) return null;
      }
      return out.takeBytes();
    } finally { client.close(force: true); }
  }
}
