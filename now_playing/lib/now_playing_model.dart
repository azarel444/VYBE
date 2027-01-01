import 'track_tempo.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lyrics.dart';
import 'music_sync.dart';
import 'net.dart';
import 'media_cache.dart';
import 'local_artwork.dart';
import 'palette.dart';
import 'genre_fanart.dart';
import 'stream_track_metadata.dart';
import 'musicolet_placeholder.dart';
import 'coverflow_queue.dart';

/// A music-release entry that YouTube Music itself previously supplied.
/// These are not guessed from music-video thumbnails or catalog searches.
class _YoutubeMusicSongRelease {
  final String title;
  final String artist;
  final String album;
  final Uint8List artwork;
  final int durationMs;
  final DateTime observedAt;

  const _YoutubeMusicSongRelease({
    required this.title,
    required this.artist,
    required this.album,
    required this.artwork,
    required this.durationMs,
    required this.observedAt,
  });
}

/// Talks to the Kotlin side (MainActivity) which listens to the active
/// Android media session, whichever player app owns it.
class NowPlayingModel extends ChangeNotifier {
  static const _events = EventChannel('nowplaying/stream');
  static const _control = MethodChannel('nowplaying/control');
  static const _fftEvents = EventChannel('nowplaying/fft');
  static const _queueArt = MethodChannel('nowplaying/queue_art');

  bool accessGranted = true; // assume yes until Android says otherwise
  bool visualizerEnabled = true;
  bool artLookupEnabled = true;
  bool lyricsEnabled = false;
  // The phone must resolve lyrics for its paired head unit even when its own
  // current theme does not display them. This flag never forces the phone UI
  // to show lyrics, and doesn't depend on a second network connection.
  bool _sendLyricsOverLink = false;
  bool get _needsLyrics => lyricsEnabled || _sendLyricsOverLink;
  List<LyricLine>? lyrics;
  bool active = false;
  bool playing = false;
  String title = '';
  String artist = '';
  String album = '';
  String genre = '';
  List<String> _matchedGenreFamilies = const [];
  List<String> _playerGenreFamilies = const [];
  List<String> get genreFamilies => _matchedGenreFamilies.isNotEmpty
      ? _matchedGenreFamilies : GenreFanart.familiesForLabels([genre]);
  void _setGenre(String value, [Iterable<String> families = const []]) {
    _matchedGenreFamilies = GenreFanart.familiesForLabels(
        families.isEmpty ? [value] : families);
    genre = _matchedGenreFamilies.isEmpty ? value : _matchedGenreFamilies.first;
  }
  void _applyGenreResult(GenreLookupResult result, {String? status}) {
    final combined = GenreFanart.familiesForLabels([..._playerGenreFamilies, ...result.familyIds]);
    if (combined.isNotEmpty) _setGenre(combined.first, combined);
    final detail = status ?? result.status;
    genreSource = _playerGenreFamilies.isEmpty ? detail :
        result.genre.isEmpty ? 'Player tag • $detail' : 'Player tag + $detail';
  }
  bool? linkGenreAllAssociated;
  bool? linkGenreRotate;
  int? linkGenreRotationSeconds;
  String genreSource = '';
  static const _linkManualGenreSource = 'VYBE Connect • phone selection';
  bool get linkGenreIsManual => _linkReceiverActive && genreSource == _linkManualGenreSource;
  String get genreLookupStatus {
    if (!active || title.trim().isEmpty || artist.trim().isEmpty) return 'Waiting for track metadata';
    if (isSpotifyAdvertisement) return 'Not available for advertisements';
    if (_linkReceiverActive) return genreSource.isEmpty ? 'Waiting for genre from VYBE Connect' : genreSource;
    if (_genreLookupRunning && _genreLookupTrack == _trackKey) return 'Resolving artist genre…';
    if (_genreRetryTimer?.isActive == true && _genreLookupTrack == _trackKey) {
      final seconds = math.max(0, ((_genreLookupRetry?.difference(DateTime.now()).inMilliseconds ?? 0) / 1000).ceil());
      return '$genreSource • Auto retry #$_genreRetryAttempt in ${seconds}s';
    }
    return genreSource.isEmpty ? 'Waiting to start genre lookup' : genreSource;
  }
  String _genreLookupTrack = '';
  DateTime? _genreLookupRetry;
  bool _genreLookupRunning = false;
  bool _localGenreLookupEnabled = false;
  bool _linkGenreSourceEnabled = false;
  bool get _genreLookupEnabled => _localGenreLookupEnabled || _linkGenreSourceEnabled;
  Timer? _genreRetryTimer;
  int _genreRetryAttempt = 0;
  int _genreRetryDelay = 0;
  bool _genreLookupFinished = false;

  void setGenreLookupEnabled(bool enabled) {
    if (_localGenreLookupEnabled == enabled) return;
    _localGenreLookupEnabled = enabled;
    if (!_genreLookupEnabled) _resetGenreLookup();
    if (enabled) unawaited(resolveGenre());
  }

  // Connect is an independent consumer of verified genre metadata, just
  // like synchronized lyrics. A theme change must not cancel its lookup.
  void setLinkGenreSourceEnabled(bool enabled) {
    if (_linkGenreSourceEnabled == enabled) return;
    _linkGenreSourceEnabled = enabled;
    if (!_genreLookupEnabled) _resetGenreLookup();
    if (enabled) unawaited(resolveGenre());
  }

  // Stable between actual lookup transitions; do not send a fresh packet
  // on every second of a retry countdown or visualizer tick.
  String get genreLinkStatus {
    if (!active || title.trim().isEmpty || artist.trim().isEmpty) return 'Waiting for track metadata';
    if (isSpotifyAdvertisement) return 'Not available for advertisements';
    if (_genreLookupRunning && _genreLookupTrack == _trackKey) return 'Resolving artist genre…';
    if (genreSource.isNotEmpty) return genreSource;
    return 'Waiting to start genre lookup';
  }

  void _scheduleGenreRetry(String key, int generation) {
    const delays = [5, 15, 30, 60, 120];
    final serviceWait = GenreFanart.cooldownRemaining;
    final waitingForService = serviceWait > Duration.zero;
    final serviceSeconds = (serviceWait.inMilliseconds / 1000).ceil() + 1;
    _genreRetryDelay = waitingForService ? serviceSeconds :
        delays[math.min(_genreRetryAttempt, delays.length - 1)];
    if (!waitingForService && _genreRetryAttempt < delays.length - 1) _genreRetryAttempt++;
    final delay = Duration(seconds: _genreRetryDelay);
    _genreLookupRetry = DateTime.now().add(delay);
    _genreRetryTimer?.cancel();
    debugPrint('VYBE genre: retry scheduled for $key in ${_genreRetryDelay}s (attempt $_genreRetryAttempt)');
    _genreRetryTimer = Timer(delay, () {
      _genreRetryTimer = null;
      if (_disposed || !_genreLookupEnabled || _linkReceiverActive ||
          !active || _trackKey != key ||
          _genreLookupGeneration != generation) return;
      debugPrint('VYBE genre: automatic retry for $key');
      unawaited(resolveGenre(force: true));
    });
  }
  int _genreLookupGeneration = 0;
  final Map<String, GenreLookupResult> _genreCache = {};
  final Map<String, GenreLookupResult> _preparedQueueGenres = {};
  final Map<String, Future<GenreLookupResult>> _queueGenreInFlight = {};
  final Map<String, DateTime> _queueGenreRetryAfter = {};
  final Map<String, int> _queueGenreAttempts = {};
  final Set<String> _queueGenreUnverified = {};
  Timer? _genrePrefetchTimer;

  static String _queueGenreKey(String artistName, String titleName) =>
      jsonEncode([artistName.trim().toLowerCase(), titleName.trim().toLowerCase()]);

  bool get _canPrefetchGenre => !_disposed && _genreLookupEnabled &&
      !_linkReceiverActive && active && playing && !isSpotifyAdvertisement &&
      (genreSource == 'Player tag' ||
        (_genreLookupTrack == _trackKey && _genreLookupFinished));

  /// Separate lightweight lane from cover/fanart decoding. Start with the
  /// nearest real queue item, and leave the currently playing lookup first.
  void scheduleGenrePrefetch() {
    if (!_canPrefetchGenre || _genreLookupRunning || _genreLookupRetry != null) {
      _genrePrefetchTimer?.cancel();
      _genrePrefetchTimer = null;
      return;
    }
    if (_queueGenreInFlight.isNotEmpty) return;
    final current = _queueGenreKey(artist, title);
    DateTime? earliest;
    for (final entry in smartPrefetchQueue) {
      final key = _queueGenreKey(entry.artist, entry.title);
      if (key == current || _preparedQueueGenres.containsKey(key) ||
          _queueGenreUnverified.contains(key)) continue;
      final due = _queueGenreRetryAfter[key] ?? DateTime.now();
      if (earliest == null || due.isBefore(earliest)) earliest = due;
    }
    if (earliest == null) {
      _genrePrefetchTimer?.cancel();
      _genrePrefetchTimer = null;
      return;
    }
    // Keep one timer, not one task per player position notification.
    if (_genrePrefetchTimer?.isActive == true) return;
    final queuedWait = earliest.difference(DateTime.now());
    // A local-catalog hit does not use the web service or its cooldown.
    // Misses still get the bounded retry delay inside _prefetchNextGenre.
    final wait = queuedWait;
    _genrePrefetchTimer = Timer(
        wait > const Duration(milliseconds: 750) ? wait : const Duration(milliseconds: 750),
        () {
      _genrePrefetchTimer = null;
      unawaited(_prefetchNextGenre());
    });
  }

  Future<void> _prefetchNextGenre() async {
    if (!_canPrefetchGenre || _genreLookupRunning || _genreLookupRetry != null || _queueGenreInFlight.isNotEmpty) return;
    final current = _queueGenreKey(artist, title);
    final now = DateTime.now();
    for (final entry in smartPrefetchQueue) {
      final key = _queueGenreKey(entry.artist, entry.title);
      if (key == current || _preparedQueueGenres.containsKey(key) ||
          _queueGenreUnverified.contains(key) ||
          (_queueGenreRetryAfter[key]?.isAfter(now) ?? false)) continue;
      final future = GenreFanart.prefetchRecording(entry.title, entry.artist);
      _queueGenreInFlight[key] = future;
      try {
        final result = await future;
        if (_disposed) return;
        if (result.genre.isNotEmpty) {
          _preparedQueueGenres.remove(key);
          _preparedQueueGenres[key] = result;
          while (_preparedQueueGenres.length > 100) {
            _preparedQueueGenres.remove(_preparedQueueGenres.keys.first);
          }
          _queueGenreRetryAfter.remove(key);
          _queueGenreAttempts.remove(key);
          debugPrint('VYBE Smart Prefetch: ready genre for ${entry.artist} — ${entry.title}: ${result.genre}');
        } else if (result.retryable) {
          const delays = [30, 60, 120, 240, 300];
          if (_queueGenreAttempts.length >= 100 && !_queueGenreAttempts.containsKey(key)) {
            final oldest = _queueGenreAttempts.keys.first;
            _queueGenreAttempts.remove(oldest);
            _queueGenreRetryAfter.remove(oldest);
          }
          final attempt = _queueGenreAttempts[key] ?? 0;
          final serviceWait = GenreFanart.prefetchCooldownRemaining;
          _queueGenreRetryAfter[key] = DateTime.now().add(serviceWait > Duration.zero
              ? serviceWait + const Duration(seconds: 1) : Duration(seconds: delays[attempt]));
          if (serviceWait <= Duration.zero) _queueGenreAttempts[key] = math.min(attempt + 1, delays.length - 1);
        } else {
          // The full current-track lookup can still use album metadata.
          if (_queueGenreUnverified.length >= 100) {
            _queueGenreUnverified.remove(_queueGenreUnverified.first);
          }
          _queueGenreUnverified.add(key);
          _queueGenreRetryAfter.remove(key);
          _queueGenreAttempts.remove(key);
        }
      } finally {
        _queueGenreInFlight.remove(key);
        scheduleGenrePrefetch();
      }
      return;
    }
    scheduleGenrePrefetch();
  }

  void _resetGenreLookup() {
    _genreLookupGeneration++;
    _genreLookupTrack = '';
    _genreLookupRunning = false;
    _genreLookupRetry = null;
    _genreRetryTimer?.cancel();
    _genreRetryTimer = null;
    _genrePrefetchTimer?.cancel();
    _genrePrefetchTimer = null;
    _genreRetryAttempt = 0;
    _genreRetryDelay = 0;
    _genreLookupFinished = false;
  }

  Future<void> resolveGenre({bool force = false}) async {
    if (_disposed || !_genreLookupEnabled || _linkReceiverActive || !active || isSpotifyAdvertisement ||
        title.trim().isEmpty ||
        artist.trim().isEmpty || _trackKey.isEmpty) return;
    // A player tag is useful immediately but should not prevent discovering
    // verified additional artwork families. Only a completed catalogue
    // result (including prepared cache hits) suppresses a redundant request.
    if (!force && GenreFanart.normalize(genre).isNotEmpty &&
        (genreSource == 'Artist catalog' || genreSource == 'Cached artist catalog' ||
         genreSource == 'Prefetched artist catalog' || genreSource.startsWith('VYBE catalog •') ||
         genreSource.startsWith('Cached Wikidata ') ||
         genreSource.startsWith('Wikidata artist •') || genreSource.startsWith('Wikidata recording/release •') ||
         genreSource.startsWith('Wikidata verified performer •') ||
         genreSource.startsWith('Player tag + '))) return;
    if (_genreLookupTrack == _trackKey &&
        (_genreLookupRunning || (!force && (_genreLookupFinished ||
            (_genreLookupRetry?.isAfter(DateTime.now()) ?? false))))) return;
    // If a media notification arrives at the deadline just before the timer,
    // let it perform the same retry instead of returning a cached failure.
    final bypassFailureCache = force || (_genreLookupTrack == _trackKey &&
        _genreLookupRetry != null);
    _genreRetryTimer?.cancel();
    _genreRetryTimer = null;
    final key = _trackKey;
    final generation = ++_genreLookupGeneration;
    _genreLookupTrack = key;
    _genreLookupRunning = true;
    _genreLookupRetry = null;
    // The caller can be in a model/settings listener or a widget build.
    // Notify on a microtask, not recursively inside that call stack.
    scheduleMicrotask(() {
      if (!_disposed && _genreLookupGeneration == generation &&
          _trackKey == key && _genreLookupRunning) notifyListeners();
    });
    GenreLookupResult result;
    try {
      final cached = _genreCache[key];
      final queueKey = _queueGenreKey(artist, title);
      final trackTitle = title, trackArtist = artist, trackAlbum = album;
      final prepared = _preparedQueueGenres[queueKey];
      final pending = _queueGenreInFlight[queueKey];
      if (cached != null) {
        result = GenreLookupResult(cached.genre, 'Cached artist catalog', cached.familyIds);
      } else if (prepared != null) {
        result = prepared;
      } else {
        // A speculative job may be waiting on background maxlag.
        // Current-song requests must never await that job. A completed
        // successful prefetch is already handled by the prepared cache.
        result = await GenreFanart.lookupDetailed(trackTitle, trackArtist, trackAlbum,
            force: bypassFailureCache || pending != null);
      }
    } catch (_) {
      result = const GenreLookupResult('', 'Lookup failed: unexpected error');
    }
    if (_disposed || _genreLookupGeneration != generation || _trackKey != key) return;
    _genreLookupRunning = false;
    if (!_genreLookupEnabled || _linkReceiverActive) return;
    _genreLookupFinished = !result.retryable;
    _genreLookupRetry = null;
    if (result.genre.isNotEmpty) {
      _genreCache[key] = result;
      if (_genreCache.length > 200) _genreCache.remove(_genreCache.keys.first);
    }
    _applyGenreResult(result);
    debugPrint('VYBE genre: $key — ${result.status}');
    if (result.retryable && result.genre.isEmpty && active) {
      _scheduleGenreRetry(key, generation);
    } else {
      _genreRetryAttempt = 0;
    }
    // Even a cache hit must not notify synchronously from a settings listener.
    scheduleMicrotask(() {
      if (!_disposed && _genreLookupGeneration == generation && _trackKey == key) notifyListeners();
    });
  }

