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
  static final Map<String, String> _artistCache = {};
  static final _join = RegExp(r'\s+(?:feat(?:uring)?\.?|ft\.?|with|&|and|\+|x|vs\.?)\s+', caseSensitive: false);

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

  static Future<String> _lookupArtist(String name) async {
    final result = await _json('/ws/2/artist/', {'query': 'artist:' + _quoted(name), 'limit': '15'});
    final artists = result?['artists'];
    if (artists is! List) return '';
    final matches = artists.whereType<Map>().where((a) => _matchesArtist(a, name)).toList();
    // Refuse ambiguous names with different recognized genres.
    final found = <String>{};
    for (final match in matches.take(3)) {
      var genre = '';
      {
        final id = match['id']?.toString() ?? '';
        if (RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id)) {
          final full = await _json('/ws/2/artist/' + id, {'inc': 'genres+tags'});
          if (full != null) genre = _genreFrom(full);
        }
      }
      if (genre.isEmpty) genre = _genreFrom(match);
      if (genre.isNotEmpty) found.add(genre);
    }
    return found.length == 1 ? found.first : '';
  }

  static Future<String> _cachedArtist(String name) async {
    final key = _key(name);
    if (key.isEmpty) return '';
    final cached = _artistCache[key];
    if (cached != null) return cached;
    final pending = _pending[key];
    if (pending != null) return pending;
    final retry = _retryAfter[key];
    if (retry != null && DateTime.now().isBefore(retry)) return '';
    final future = () async {
      SharedPreferences? prefs;
      try { prefs = await SharedPreferences.getInstance(); } catch (_) {}
      final stored = prefs?.getString('vybe_genre_artist_v3_' + key) ?? '';
      if (ids.contains(stored)) {
        _artistCache[key] = stored;
        return stored;
      }
      final genre = await _lookupArtist(name);
      if (genre.isNotEmpty) {
        if (_artistCache.length >= 300) _artistCache.remove(_artistCache.keys.first);
        _artistCache[key] = genre;
        try { await prefs?.setString('vybe_genre_artist_v3_' + key, genre); } catch (_) {}
      } else {
        if (_retryAfter.length >= 300) _retryAfter.remove(_retryAfter.keys.first);
        _retryAfter[key] = DateTime.now().add(const Duration(minutes: 2));
      }
      return genre;
    }();
    _pending[key] = future;
    try { return await future; } finally { _pending.remove(key); }
  }

  /// Local/session tags are checked by the model before this method.
  /// Search the full artist name, then the lead artist for collaborations.
  /// No exact track title or album match is required, including remixes.
  static Future<String> lookup(String title, String artist, String album) async {
    final name = artist.trim();
    if (name.isEmpty) return '';
    final full = await _cachedArtist(name);
    if (full.isNotEmpty) return full;
    final lead = name.split(_join).first.trim();
    if (_key(lead) != _key(name)) return _cachedArtist(lead);
    return '';
  }
}
