import 'dart:convert';
import 'net.dart';

class GenreFanart {
  static const ids = <String>['pop', 'rock', 'indie', 'hip_hop', 'rnb_soul', 'electronic', 'lofi_chillhop', 'ambient_new_age', 'jazz_blues', 'country_americana', 'metal', 'classical_orchestral'];
  static const labels = <String>['Pop', 'Rock', 'Indie', 'Hip Hop', 'R&B / Soul', 'Electronic', 'Lofi / Chillhop', 'Ambient / New Age', 'Jazz / Blues', 'Country / Americana', 'Metal', 'Classical / Orchestral'];
  static int count(String genre) => const ['indie', 'hip_hop', 'electronic'].contains(genre) ? 2 : 1;
  static String normalize(String raw) {
    if (ids.contains(raw)) return raw;
    final s = ' ' + raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim() + ' ';
    bool has(String pattern) => RegExp(' ($pattern) ').hasMatch(s);
    if (has(r'lo fi|lofi|chillhop|chill hop')) return 'lofi_chillhop';
    if (has(r'metal|metalcore|deathcore|grindcore')) return 'metal';
    if (has(r'hip hop|hiphop|rap|trap|boom bap|grime')) return 'hip_hop';
    if (has(r'r b|rnb|rhythm and blues|soul|funk|motown')) return 'rnb_soul';
    if (has(r'ambient|new age|meditation|relaxation')) return 'ambient_new_age';
    if (has(r'jazz|blues|bebop|swing')) return 'jazz_blues';
    if (has(r'classical|orchestral|orchestra|symphony|opera|baroque|chamber')) return 'classical_orchestral';
    if (has(r'country|americana|bluegrass|honky tonk')) return 'country_americana';
    if (has(r'indie|alternative|folk|dream pop|shoegaze|post punk')) return 'indie';
    if (has(r'electronic|electronica|edm|dance|house|techno|trance|dubstep|drum and bass|dnb|synthwave|disco')) return 'electronic';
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
  // Metadata only; never fetch artwork. Reject ambiguous or mismatched tracks.
  static Future<String> lookup(String title, String artist, String album) async {
    if (_key(title).isEmpty || _key(artist).isEmpty) return '';
    final response = await httpGetString(Uri.https('itunes.apple.com', '/search', {
      'term': '$artist $title', 'entity': 'song', 'limit': '20',
    }));
    if (response == null) return '';
    try {
      final json = jsonDecode(response);
      if (json is! Map || json['results'] is! List) return '';
      final genres = <String>{};
      for (final item in json['results'] as List) {
        if (item is! Map) continue;
        if (_key(item['trackName']?.toString() ?? '') != _key(title) ||
            _key(item['artistName']?.toString() ?? '') != _key(artist)) continue;
        if (album.isNotEmpty && _key(item['collectionName']?.toString() ?? '') != _key(album)) continue;
        final genre = normalize(item['primaryGenreName']?.toString() ?? '');
        if (genre.isNotEmpty) genres.add(genre);
      }
      return genres.length == 1 ? genres.first : '';
    } catch (_) { return ''; }
  }
}