  /// Real MediaSession queue entries. Side covers are requested as small
  /// thumbnails; the main cover stays in [art] at original quality.
  List<CoverflowCover> coverflowCovers = <CoverflowCover>[];
  int coverflowRevision = 0;
  final Map<String, Uint8List> _coverflowThumbCache = {};
  final Set<String> _coverflowSharpLookupAttempts = <String>{};
  final List<CoverflowCover> _coverflowHistory = <CoverflowCover>[];
  String _coverflowQueueSignature = '';
  int _coverflowToken = 0;
  int _coverflowRepeatCheckSerial = 0;
  bool _coverflowPruning = false;
  bool _coverflowPrunePending = false;
  final Map<Uint8List, Future<bool>> _coverflowPlaceholderChecks = {};
  // Preserve ALL real queue/history candidates when identical artwork is
  // skipped. Otherwise the removed first previous sleeve can never be
  // replaced by an older, different album cover.
  List<CoverflowCover> _coverflowCandidates = <CoverflowCover>[];
  final Map<Uint8List, Uint8List> _coverflowSamples = {};

  /// Up to two REAL upcoming queue entries, independent of the selected
  /// visual theme. No inferred or historical tracks can enter prefetch.
  List<CoverflowCover> get smartPrefetchQueue {
    if (_linkReceiverActive || !active) return const <CoverflowCover>[];
    final next = _coverflowCandidates.where((item) =>
        item.slot > 0 && item.slot <= 2 &&
        item.title.trim().isNotEmpty && item.artist.trim().isNotEmpty).toList()
      ..sort((a, b) => a.slot.compareTo(b.slot));
    return next.take(2).toList(growable: false);
  }

  // Hold a maximum of three already-decoded catalog covers. They can be
  // displayed in the very first frame of a song transition if the source
  // doesn't supply its own artwork. Normal media-session covers still win.
  final Map<String, ArtAssets> _smartPrefetchedAlbums = {};
  final Set<String> _smartPrefetchInFlight = {};
  final Map<String, ArtAssets> _linkPreparedAlbums = {};
  int _linkPreparedGeneration = 0;

  Uint8List? preparedQueueAlbum(CoverflowCover entry) =>
      _smartPrefetchedAlbums[_smartPrefetchKey(entry.artist, entry.title)]?.bytes;

  void resetLinkPrefetch() {
    _linkPreparedGeneration++;
    _linkPreparedAlbums.clear();
  }

  Future<bool> cacheLinkPrefetchedAlbum(String artistName, String titleName,
      Uint8List bytes) async {
    if (!_linkReceiverActive || bytes.isEmpty || bytes.length > 6 * 1024 * 1024) return false;
    final generation = _linkPreparedGeneration;
    final key = _smartPrefetchKey(artistName, titleName);
    final prepared = await ArtAssets.load(bytes);
    if (_disposed || !_linkReceiverActive || generation != _linkPreparedGeneration ||
        prepared == null || prepared.flat ||
        key == _smartPrefetchKey(artist, title)) return false;
    _linkPreparedAlbums.remove(key);
    _linkPreparedAlbums[key] = prepared;
    unawaited(MediaCache.putArt(key, bytes));
    while (_linkPreparedAlbums.length > 3) {
      _linkPreparedAlbums.remove(_linkPreparedAlbums.keys.first);
    }
    return true;
  }
  static String _smartPrefetchKey(String artistName, String titleName) =>
      '${artistName.trim().toLowerCase()}|${titleName.trim().toLowerCase()}';

  /// Low-priority album lookup for a *published* upcoming queue entry.
  /// Does not mutate current-track fields or replace supplied player art.
  Future<void> prefetchQueueAlbum(CoverflowCover entry) async {
    if (_disposed || _linkReceiverActive || !active || !playing ||
        !artLookupEnabled) return;
    final key = _smartPrefetchKey(entry.artist, entry.title);
    if (entry.artist.trim().isEmpty || entry.title.trim().isEmpty ||
        key == _smartPrefetchKey(artist, title) ||
        _smartPrefetchedAlbums.containsKey(key) ||
        !_smartPrefetchInFlight.add(key)) return;
    try {
      Uint8List? bytes = _artCache[key] ?? await MediaCache.getArt(key);
      if (bytes == null) {
        // Queue entries have no trustworthy album tag. Never use a guessed
        // album or an original-remix fallback as an exact track cover.
        final result = await fetchArtworkWithMatch(
          entry.title, entry.artist, allowOriginalFallback: false,
        );
        bytes = result?.bytes;
      }
      if (_disposed || bytes == null || bytes.isEmpty ||
          bytes.length > 6 * 1024 * 1024) return;
      final asset = await ArtAssets.load(bytes);
      if (_disposed || asset == null || asset.flat) return;
      _artCache[key] = bytes;
      if (_artCache.length > 12) _artCache.remove(_artCache.keys.first);
      _smartPrefetchedAlbums.remove(key);
      _smartPrefetchedAlbums[key] = asset;
      while (_smartPrefetchedAlbums.length > 3) {
        _smartPrefetchedAlbums.remove(_smartPrefetchedAlbums.keys.first);
      }
      // Persist in the SAME exact artist+song cache read by _lookupArt.
      unawaited(MediaCache.putArt(key, bytes));
      // Coverflow previously kept displaying the low-resolution queue
      // icon even AFTER Smart Prefetch prepared an exact recording match.
      // Feed that high-quality image straight into any visible future sleeve.
      // Do not substitute a cover when artist or song/version differs.
      await _publishPrefetchedCoverflowArt(key, bytes);
      debugPrint('VYBE Smart Prefetch: ready album for ${entry.artist} — ${entry.title}');
    } catch (error) {
      debugPrint('VYBE Smart Prefetch album unavailable: $error');
    } finally {
      _smartPrefetchInFlight.remove(key);
    }
  }

  /// Reuse the verified, full-resolution cover prepared by Smart Prefetch
  /// for the same song in Coverflow, including when viewing via VYBE Link.
  /// This also prevents repeated online queries for a cover already cached.
  Future<void> _publishPrefetchedCoverflowArt(String trackKey, Uint8List bytes) async {
    if (_disposed || _linkReceiverActive) return;
    final matches = _coverflowCandidates.where((entry) =>
        entry.slot > 0 &&
        _smartPrefetchKey(entry.artist, entry.title) == trackKey).toList();
    if (matches.isEmpty) return;
    try {
      final encoded = await _queueArt.invokeMethod<Uint8List>('encode', {
        'bytes': bytes, 'targetSide': 768,
      });
      if (_disposed || encoded == null || encoded.isEmpty ||
          encoded.length > 280 * 1024) return;
      var changed = false;
      final upgraded = <CoverflowCover>[];
      for (final entry in _coverflowCandidates) {
        if (entry.slot > 0 &&
            _smartPrefetchKey(entry.artist, entry.title) == trackKey) {
          final key = '${entry.id}|${entry.artUri}';
          _coverflowThumbCache[key] = encoded;
          upgraded.add(entry.withThumbnail(encoded));
          changed = true;
        } else {
          upgraded.add(entry);
        }
      }
      if (changed) {
        _coverflowCandidates = upgraded;
        _checkCoverflowRepeatedArtwork();
      }
    } catch (error) {
      debugPrint('VYBE cached Coverflow cover upgrade unavailable: $error');
    }
  }

  /// Remote media queues (notably YouTube Music) frequently publish a
  /// 60-pixel URL even while the underlying cover is available at 768px.
  /// Request the larger provider-owned thumbnail instead of stretching
  /// the 60px icon. The original URI remains the last-resort fallback.
  List<Uri> _coverflowSourceUris(String raw) {
    final original = Uri.tryParse(raw);
    if (original == null || original.scheme != 'https') return <Uri>[];
    final host = original.host.toLowerCase();
    final candidates = <Uri>[];
    void add(String url) {
      final uri = Uri.tryParse(url);
      if (uri != null && uri.scheme == 'https' &&
          uri.host.toLowerCase() == host && !candidates.contains(uri)) {
        candidates.add(uri);
      }
    }
    if (host == 'yt3.googleusercontent.com' ||
        host == 'lh3.googleusercontent.com' || host == 'yt3.ggpht.com') {
      // Only rewrite documented thumbnail size suffixes for known hosts.
      final larger = raw.replaceFirst(
          RegExp(r'=w[0-9]+-h[0-9]+'), '=w768-h768');
      if (larger != raw) add(larger);
      final largerSquare = raw.replaceFirst(
          RegExp(r'=s[0-9]+'), '=s768');
      if (largerSquare != raw) add(largerSquare);
    } else if (host == 'i.ytimg.com' || host == 'img.youtube.com') {
      // For video entries, a larger thumbnail for the SAME video ID
      // is preferable when provided by YouTube; no unrelated search.
      final segments = original.pathSegments;
      if (segments.length >= 3 &&
          (segments[0] == 'vi' || segments[0] == 'vi_webp') &&
          RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(segments[1])) {
        add(original.replace(
          pathSegments: [...segments.take(2), 'maxresdefault.jpg'],
          query: '',
        ).toString());
        add(original.replace(
          pathSegments: [...segments.take(2), 'sddefault.jpg'],
          query: '',
        ).toString());
      }
    }
    add(raw);
    return candidates;
  }

