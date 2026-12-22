import 'dart:async';

typedef ArtistMetadata = List<Map<String, dynamic>>;

/// Share simultaneous clearlogo / fanart requests, but never retain a
/// completed negative result for the entire process lifetime.
class FanartMetadataCache {
  FanartMetadataCache({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const missingArtworkTtl = Duration(minutes: 1);
  static const completeArtworkTtl = Duration(minutes: 5);
  static const _maxCompleted = 30;
  final DateTime Function() _now;
  final Map<String, _MetadataRequest> _entries = {};

  Future<ArtistMetadata> get(
      String key, Future<ArtistMetadata> Function() load) {
    final existing = _entries[key];
    final expires = existing?.expiresAt;
    if (existing != null && (expires == null || _now().isBefore(expires))) {
      return existing.future;
    }
    // A null expiry means this is still in flight, not an immortal cache hit.
    final request = _MetadataRequest(Future<ArtistMetadata>.sync(load));
    _entries[key] = request;
    request.future.then<void>((data) {
      if (!identical(_entries[key], request)) return;
      if (data.isEmpty || data.every((item) => item.isEmpty)) {
        _entries.remove(key);
        return;
      }
      bool hasImages(Map<String, dynamic> item, String category) {
        final value = item[category];
        return value is List && value.any((e) =>
            e is Map && e['url'] is String &&
            (e['url'] as String).trim().isNotEmpty);
      }
      final logoAvailable = data.any((item) =>
          hasImages(item, 'hdmusiclogo') || hasImages(item, 'musiclogo'));
      final backgroundAvailable =
          data.any((item) => hasImages(item, 'artistbackground'));
      final partial = data.any((item) => item.isEmpty) ||
          !logoAvailable || !backgroundAvailable;
      request.expiresAt = _now().add(partial
          ? missingArtworkTtl : completeArtworkTtl);
      // Evict completed results only. Never split a running request into
      // duplicate network calls because another artist just filled the cache.
      final completed = _entries.entries
          .where((entry) => entry.value.expiresAt != null)
          .map((entry) => entry.key).toList();
      while (completed.length > _maxCompleted) {
        _entries.remove(completed.removeAt(0));
      }
    }, onError: (Object _, StackTrace __) {
      if (identical(_entries[key], request)) _entries.remove(key);
    });
    return request.future;
  }
}

class _MetadataRequest {
  _MetadataRequest(this.future);
  final Future<ArtistMetadata> future;
  DateTime? expiresAt;
}

/// Legacy v3 records may contain http links to the Fanart.tv asset CDN.
/// Upgrade those links to HTTPS; do not permit arbitrary insecure downloads.
Uri? fanartImageUri(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  if (uri.scheme == 'https') return uri;
  if (uri.scheme == 'http' &&
      (uri.host == 'assets.fanart.tv' || uri.host == 'fanart.tv' ||
          uri.host == 'www.fanart.tv')) {
    if (uri.port != 80) return null;
    return uri.replace(scheme: 'https', port: 443);
  }
  return null;
}
