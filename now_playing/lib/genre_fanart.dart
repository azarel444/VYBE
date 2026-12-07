import 'dart:convert';
import 'net.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GenreLookupResult {
  final String genre;
  final String status;
  const GenreLookupResult(this.genre, this.status);
  bool get retryable => genre.isEmpty && (
      status.startsWith('Lookup failed: HTTP 5') ||
      status.startsWith('Lookup failed: HTTP 429') ||
      status.startsWith('Lookup failed: HTTP 408') ||
      status.startsWith('Lookup failed: network') ||
      status.startsWith('Lookup failed: Network') ||
      status.startsWith('Lookup failed: request timed out'));
}

class _GenreLookupFailure implements Exception {
  final String status;
  const _GenreLookupFailure(this.status);
}

class GenreFanart {
  // Preserve the first 12 manual-selection slots for saved profiles.
  // Former combined slots now select their primary genre; split genres append.
  static const ids = <String>['pop', 'rock', 'indie', 'hip_hop', 'rnb', 'electronic', 'lofi', 'ambient', 'jazz', 'country', 'metal', 'classical', 'alternative', 'soul', 'chillhop', 'new_age', 'blues', 'americana', 'orchestral'];
  static const labels = <String>['Pop', 'Rock', 'Indie', 'Hip Hop', 'R&B', 'Electronic', 'Lofi', 'Ambient', 'Jazz', 'Country', 'Metal', 'Classical', 'Alternative', 'Soul', 'Chillhop', 'New Age', 'Blues', 'Americana', 'Orchestral'];
  static int count(String genre) => 1;
  static String normalize(String raw) {
    final key = raw.trim().toLowerCase();
    if (ids.contains(key)) return key;
    // Compatibility with older VYBE Connect peers and saved combined IDs.
    const legacy = <String, String>{
      'rnb_soul': 'rnb', 'lofi_chillhop': 'lofi',
      'ambient_new_age': 'ambient', 'jazz_blues': 'jazz',
      'country_americana': 'country', 'classical_orchestral': 'classical',
    };
    if (legacy.containsKey(key)) return legacy[key]!;
    final s = ' ' + key.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim() + ' ';
    bool has(String pattern) => RegExp(' ($pattern) ').hasMatch(s);
    if (has(r'chillhop|chill hop')) return 'chillhop';
    if (has(r'lo fi|lofi')) return 'lofi';
    if (has(r'metal|metalcore|deathcore|grindcore|djent|thrash|doom metal')) return 'metal';
    if (has(r'hip hop|hiphop|rap|trap|boom bap|grime|gangsta rap')) return 'hip_hop';
    if (has(r'house|techno|trance|dubstep|drum and bass|drum n bass|dnb|synthwave|breakbeat|uk garage|nu disco|nudisco')) return 'electronic';
    if (has(r'r b|r and b|rnb|rhythm and blues')) return 'rnb';
    if (has(r'soul|funk|motown')) return 'soul';
    if (has(r'new age|meditation')) return 'new_age';
    if (has(r'ambient|relaxation')) return 'ambient';
    if (has(r'blues') && has(r'rock')) return 'rock';
    if (has(r'jazz|bebop|swing')) return 'jazz';
    if (has(r'blues')) return 'blues';
    if (has(r'classical|opera|baroque|chamber')) return 'classical';
    if (has(r'orchestral|orchestra|symphony|symphonic|film score|film music|movie score|cinematic score|game score|video game music|soundtrack')) return 'orchestral';
    if (has(r'americana')) return 'americana';
    if (has(r'country|bluegrass|honky tonk')) return 'country';
    if (has(r'indie|dream pop|folk')) return 'indie';
    if (has(r'alternative|alt rock|grunge|shoegaze|post punk')) return 'alternative';
    if (has(r'folk rock|psychedelic rock|acid rock|hard rock|classic rock|progressive rock|southern rock')) return 'rock';
    if (has(r'electronic|electronica|edm|dance|disco|progressive house')) return 'electronic';
    if (has(r'rock|punk|rockabilly')) return 'rock';
    if (has(r'pop|k pop|j pop')) return 'pop';
    return '';
  }
  static String asset(String genre, String track, int positionMs, int seconds, bool rotate) {
    if (!ids.contains(genre)) return '';
    var hash = 0;
    for (final unit in track.codeUnits) { hash = (hash * 31 + unit) & 0x7fffffff; }
    final n = count(genre);
    final interval = seconds.clamp(5, 300).toInt() * 1000;
    final slot = rotate ? (hash + (positionMs < 0 ? 0 : positionMs ~/ interval)) % n : 0;
    return 'assets/genre_fanart/${genre}_0${slot + 1}.webp';
  }
  static String _key(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  static final Map<String, Future<GenreLookupResult>> _pending = {};
  static final Map<String, GenreLookupResult> _lastFailure = {};
  static final Map<String, DateTime> _retryAfter = {};
  // Genre cache belongs to a MusicBrainz identity, not a display name.
  static final Map<String, String> _artistCache = {};
  static final Map<String, String> _identityCache = {};
  static bool _validId(String id) =>
      RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(id);

  static String _identityKey(String artist, String album, String title) =>
      jsonEncode([artist.trim().toLowerCase(), album.trim().toLowerCase(),
          title.trim().toLowerCase()]);

  static String _quoted(String value) =>
      '"' + value.replaceAll('\\', '\\\\').replaceAll('"', '\\"') + '"';

  static Future<Map> _json(String path, Map<String, String> args) async {
    var failure = 'Network unavailable';
    final body = await httpGetString(
      Uri.https('musicbrainz.org', path, {...args, 'fmt': 'json'}),
      onFailure: (reason) => failure = reason,
    );
    if (body == null) throw _GenreLookupFailure('Lookup failed: ' + failure);
    try {
      final value = jsonDecode(body);
      if (value is Map) return value;
    } catch (_) {}
    throw const _GenreLookupFailure('Lookup failed: invalid MusicBrainz response');
  }

  static String _genreFrom(Map item) {
    // Aggregate related subgenres into their parent artwork category.
    // Prefer official genres over arbitrary free-form tags.
    for (final field in ['genres', 'tags']) {
      final raw = item[field];
      if (raw is! List) continue;
      final scores = <String, num>{};
      final strongest = <String, num>{};
      final seen = <String>{};
      for (final tag in raw.whereType<Map>()) {
        final name = tag['name']?.toString() ?? '';
        if (!seen.add(name.toLowerCase())) continue;
        final count = (tag['count'] as num?) ?? 1;
        final genre = normalize(name);
        if (count <= 0 || genre.isEmpty) continue;
        scores[genre] = (scores[genre] ?? 0) + count;
        if (count > (strongest[genre] ?? 0)) strongest[genre] = count;
      }
      if (scores.isEmpty) continue;
      final ranked = scores.keys.toList()..sort((a,b) {
        final total = scores[b]!.compareTo(scores[a]!);
        return total != 0 ? total : strongest[b]!.compareTo(strongest[a]!);
      });
      if (ranked.length > 1 && scores[ranked[0]] == scores[ranked[1]] &&
          strongest[ranked[0]] == strongest[ranked[1]]) return '';
      return ranked.first;
    }
    return '';
  }

  static bool _matchesArtist(Map item, String name) {
    final wanted = _key(name);
    if (wanted.isEmpty) return false;
    if (_key(item['name']?.toString() ?? '') == wanted) return true;
    final aliases = item['aliases'];
    return aliases is List && aliases.whereType<Map>().any((a) =>
        a['type'] != 'Search hint' && _key(a['name']?.toString() ?? '') == wanted);
  }

  // An album identity is reusable across tracks only when the recording
  // actually names the supplied release. Never cache a bare ambiguous name.
  static bool _knownAlbum(String album) => _key(album).isNotEmpty &&
      !const ['unknown', 'unknownalbum', 'albumunknown', 'na', 'none', 'null',
        'notavailable'].contains(_key(album));

  static String _cleanRecording(String title) => title.replaceAll(
      RegExp(r'\s*[\(\[][^\)\]]*(?:remaster(?:ed)?|official(?: music)? video|lyric video|radio edit|visualizer)[^\)\]]*[\)\]]',
          caseSensitive: false), '').trim();

  static Set<String> _recordingArtists(Map item, String name) {
    final credit = item['artist-credit'];
    final result = <String>{};
    if (credit is! List) return result;
    for (final entry in credit.whereType<Map>()) {
      final artist = entry['artist'];
      if (artist is! Map) continue;
      if (!_matchesArtist(artist, name) &&
          _key(entry['name']?.toString() ?? '') != _key(name)) continue;
      final id = artist['id']?.toString() ?? '';
      if (_validId(id)) result.add(id);
    }
    return result;
  }

  static Future<GenreLookupResult> _genreForId(String id, SharedPreferences? prefs) async {
    if (!_validId(id)) return const GenreLookupResult('', 'Artist identity not verified');
    final cached = _artistCache[id] ??
        prefs?.getString('vybe_genre_mbid_v5_' + id) ?? '';
    if (ids.contains(cached)) return GenreLookupResult(cached, 'Cached artist catalog');
    final full = await _json('/ws/2/artist/' + id, {'inc': 'genres+tags'});
    final genre = _genreFrom(full);
    if (genre.isNotEmpty) {
      if (_artistCache.length >= 300) _artistCache.remove(_artistCache.keys.first);
      _artistCache[id] = genre;
      try { await prefs?.setString('vybe_genre_mbid_v5_' + id, genre); } catch (_) {}
    }
    return GenreLookupResult(genre,
        genre.isEmpty ? 'No usable genre data for verified artist' : 'Artist catalog');
  }

  static String _storedIdentity(String key, SharedPreferences? prefs) =>
      _identityCache[key] ?? prefs?.getString('vybe_genre_identity_v4_' + key) ?? '';

  static Future<void> _rememberIdentity(String key, String id, SharedPreferences? prefs) async {
    if (_identityCache.length >= 300) _identityCache.remove(_identityCache.keys.first);
    _identityCache[key] = id;
    try { await prefs?.setString('vybe_genre_identity_v4_' + key, id); } catch (_) {}
  }

  static Future<GenreLookupResult> _resolve(String name, String title, String album,
      SharedPreferences? prefs) async {
    final trackKey = _identityKey(name, album, title);
    final albumKey = _identityKey(name, album, '');
    final knownAlbum = _knownAlbum(album);
    final storedTrack = _storedIdentity(trackKey, prefs);
    if (_validId(storedTrack)) return _genreForId(storedTrack, prefs);
    final storedAlbum = knownAlbum ? _storedIdentity(albumKey, prefs) : '';
    if (_validId(storedAlbum)) return _genreForId(storedAlbum, prefs);

    final cleanTitle = _cleanRecording(title);
    final exact = <String>{}, albumMatches = <String>{};
    if (cleanTitle.isNotEmpty) {
      final result = await _json('/ws/2/recording/', {
        'query': 'recording:' + _quoted(cleanTitle) + ' AND artist:' + _quoted(name),
        'limit': '50',
      });
      final recordings = result['recordings'];
      if (recordings is! List) throw const _GenreLookupFailure('Lookup failed: invalid recording response');
      if (recordings is List) {
        for (final item in recordings.whereType<Map>()) {
          if (_key(_cleanRecording(item['title']?.toString() ?? '')) != _key(cleanTitle)) continue;
          final matches = _recordingArtists(item, name);
          if (matches.isEmpty) continue;
          exact.addAll(matches);
          final releases = item['releases'];
          if (knownAlbum && releases is List && releases.whereType<Map>().any((release) =>
              _key(release['title']?.toString() ?? '') == _key(album))) {
            albumMatches.addAll(matches);
          }
        }
        // Incomplete result pages cannot prove uniqueness. An exact album
        // match can still establish the identity when no other match exists.
        final complete = ((result['count'] as num?) ?? recordings.length) <= recordings.length;
        final candidates = albumMatches.isNotEmpty ? albumMatches : exact;
        if (albumMatches.length > 1) return const GenreLookupResult('', 'Ambiguous artist: multiple recording/release matches');
        if (candidates.length == 1 && (complete || albumMatches.isNotEmpty)) {
          final id = candidates.first;
          await _rememberIdentity(trackKey, id, prefs);
          if (albumMatches.length == 1) await _rememberIdentity(albumKey, id, prefs);
          return _genreForId(id, prefs);
        }
      }
    }
    // A release-group search can verify an album when a recording is absent,
    // duplicated, or its search page is incomplete.
    if (knownAlbum) {
      final result = await _json('/ws/2/release-group/', {
        'query': 'releasegroup:' + _quoted(album) + ' AND artist:' + _quoted(name),
        'limit': '50',
      });
      final groups = result['release-groups'];
      if (groups is! List) throw const _GenreLookupFailure('Lookup failed: invalid album response');
      final matches = <String>{};
      for (final group in groups.whereType<Map>()) {
        if (_key(group['title']?.toString() ?? '') != _key(album)) continue;
        matches.addAll(_recordingArtists(group, name));
      }
      if (matches.length > 1) {
        return const GenreLookupResult('', 'Ambiguous artist: multiple album matches');
      }
      final complete = ((result['count'] as num?) ?? groups.length) <= groups.length;
      if (matches.length == 1 && complete &&
          (exact.isEmpty || exact.contains(matches.first))) {
        final id = matches.first;
        await _rememberIdentity(trackKey, id, prefs);
        await _rememberIdentity(albumKey, id, prefs);
        return _genreForId(id, prefs);
      }
      if (matches.isNotEmpty && exact.isNotEmpty && !exact.containsAll(matches)) {
        return const GenreLookupResult('', 'Artist identity conflict between song and album');
      }
    }
    if (exact.isNotEmpty) {
      return const GenreLookupResult('', 'Ambiguous artist: recording identity not unique');
    }
    // Artist-only fallback is safe only for a unique exact catalog identity.
    // Unknown/untagged duplicate artists still count as ambiguous.
    final result = await _json('/ws/2/artist/', {
      'query': 'artist:' + _quoted(name), 'limit': '100',
    });
    final artists = result['artists'];
    if (artists is! List) throw const _GenreLookupFailure('Lookup failed: invalid artist response');
    if (((result['count'] as num?) ?? artists.length) > artists.length) {
      return const GenreLookupResult('', 'Artist identity not verified: incomplete search');
    }
    final matches = artists.whereType<Map>().where((a) => _matchesArtist(a, name))
        .map((a) => a['id']?.toString() ?? '').where(_validId).toSet();
    if (matches.isEmpty) return const GenreLookupResult('', 'No matching artist in MusicBrainz');
    if (matches.length != 1) return const GenreLookupResult('', 'Ambiguous artist: multiple catalog identities');
    final id = matches.first;
    // Cache this track, not every release of this display name.
    await _rememberIdentity(trackKey, id, prefs);
    return _genreForId(id, prefs);
  }

  static Future<GenreLookupResult> _cachedLookup(String name, String title, String album,
      {bool force = false}) async {
    final key = _identityKey(name, album, title);
    final pending = _pending[key];
    if (pending != null) return pending;
    final retry = _retryAfter[key];
    if (!force && retry != null && DateTime.now().isBefore(retry)) {
      return _lastFailure[key] ?? const GenreLookupResult('', 'Waiting to retry genre lookup');
    }
    final future = () async {
      SharedPreferences? prefs;
      try { prefs = await SharedPreferences.getInstance(); } catch (_) {}
      GenreLookupResult result;
      try {
        result = await _resolve(name, title, album, prefs);
      } on _GenreLookupFailure catch (error) {
        result = GenreLookupResult('', error.status);
      } catch (_) {
        result = const GenreLookupResult('', 'Lookup failed: unexpected catalog error');
      }
      if (result.genre.isEmpty) {
        if (_retryAfter.length >= 300) {
          final oldest = _retryAfter.keys.first;
          _retryAfter.remove(oldest);
          _lastFailure.remove(oldest);
        }
        _retryAfter[key] = DateTime.now().add(const Duration(minutes: 2));
        _lastFailure[key] = result;
      } else {
        _retryAfter.remove(key);
        _lastFailure.remove(key);
      }
      return result;
    }();
    _pending[key] = future;
    try { return await future; } finally { _pending.remove(key); }
  }

  /// Local/session tags take precedence. Verify the recording and release
  /// before using an artist genre, and never borrow an ambiguous identity.
  static Future<GenreLookupResult> lookupDetailed(String title, String artist, String album,
      {bool force = false}) async {
    final name = artist.trim();
    if (name.isEmpty) return const GenreLookupResult('', 'Waiting for artist metadata');
    final full = await _cachedLookup(name, title, album, force: force);
    if (full.genre.isNotEmpty || full.status.startsWith('Lookup failed')) return full;
    final lead = name.split(RegExp(r'\s+(?:feat(?:uring)?\.?|ft\.?)\s+',
        caseSensitive: false)).first.trim();
    if (_key(lead) != _key(name)) {
      return _cachedLookup(lead, title, album, force: force);
    }
    return full;
  }

  // Up Next does not reliably expose album names. Only accept a complete,
  // exact recording search with a single verified artist identity. Never
  // prefetch using an artist-name-only fallback or an old name-only cache.
  static final Map<String, String> _prefetchRecordingIds = {};

  static Future<GenreLookupResult> prefetchRecording(String title, String artist) async {
    final name = artist.trim();
    final cleanTitle = _cleanRecording(title);
    if (name.isEmpty || cleanTitle.isEmpty) {
      return const GenreLookupResult('', 'Waiting for queue metadata');
    }
    final key = _identityKey(name, '', title);
    try {
      SharedPreferences? prefs;
      try { prefs = await SharedPreferences.getInstance(); } catch (_) {}
      var id = _prefetchRecordingIds[key] ??
          prefs?.getString('vybe_genre_verified_recording_v1_' + key) ?? '';
      if (!_validId(id)) {
        final result = await _json('/ws/2/recording/', {
          'query': 'recording:' + _quoted(cleanTitle) + ' AND artist:' + _quoted(name),
          'limit': '50',
        });
        final recordings = result['recordings'];
        if (recordings is! List) {
          throw const _GenreLookupFailure('Lookup failed: invalid recording response');
        }
        final complete = ((result['count'] as num?) ?? recordings.length) <= recordings.length;
        final candidates = <String>{};
        for (final item in recordings.whereType<Map>()) {
          if (_key(_cleanRecording(item['title']?.toString() ?? '')) != _key(cleanTitle)) continue;
          candidates.addAll(_recordingArtists(item, name));
        }
        if (!complete || candidates.length != 1) {
          return const GenreLookupResult('', 'Queue recording not uniquely verified');
        }
        id = candidates.first;
        if (_prefetchRecordingIds.length >= 300) {
          _prefetchRecordingIds.remove(_prefetchRecordingIds.keys.first);
        }
        _prefetchRecordingIds[key] = id;
        try { await prefs?.setString('vybe_genre_verified_recording_v1_' + key, id); } catch (_) {}
      }
      final result = await _genreForId(id, prefs);
      return result.genre.isEmpty
          ? result : GenreLookupResult(result.genre, 'Prefetched artist catalog');
    } on _GenreLookupFailure catch (error) {
      return GenreLookupResult('', error.status);
    } catch (_) {
      return const GenreLookupResult('', 'Lookup failed: unexpected catalog error');
    }
  }

  static Future<String> lookup(String title, String artist, String album) async =>
      (await lookupDetailed(title, artist, album)).genre;
}
