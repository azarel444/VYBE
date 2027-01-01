import 'dart:typed_data';

/// Artist artwork is indexed by artist, not by a track's complete
/// collaboration credit. Keep the original name for display, and only
/// try the lead artist as a fallback after an exact full-name lookup fails.
///
/// The caller must confirm that a compound name was NOT found as an
/// independent MusicBrainz artist before using a conjunction fallback.
/// For example, `Eli & Fur` is a real group and must not become `Eli`.

final RegExp _explicitFeature = RegExp(
  r'\s+(?:feat\.?|featuring|ft\.?|with)\s+',
  caseSensitive: false,
);
final RegExp _collaboration = RegExp(
  r'\s+(?:&|\+|and|x|vs\.?)\s+',
  caseSensitive: false,
);

/// `feat.` and `featuring` unambiguously denote a guest credit.
bool hasExplicitFeaturedArtist(String artist) =>
    _explicitFeature.hasMatch(artist.trim());

/// Prioritize the main artist while retaining the full credited display
/// name. An ampersand can also be part of an established group name, so
/// require a confirmed exact-name miss before using this alternative.
String? leadArtistArtworkFallback(String credit) {
  final artist = credit.trim();
  if (artist.isEmpty) return null;
  final separator = _explicitFeature.firstMatch(artist) ??
      _collaboration.firstMatch(artist);
  if (separator == null) return null;
  final lead = artist.substring(0, separator.start).trim();
  if (lead.isEmpty || lead.toLowerCase() == artist.toLowerCase()) {
    return null;
  }
  return lead;
}

/// Logo display only. Fanart keeps its stricter verified-miss policy.
final RegExp _logoSeparator = RegExp(
  r'\s*[,;|\u0000]\s*|\s+[/&+]\s+|\s+(?:and|x|vs\.?|with)\s+|'
  r'\s*[\[(]\s*(?:feat\.?|ft\.?|featuring|with)\s+|\s+(?:feat\.?|ft\.?|featuring)\s+',
  caseSensitive: false,
);

/// Check complete names before shorter ones. The catalog can be missing
/// or use a different spelling for a duo, particularly "and" versus "&".
Future<String?> clearLogoLead(String credit,
    Future<bool> Function(String) knownArtist) async {
  final artist = credit.replaceAll(RegExp(r'[\u200B-\u200F\u2060\uFEFF]'), '')
      .replaceAll(RegExp(r'\s+'), ' ').trim();
  final cuts = _logoSeparator.allMatches(artist).where((m) =>
      m.start > 0 && m.end < artist.length).toList();
  if (cuts.isEmpty) return null;
  Future<bool> group(String name) async {
    final key = name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r',\s*'), ' ')
        .replaceAll(RegExp(r'\s*&\s*'), ' and ').trim();
    const protected = {
      'earth wind and fire', 'simon and garfunkel', 'eli and fur',
      'florence + the machine', 'florence and the machine',
      'tyler the creator', 'portugal. the man', 'crosby stills and nash',
      'crosby stills nash and young', 'hall and oates',
    };
    return protected.contains(key) || await knownArtist(name);
  }
  if (await group(artist)) return null;
  // Bound shard reads for long compilation credits. The first matching
  // compound prefix is the main act, e.g. Earth, Wind & Fire feat. Guest.
  for (final cut in cuts.skip(1).take(5).toList().reversed) {
    final prefix = artist.substring(0, cut.start).trim();
    if (await group(prefix)) return prefix;
  }
  final first = artist.substring(0, cuts.first.start).trim();
  return first.isEmpty ? null : first;
}

/// Local and cached exact logos have already been checked. A full-name
/// network miss can take several requests. Publish a usable lead logo
/// while waiting, but never let a late fallback replace an exact result.
Future<Uint8List?> resolveCreditLogo(String credit, {
  required Future<bool> Function(String) knownArtist,
  required Future<Uint8List?> Function(String) exact,
  required Future<Uint8List?> Function(String) lead,
  required bool Function() current,
  required void Function(Uint8List) preview,
}) async {
  Future<Uint8List?> attempt(Future<Uint8List?> Function() read) async {
    try {
      final bytes = await read();
      return bytes != null && bytes.isNotEmpty ? bytes : null;
    } on Exception {
      return null;
    }
  }

  var finished = false;
  final fallback = attempt(() async {
    final name = await clearLogoLead(credit, knownArtist);
    if (name == null || finished || !current()) return null;
    return lead(name);
  }).then((bytes) {
    if (bytes != null && !finished && current()) preview(bytes);
    return bytes;
  });
  final full = await attempt(() => exact(credit));
  if (full != null || !current()) {
    finished = true;
    return current() ? full : null;
  }
  final result = await fallback;
  return current() ? result : null;
}
