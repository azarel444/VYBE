import 'dart:collection';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';

/// The shared identity/genre record for VYBE and a future Setter importer.
/// These are artist-level associations, not guesses about a particular song.
class ArtistCatalogRecord {
  final String id;
  final String name;
  final List<String> musicBrainzIds;
  final List<String> genres;

  const ArtistCatalogRecord(this.id, this.name, this.musicBrainzIds, this.genres);

  static ArtistCatalogRecord? fromRow(dynamic value) {
    if (value is! List || value.length != 4 ||
        value[0] is! String || value[1] is! String ||
        value[2] is! List || value[3] is! List) return null;
    final id = value[0] as String;
    if (!RegExp(r'^(Q[1-9][0-9]*|vybe:[a-z0-9_.-]+)$').hasMatch(id)) {
      return null;
    }
    final mbids = (value[2] as List).whereType<String>().where((id) =>
        RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
            .hasMatch(id)).toList();
    final genres = (value[3] as List).whereType<String>()
        .where((genre) => genre.trim().isNotEmpty).toList();
    if ((value[1] as String).trim().isEmpty || (genres.isEmpty && mbids.isEmpty)) return null;
    return ArtistCatalogRecord(id, value[1] as String,
        List<String>.unmodifiable(mbids), List<String>.unmodifiable(genres));
  }
}

Map<String, dynamic> _decodeParentGraph(String encoded) {
  final data = jsonDecode(encoded);
  if (data is! Map<String, dynamic>) throw const FormatException('Genre parent graph');
  return data;
}

Map<String, dynamic> _decodeArtistShard(Uint8List encoded) {
  final data = jsonDecode(utf8.decode(gzip.decode(encoded)));
  if (data is! Map<String, dynamic>) throw const FormatException('Artist catalog shard');
  return data;
}

/// Read-only offline index. No database plug-in, startup import or full-catalog
/// scan: just decompress the relevant small shard away from the UI isolate.
/// A bounded LRU keeps frequently played artists fast on low-RAM head units.
class ArtistCatalog {
  ArtistCatalog({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;
  static final ArtistCatalog instance = ArtistCatalog();
  static const int shardCount = 64;
  static const int _maxCachedShards = 4;
  final AssetBundle _bundle;
  final _shards = LinkedHashMap<int, Map<String, dynamic>>();
  final _pending = <int, Future<Map<String, dynamic>?>>{};
  Map<String, dynamic>? _parentGraph;
  Future<Map<String, dynamic>?>? _parentPending;

  static String key(String artist) =>
      artist.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static int shardForKey(String normalized) {
    // Only the low six FNV-1a bits determine the 64-way shard. This
    // formulation is also exactly representable on JavaScript targets.
    var hash = 2166136261 % shardCount;
    for (final byte in utf8.encode(normalized)) {
      hash = ((hash ^ byte) * 16777619) & (shardCount - 1);
    }
    return hash;
  }

  static String pathForShard(int index) =>
      'assets/artist_catalog/${index.toRadixString(16).padLeft(2, "0")}.json.gz';

  Future<Map<String, dynamic>?> _read(int index) async {
    try {
      final bytes = await _bundle.load(pathForShard(index));
      return await compute(_decodeArtistShard,
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    } catch (_) {
      // Missing/damaged assets must never block playback or become cached misses.
      return null;
    }
  }

  Future<Map<String, dynamic>?> _load(int index) async {
    final cached = _shards.remove(index);
    if (cached != null) {
      _shards[index] = cached;
      return cached;
    }
    final running = _pending[index];
    if (running != null) return running;
    final future = _read(index);
    _pending[index] = future;
    try {
      final data = await future;
      if (data != null) {
        _shards[index] = data;
        while (_shards.length > _maxCachedShards) {
          _shards.remove(_shards.keys.first);
        }
      }
      return data;
    } finally {
      _pending.remove(index);
    }
  }

  Future<Map<String, dynamic>?> _readParents() async {
    try {
      final data = await _bundle.loadString('assets/artist_catalog/genre_parents.json');
      return await compute(_decodeParentGraph, data);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _loadParents() async {
    final cached = _parentGraph;
    if (cached != null) return cached;
    final pending = _parentPending;
    if (pending != null) return pending;
    final future = _readParents();
    _parentPending = future;
    try {
      final result = await future;
      if (result != null) _parentGraph = result;
      return result;
    } finally {
      _parentPending = null;
    }
  }

  /// Verified Wikidata P279 ancestors, one level at a time. The caller only
  /// uses these if directly associated genres have no supported artwork.
  Future<List<List<String>>> parentGenreLevels(Iterable<String> genres) async {
    final graph = await _loadParents();
    final levels = [<String>{}, <String>{}];
    if (graph != null) {
      for (final genre in genres) {
        final row = graph[key(genre)];
        if (row is! List || row.length != 2) continue;
        for (var i = 0; i < 2; i++) {
          final values = row[i];
          if (values is List) levels[i].addAll(values.whereType<String>());
        }
      }
    }
    return levels.map((values) => values.toList()).toList();
  }

  /// Even an ambiguous catalog name can identify an intact group credit.
  /// This protects the name without choosing an artist or fetching artwork.
  Future<bool> containsName(String artist) async {
    final normalized = key(artist);
    if (normalized.isEmpty) return false;
    final shard = await _load(shardForKey(normalized));
    final rows = shard?[normalized];
    return rows is List && rows.isNotEmpty;
  }

  /// Only an exact, unambiguous catalog match is returned. Homonymous artists
  /// remain unresolved unless the caller already has a verified MBID.
  Future<ArtistCatalogRecord?> lookup(String artist, {String? verifiedMbid}) async {
    final normalized = key(artist);
    if (normalized.isEmpty) return null;
    final shard = await _load(shardForKey(normalized));
    final rows = shard?[normalized];
    if (rows is! List || rows.isEmpty) return null;
    final records = <String, ArtistCatalogRecord>{};
    for (final row in rows) {
      final record = ArtistCatalogRecord.fromRow(row);
      if (record == null) return null; // A corrupt competitor is not a unique hit.
      records[record.id] = record;
    }
    final hint = verifiedMbid?.trim().toLowerCase();
    if (hint != null && hint.isNotEmpty) {
      final matches = records.values.where((r) => r.musicBrainzIds.contains(hint)).toList();
      return matches.length == 1 ? matches.single : null;
    }
    return records.length == 1 ? records.values.single : null;
  }
}
