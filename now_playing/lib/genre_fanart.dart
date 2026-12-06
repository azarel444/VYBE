import 'dart:convert';
import 'net.dart';
import 'package:shared_preferences/shared_preferences.dart';

class GenreFanart {
  static const ids = <String>['pop', 'rock', 'indie', 'hip_hop', 'rnb_soul', 'electronic', 'lofi_chillhop', 'ambient_new_age', 'jazz_blues', 'country_americana', 'metal', 'classical_orchestral'];
  static const labels = <String>['Pop', 'Rock', 'Indie', 'Hip Hop', 'R&B / Soul', 'Electronic', 'Lofi / Chillhop', 'Ambient / New Age', 'Jazz / Blues', 'Country / Americana', 'Metal', 'Classical / Orchestral'];
  static int count(String genre) => const ['indie', 'hip_hop', 'electronic'].contains(genre) ? 2 : 1;
  static String normalize(String raw) {
    if (ids.contains(raw)) return raw;
    final s = ' ' + raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim() + ' ';
    bool has(String pattern) => RegExp(' ($pattern) ').hasMatch(s);
    if (has(r'lo fi|lofi|chillhop|chill hop')) return 'lofi_chillhop';
    if (has(r'metal|metalcore|deathcore|grindcore|djent|thrash|doom metal')) return 'metal';
    if (has(r'hip hop|hiphop|rap|trap|boom bap|grime|gangsta rap')) return 'hip_hop';
    if (has(r'house|techno|trance|dubstep|drum and bass|drum n bass|dnb|synthwave|breakbeat|uk garage')) return 'electronic';
    if (has(r'r b|rnb|rhythm and blues|soul|funk|motown')) return 'rnb_soul';
    if (has(r'ambient|new age|meditation|relaxation')) return 'ambient_new_age';
    if (has(r'blues') && has(r'rock')) return 'rock';
    if (has(r'jazz|blues|bebop|swing')) return 'jazz_blues';
    if (has(r'classical|orchestral|orchestra|symphony|opera|baroque|chamber')) return 'classical_orchestral';
    if (has(r'country|americana|bluegrass|honky tonk')) return 'country_americana';
    if (has(r'alternative rock|folk rock|psychedelic rock|acid rock|hard rock|classic rock|progressive rock|southern rock')) return 'rock';
    if (has(r'indie|alternative|folk|dream pop|shoegaze|post punk')) return 'indie';
    if (has(r'electronic|electronica|edm|dance|house|techno|trance|dubstep|drum and bass|drum n bass|dnb|synthwave|disco|breakbeat|progressive house|uk garage')) return 'electronic';
    if (has(r'rock|punk|grunge|rockabilly')) return 'rock';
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
  static final Map<String, Future<String>> _pending = {};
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

  static Future<Map?> _json(String path, Map<String, String> args) async {
    final body = await httpGetString(Uri.https('musicbrainz.org', path, {...args, 'fmt': 'json'}));
    if (body == null) return null;
    try { final value = jsonDecode(body); return value is Map ? value : null; }
    catch (_) { return null; }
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

  static Future<String> _genreForId(String id, SharedPreferences? prefs) async {
    if (!_validId(id)) return '';
    final cached = _artistCache[id] ??
        prefs?.getString('vybe_genre_mbid_v4_' + id) ?? '';
    if (ids.contains(cached)) return cached;
    final full = await _json('/ws/2/artist/' + id, {'inc': 'genres+tags'});
    final genre = full == null ? '' : _genreFrom(full);
    if (genre.isNotEmpty) {
      if (_artistCache.length >= 300) _artistCache.remove(_artistCache.keys.first);
      _artistCache[id] = genre;
      try { await prefs?.setString('vybe_genre_mbid_v4_' + id, genre); } catch (_) {}
    }
    return genre;
  }

  static String _storedIdentity(String key, SharedPreferences? prefs) =>
      _identityCache[key] ?? prefs?.getString('vybe_genre_identity_v4_' + key) ?? '';

  static Future<void> _rememberIdentity(String key, String id, SharedPreferences? prefs) async {
    if (_identityCache.length >= 300) _identityCache.remove(_identityCache.keys.first);
    _identityCache[key] = id;
    try { await prefs?.setString('vybe_genre_identity_v4_' + key, id); } catch (_) {}
  }

  static Future<String> _resolve(String name, String title, String album,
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
      final recordings = result?['recordings'];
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
        final complete = ((result?['count'] as num?) ?? recordings.length) <= recordings.length;
        final candidates = albumMatches.isNotEmpty ? albumMatches : exact;
        if (candidates.length > 1) return '';
        if (candidates.length == 1 && (complete || albumMatches.isNotEmpty)) {
          final id = candidates.first;
          await _rememberIdentity(trackKey, id, prefs);
          if (albumMatches.length == 1) await _rememberIdentity(albumKey, id, prefs);
          return _genreForId(id, prefs);
        }
        if (exact.isNotEmpty) return '';
      }
    }
    // Artist-only fallback is safe only for a unique exact catalog identity.
    // Unknown/untagged duplicate artists still count as ambiguous.
    final result = await _json('/ws/2/artist/', {
      'query': 'artist:' + _quoted(name), 'limit': '100',
    });
    final artists = result?['artists'];
    if (artists is! List || ((result?['count'] as num?) ?? artists.length) > artists.length) return '';
    final matches = artists.whereType<Map>().where((a) => _matchesArtist(a, name))
        .map((a) => a['id']?.toString() ?? '').where(_validId).toSet();
    if (matches.length != 1) return '';
    final id = matches.first;
    // Cache this track, not every release of this display name.
    await _rememberIdentity(trackKey, id, prefs);
    return _genreForId(id, prefs);
  }

  static Future<String> _cachedLookup(String name, String title, String album) async {
    final key = _identityKey(name, album, title);
    final pending = _pending[key];
    if (pending != null) return pending;
    final retry = _retryAfter[key];
    if (retry != null && DateTime.now().isBefore(retry)) return '';
    final future = () async {
      SharedPreferences? prefs;
      try { prefs = await SharedPreferences.getInstance(); } catch (_) {}
      // v3 name-only genre entries are intentionally never read again.
      final genre = await _resolve(name, title, album, prefs);
      if (genre.isEmpty) {
        if (_retryAfter.length >= 300) _retryAfter.remove(_retryAfter.keys.first);
        _retryAfter[key] = DateTime.now().add(const Duration(minutes: 2));
      }
      return genre;
    }();
    _pending[key] = future;
    try { return await future; } finally { _pending.remove(key); }
  }

  /// Local/session tags take precedence. Verify the recording and release
  /// before using an artist genre, and never borrow an ambiguous identity.
  static Future<String> lookup(String title, String artist, String album) async {
    final name = artist.trim();
    if (name.isEmpty) return '';
    final full = await _cachedLookup(name, title, album);
    if (full.isNotEmpty) return full;
    // Explicit featured credits may identify the primary artist. Do not
    // split ordinary band names containing "and", "&", or "with".
    final lead = name.split(RegExp(r'\s+(?:feat(?:uring)?\.?|ft\.?)\s+',
        caseSensitive: false)).first.trim();
    if (_key(lead) != _key(name)) return _cachedLookup(lead, title, album);
    return '';
  }
}