  /// Resolution is checked on SOURCE bytes before native compression.
  /// Changing targetSide alone cannot restore detail to a 60px image.
  Future<int> _coverflowSourceDetail(Uint8List bytes) async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      try {
        return math.min(frame.image.width, frame.image.height);
      } finally {
        frame.image.dispose();
      }
    } catch (_) {
      return 0;
    } finally {
      codec?.dispose();
    }
  }

  Future<Uint8List?> _coverflowImageSample(Uint8List bytes) async {
    final hit = _coverflowSamples[bytes];
    if (hit != null) return hit;
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes,
          targetWidth: 24, targetHeight: 24);
      final frame = await codec.getNextFrame();
      try {
        final pixels = await frame.image.toByteData(
            format: ui.ImageByteFormat.rawRgba);
        if (pixels == null) return null;
        final data = Uint8List.fromList(pixels.buffer.asUint8List(
            pixels.offsetInBytes, pixels.lengthInBytes));
        if (_coverflowSamples.length >= 48) {
          _coverflowSamples.remove(_coverflowSamples.keys.first);
        }
        _coverflowSamples[bytes] = data;
        return data;
      } finally {
        frame.image.dispose();
      }
    } catch (error) {
      debugPrint('VYBE Coverflow image comparison unavailable: $error');
      return null;
    } finally {
      codec?.dispose();
    }
  }

  bool _coverflowSameArtwork(Uint8List a, Uint8List b) {
    if (a.length != b.length || a.length < 64 || a.length % 4 != 0) {
      return false;
    }
    var difference = 0;
    for (var i = 0; i < a.length; i += 4) {
      difference += (a[i] - b[i]).abs();
      difference += (a[i + 1] - b[i + 1]).abs();
      difference += (a[i + 2] - b[i + 2]).abs();
    }
    // Allow JPEG thumbnail recompression, not visually different covers.
    return difference / (a.length / 4 * 3) < 12.0;
  }

  void _publishCoverflowSelection(List<CoverflowCover> selected) {
    if (_disposed) return;
    final unchanged = coverflowCovers.length == selected.length &&
        List.generate(selected.length, (i) =>
            coverflowCovers[i].id == selected[i].id &&
            coverflowCovers[i].slot == selected[i].slot &&
            identical(coverflowCovers[i].thumb, selected[i].thumb))
            .every((same) => same);
    if (unchanged) return;
    coverflowCovers = selected;
    coverflowRevision++;
    notifyListeners();
  }

  // Inspect real queue artwork once, including linked and cached images.
  // Never let a music player's branded placeholder bypass the main cover
  // rejection path. Keep the actual slot even when its artwork is missing.
  Future<bool> _queuePlaceholder(Uint8List bytes) {
    final cached = _coverflowPlaceholderChecks[bytes];
    if (cached != null) return cached;
    if (_coverflowPlaceholderChecks.length >= 64) {
      _coverflowPlaceholderChecks.remove(_coverflowPlaceholderChecks.keys.first);
    }
    final check = () async {
      final hash = _imageFingerprint(bytes);
      if (_automaticPlaceholderHashes.contains(hash) ||
          _markedPlaceholders.contains(hash)) return true;
      final rejected = await MusicoletPlaceholder.matches(bytes);
      if (rejected) _automaticPlaceholderHashes.add(hash);
      return rejected;
    }();
    _coverflowPlaceholderChecks[bytes] = check;
    return check;
  }

  void _checkCoverflowRepeatedArtwork() {
    ++_coverflowRepeatCheckSerial;
    _coverflowPrunePending = true;
    if (_coverflowPruning) return;
    _coverflowPruning = true;
    unawaited(_drainCoverflowSelection());
  }

  Future<void> _drainCoverflowSelection() async {
    try {
      while (_coverflowPrunePending && !_disposed) {
        _coverflowPrunePending = false;
        final serial = _coverflowRepeatCheckSerial;
        final candidates = List<CoverflowCover>.of(_coverflowCandidates);
        if (candidates.isEmpty) {
          _publishCoverflowSelection(const <CoverflowCover>[]);
          continue;
        }
        await _pruneCoverflowRepeatedArtwork(
            art?.bytes, candidates, serial, _coverflowToken);
      }
    } finally {
      _coverflowPruning = false;
    }
  }

  Future<void> _pruneCoverflowRepeatedArtwork(
      Uint8List? activeArt, List<CoverflowCover> candidates,
      int serial, int token) async {
    bool stale() => _disposed || serial != _coverflowRepeatCheckSerial ||
        token != _coverflowToken;
    final centerSample = activeArt == null ? null : await _coverflowImageSample(activeArt);
    if (stale()) return;

    final usedBytes = <Uint8List>[if (activeArt != null) activeArt];
    final usedSamples = <Uint8List>[
      if (centerSample != null) centerSample,
    ];
    final selected = <CoverflowCover>[];
    for (final side in const [-1, 1]) {
      final ordered = candidates.where((c) =>
          c.slot * side > 0).toList()
        ..sort((a, b) => a.slot.abs().compareTo(b.slot.abs()));
      var count = 0;
      final missing = <CoverflowCover>[];
      for (final entry in ordered) {
        if (count == 3) break;
        final bytes = entry.thumb;
        if (bytes == null || bytes.isEmpty || await _queuePlaceholder(bytes)) {
          if (stale()) return;
          // Retain a real missing-art slot, but prefer distinct real albums.
          if (entry.slot.abs() <= 3) missing.add(entry.withoutThumbnail());
          continue;
        }
        if (stale()) return;
        if (usedBytes.any((old) =>
            identical(old, bytes) || listEquals(old, bytes))) continue;
        final sample = await _coverflowImageSample(bytes);
        if (stale()) return;
        if (sample != null &&
            usedSamples.any((old) => _coverflowSameArtwork(old, sample))) {
          continue;
        }
        selected.add(entry.atSlot(side * ++count));
        usedBytes.add(bytes);
        if (sample != null) usedSamples.add(sample);
      }
      for (final entry in missing) {
        if (count == 3) break;
        selected.add(entry.atSlot(side * ++count));
      }
    }
    if (!stale()) _publishCoverflowSelection(selected);
  }

  void _rememberCoverflowPrevious(String oldTitle, String oldArtist,
      Uint8List? oldArt) {
    if (oldTitle.trim().isEmpty || oldArt == null || oldArt.isEmpty) return;
    // History is actual played artwork only; never guess the future.
    _coverflowHistory.removeWhere((e) =>
        e.title == oldTitle && e.artist == oldArtist);
    _coverflowHistory.insert(0, CoverflowCover(
        id: 'played:${DateTime.now().microsecondsSinceEpoch}',
        slot: -1, title: oldTitle, artist: oldArtist, thumb: oldArt));
    if (_coverflowHistory.length > 24) _coverflowHistory.removeRange(24, _coverflowHistory.length);
  }

  void _showCoverflowHistory() {
    _coverflowCandidates = [
      for (var i = 0; i < _coverflowHistory.length; i++)
        _coverflowHistory[i].atSlot(-(i + 1)),
    ];
    _checkCoverflowRepeatedArtwork();
  }

  /// Called only for actual published queue entries. Never fabricate a next
  /// cover for players that expose no queue. Image loading is asynchronous,
  /// cached, and guarded against track changes.
  void _applyNativeCoverflowQueue(dynamic raw) {
    if (_linkReceiverActive || raw is! List) return;
    final entries = <CoverflowCover>[];
    for (final value in raw.take(7)) {
      if (value is! Map) continue;
      final id = value['id']?.toString() ?? '';
      final slot = (value['slot'] as num?)?.toInt();
      final name = value['title']?.toString().trim() ?? '';
      if (id.isEmpty || slot == null || slot.abs() > 3 ||
          name.isEmpty || slot == 0) continue;
      final uri = value['artUri']?.toString() ?? '';
      final cacheKey = '$id|$uri';
      entries.add(CoverflowCover(
          id: id, slot: slot, title: name,
          artist: value['artist']?.toString() ?? '',
          artUri: uri, thumb: _coverflowThumbCache[cacheKey]));
    }
    final signature = entries.map((x) => '${x.id}:${x.slot}:${x.title}:${x.artist}:${x.artUri}').join('|');
    if (signature == _coverflowQueueSignature) return;
    _coverflowQueueSignature = signature;
    final token = ++_coverflowToken;
    // Queue positions remain authoritative. Backfill from actual playback
    // history (not fabricated upcoming tracks), including older albums past
    // the first three songs sharing an identical cover.
    var nextPrevious = 0;
    for (final e in entries) {
      if (e.slot < 0 && e.slot.abs() > nextPrevious) {
        nextPrevious = e.slot.abs();
      }
    }
    for (final played in _coverflowHistory) {
      if (entries.any((e) => e.slot < 0 &&
          e.title == played.title && e.artist == played.artist)) continue;
      entries.add(played.atSlot(-(++nextPrevious)));
    }
    _coverflowCandidates = entries;
    _checkCoverflowRepeatedArtwork();
    // Prioritize the active cover and clearlogo before fetching *side*
    // thumbnails. Run the network/decode work one at a time so six artwork
    // downloads do not spike Wi-Fi Direct/Bluetooth coexistence on the A5L.
    final pending = entries.where((e) =>
        e.thumb == null && !e.id.startsWith('played:')).toList()
      ..sort((a, b) => a.slot.abs().compareTo(b.slot.abs()));
    unawaited(() async {
      for (final entry in pending) {
        if (token != _coverflowToken || _disposed) return;
        // The main cover always wins the song-change load race.
        if (albumArtPriorityPending || art == null) {
          await Future<void>.delayed(const Duration(milliseconds: 450));
        }
        if (token != _coverflowToken || _disposed) return;
        await _fetchCoverflowThumbnail(entry, token);
        await Future<void>.delayed(const Duration(milliseconds: 95));
      }
    }());
  }

  Future<void> _fetchCoverflowThumbnail(CoverflowCover entry, int token) async {
    Uint8List? bytes;
    final cacheKey = '${entry.id}|${entry.artUri}';
    if (_coverflowThumbCache[cacheKey]?.isNotEmpty == true) return;
    // The nearest sleeves are almost as large as the selected cover.
    final targetSide = entry.slot.abs() == 1 ? 768
        : entry.slot.abs() == 2 ? 640 : 512;
    try {
      final trackKey = _smartPrefetchKey(entry.artist, entry.title);
      // First check the EXACT recording cache prepared in normal playback.
      // It is already persisted and often sharper than a player's queue icon.
      Uint8List? cachedCover = _artCache[trackKey];
      cachedCover ??= await MediaCache.getArt(trackKey);
      if (cachedCover != null && cachedCover.isNotEmpty &&
          cachedCover.length <= 8 * 1024 * 1024 &&
          await _coverflowSourceDetail(cachedCover) >= 420) {
        bytes = await _queueArt.invokeMethod<Uint8List>('encode', {
          'bytes': cachedCover, 'targetSide': targetSide,
        });
      }

      if (bytes == null || bytes.isEmpty) {
        Uint8List? bestSource;
        var detail = 0;
        // Prefer the genuine larger artwork URL, not an enlarged icon.
        for (final uri in _coverflowSourceUris(entry.artUri)) {
          if (token != _coverflowToken || _disposed) return;
          try {
            final downloaded = await httpGetBytes(uri);
            if (downloaded == null || downloaded.isEmpty ||
                downloaded.length > 8 * 1024 * 1024) continue;
            final measured = await _coverflowSourceDetail(downloaded);
            if (measured > detail) {
              bestSource = downloaded;
              detail = measured;
            }
            if (detail >= math.min(targetSide, 600)) break;
          } catch (error) {
            debugPrint('VYBE Coverflow larger queue image unavailable: $error');
          }
        }
        if (bestSource != null) {
          bytes = await _queueArt.invokeMethod<Uint8List>('encode', {
            'bytes': bestSource, 'targetSide': targetSide,
          });
        }
      }
      if (bytes == null || bytes.isEmpty) {
        final numericId = int.tryParse(entry.id);
        if (numericId != null) {
          bytes = await _queueArt.invokeMethod<Uint8List>('thumbnail', {
            'queueId': numericId, 'targetSide': targetSide,
          });
        }
      }
    } catch (error) {
      debugPrint('VYBE Coverflow queue thumbnail unavailable: $error');
    }
    if (bytes == null || bytes.isEmpty || bytes.length > 280 * 1024 ||
        token != _coverflowToken || _disposed) return;
    // Smart Prefetch might have supplied a sharper matching cover during
    // the network request; never overwrite it with a delayed small bitmap.
    if (_coverflowThumbCache[cacheKey]?.isNotEmpty == true) return;
    _coverflowThumbCache[cacheKey] = bytes;
    if (_coverflowThumbCache.length > 30) {
      _coverflowThumbCache.remove(_coverflowThumbCache.keys.first);
    }
    final index = _coverflowCandidates.indexWhere((e) =>
        e.id == entry.id && e.slot == entry.slot);
    if (index == -1) return;
    _coverflowCandidates = List<CoverflowCover>.of(_coverflowCandidates)
      ..[index] = entry.withThumbnail(bytes);
    _checkCoverflowRepeatedArtwork();

    // Upgrade every visible *future* sleeve, not just the closest one.
    // A source image with genuinely sufficient dimensions exits fast.
    // When a provider only publishes low-resolution artwork, attempt an
    // exact artist+recording catalog match. Never invent an unrelated art.
    if (entry.slot > 0 && entry.slot <= 3 && artLookupEnabled &&
        entry.title.trim().isNotEmpty && entry.artist.trim().isNotEmpty &&
        _coverflowSharpLookupAttempts.add(cacheKey)) {
      if (_coverflowSharpLookupAttempts.length > 80) {
        _coverflowSharpLookupAttempts.clear();
        _coverflowSharpLookupAttempts.add(cacheKey);
      }
      unawaited(_upgradeCoverflowSideArt(entry, cacheKey, bytes, token));
    }
  }

  Future<void> _upgradeCoverflowSideArt(
      CoverflowCover entry, String cacheKey,
      Uint8List original, int token) async {
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(original);
      final frame = await codec.getNextFrame();
      final width = frame.image.width;
      final height = frame.image.height;
      frame.image.dispose();
      if (width >= 550 && height >= 550 &&
          !await _queuePlaceholder(original)) return;
      if (_disposed || token != _coverflowToken) return;
      // Avoid competing with the current song's primary album-art request.
      if (albumArtPriorityPending) {
        await Future<void>.delayed(const Duration(milliseconds: 550));
      }
      if (_disposed || token != _coverflowToken) return;
      final result = await fetchArtworkWithMatch(
        entry.title, entry.artist, allowOriginalFallback: false,
      );
      if (result == null || token != _coverflowToken || _disposed) return;
      final candidate = await _queueArt.invokeMethod<Uint8List>('encode', {
        'bytes': result.bytes, 'targetSide': 768,
      });
      if (candidate == null || candidate.isEmpty ||
          candidate.length > 280 * 1024 ||
          token != _coverflowToken || _disposed) return;
      final newIndex = _coverflowCandidates.indexWhere((e) =>
          e.id == entry.id && e.slot == entry.slot);
      if (newIndex < 0) return;
      _coverflowThumbCache[cacheKey] = candidate;
      _coverflowCandidates = List<CoverflowCover>.of(_coverflowCandidates)
        ..[newIndex] =
            _coverflowCandidates[newIndex].withThumbnail(candidate);
      _checkCoverflowRepeatedArtwork();
    } catch (error) {
      debugPrint('VYBE high-resolution side cover unavailable: $error');
    } finally {
      codec?.dispose();
    }
  }

  void applyLinkCoverflow(String track, List<CoverflowCover> incoming) {
    if (!_linkReceiverActive || track != _trackKey) return;
    // The receiving head unit never fetches player queue art from the
    // internet. It displays only the exact thumbnails sent by the phone.
    _coverflowCandidates = incoming.where((e) =>
        e.slot != 0 && e.slot.abs() <= 3 &&
        e.thumb != null && e.thumb!.isNotEmpty).toList();
    _checkCoverflowRepeatedArtwork();
  }

  // Preserve the media session's raw album value for cover searches. An
  // independently verified catalog release may enrich the *label* only.
  String _catalogReleaseTitle = '';
  final Map<String, String> _catalogReleaseCache = {};
  String _releaseLookupTrack = '';
  bool _disposed = false;

  bool get _missingAlbumTag {
    final value = album.trim().toLowerCase();
    return value.isEmpty || const <String>{
      'unknown', 'unknown album', 'album unknown', '<unknown>',
      'not available', 'n/a',
    }.contains(value);
  }

  /// Never say ALBUM UNKNOWN for a playing song. Match a known real release
  /// when available; if tags/catalog data are absent, preserve the track
  /// title as a possible single instead of inventing release metadata.
  String get displayAlbumTitle {
    if (!_missingAlbumTag) return album.trim();
    if (_catalogReleaseTitle.isNotEmpty) return _catalogReleaseTitle;
    return active ? title.trim() : '';
  }

  void _resolveMissingAlbum(String expectedTrack) {
    if (_disposed || !artLookupEnabled || !_missingAlbumTag ||
        title.trim().isEmpty || artist.trim().isEmpty ||
        expectedTrack != _trackKey) return;
    final key = '${artist.trim().toLowerCase()}|${title.trim().toLowerCase()}';
    final cached = _catalogReleaseCache[key];
    if (cached != null) {
      if (_catalogReleaseTitle != cached) {
        _catalogReleaseTitle = cached;
        notifyListeners();
      }
      return;
    }
    if (_releaseLookupTrack == expectedTrack) return;
    _releaseLookupTrack = expectedTrack;
    final artistName = artist;
    final songName = title;
    unawaited(() async {
      final release = await fetchSongReleaseTitle(songName, artistName);
      if (_disposed || expectedTrack != _trackKey || !_missingAlbumTag ||
          release == null || release.trim().isEmpty) return;
      final verified = release.trim();
      _catalogReleaseTitle = verified;
      _catalogReleaseCache[key] = verified;
      if (_catalogReleaseCache.length > 60) {
        _catalogReleaseCache.remove(_catalogReleaseCache.keys.first);
      }
      notifyListeners();
    }());
  }

  int durationMs = 0;
  ArtAssets? art;

  int _posMs = 0;
  double _speed = 1.0;
  DateTime _stamp = DateTime.now();
  String _trackKey = '';
  int _artToken = 0;
  int _lyricsToken = 0;
  Timer? _lyricsRetryTimer;
  int _lyricsRetryAttempts = 0;
  Timer? _netTimer;
  Timer? _artClearTimer;
  Timer? _sessionVerificationTimer;
  Timer? _artRetryTimer;
  Timer? _sessionArtRetryTimer;
  int _sessionArtRetries = 0;
  String _lookupInFlight = '';
  String _localArtLookupTrack = '';
  // The current song's album cover gets the first opportunity to load;
  // backgrounds and logos can start after the first attempt or a short cap.
  bool _albumArtPriorityPending = false;
  bool get albumArtPriorityPending =>
      _albumArtPriorityPending && artLookupEnabled && active;
  int _artAttempts = 0;
  String artworkStatus = 'Waiting for playback';
  String sessionArtworkStatus = 'No media-session event yet';
  String artworkSource = 'None';
  String artworkFailure = 'None';
  String artworkLookupState = 'Idle';

  String get artworkDiagnostics => 'Track: $title\nArtist: $artist\nAlbum: $album\n'
      'Session artwork: $sessionArtworkStatus\n'
      'Source: $artworkSource\nLookup: $artworkLookupState\n'
      'Status: $artworkStatus\nFailure: $artworkFailure\n'
      'Cover displayed: ${art != null && !art!.flat}\n'
      'YouTube Music capture: $_ytmCaptureDiagnostic\n'
      'YouTube Music pairing: $_ytmPairStatus\n'
      '$_ytmLastPairDiagnostic';
  Timer? _idleTimer;
  Timer? _linkInactiveTimer;
  Timer? _linkDisconnectTimer;
  String _albumKey = '';
  bool _needsArt = false; // album changed and the player sent no new cover yet
  String _sentLaunch = '';
  final Map<String, Uint8List> _artCache = {};
  // Original song covers do not certify an exact remix release.
  final Map<String, Uint8List> _originalFallbackArtCache = {};
  // Reuse covers across songs on the same positively identified album.
  final Map<String, Uint8List> _albumArtCache = {};
  // Detect a player-supplied placeholder or shared playlist cover when the
  // identical image appears under unrelated artist/album identities.
  final Map<int, Set<String>> _sessionArtOwners = {};
  final Set<int> _sharedSessionImages = {};
  final Set<int> _markedPlaceholders = {};
  // Detected visual fingerprints of Musicolet's branded default cover.
  final Set<int> _automaticPlaceholderHashes = {};
  String _sessionPlayerPackage = '';
  /// Original Android MediaSession package, never the embedded video player.
  String get sourcePlayerPackage => _sessionPlayerPackage;
  String sourceVideoId = '';
  bool get isLinkReceiver => _linkReceiverActive;
  bool linkVideoPlaying = false;
  int _linkVideoPositionMs = 0;
  DateTime _linkVideoStamp = DateTime.now();
  int get linkVideoPositionMs => _linkVideoPositionMs +
      (linkVideoPlaying ? DateTime.now().difference(_linkVideoStamp).inMilliseconds : 0);
  // Keep the original MediaSession identity distinct from repaired UI tags.
  String sourceTrackTitle = '';
  String sourceTrackArtist = '';
  static const String _ytMusicPackage = 'com.google.android.apps.youtube.music';
  // YouTube Music Video mode sometimes supplies an upload title containing
  // the artist name but leaves the artist and album fields empty. Remember
  // trusted album-side metadata/art and pair it back ONLY with matching
  // videos. Never infer an artist from unrelated video thumbnails.
  final List<_YoutubeMusicSongRelease> _ytMusicSongReleases = [];
  static const String _ytmReleasePrefs = 'vybe_ytm_credited_song_releases_v5';
  bool _ytmReleasesLoaded = false;
  String _ytmLastPersistedKey = '';
  int _ytmLastPersistedFingerprint = 0;
  DateTime _ytmLastPersistedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void> _ytmPersistChain = Future<void>.value();
  Map<String, dynamic>? _ytmPendingArtistlessEvent;
  bool _ytmSourceHadArtistField = false;
  bool _ytmMatchedVideoToSongRelease = false;
  String _ytmArtworkKind = 'unknown';
  String _ytmSourceMediaId = '';
  String _ytmCaptureDiagnostic = 'Not captured';
  bool get musicVideoHasPairedSongArtwork =>
      _ytmMatchedVideoToSongRelease && art != null;

  // Fold accents BEFORE stripping punctuation. For example, YouTube's
  // credited "JAŸ-Z" and the upload prefix "Jay-Z" identify the same artist.
  // Removing the non-ASCII character instead would compare "jaz" to "jayz".
  static String _ytmKey(String value) => StreamTrackMetadata.normalizedKey(value);

  static String _ytmReleaseKey(String artistName, String songTitle) =>
      'ytm_song_version_v5|${_ytmKey(artistName)}|${_ytmKey(songTitle)}';

  /// A live, credited Song-mode event is reliable evidence. Keep its exact
  /// release art independently of video thumbnails and catalog searches.
  void _rememberYtMusicSongRelease() {
    if (_sessionPlayerPackage != _ytMusicPackage ||
        !_ytmSourceHadArtistField || _ytmMatchedVideoToSongRelease ||
        _ytmArtworkKind == 'thumbnail' ||
        title.trim().isEmpty || artist.trim().isEmpty ||
        art == null || art!.flat || art!.bytes.isEmpty ||
        _validSessionArtworkTrack != '$title|$artist|$album') return;
    if (!_canRememberSongRelease(title, artist, album, _ytmArtworkKind)) return;
    _recordYtMusicSongRelease(title, artist, album, art!.bytes, durationMs);
  }

  bool _canRememberSongRelease(String song, String credit, String release,
      String kind) {
    if (kind == 'thumbnail' || song.trim().isEmpty ||
        _artistLooksLikeVideoUploader(credit, song)) return false;
    // A self-titled single is valid with a release-art URL. If the URL
    // is absent, don't put an ambiguous upload image in the Song cache.
    return kind == 'releaseCandidate' ||
        (release.trim().isNotEmpty && _ytmKey(release) != _ytmKey(song) &&
         !const {'unknown','unknownalbum','albumunknown','na'}
            .contains(_ytmKey(release)));
  }

  // Called before the video handoff, while the source still owns playback.
  // Cache directly, even if the Flutter image decode hasn't completed.
  // No network search or source-mode command is issued.
  Future<void> captureYoutubeSongArtwork() async {
    if (_disposed || _sessionPlayerPackage != _ytMusicPackage) return;
    final rawTitle = sourceTrackTitle;
    final rawArtist = sourceTrackArtist;
    try {
      final snapshot = await _control.invokeMapMethod<String, dynamic>(
          'captureYoutubeSongArtwork');
      if (_disposed || snapshot == null ||
          _sessionPlayerPackage != _ytMusicPackage ||
          sourceTrackTitle != rawTitle || sourceTrackArtist != rawArtist ||
          _ytmKey(snapshot['title']?.toString() ?? '') != _ytmKey(rawTitle) ||
          _ytmKey(snapshot['artist']?.toString() ?? '') != _ytmKey(rawArtist)) {
        return;
      }
      final song = snapshot['title']?.toString() ?? '';
      final credit = snapshot['artist']?.toString() ?? '';
      final release = snapshot['album']?.toString() ?? '';
      final kind = snapshot['youtubeArtworkKind']?.toString() ?? 'unknown';
      final bytes = snapshot['art'];
      final actions = snapshot['customActions'];
      _ytmCaptureDiagnostic = 'Source art: $kind; actions: $actions';
      if (!_canRememberSongRelease(song, credit, release, kind) ||
          bytes is! Uint8List || bytes.isEmpty) return;
      final decoded = await ArtAssets.load(bytes);
      if (_disposed || decoded == null || decoded.flat ||
          _markedPlaceholders.contains(_imageFingerprint(bytes))) return;
      // The snapshot's bytes and tags are captured together. Saving them
      // remains safe even if the next track arrived during image decoding.
      _recordYtMusicSongRelease(song, credit, release, bytes,
          (snapshot['duration'] as num?)?.toInt() ?? 0);
      _ytmCaptureDiagnostic = 'Captured Song cover: $credit — $song; actions: $actions';
    } catch (error) {
      _ytmCaptureDiagnostic = 'Source artwork capture unavailable: $error';
    }
  }

  void _recordYtMusicSongRelease(String songTitle, String songArtist,
      String songAlbum, Uint8List bytes, int songDuration) {
    final key = _ytmReleaseKey(songArtist, songTitle);
    final hash = _imageFingerprint(bytes);
    final now = DateTime.now();
    _ytMusicSongReleases.removeWhere((item) =>
        _ytmReleaseKey(item.artist, item.title) == key);
    _ytMusicSongReleases.insert(0, _YoutubeMusicSongRelease(
      title: songTitle, artist: songArtist, album: songAlbum, artwork: bytes,
      durationMs: songDuration, observedAt: now,
    ));
    if (_ytMusicSongReleases.length > 12) {
      _ytMusicSongReleases.removeRange(12, _ytMusicSongReleases.length);
    }
    // A single decoding result should not cause a disk write every time the
    // player publishes playback position. Refresh only when the release/art
    // changed or when a long Song play needs a fresh switching timestamp.
    if (_ytmLastPersistedKey == key &&
        _ytmLastPersistedFingerprint == hash &&
        now.difference(_ytmLastPersistedAt) < const Duration(minutes: 5)) {
      return;
    }
    _ytmLastPersistedKey = key;
    _ytmLastPersistedFingerprint = hash;
    _ytmLastPersistedAt = now;
    final song = _ytMusicSongReleases.first;
    _ytmPersistChain = _ytmPersistChain.catchError((Object _) {}).then((_) =>
        _persistYtMusicSongRelease(song, key));
  }

  Future<void> _persistYtMusicSongRelease(
      _YoutubeMusicSongRelease song, String key) async {
    try {
      await MediaCache.putArt(key, song.artwork);
      final prefs = await SharedPreferences.getInstance();
      final previous = prefs.getStringList(_ytmReleasePrefs) ?? <String>[];
      final updated = <String>[];
      final encoded = jsonEncode({
        'key': key, 'title': song.title, 'artist': song.artist,
        'album': song.album, 'duration': song.durationMs,
        'observed': song.observedAt.millisecondsSinceEpoch,
      });
      updated.add(encoded);
      for (final old in previous) {
        try {
          final decoded = jsonDecode(old);
          if (decoded is! Map || decoded['key'] == key) continue;
          final seen = decoded['observed'];
          if (seen is! int ||
              DateTime.now().millisecondsSinceEpoch - seen >
                  const Duration(days: 1).inMilliseconds) continue;
          updated.add(old);
          if (updated.length >= 12) break;
        } catch (_) {}
      }
      await prefs.setStringList(_ytmReleasePrefs, updated);
      debugPrint('VYBE Video: saved credited Song release: '
          '${song.artist} — ${song.title}');
    } catch (error) {
      debugPrint('VYBE Video: credited Song cache unavailable: $error');
    }
  }

  Future<void> _loadYtMusicSongReleases() async {
    if (_ytmReleasesLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final records = prefs.getStringList(_ytmReleasePrefs) ?? <String>[];
      for (final record in records) {
        if (_disposed) return;
        try {
          final decoded = jsonDecode(record);
          if (decoded is! Map) continue;
          final key = decoded['key']?.toString() ?? '';
          final titleValue = decoded['title']?.toString() ?? '';
          final artistValue = decoded['artist']?.toString() ?? '';
          final albumValue = decoded['album']?.toString() ?? '';
          final observed = decoded['observed'];
          if (observed is! int || titleValue.isEmpty ||
              artistValue.isEmpty ||
              key != _ytmReleaseKey(artistValue, titleValue) ||
              DateTime.now().millisecondsSinceEpoch - observed >
                  const Duration(days: 1).inMilliseconds) continue;
          final bytes = await MediaCache.getArt(key);
          if (bytes == null || bytes.isEmpty) continue;
          // A recent live event always beats a stale stored version.
          if (_ytMusicSongReleases.any((item) =>
              _ytmReleaseKey(item.artist, item.title) == key)) continue;
          _ytMusicSongReleases.add(_YoutubeMusicSongRelease(
            title: titleValue, artist: artistValue, album: albumValue,
            artwork: bytes,
            durationMs: (decoded['duration'] as num?)?.toInt() ?? 0,
            observedAt: DateTime.fromMillisecondsSinceEpoch(observed),
          ));
        } catch (_) {}
      }
      if (_ytMusicSongReleases.length > 12) {
        _ytMusicSongReleases.removeRange(12, _ytMusicSongReleases.length);
      }
      debugPrint('VYBE Video: loaded ${_ytMusicSongReleases.length} '
          'recent credited Song releases');
    } catch (error) {
      debugPrint('VYBE Video: could not restore Song history: $error');
    } finally {
      _ytmReleasesLoaded = true;
      final pending = _ytmPendingArtistlessEvent;
      _ytmPendingArtistlessEvent = null;
      if (!_disposed && pending != null) {
        // One-time retry if the video arrived before the cached song data
        // loaded. Keep the event's original source identity.
        final latestSource = _sessionPlayerPackage;
        if (latestSource == _ytMusicPackage &&
            pending['sourcePackage'] == latestSource &&
            _ytmKey(pending['title']?.toString() ?? '') ==
                _ytmKey(sourceTrackTitle) &&
            _ytmKey(pending['artist']?.toString() ?? '') ==
                _ytmKey(sourceTrackArtist) &&
            !_ytmMatchedVideoToSongRelease) {
          _onEvent(pending);
        }
      }
    }
  }

  bool _artistLooksLikeVideoUploader(String rawArtist, String rawTitle) {
    final a = _ytmKey(rawArtist);
    return a.isEmpty || a == _ytmKey(rawTitle) ||
        const {'unknown', 'unknownartist', 'youtube', 'youtubemusic',
          'variousartists', 'video'}.contains(a);
  }

  String _ytmPairStatus = 'Not yet checked';
  String _ytmLastPairDiagnostic = '';

  _YoutubeMusicSongRelease? _matchYtMusicArtistlessVideo(
      String rawTitle, String rawArtist, String rawAlbum, int rawDurationMs,
      {required bool knownThumbnail, required bool sameTrackTransition}) {
    final videoTitle = _ytmKey(rawTitle);
    if (videoTitle.isEmpty) return null;
    final now = DateTime.now();
    final rawArtistKey = _ytmKey(rawArtist);
    final untrustedArtist = _artistLooksLikeVideoUploader(rawArtist, rawTitle);
    final rawAlbumKey = _ytmKey(rawAlbum);
    final uploadStyleAlbum = rawAlbumKey.isEmpty ||
        rawAlbumKey == videoTitle ||
        const {'unknown', 'unknownalbum', 'albumunknown', 'na'}.contains(rawAlbumKey);
    final matches = <_YoutubeMusicSongRelease>[];
    for (final item in _ytMusicSongReleases) {
      final titleKey = _ytmKey(item.title);
      final artistKey = _ytmKey(item.artist);
      if (titleKey.isEmpty || artistKey.isEmpty) continue;
      final creditedNames = item.artist.split(RegExp(r'\s*(?:,|&|\bfeat(?:uring)?\.?\s|\bft\.?\s)\s*',
          caseSensitive: false));
      final lead = _ytmKey(creditedNames.first);
      final artistPrefixed =
          videoTitle == artistKey + titleKey ||
          (lead.length >= 4 && videoTitle == lead + titleKey);
      final sameTitle = videoTitle == titleKey;
      if (!artistPrefixed && !sameTitle) continue;
      // A normal credited Song event must keep its own release and art.
      // Only recover for an explicit artist-prefixed upload title or an
      // uncredited, upload-like event. A conflicting credited artist is not
      // accepted on a bare title match.
      final knownArtist = !untrustedArtist &&
          (rawArtistKey == artistKey || rawArtistKey == lead);
      final durationChanged = rawDurationMs > 0 && item.durationMs > 0 &&
          (rawDurationMs - item.durationMs).abs() >= 2000;
      final recent = now.difference(item.observedAt) < const Duration(seconds: 45);
      // Credited videos need not be artistless. If we lack a thumbnail
      // URL, require a recent corresponding Song release, video-like
      // album tags, and a changed source identity/duration.
      final creditedVideo = knownArtist &&
          (knownThumbnail || (sameTrackTransition && uploadStyleAlbum &&
              durationChanged && recent) ||
           (_ytmMatchedVideoToSongRelease && uploadStyleAlbum &&
              _ytmKey(title) == titleKey && _ytmKey(artist) == artistKey));
      if (!artistPrefixed && !creditedVideo &&
          (!untrustedArtist || !uploadStyleAlbum)) continue;
      if (artistPrefixed && !untrustedArtist && !knownArtist &&
          !uploadStyleAlbum) continue;
      final age = now.difference(item.observedAt);
      // Even an artist-prefixed match should be reasonably recent. A
      // completely unprefixed title needs a very recent Song-to-Video switch.
      // Keep a successful pairing stable throughout playback, even if the
      // initial Song-to-Video switching window has elapsed.
      final continuingPair = _ytmMatchedVideoToSongRelease &&
          _ytmKey(title) == titleKey && _ytmKey(artist) == artistKey;
      if (!continuingPair && (age.isNegative || age > (artistPrefixed
          || (knownThumbnail && knownArtist)
          ? const Duration(days: 1) : const Duration(seconds: 45)))) continue;
      if (rawDurationMs > 0 && item.durationMs > 0) {
        final delta = (rawDurationMs - item.durationMs).abs();
        if (delta > math.max(45000, item.durationMs * .25)) continue;
      }
      matches.add(item);
    }
    final match = matches.length == 1 ? matches.first : null;
    _ytmPairStatus = match != null
        ? 'Paired: ${match.artist} — ${match.title}'
        : 'No unique match (${matches.length}); saved: ${_ytMusicSongReleases.length}';
    final savedKeys = _ytMusicSongReleases.map((item) =>
        '${_ytmKey(item.artist)}+${_ytmKey(item.title)}').join(', ');
    final diagnostic = 'Raw title: $rawTitle | Raw artist: $rawArtist | '
        'Raw album: $rawAlbum | Duration: $rawDurationMs | $_ytmPairStatus | '
        'Artwork kind: $_ytmArtworkKind | '
        'Normalized title: $videoTitle | Saved keys: $savedKeys';
    if (diagnostic != _ytmLastPairDiagnostic) {
      _ytmLastPairDiagnostic = diagnostic;
      debugPrint('VYBE Video: $diagnostic');
    }
    return match;
  }
  /// Spotify represents an ad break as a track with an artist credit such
  /// as "Advertisement 2 of 3". This is not a real artist.
  bool get isSpotifyAdvertisement {
    if (_sessionPlayerPackage != 'com.spotify.music') return false;
    return RegExp(
      r'^advertisement(?:\s+\d+\s+of\s+\d+)?$',
      caseSensitive: false,
    ).hasMatch(artist.trim());
  }
  Uint8List? _latestSessionArtwork;
  // A decoded, non-placeholder image supplied by the CURRENT music player
  // outranks every automatic recording/compilation catalog lookup.
  String _validSessionArtworkTrack = '';
  bool _placeholderHashesLoaded = false;

  Future<void> _loadPlaceholderHashes() async {
    if (_placeholderHashesLoaded) return;
    final prefs = await SharedPreferences.getInstance();
    _markedPlaceholders.addAll((prefs.getStringList('vybe_marked_placeholder_hashes') ?? <String>[])
        .map(int.tryParse).whereType<int>());
    _placeholderHashesLoaded = true;
  }

  bool get canMarkSessionPlaceholder => _latestSessionArtwork != null;

  Future<bool> markCurrentSessionArtAsPlaceholder() async {
    final bytes = _latestSessionArtwork;
    if (bytes == null || bytes.isEmpty) return false;
    await _loadPlaceholderHashes();
    final hash = _imageFingerprint(bytes);
    _markedPlaceholders.add(hash);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('vybe_marked_placeholder_hashes',
        _markedPlaceholders.map((x) => x.toString()).toList());
    _sharedSessionImages.add(hash);
    _albumArtCache.remove(_albumArtKey(artist, album));
    _artCache.remove('${artist.toLowerCase()}|${title.toLowerCase()}');
    _sessionVerificationTimer?.cancel();
    _artToken++;
    art = null;
    _validSessionArtworkTrack = '';
    artworkSource = 'None';
    sessionArtworkStatus = 'Rejected manually marked placeholder';
    artworkStatus = 'Known player placeholder rejected';
    artworkLookupState = 'Looking up real album artwork';
    notifyListeners();
    if (artLookupEnabled && title.isNotEmpty) _lookupArt(force: true);
    return true;
  }

  int _imageFingerprint(Uint8List bytes) {
    // FNV-1a over all bytes; no image decoding required.
    var hash = 2166136261;
    for (final value in bytes) {
      hash = ((hash ^ value) * 16777619) & 0xffffffff;
    }
    return hash;
  }

  bool _isSharedSessionArtwork(Uint8List bytes) {
    final hash = _imageFingerprint(bytes);
    final owner = '${artist.trim().toLowerCase()}|${album.trim().toLowerCase()}';
    final owners = _sessionArtOwners.putIfAbsent(hash, () => <String>{});
    owners.add(owner);
    if (owners.length >= 2 &&
        owners.map((x) => x.split('|').first).toSet().length >= 2) {
      _sharedSessionImages.add(hash);
    }
    if (_sessionArtOwners.length > 150) _sessionArtOwners.remove(_sessionArtOwners.keys.first);
    return _markedPlaceholders.contains(hash) || _sharedSessionImages.contains(hash);
  }


  String _albumArtKey(String artistName, String albumName) {
    final a = artistName.trim().toLowerCase();
    final b = albumName.trim().toLowerCase();
    return a.isNotEmpty && b.isNotEmpty ? 'album|$a|$b' : '';
  }

  void _rememberAlbumArt(Uint8List bytes, String albumKey) {
    if (albumKey.isEmpty || bytes.isEmpty) return;
    _albumArtCache[albumKey] = bytes;
    if (_albumArtCache.length > 24) {
      _albumArtCache.remove(_albumArtCache.keys.first);
    }
    // Do not persist unverified media-session images under broad album
    // keys. Old caches could otherwise store a generic player's icon.
    // Strictly verified downloaded covers are cached by artist + song.
  }
  final Map<String, List<LyricLine>?> _lyricsCache = {};
  StreamSubscription? _sub;
  StreamSubscription? _fftSub;

  /// Latest frequency bands from the audio output (96 values, 0..255).
  Uint8List? fft;
  // Monotonic packet number lets effects distinguish a NEW audio frame from
  // a render tick reusing the same FFT values.
  int fftFrame = 0;
  DateTime _realAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// True while the device is giving us real audio data. When it stops
  /// (older/newer Android blocking it, or silence) the screen falls back to
  /// the simulated visualizer.
  bool get realActive =>
      fft != null && DateTime.now().difference(_realAt).inMilliseconds < 1500;

  void start() {
    unawaited(_loadYtMusicSongReleases());
    unawaited(_loadTrackTempos());
    _sub = _events.receiveBroadcastStream().listen(_onEvent, onError: (_) {});
    _fftSub =
        _fftEvents.receiveBroadcastStream().listen(_onFft, onError: (_) {});
    if (visualizerEnabled) startVisualizer();
  }

  final _musicClock = Stopwatch()..start();
  final _localMusic = MusicSync();
  final _phoneMusic = MusicSync();

  MusicSync get _music => isLinkReceiver &&
          _phoneMusic.bpmAt(_musicClock.elapsedMilliseconds) != null
      ? _phoneMusic : _localMusic;
  static const _trackTempoCacheKey = 'vybe_track_tempos_v1';
  static const _trackTempoCacheLimit = 500;
  final _trackTempos = <String, double>{};
  double? _heldBpm;
  bool _remotePlayback = false;

  Future<void> _loadTrackTempos() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = jsonDecode(prefs.getString(_trackTempoCacheKey) ?? '{}');
      if (_disposed || stored is! Map) return;
      for (final entry in stored.entries) {
        final key = entry.key;
        final bpm = entry.value;
        if (key is String && key.isNotEmpty && bpm is num &&
            bpm.isFinite && bpm >= 40 && bpm <= 240) {
          _trackTempos.putIfAbsent(key, () => bpm.toDouble());
        }
      }
      while (_trackTempos.length > _trackTempoCacheLimit) {
        _trackTempos.remove(_trackTempos.keys.first);
      }
      // Startup metadata may have arrived before the async cache read.
      if (active && _heldBpm == null && !isSpotifyAdvertisement) {
        final cached = _remotePlayback ? cachedTrackTempo(_trackTempos, _trackKey) : _trackTempos[_trackKey];
        if (cached != null) {
          _heldBpm = cached;
          notifyListeners();
        }
      }
    } catch (error) {
      debugPrint('VYBE: BPM cache read skipped: $error');
    }
  }

  void _rememberTrackTempo(String key, double bpm) {
    if (key.isEmpty || title.trim().isEmpty || artist.trim().isEmpty ||
        isSpotifyAdvertisement || _trackTempos[key] == bpm) return;
    _trackTempos.remove(key);
    _trackTempos[key] = bpm;
    while (_trackTempos.length > _trackTempoCacheLimit) {
      _trackTempos.remove(_trackTempos.keys.first);
    }
    unawaited(_saveTrackTempos());
  }

  Future<void> _saveTrackTempos() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_trackTempoCacheKey, jsonEncode(_trackTempos));
    } catch (error) {
      debugPrint('VYBE: BPM cache write skipped: $error');
    }
  }
  double? get musicBpm => active && playing
      ? _heldBpm : null;
  double get musicPulse => active && playing
      ? _music.pulseAt(_musicClock.elapsedMilliseconds) : 0.0;
  Map<String, num>? get musicTiming {
    if (!active || !playing || isLinkReceiver) return null;
    final phase = _localMusic.packet(_musicClock.elapsedMilliseconds,
        DateTime.now().millisecondsSinceEpoch);
    // Only share the track-level consensus, never provisional FFT estimates.
    final packet = <String, num>{...?phase}..remove('bpm');
    if (_heldBpm != null) packet['bpm'] = _heldBpm!;
    return packet.isEmpty ? null : packet;
  }

  void _resetMusic() {
    _localMusic.reset();
    _phoneMusic.reset();
    _heldBpm = null;
  }

  void _onFft(dynamic e) {
    if (e is! Uint8List) return;
    fft = e;
    fftFrame++;
    if (active && playing && (!_remotePlayback || isLinkReceiver)) {
      _localMusic.frame(_musicClock.elapsedMilliseconds, e, fftFrame);
      final detected = _localMusic.stableBpm;
      if (detected != null && !isLinkReceiver && _heldBpm == null &&
          !isSpotifyAdvertisement) {
        // MusicSync has already locked from six agreeing correlation votes.
        // Its stable result is frozen until reset. Voting on that same
        // frozen value eight more times only adds seconds of latency.
        var candidate = detected;
        while (candidate < 80) { candidate *= 2; }
        while (candidate > 160) { candidate /= 2; }
        _heldBpm = candidate.roundToDouble();
        _rememberTrackTempo(_trackKey, _heldBpm!);
        // Send the newly locked tempo to Connect immediately rather than
        // waiting for its next two-second metadata heartbeat.
        notifyListeners();
      }
    }
    var sum = 0;
    for (final b in e) {
      sum += b;
    }
    if (sum > 30) _realAt = DateTime.now();
  }

  @override
  void dispose() {
    _disposed = true;
    _resetGenreLookup();
    _sub?.cancel();
    _fftSub?.cancel();
    _netTimer?.cancel();
    _lyricsRetryTimer?.cancel();
    _artClearTimer?.cancel();
    _sessionVerificationTimer?.cancel();
    _artRetryTimer?.cancel();
    _sessionArtRetryTimer?.cancel();
    _idleTimer?.cancel();
    _linkInactiveTimer?.cancel();
    _linkDisconnectTimer?.cancel();
    super.dispose();
  }

  /// Current position, interpolated between updates from the player.
  int get positionMs {
    var p = _posMs;
    if (playing) {
      p += (DateTime.now().difference(_stamp).inMilliseconds * _speed).round();
    }
    if (durationMs > 0 && p > durationMs) p = durationMs;
    return p < 0 ? 0 : p;
  }

  bool _linkReceiverActive = false;

  /// A Link connection must never clear the native music state on a sender.
  /// On receivers, a brief Wi-Fi interruption should retain the last song
  /// instead of switching repeatedly to the empty-state screen.
  void setLinkReceiverActive(bool on, {bool immediate = false}) {
    _linkDisconnectTimer?.cancel();
    _linkDisconnectTimer = null;
    if (on) {
      if (!_linkReceiverActive) {
        _resetGenreLookup();
        _resetMusic();
      }
      _linkReceiverActive = true;
      _linkInactiveTimer?.cancel();
      _linkInactiveTimer = null;
      _idleTimer?.cancel();
      _netTimer?.cancel();
      _artRetryTimer?.cancel();
      _artClearTimer?.cancel();
      return;
    }
    if (!_linkReceiverActive) return; // Sender/disabled: no receiver state to reset.
    void releaseReceiver() {
      _linkDisconnectTimer = null;
      if (!_linkReceiverActive) return;
      _linkReceiverActive = false;
      _resetMusic();
      resetLinkPrefetch();
      _linkInactiveTimer?.cancel();
      _linkInactiveTimer = null;
      _clearAll();
      active = false;
      playing = false;
      notifyListeners();
      // Resume reading the device's own media sessions if one is available.
      _control.invokeMethod<void>('refresh').catchError((_) {});
    }
    if (immediate) {
      releaseReceiver();
    } else {
      _linkDisconnectTimer = Timer(const Duration(seconds: 10), releaseReceiver);
    }
  }

  void applyLinkMetadata({required String titleValue, required String artistValue,
      required String albumValue, required bool isPlaying, required bool isActive,
      required int duration, required int position, String genreValue = '',
      List<String> genreFamilyValues = const [],
      bool? remoteGenreAllAssociated, bool? remoteGenreRotate,
      int? remoteGenreRotationSeconds,
      String remoteGenreStatus = '', bool remoteGenreManual = false, Uint8List? artwork,
      String remoteVideoId = '', bool remoteVideoPlaying = false,
      Object? remoteTiming,
      int remoteVideoPosition = 0}) {
    if (!_linkReceiverActive) return;

    // The sender may briefly report an empty session while Android switches
    // media controllers. Require a sustained inactive report before clearing.
    // Cancel immediately when valid song information resumes.
    if ((!isActive || titleValue.trim().isEmpty) && active && title.isNotEmpty) {
      _linkInactiveTimer ??= Timer(const Duration(seconds: 7), () {
        _linkInactiveTimer = null;
        if (!_linkReceiverActive) return;
        _clearAll();
        active = false;
        playing = false;
        notifyListeners();
      });
      return;
    }
    _linkInactiveTimer?.cancel();
    _linkInactiveTimer = null;
    final key = '$titleValue|$artistValue|$albumValue';
    final changed = key != _trackKey;
    if (changed) {
      _rememberCoverflowPrevious(title, artist, art?.bytes);
      _coverflowToken++;
      _coverflowQueueSignature = '';
      _showCoverflowHistory();
      _catalogReleaseTitle = '';
      _releaseLookupTrack = '';
      _artToken++; _artRetryTimer?.cancel(); _artClearTimer?.cancel();
      _artAttempts = 0; _lookupInFlight = ''; // Retain previous cover until new art arrives.
      _resetLyricsLookup();
      lyrics = null; _lyricsToken++;
    }
    title = titleValue; artist = artistValue; album = albumValue;
    // Never carry a genre to a different track. When the phone switches
    // from Manual to Automatic, clear the old override even if the new
    // automatic lookup has not finished yet. Ordinary metadata refreshes
    // still preserve a verified automatically received genre.
    linkGenreAllAssociated = remoteGenreAllAssociated;
    linkGenreRotate = remoteGenreRotate;
    linkGenreRotationSeconds = remoteGenreRotationSeconds?.clamp(5, 300).toInt();
    final receivedFamilies = GenreFanart.familiesForLabels(
        genreFamilyValues.isEmpty ? [genreValue] : genreFamilyValues);
    if (receivedFamilies.isNotEmpty) {
      _setGenre(receivedFamilies.first, remoteGenreManual
          ? [receivedFamilies.first] : receivedFamilies);
      genreSource = remoteGenreManual ? _linkManualGenreSource : 'VYBE Connect';
    } else if (changed || linkGenreIsManual || GenreFanart.normalize(genre).isEmpty) {
      _setGenre('');
      genreSource = remoteGenreStatus.isEmpty ? '' : 'Phone: $remoteGenreStatus';
    }
    sourceVideoId = RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(remoteVideoId)
        ? remoteVideoId : '';
    linkVideoPlaying = remoteVideoPlaying;
    _linkVideoPositionMs = remoteVideoPosition < 0 ? 0 : remoteVideoPosition;
    _linkVideoStamp = DateTime.now();
    active = isActive; playing = isPlaying;
    if (changed || !active) _resetMusic();
    if (active && _heldBpm == null) _heldBpm = _trackTempos[key];
    if (active && playing) {
      _phoneMusic.receive(remoteTiming, _musicClock.elapsedMilliseconds,
          DateTime.now().millisecondsSinceEpoch);
      final remoteBpm = remoteTiming is Map ? remoteTiming['bpm'] : null;
      // A valid phone lock is authoritative over a previously cached tempo.
      if (remoteBpm is num && remoteBpm.isFinite && remoteBpm >= 40 && remoteBpm <= 240) {
        _heldBpm = remoteBpm.toDouble();
        _rememberTrackTempo(key, _heldBpm!);
      }
    }
    durationMs = duration; _posMs = position; _stamp = DateTime.now();
    _trackKey = key; _albumKey = '${artist.toLowerCase()}|${album.toLowerCase()}';
    if (changed) {
      final prepared = _linkPreparedAlbums.remove(_smartPrefetchKey(artist, title));
      if (prepared != null) {
        art = prepared;
        _albumArtPriorityPending = false;
        artworkSource = 'VYBE Connect Smart Prefetch';
        artworkStatus = 'Prepared cover displayed at track change';
        artworkLookupState = 'Ready before track started';
        artworkFailure = 'None';
        _checkCoverflowRepeatedArtwork();
      } else {
        unawaited(_restoreLinkCachedAlbum(key, _smartPrefetchKey(artist, title)));
      }
    }
    // Actual current-track media/local art can always replace the preview.
    if (artwork != null && (changed || art == null || !listEquals(art!.bytes, artwork))) {
      _setArt(artwork);
    }
    if (changed && _needsLyrics) _fetchLyrics();
    notifyListeners();
    if (changed && _missingAlbumTag) _resolveMissingAlbum(key);
  }

  /// Independent, acknowledged genre delivery. Reject stale packets and
  /// notify every theme, including MVP, only when the value changes.
  bool applyLinkGenre(String track, String value, {bool manual = false,
      List<String> families = const []}) {
    if (_disposed || !_linkReceiverActive || !active || track != _trackKey) return false;
    final received = GenreFanart.familiesForLabels(families.isEmpty ? [value] : families);
    if (received.isEmpty) return false;
    final normalized = manual ? [received.first] : received;
    final source = manual ? _linkManualGenreSource : 'VYBE Connect';
    if (!listEquals(genreFamilies, normalized) || genreSource != source) {
      _setGenre(normalized.first, normalized);
      genreSource = source;
      notifyListeners();
    }
    return true;
  }

  Future<void> _restoreLinkCachedAlbum(String track, String cacheKey) async {
    final token = _artToken;
    final bytes = _artCache[cacheKey] ?? await MediaCache.getArt(cacheKey);
    if (_disposed || !_linkReceiverActive || token != _artToken ||
        track != _trackKey || bytes == null || bytes.isEmpty) return;
    final decoded = await ArtAssets.load(bytes);
    if (_disposed || !_linkReceiverActive || token != _artToken ||
        track != _trackKey || decoded == null || decoded.flat) return;
    art = decoded;
    _albumArtPriorityPending = false;
    artworkSource = 'VYBE Connect saved cover';
    artworkStatus = 'Restored from cache before transfer';
    artworkFailure = 'None';
    artworkLookupState = 'Ready';
    notifyListeners();
    _checkCoverflowRepeatedArtwork();
  }

  void applyLinkArtwork(Uint8List bytes) {
    if (!_linkReceiverActive || bytes.isEmpty) return;
    if (art != null && listEquals(art!.bytes, bytes)) {
      ++_artToken; // Current transfer wins over a pending disk restore.
      final key = _smartPrefetchKey(artist, title);
      if (!identical(_artCache[key], art!.bytes)) {
        _artCache[key] = art!.bytes;
        while (_artCache.length > 12) _artCache.remove(_artCache.keys.first);
        unawaited(MediaCache.putArt(key, art!.bytes));
      }
      artworkSource = 'VYBE Connect current artwork';
      artworkStatus = 'Current artwork confirmed';
      notifyListeners();
      return;
    }
    final key = _smartPrefetchKey(artist, title);
    final track = _trackKey;
    unawaited(_setArt(bytes).then((_) {
      if (_disposed || !_linkReceiverActive || track != _trackKey ||
          art == null || !listEquals(art!.bytes, bytes)) return;
      _artCache[key] = bytes;
      while (_artCache.length > 12) _artCache.remove(_artCache.keys.first);
      unawaited(MediaCache.putArt(key, bytes));
    }));
    notifyListeners();
  }

  void _onEvent(dynamic e) {
    if (_linkReceiverActive) return;
    final m = Map<String, dynamic>.from(e as Map);
    accessGranted = m['access'] == true;
    final nowActive = m['active'] == true;
    // Some players keep their session alive but publish an empty metadata
    // snapshot while switching tracks. Treat that as transient too.
    final missingMetadata = nowActive && active && title.isNotEmpty &&
        ((m['title'] as String?) ?? '').trim().isEmpty;

    if (!accessGranted) {
      _idleTimer?.cancel();
      active = false;
      _clearAll();
      notifyListeners();
      return;
    }

    if (!nowActive || missingMetadata) {
      // A temporary missing session OR an empty metadata callback must
      // not replace a real song with the placeholder.
      // An empty getActiveSessions result is not evidence that the user
      // stopped the music. Keep the last known track while the player
      // replaces its media session; only clear after a sustained absence.
      if (active && title.isNotEmpty) {
        _idleTimer ??= Timer(const Duration(seconds: 7), () {
          _idleTimer = null;
          active = false;
          playing = false;
          _clearAll();
          notifyListeners();
        });
      } else {
        playing = false;
      }
      return;
    }
    _idleTimer?.cancel();
    _idleTimer = null;
    active = true;

    playing = m['playing'] == true;
    // Snapshot the music-side album cover before YouTube Music switches its
    // MediaSession to an artistless Video version of the very same track.
    _rememberYtMusicSongRelease();
    _sessionPlayerPackage = (m['sourcePackage'] as String?) ?? '';
    final incomingVideoId = m['sourceVideoId']?.toString() ?? '';
    sourceVideoId = RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(incomingVideoId)
        ? incomingVideoId : '';
    final rawTitle = (m['title'] as String?) ?? '';
    final rawArtist = (m['artist'] as String?) ?? '';
    final rawAlbum = (m['album'] as String?) ?? '';
    final newDurationMs = (m['duration'] as num?)?.toInt() ?? 0;
    final previousMediaId = _ytmSourceMediaId;
    final incomingMediaId = m['sourceMediaId']?.toString() ?? '';
    final sameRawTrack = _ytmKey(sourceTrackTitle) == _ytmKey(rawTitle) &&
        _ytmKey(sourceTrackArtist) == _ytmKey(rawArtist);
    final sameTrackTransition = sameRawTrack &&
        ((previousMediaId.isNotEmpty && incomingMediaId.isNotEmpty &&
          previousMediaId != incomingMediaId) ||
         (newDurationMs > 0 && durationMs > 0 &&
          (newDurationMs - durationMs).abs() >= 2000));
    sourceTrackTitle = rawTitle;
    sourceTrackArtist = rawArtist;
    _ytmSourceMediaId = incomingMediaId;
    _ytmArtworkKind = m['youtubeArtworkKind']?.toString() ?? 'unknown';
    final pairedMusicRelease = _sessionPlayerPackage == _ytMusicPackage &&
            _ytmArtworkKind != 'releaseCandidate'
        ? _matchYtMusicArtistlessVideo(
            rawTitle, rawArtist, rawAlbum, newDurationMs,
            knownThumbnail: _ytmArtworkKind == 'thumbnail',
            sameTrackTransition: sameTrackTransition)
        : null;
    // Cache restoration may finish after the first video metadata event.
    // Retain only that pending event while waiting, then reprocess once.
    _ytmPendingArtistlessEvent = _sessionPlayerPackage == _ytMusicPackage &&
            pairedMusicRelease == null &&
            (_ytmArtworkKind == 'thumbnail' ||
             _artistLooksLikeVideoUploader(rawArtist, rawTitle)) &&
            !_ytmReleasesLoaded
        ? Map<String, dynamic>.from(m)
        : null;
    _ytmSourceHadArtistField =
        !_artistLooksLikeVideoUploader(rawArtist, rawTitle);
    _ytmMatchedVideoToSongRelease = pairedMusicRelease != null &&
        pairedMusicRelease.artwork.isNotEmpty;
    final sessionMetadata = pairedMusicRelease != null
        ? StreamTrackMetadata(
            title: pairedMusicRelease.title,
            artist: pairedMusicRelease.artist,
            album: pairedMusicRelease.album,
            uploader: '',
            corrected: true,
          )
        : StreamTrackMetadata.resolve(
            title: rawTitle,
            artist: rawArtist,
            album: rawAlbum,
            sourcePackage: _sessionPlayerPackage,
          );
    // Resolve before computing the track key and initiating artwork, lyric,
    // album and VYBE Connect updates so every subsystem shares the same
    // corrected artist/title when an upload-style session is detected.
    final oldTitleForCoverflow = title;
    final oldArtistForCoverflow = artist;
    final oldArtForCoverflow = art?.bytes;
    title = sessionMetadata.title;
    artist = sessionMetadata.artist;
    album = sessionMetadata.album;
    durationMs = (m['duration'] as num?)?.toInt() ?? 0;
    _posMs = (m['position'] as num?)?.toInt() ?? 0;
    _speed = (m['speed'] as num?)?.toDouble() ?? 1.0;
    _stamp = DateTime.now();

    // The song's length often arrives a moment after its title, so it is
    // left out of the key: it must not count as a track change.
    final key = '$title|$artist|$album';
    final changed = key != _trackKey;
    final remote = m['remotePlayback'] == true;
    if (remote != _remotePlayback) _localMusic.reset();
    _remotePlayback = remote;
    if (changed) {
      _resetMusic();
      _heldBpm = _trackTempos[key];
    }
    final suppliedBpm = double.tryParse(m['bpm']?.toString() ?? '');
    if (_heldBpm == null && suppliedBpm != null && suppliedBpm.isFinite &&
        suppliedBpm >= 40 && suppliedBpm <= 240) {
      _heldBpm = suppliedBpm;
      _rememberTrackTempo(key, suppliedBpm);
    }
    if (active && _remotePlayback && !isSpotifyAdvertisement) {
      _heldBpm ??= cachedTrackTempo(_trackTempos, key);
    }
    final suppliedGenre = (m['genre'] as String?) ?? '';
    if (changed) {
      _resetGenreLookup();
      _playerGenreFamilies = GenreFanart.familiesForLabels([suppliedGenre]);
      _setGenre(suppliedGenre, _playerGenreFamilies);
      genreSource = genreFamilies.isNotEmpty ? 'Player tag' : '';
      // Consume an exact, uniquely verified Up Next result immediately,
      // before this track is published to the screen or VYBE Connect.
      if (_genreLookupEnabled) {
        final prepared = _preparedQueueGenres[_queueGenreKey(artist, title)];
        final cached = _genreCache[key];
        if (cached != null) {
          _applyGenreResult(cached, status: 'Cached artist catalog');
          _genreLookupTrack = key;
          _genreLookupFinished = !cached.retryable;
        } else if (prepared != null) {
          _applyGenreResult(prepared);
          _genreLookupTrack = key;
          _genreLookupFinished = !prepared.retryable;
        }
      }
    } else {
      final tags = GenreFanart.familiesForLabels([suppliedGenre]);
      // Metadata notifications repeat the same tag every few seconds.
      // Do not reset a completed Wikidata family set on every notification.
      if (tags.isNotEmpty && !listEquals(tags, _playerGenreFamilies)) {
        _playerGenreFamilies = tags;
        _resetGenreLookup();
        _setGenre(tags.first, tags);
        genreSource = 'Player tag';
        final cached = _genreCache[key];
        if (cached != null) _applyGenreResult(cached, status: 'Cached artist catalog');
      }
    }
    final albumKey = '${artist.toLowerCase()}|${album.toLowerCase()}';
    final cacheAlbumKey = _albumArtKey(artist, album);
    final albumChanged = albumKey != _albumKey;

    if (changed) {
      _rememberCoverflowPrevious(
          oldTitleForCoverflow, oldArtistForCoverflow, oldArtForCoverflow);
      _coverflowToken++;
      _coverflowQueueSignature = '';
      _showCoverflowHistory();
      _catalogReleaseTitle = '';
      _releaseLookupTrack = '';
      _artToken++; // Invalidate lookups and decoding from the previous song.
      _validSessionArtworkTrack = '';
      _artRetryTimer?.cancel();
      _sessionVerificationTimer?.cancel();
      _sessionArtRetryTimer?.cancel();
      _sessionArtRetries = 0;
      _artAttempts = 0;
      _lookupInFlight = '';
      _localArtLookupTrack = '';
      _albumArtPriorityPending = artLookupEnabled && title.isNotEmpty;
      _needsArt = false;
      sessionArtworkStatus = 'Awaiting artwork for new track';
      artworkSource = 'None';
      artworkFailure = 'None';
      artworkLookupState = 'Idle';
      _artClearTimer?.cancel();
      // Keep outgoing cover until new artwork arrives, avoiding standby flashes.
      // Restore an already decoded cover from another track on this album.
      if (art == null && cacheAlbumKey.isNotEmpty) {
        final cached = _albumArtCache[cacheAlbumKey];
        if (cached != null) {
          artworkSource = 'Album memory cache';
          _setArt(cached);
        }
      }
    }

    // If Song mode supplied a real release cover, a matching artistless
    // Video mode thumbnail must not replace that cover. This only applies to
    // a verified Song -> Video pairing; unrelated tracks still use their
    // own live MediaSession artwork.
    final artBytes = pairedMusicRelease?.artwork ?? m['art'];
    if (pairedMusicRelease != null) {
      debugPrint('VYBE Music Video: restored original song metadata and '
          'album art for ' + pairedMusicRelease.artist + ' — ' +
          pairedMusicRelease.title);
    }
    if (artBytes is Uint8List && artBytes.isNotEmpty) {
      _latestSessionArtwork = artBytes;
      if (!_placeholderHashesLoaded) {
        unawaited(_loadPlaceholderHashes().then((_) {
          if (_disposed || _trackKey != key ||
              !_markedPlaceholders.contains(_imageFingerprint(artBytes))) return;
          // Only remove this exact player image, never a verified catalog
          // cover which might have been loaded while preferences were read.
          if (art != null && listEquals(art!.bytes, artBytes)) {
            _artToken++;
            art = null;
            artworkSource = 'None';
            _albumArtCache.remove(cacheAlbumKey);
            sessionArtworkStatus = 'Rejected saved player placeholder';
            notifyListeners();
            if (artLookupEnabled) unawaited(_lookupLocalFirst());
          }
        }));
      }
    } else if (changed) {
      _latestSessionArtwork = null;
    }
    // Manual placeholder marks apply to every metadata event, not only the
    // first callback. Legitimate compilation/shared covers stay usable.
    final rejectedSessionImage = artBytes is Uint8List &&
        artBytes.isNotEmpty &&
        (_automaticPlaceholderHashes.contains(_imageFingerprint(artBytes)) ||
            (_placeholderHashesLoaded &&
                _markedPlaceholders.contains(_imageFingerprint(artBytes))));
    if (artBytes is Uint8List && artBytes.isNotEmpty &&
        !rejectedSessionImage) {
      // The active player's official cover ALWAYS wins over a previously
      // looked-up recording or compilation cover. A MusicBrainz match does
      // not prove it belongs to the same commercial release.
      sessionArtworkStatus = 'Received ${artBytes.length} bytes';
      artworkSource = 'Android media session';
      artworkStatus = 'Android media session artwork';
      _artClearTimer?.cancel();
      _sessionArtRetryTimer?.cancel();
      _needsArt = false;
      if (art == null || !listEquals(art!.bytes, artBytes)) {
        _setArt(artBytes, fromMediaSession: true);
      } else {
        // If the source image is the SAME as a previously displayed one,
        // the player still confirms it as authoritative for this track.
        _validSessionArtworkTrack = key;
      }
      // A valid media-session cover is authoritative, including YouTube Music.
      // Never replace it through an automatic catalog search. The explicit
      // placeholder rejection and missing-cover paths still search normally.
      _sessionVerificationTimer?.cancel();
    } else if (rejectedSessionImage) {
      sessionArtworkStatus = 'Known player placeholder rejected';
      final currentIsRejected = art != null &&
          artBytes is Uint8List && listEquals(art!.bytes, artBytes);
      if (changed || currentIsRejected) {
        _artToken++;
        art = null;
        _validSessionArtworkTrack = '';
        artworkSource = 'None';
        _albumArtCache.remove(cacheAlbumKey);
        // Start local/catalog lookup after _trackKey has been updated.
        // Starting here captures the old track and discards the result.
      }
    } else if (changed && art != null) {
      sessionArtworkStatus = 'Missing (no bytes in media session)';
      // Keep showing the current cover. Within the same album it stays for
      // good. If the album changed and no new cover shows up in a few
      // seconds, drop it so the placeholder (or an online lookup) takes over.
      if (albumChanged || album.isEmpty) {
        _needsArt = true;
        _artClearTimer?.cancel();
        _artClearTimer = Timer(const Duration(seconds: 3), () {
          if (!_needsArt) return;
          // Don't cancel a cover download that started for this new track
          // merely because the old cover's three-second grace period ended.
          final onlineLookupActive = _lookupInFlight.isNotEmpty;
          if (!onlineLookupActive) _artToken++;
          art = null;
          notifyListeners();
          if (!onlineLookupActive && artLookupEnabled && title.isNotEmpty) {
            unawaited(_lookupArt());
          }
        });
      }
    }
    if ((artBytes is! Uint8List || artBytes.isEmpty) && changed) {
      sessionArtworkStatus = 'Missing (no bytes in media session)';
    }
    _trackKey = key;
    // A prepared, already decoded cover is ready immediately when the
    // music app omits artwork. This never substitutes a catalog cover for
    // real media-session art supplied by Spotify/YouTube Music/etc.
    if (changed &&
        ((artBytes is! Uint8List || artBytes.isEmpty) ||
         rejectedSessionImage)) {
      final prepared = _smartPrefetchedAlbums[_smartPrefetchKey(artist, title)];
      if (prepared != null) {
        _artToken++;
        art = prepared;
        _albumArtPriorityPending = false;
        _needsArt = false;
        _artClearTimer?.cancel();
        _sessionArtRetryTimer?.cancel();
        artworkSource = 'Smart Prefetch (exact artist and song)';
        artworkStatus = 'Prepared album cover displayed immediately';
        artworkLookupState = 'Ready before track started';
        artworkFailure = 'None';
        _checkCoverflowRepeatedArtwork();
      }
    }
    // If the new track's verified session art is the SAME image, _setArt()
    // is correctly skipped. That must still release the "artwork pending"
    // gate and rerun deduplication. Same-album playback with no fresh
    // image also legitimately reuses the already displayed cover.
    if (changed && art != null &&
        ((artBytes is Uint8List && artBytes.isNotEmpty &&
            !rejectedSessionImage && listEquals(art!.bytes, artBytes)) ||
         (!albumChanged && oldArtistForCoverflow == artist &&
             (artBytes is! Uint8List || artBytes.isEmpty)))) {
      _albumArtPriorityPending = false;
    }
    if (m.containsKey('queueItems')) {
      _applyNativeCoverflowQueue(m['queueItems']);
    }
    if (changed && !_albumArtPriorityPending) {
      _checkCoverflowRepeatedArtwork();
    }
    _albumKey = albumKey;
    if (changed && artLookupEnabled && title.isNotEmpty &&
        (art == null || _needsArt) &&
        ((artBytes is! Uint8List || artBytes.isEmpty) ||
         rejectedSessionImage)) {
      // Do not wait for the old 700-ms network timer before even reading
      // the cover cache/local index. Artist assets are secondary.
      unawaited(_lookupLocalFirst());
    }
    if ((artBytes is! Uint8List || artBytes.isEmpty) && title.isNotEmpty)
      _scheduleSessionArtRetry();

    if (changed) {
      _resetLyricsLookup();
      lyrics = null;
      _lyricsToken++;
      // Wait a moment: players often update the metadata twice in a row.
      _netTimer?.cancel();
      _netTimer = Timer(const Duration(milliseconds: 700), _runNetwork);
    }
    // Resolve independently of widget notifications or the visible theme.
    if (_genreLookupEnabled) unawaited(resolveGenre());
    notifyListeners();
  }

  // Re-query the Android media session when the player publishes metadata
  // before its artwork. A refresh re-reads the existing session without
  // restarting the music player or changing the track.
  void _scheduleSessionArtRetry() {
    if (_sessionArtRetryTimer != null || _sessionArtRetries >= 6 ||
        _linkReceiverActive) return;
    final track = _trackKey;
    final delays = <int>[1, 2, 3, 5, 8, 12];
    final delay = delays[_sessionArtRetries++];
    _sessionArtRetryTimer = Timer(Duration(seconds: delay), () {
      _sessionArtRetryTimer = null;
      if (_trackKey != track || art != null || !active) return;
      _control.invokeMethod<void>('recheckArtwork').catchError((_) {});
      _scheduleSessionArtRetry();
    });
  }

  void _clearAll() {
    _resetMusic();
    sourceTrackTitle = '';
    sourceTrackArtist = '';
    sourceVideoId = '';
    linkVideoPlaying = false;
    _linkVideoPositionMs = 0;
    _ytmArtworkKind = 'unknown';
    _ytmSourceMediaId = '';
    _ytmMatchedVideoToSongRelease = false;
    title = '';
    artist = '';
    album = '';
    _playerGenreFamilies = const []; _setGenre(''); genreSource = ''; _resetGenreLookup();
    _catalogReleaseTitle = '';
    _releaseLookupTrack = '';
    durationMs = 0;
    _trackKey = '';
    _albumKey = '';
    _needsArt = false;
    _albumArtPriorityPending = false;
    _localArtLookupTrack = '';
    _latestSessionArtwork = null;
    _artClearTimer?.cancel();
    _sessionVerificationTimer?.cancel();
    _artRetryTimer?.cancel();
    _sessionArtRetryTimer?.cancel();
    _sessionArtRetries = 0;
    _artAttempts = 0;
    _lookupInFlight = '';
    _artToken++;
    art = null;
    _resetLyricsLookup();
    lyrics = null;
    _lyricsToken++;
    _coverflowToken++;
    _coverflowRepeatCheckSerial++;
    _coverflowQueueSignature = '';
    _coverflowCandidates = <CoverflowCover>[];
    coverflowCovers = <CoverflowCover>[];
    _coverflowSamples.clear();
    coverflowRevision++;
  }

  Future<void> _findSongCoverUpgrade(String expectedTrack) async {
    if (!artLookupEnabled || _linkReceiverActive || expectedTrack != _trackKey ||
        (_validSessionArtworkTrack == expectedTrack && art != null) ||
        title.trim().isEmpty || artist.trim().isEmpty) return;
    final requestedTitle = title;
    final requestedArtist = artist;
    // Only invoked when a provisional original-song remix fallback is being
    // checked for newly available exact-remix art. Genuine player-provided
    // artwork must not enter this upgrade path automatically.
    final songKey = '${requestedArtist.trim().toLowerCase()}|${requestedTitle.trim().toLowerCase()}';
    Uint8List? bytes = _artCache[songKey];
    bytes ??= await MediaCache.getArt(songKey);
    bytes ??= await fetchSongSpecificArtwork(requestedTitle, requestedArtist);
    if (bytes == null || expectedTrack != _trackKey ||
        (_validSessionArtworkTrack == expectedTrack && art != null)) return;
    final decoded = await ArtAssets.load(bytes);
    if (decoded == null || decoded.flat || expectedTrack != _trackKey ||
        (_validSessionArtworkTrack == expectedTrack && art != null)) return;
    final current = art;
    if (current != null && listEquals(current.bytes, bytes)) return;
    ++_artToken;
    art = decoded;
    artworkSource = 'Exact song catalog match';
    artworkStatus = 'Song-specific cover found';
    artworkLookupState = 'Exact artist and song match';
    artworkFailure = 'None';
    // A compilation's album tag is shared by unrelated songs. Do not cache
    // this song-specific cover under that album name, or it can leak to
    // another track in the compilation.
    _artCache['${artist.trim().toLowerCase()}|${title.trim().toLowerCase()}'] = bytes;
    _originalFallbackArtCache.remove(songKey);
    MediaCache.putArt('${artist.trim().toLowerCase()}|${title.trim().toLowerCase()}', bytes);
    notifyListeners();
  }

  void _runNetwork() {
    if (title.isEmpty || _linkReceiverActive) return;
    if (artLookupEnabled && art == null) _lookupLocalFirst();
    if (artLookupEnabled && _missingAlbumTag) _resolveMissingAlbum(_trackKey);
    // The sender must resolve lyrics for the receiver even if this phone
    // uses a non-lyric theme or has its own lyric display turned off.
    if (_needsLyrics) _fetchLyrics();
  }

  Future<void> _verifySessionArtwork() async {
    final token = _artToken;
    final track = _trackKey;
    final local = await LocalArtwork.instance.albumArt(artist, album);
    if (token != _artToken || track != _trackKey) return;
    if (local != null && local.isNotEmpty) {
      artworkSource = 'Verified local album artwork';
      _setArt(local);
      return;
    }
    // Force a catalog query, bypassing potentially contaminated old caches.
    // Retain the session image if no verified replacement is found.
    _lookupArt(force: true, verifySession: true);
  }

  Future<void> _lookupLocalFirst() async {
    final token = _artToken;
    final track = _trackKey;
    if (track.isEmpty || _localArtLookupTrack == track) return;
    _localArtLookupTrack = track;
    try {
      // Read the fast in-memory/disk cache and begin verified network lookup
      // concurrently with checking the local music index. Do not make a
      // potentially slow SAF read block all album-art requests.
      unawaited(_lookupArt());
      final bytes = await LocalArtwork.instance.albumArt(artist, album);
      if (token != _artToken || track != _trackKey ||
          (art != null && !_needsArt)) return;
      if (bytes != null && bytes.isNotEmpty) {
        artworkSource = 'Local artwork index';
        artworkStatus = 'Matched local album artwork';
        unawaited(_setArt(bytes));
        notifyListeners();
      }
      // No additional network request here: the concurrent one is already
      // in flight and guarded against duplicate requests.
    } finally {
      if (_localArtLookupTrack == track) _localArtLookupTrack = '';
    }
  }

  Future<void> _lookupArt({bool force = false, bool verifySession = false}) async {
    if (_linkReceiverActive || !artLookupEnabled || title.trim().isEmpty ||
        (!force && _validSessionArtworkTrack == _trackKey && art != null)) return;
    final token = _artToken;
    final track = _trackKey;
    final k = '${artist.trim().toLowerCase()}|${title.trim().toLowerCase()}';
    if (_lookupInFlight == k && !force) return;
    if (force) {
      _artRetryTimer?.cancel();
      _artAttempts = 0;
    }
    // _runNetwork can be called repeatedly for one track; do not let it
    // bypass the retry budget after the scheduled attempts are exhausted.
    if (_artAttempts >= 4) return;
    _lookupInFlight = k;
    _artAttempts++;
    try {
      final albumCacheKey = _albumArtKey(artist, album);
      final fallbackCacheKey = 'original_fallback|$k';
      Uint8List? bytes = force ? null : _artCache[k];
      bytes ??= force || albumCacheKey.isEmpty ? null : _albumArtCache[albumCacheKey];
      bytes ??= force ? null : await MediaCache.getArt(k);
      bool originalFallback = false;
      String originalRelease = '';
      if (bytes == null && !force && hasRemixArtworkFallback(title)) {
        bytes = _originalFallbackArtCache[k] ??
            await MediaCache.getArt(fallbackCacheKey);
        originalFallback = bytes != null;
      }
      if (bytes != null) artworkSource = originalFallback
          ? 'Original song cover (remix fallback, cached)'
          : 'Memory or disk cache';
      if (bytes == null) {
        artworkStatus = 'Searching online catalogs';
        artworkLookupState = 'Searching MusicBrainz / Cover Art Archive / Fanart.tv';
        notifyListeners();
        final lookup = await fetchArtworkWithMatch(title, artist, album: album);
        bytes = lookup?.bytes;
        originalFallback = lookup?.originalSongFallback ?? false;
        originalRelease = lookup?.releaseTitle ?? '';
        if (bytes != null) {
          artworkSource = originalFallback
              ? 'Original song cover (remix fallback)'
              : 'Online catalog (Cover Art Archive or Fanart.tv)';
        }
      }
      if (token != _artToken || track != _trackKey ||
          (!force && _validSessionArtworkTrack == track && art != null)) return;
      if (bytes != null) {
        final decoded = await ArtAssets.load(bytes);
        if (token != _artToken || track != _trackKey ||
            (!force && _validSessionArtworkTrack == track && art != null)) return;
        if (decoded != null && !decoded.flat) {
          if (originalFallback) {
            _originalFallbackArtCache[k] = bytes;
            unawaited(MediaCache.putArt(fallbackCacheKey, bytes));
          } else {
            _artCache[k] = bytes;
            _originalFallbackArtCache.remove(k);
            _rememberAlbumArt(bytes, albumCacheKey);
            unawaited(MediaCache.putArt(k, bytes));
          }
          if (_artCache.length > 12) _artCache.remove(_artCache.keys.first);
          if (_originalFallbackArtCache.length > 12) {
            _originalFallbackArtCache.remove(_originalFallbackArtCache.keys.first);
          }
          art = decoded;
          _albumArtPriorityPending = false;
          artworkStatus = originalFallback
              ? 'Using original song cover until exact remix art is available'
              : (verifySession
                  ? 'Media-session cover verified/replaced by online catalog'
                  : 'Artwork restored from cache or online catalog');
          artworkLookupState = originalFallback
              ? 'Original song fallback (not an exact remix match)${originalRelease.isEmpty ? "" : ": $originalRelease"}'
              : 'Found and decoded';
          artworkFailure = 'None';
          _needsArt = false;
          _artClearTimer?.cancel();
          _artRetryTimer?.cancel();
          if (originalFallback) {
            _sessionVerificationTimer?.cancel();
            _sessionVerificationTimer = Timer(const Duration(seconds: 3), () {
              if (_trackKey == track) unawaited(_findSongCoverUpgrade(track));
            });
          }
          notifyListeners();
          return;
        }
      }
    } catch (error) {
      artworkFailure = 'Lookup exception: $error';
      artworkLookupState = 'Failed';
      // A temporary network/decoder failure must not permanently suppress retries.
      debugPrint('VYBE artwork lookup failed for $k: $error');
    } finally {
      if (_lookupInFlight == k) _lookupInFlight = '';
    }
    if (token == _artToken && track == _trackKey) {
      // A cover wasn't delivered on the first attempt. Release the
      // artist artwork queue while normal album-art retries continue.
      _albumArtPriorityPending = false;
      if (art != null) notifyListeners();
    }
    if (token == _artToken && track == _trackKey && art == null) {
      artworkStatus = _artAttempts < 4
          ? 'Artwork not found; retry ${_artAttempts}/4'
          : 'Artwork not found; automatic retries exhausted (4/4)';
      // Distinguish a missing artist/recording match from a linked release
      // with no downloadable cover, as well as transient catalog failures.
      artworkLookupState =
          '$latestArtworkCatalogDiagnostic (attempt $_artAttempts/4)';
      if (artworkFailure == 'None') {
        artworkFailure = latestArtworkCatalogDiagnostic;
      }
      notifyListeners();
    }
    if (token == _artToken && track == _trackKey && art == null && _artAttempts < 4) {
      // Never cache a failed lookup. Retry while the same track remains active.
        _artRetryTimer?.cancel();
        _artRetryTimer = Timer(Duration(seconds: 12 * _artAttempts), () {
          if (_trackKey == track && art == null) _lookupArt();
        });
    }
  }

  /// User-requested artwork refresh; bypasses cached artwork and retries online.
  void refreshArtwork() {
    if (title.isEmpty || !artLookupEnabled) return;
    _artToken++;
    _lookupInFlight = '';
    _lookupArt(force: true);
  }

  void _resetLyricsLookup() {
    _lyricsRetryTimer?.cancel();
    _lyricsRetryTimer = null;
    _lyricsRetryAttempts = 0;
  }

  Future<void> _fetchLyrics() async {
    final token = ++_lyricsToken;
    final track = _trackKey;
    _lyricsRetryTimer?.cancel();
    _lyricsRetryTimer = null;
    final k = '${artist.toLowerCase()}|${title.toLowerCase()}';
    List<LyricLine>? found;
    if (_lyricsCache.containsKey(k)) {
      found = _lyricsCache[k];
    } else {
      found = await MediaCache.getLyrics(k);
      found ??= await fetchSyncedLyrics(title, artist, durationMs);
      if (found != null) {
        _lyricsCache[k] = found;
        MediaCache.putLyrics(k, found);
      }
      if (_lyricsCache.length > 12) _lyricsCache.remove(_lyricsCache.keys.first);
    }
    if (token != _lyricsToken || track != _trackKey || !_needsLyrics) return;
    lyrics = found;
    notifyListeners();
    // A temporary network failure must not leave lyrics blank for the entire
    // song. Retry the same track twice, without retaining negative cache hits.
    if (found == null && active && _lyricsRetryAttempts < 2) {
      final seconds = _lyricsRetryAttempts++ == 0 ? 8 : 25;
      _lyricsRetryTimer = Timer(Duration(seconds: seconds), () {
        _lyricsRetryTimer = null;
        if (_needsLyrics && active && _trackKey == track && lyrics == null) {
          _fetchLyrics();
        }
      });
    }
  }

  /// Index of the lyric line being sung at [ms], or -1 before the first.
  int lyricIndexAt(int ms) {
    final l = lyrics;
    if (l == null || l.isEmpty) return -1;
    var lo = 0, hi = l.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (l[mid].ms <= ms) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }

  /// The paired sender needs timed lyrics regardless of its own displayed
  /// theme. On the head unit, received lines can still be displayed according
  /// to the user's lyrics preference.
  void setLinkLyricsSourceEnabled(bool on) {
    if (_sendLyricsOverLink == on) return;
    _sendLyricsOverLink = on;
    if (on && title.isNotEmpty && (lyrics == null || lyrics!.isEmpty)) {
      _resetLyricsLookup();
      _fetchLyrics();
    } else if (!on && !lyricsEnabled) {
      _resetLyricsLookup();
      _lyricsToken++;
      lyrics = null;
      notifyListeners();
    }
  }

  /// Apply a full ordered set of synchronized lyric lines from the verified
  /// phone. Ignore delayed packets from a prior song and prevent an in-flight
  /// local LRCLIB lookup from replacing the phone's version afterward.
  void applyLinkLyrics(String track, List<LyricLine> lines) {
    if (!_linkReceiverActive || track != _trackKey || lines.isEmpty) return;
    _resetLyricsLookup();
    _lyricsToken++;
    lyrics = List<LyricLine>.unmodifiable(lines);
    final cacheKey = '${artist.toLowerCase()}|${title.toLowerCase()}';
    _lyricsCache[cacheKey] = lyrics;
    if (_lyricsCache.length > 12) _lyricsCache.remove(_lyricsCache.keys.first);
    notifyListeners();
  }

  void setLyricsEnabled(bool on) {
    if (lyricsEnabled == on) return;
    lyricsEnabled = on;
    if (on) {
      _resetLyricsLookup();
      // A receiver may already have the synchronized lines from the phone.
      // Don't start a redundant lookup or replace those lines.
      if (title.isNotEmpty && (lyrics == null || lyrics!.isEmpty)) _fetchLyrics();
      notifyListeners();
    } else if (!_sendLyricsOverLink) {
      _resetLyricsLookup();
      lyrics = null;
      _lyricsToken++;
      notifyListeners();
    } else {
      // Keep fetching for the head unit but honor the phone's display toggle.
      notifyListeners();
    }
  }

  void setArtLookup(bool on) {
    artLookupEnabled = on;
    if (on && title.isNotEmpty && art == null) _lookupArt();
  }

  Future<void> _setArt(Uint8List bytes,
      {bool fromMediaSession = false}) async {
    final token = ++_artToken;
    final albumCacheKey = _albumArtKey(artist, album);
    final incomingFromMusicolet = fromMediaSession &&
        _sessionPlayerPackage == 'in.krosbits.musicolet';
    if (incomingFromMusicolet) {
      final hash = _imageFingerprint(bytes);
      final isPlaceholder = _automaticPlaceholderHashes.contains(hash) ||
          await MusicoletPlaceholder.matches(bytes);
      if (token != _artToken) return;
      if (isPlaceholder) {
        _automaticPlaceholderHashes.add(hash);
        // No generic player logo enters album memory or appears as artwork.
        _albumArtCache.remove(albumCacheKey);
        art = null;
        artworkSource = 'None';
        sessionArtworkStatus = 'Musicolet branded placeholder rejected';
        artworkStatus = 'Showing VYBE placeholder until a real cover is found';
        artworkLookupState = 'Looking up local and catalog artwork';
        artworkFailure = 'None';
        notifyListeners();
        if (artLookupEnabled && title.isNotEmpty) {
          unawaited(_lookupLocalFirst());
        }
        return;
      }
    }
    final loaded = await ArtAssets.load(bytes);
    if (token != _artToken) return;
    // Generic music-player placeholders are not usable album artwork.
    art = (loaded != null && !loaded.flat) ? loaded : null;
    if (art == null) {
      // Keep a previously verified cover only when new media-session bytes
      // cannot be decoded at all.
      final previousAlbumCover = _albumArtCache[albumCacheKey];
      if (previousAlbumCover != null && !listEquals(previousAlbumCover, bytes)) {
        final restored = await ArtAssets.load(previousAlbumCover);
        if (token != _artToken) return;
        if (restored != null && !restored.flat) {
          art = restored;
          artworkSource = 'Album memory cache';
          artworkLookupState = 'Restored valid album cover';
        }
      }
      if (art == null) {
        artworkFailure = loaded == null
            ? 'Media-session image could not be decoded'
            : 'Media-session image unavailable';
        if (artworkSource == 'Android media session') {
          sessionArtworkStatus = 'Received but unusable';
        }
      }
    } else {
      artworkFailure = 'None';
      artworkLookupState = 'Artwork displayed';
    }
    // Keep usable media-session covers available while offline.
    if (art != null) {
      _albumArtPriorityPending = false;
      _rememberAlbumArt(bytes, albumCacheKey);
    }
    if (fromMediaSession && loaded != null && !loaded.flat && art != null) {
      // A simultaneous background lookup may have changed the diagnostic
      // source string while decoding. Keep origin explicit and authoritative.
      _validSessionArtworkTrack = '$title|$artist|$album';
      artworkSource = _ytmMatchedVideoToSongRelease
          ? 'YouTube Music original song album cover'
          : 'Android media session';
      artworkStatus = _ytmMatchedVideoToSongRelease
          ? 'Paired original song cover for matching music video'
          : 'Android media session artwork';
      _rememberYtMusicSongRelease();
    }
    if (art == null && artLookupEnabled && title.isNotEmpty) {
      // Avoid blocking the media-session event while lookup runs.
      _netTimer?.cancel();
      _netTimer = Timer(const Duration(milliseconds: 700), _runNetwork);
    }
    _needsArt = false;
    _artClearTimer?.cancel();
    notifyListeners();
    _checkCoverflowRepeatedArtwork();
  }

  bool Function(String method, dynamic args)? linkTransport;
  Future<void> _transport(String method, [dynamic args]) async {
    if (_linkReceiverActive) {
      // Never fall through to the head unit's local Bluetooth/media session.
      final remoteMethod = method == 'playPause' ? (playing ? 'pause' : 'play') : method;
      linkTransport?.call(remoteMethod, args);
      return;
    }
    await _call(method, args);
  }
  Future<void> applyRemoteTransport(String method, dynamic args) async {
    if (_linkReceiverActive) return;
    if (method == 'play' || method == 'pause' || method == 'playPause') {
      final desired = method == 'playPause' ? (playing ? 'pause' : 'play') : method;
      final result = await _control.invokeMethod<dynamic>('linkPlaybackState', {
        'action': desired,
        'sourcePackage': _sessionPlayerPackage,
        'title': sourceTrackTitle,
        'artist': sourceTrackArtist,
      });
      debugPrint('VYBE Connect $desired: $result');
      return;
    }
    if (const ['next','previous','seekTo'].contains(method)) {
      await _control.invokeMethod('refreshTransportController');
      await _call(method, args);
    }
  }
  Future<void> requestLinkAutoLaunch() => _call('requestLinkAutoLaunch');
  Future<void> playPause() => _transport('playPause');
  Future<void> next() => _transport('next');
  Future<void> previous() => _transport('previous');
  Future<void> refresh() async {
    await _call('refresh');
    if (visualizerEnabled) await _call('startVisualizer');
  }

  void setVisualizer(bool on) {
    visualizerEnabled = on;
    _call(on ? 'startVisualizer' : 'stopVisualizer');
  }

  Future<void> seekTo(int ms) => _transport('seekTo', ms);
  /// Returns 'ok', or a short message explaining why it could not open.
  Future<String?> openPlayer() async {
    try {
      return await _control.invokeMethod<String>('openPlayer');
    } catch (_) {
      return 'Could not open the player';
    }
  }
  Future<void> openOverlaySettings() => _call('openOverlaySettings');

  /// Tells the Kotlin side when it may open VYBE by itself.
  void setLaunchSettings({
    required bool boot,
    required bool music,
    required int graceSec,
    required bool allowVideo,
    required bool allowNav,
    required bool avoidNav,
    required String navPkg,
  }) {
    final key =
        '$boot|$music|$graceSec|$allowVideo|$allowNav|$avoidNav|$navPkg';
    if (key == _sentLaunch) return;
    _control.invokeMethod('setLaunchSettings', {
      'boot': boot,
      'music': music,
      'graceSec': graceSec,
      'allowVideo': allowVideo,
      'allowNav': allowNav,
      'avoidNav': avoidNav,
      'navPkg': navPkg,
    }).then((_) {
      _sentLaunch = key; // Only suppress repeats after native acknowledgement.
    }).catchError((Object e) {
      _sentLaunch = ''; // Permit retry on the next settings notification.
      debugPrint('VYBE native launch settings failed: $e');
    });
  }

  Future<void> startVisualizer() => _call('startVisualizer');
  Future<void> openAccessSettings() => _call('openAccessSettings');

  Future<void> _call(String method, [dynamic args]) async {
    try {
      await _control.invokeMethod(method, args);
    } catch (_) {}
  }
}
