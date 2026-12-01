import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'portable_media_cache.dart';

/// Android's main and transparent Drive windows run separate Flutter engines.
/// Each engine has its own VybeLink singleton, so incoming artist images must
/// be shared through app-private storage, not a second Connect socket.
class LinkArtistArtworkSnapshot {
  final Uint8List bytes;
  final String version;

  const LinkArtistArtworkSnapshot(this.bytes, this.version);
}

class LinkArtistArtworkCache {
  LinkArtistArtworkCache._();

  static Future<File?> _file(String artist, String kind) async {
    final key = artist.toLowerCase().trim();
    if (key.isEmpty) return null;
    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}/vybe_link_artist_art');
    final hash = PortableMediaCache.hashKey(key);
    return File('${directory.path}/$kind-$hash.png');
  }

  static final Map<String, Future<void>> _writes = {};
  static Future<void> save(String artist, String kind, Uint8List bytes) async {
    final key = artist.trim().toLowerCase();
    if (key.isEmpty || bytes.isEmpty || bytes.length > 6 * 1024 * 1024 ||
        (kind != 'fanart' && kind != 'clearlogo')) return;
    final id = '$kind|$key';
    final previous = _writes[id];
    final pending = () async {
      if (previous != null) await previous;
      await _saveFiles(key, kind, bytes);
    }();
    _writes[id] = pending;
    try { await pending; }
    finally { if (identical(_writes[id], pending)) _writes.remove(id); }
  }

  static Future<void> _saveFiles(String artist, String kind, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > 6 * 1024 * 1024) return;
    if (kind != 'fanart' && kind != 'clearlogo') return;
    final target = await _file(artist, kind);
    if (target == null) return;
    try {
      await target.parent.create(recursive: true);
      // Atomic replacement keeps Drive from decoding half-written PNGs.
      final pending = File('${target.path}.writing');
      await pending.writeAsBytes(bytes, flush: true);
      await pending.rename(target.path);
    } catch (error) {
      debugPrint('VYBE Connect private artwork save: $error');
    }
    // Share the canonical cache with ordinary artist lookup and verification.
    try {
      final dir = Directory('${(await getApplicationSupportDirectory()).path}/artist_fanart');
      await dir.create(recursive: true);
      final name = base64Url.encode(utf8.encode(artist)).replaceAll('=', '');
      final suffix = kind == 'fanart' ? '.jpg' : '.clearlogo.png';
      final file = File('${dir.path}/$name$suffix');
      final temp = File('${file.path}.link-writing');
      await temp.writeAsBytes(bytes, flush: false);
      await temp.rename(file.path);
    } catch (error) {
      debugPrint('VYBE Connect artwork cache save: $error');
    }
    await PortableMediaCache.put(kind, artist, bytes);
  }

  // Gallery slots are separate from the canonical first artist image, so
  // a complete received slideshow survives app restarts.
  static Future<void> saveSlide(String artist, int index, Uint8List bytes) async {
    if (index < 0 || index >= 10 || bytes.isEmpty ||
        bytes.length > 6 * 1024 * 1024) return;
    final key = '${artist.trim().toLowerCase()}:$index';
    try {
      final target = await _file(key, 'gallery');
      if (target == null) return;
      await target.parent.create(recursive: true);
      final temp = File('${target.path}.${DateTime.now().microsecondsSinceEpoch}.writing');
      await temp.writeAsBytes(bytes, flush: false);
      await temp.rename(target.path);
    } catch (error) {
      debugPrint('VYBE gallery cache save: $error');
    }
    await PortableMediaCache.put('link_fanart_gallery', key, bytes);
  }

  static Future<List<Uint8List>> readSlides(String artist) async {
    final result = <Uint8List>[];
    if (artist.trim().isEmpty) return result;
    for (var i = 0; i < 10; i++) {
      final key = '${artist.trim().toLowerCase()}:$i';
      Uint8List? bytes;
      try {
        final target = await _file(key, 'gallery');
        if (target != null && await target.exists()) bytes = await target.readAsBytes();
        bytes ??= await PortableMediaCache.get('link_fanart_gallery', key);
      } catch (_) {}
      if (bytes != null && bytes.isNotEmpty && bytes.length <= 6 * 1024 * 1024) {
        result.add(bytes);
      } else if (i >= result.length + 1) {
        // Avoid a long series of storage reads for an uncached artist.
        break;
      }
    }
    return result;
  }

  /// Returns only an updated image. Checking the file's metadata first avoids
  /// decoding the same image every time Drive polls for a new Connect packet.
  static Future<LinkArtistArtworkSnapshot?> readChanged(
      String artist, String kind, String? previousVersion) async {
    if (kind != 'fanart' && kind != 'clearlogo') return null;
    final target = await _file(artist, kind);
    if (target == null) return null;
    try {
      if (!await target.exists()) return null;
      final stat = await target.stat();
      if (stat.size <= 0 || stat.size > 6 * 1024 * 1024) return null;
      final version = '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
      if (previousVersion == version) return null;
      final bytes = await target.readAsBytes();
      if (bytes.isEmpty || bytes.length > 6 * 1024 * 1024) return null;
      return LinkArtistArtworkSnapshot(bytes, version);
    } catch (_) {
      return null;
    }
  }
}
