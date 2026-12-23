import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'native_preferences.dart';
import 'now_playing_model.dart';
import 'genre_fanart.dart';
import 'lyrics.dart';
import 'coverflow_queue.dart';
import 'vybe_link_discovery.dart';
import 'vybe_direct_recovery.dart';
import 'local_artwork.dart';
import 'vybe_link_artist_art_cache.dart';
import 'artist_image_validation.dart';

// Encode large future-art messages off the Flutter UI isolate.
String _encodePreparedArtwork(Map<String, Object> message) {
  final bytes = message['art'] as Uint8List;
  return jsonEncode({...message, 'art': base64Encode(bytes)});
}

/// Local-network beta. Pair a receiver once, then rediscover its IP across
/// sessions. A reachable IP network is still required (LAN, Wi-Fi Direct or
/// USB tethering); this code does not establish that underlying network.
class VybeLink extends ChangeNotifier {
  VybeLink._();
  static final VybeLink instance = VybeLink._();
  static const port = 38927;
  String localDeviceId = '';
  String pairedReceiverId = '';
  List<LinkReceiver> receivers = [];
  bool searchingReceivers = false;
  String discoveryStatus = 'Not checked';
  LinkDiscoveryResponder? _responder;
  bool _startingResponder = false;
  int _lastResponderAttemptMs = 0;
  Timer? _helloTimer;
  int _lastMetadataSentAt = 0;
  String _lastMetadataState = '';
  Socket? _genreDeliverySocket;
  String _genreDeliveryTrack = '';
  String _genreDeliveryValue = '';
  String _genreDeliveryFamilies = '';
  bool _genreDeliveryManual = false;
  String _manualGenreSelection = '';
  bool _genreAllAssociated = true;
  bool _genreRotate = true;
  int _genreRotationSeconds = 10;
  bool _genreAcknowledged = false;
  int _genreSentAt = 0;
  String genreTransferStatus = 'No genre transferred';
  bool enabled = false;
  String role = 'sender';
  String deviceType = 'phone';
  // No background pairing before a real receiver handshake has succeeded.
  bool autoConnect = false;
  bool _autoPreferenceExplicit = false;
  String receiverAddress = '';
  String status = 'Disabled';
  String localAddresses = '';
  // USB tethering is an ordinary point-to-point IPv4 LAN. Prefer it for
  // stability when detected; Wi-Fi Direct and shared Wi-Fi remain fallback.
  static const MethodChannel _wired = MethodChannel('vybe/wired');
  // USB tether mode disabled while VYBE prioritizes Wi-Fi Direct.
  bool preferWired = false;
  bool wiredAvailable = false;
  String wiredStatus = 'No USB tethering network detected';
  String activeTransport = 'Disconnected';

  // Android-wide Bluetooth audio source integration. No OEM package names
  // are hardcoded. The user selects a media session discovered on the head
  // unit; Android decides whether that session can start Bluetooth playback.
  static const MethodChannel _bluetoothAudio =
      MethodChannel('vybe/bluetooth_audio');
  String bluetoothSourcePackage = '';
  bool bluetoothAutoResume = false;
  List<Map<String, dynamic>> bluetoothSources = <Map<String, dynamic>>[];
  String bluetoothSourceStatus = 'Not checked';
  String bluetoothDeviceDiagnostics = '';
  bool bluetoothSessionAccess = false;
  bool _bluetoothRequestBusy = false;
  bool _remoteWasPlaying = false;
  int _lastBluetoothAutoMs = 0;

  List<String> _wiredAddresses = <String>[];
  String _savedWiredReceiverIp = '';
  bool _tcpConnectedViaWired = false;
  bool _wiredRefreshing = false;
  bool _wiredUpgradeBusy = false;
  int _lastWiredUpgradeMs = 0;
  int _wiredWatchdogTicks = 0;
  ServerSocket? _server;
  Socket? _socket;
  StreamSubscription? _socketSub;
  Timer? _retry;
  Timer? _connectionWatchdog;
  Timer? _heartbeat;
  final _peerHeartbeat = LinkHeartbeat();
  int _lastWatchdogTick = 0;
  String _localCoverTrack = '';
  bool _localCoverAvailable = false;
  bool _connecting = false;
  bool _connectPending = false;
  bool _initialized = false;
  Timer? _sendTimer;
  NowPlayingModel? _model;
  bool sendPlaybackControl(String method, dynamic args) {
    final socket = _socket;
    if (!enabled || role != 'receiver' || socket == null ||
        _model?.isLinkReceiver != true ||
        !const ['play','pause','playPause','next','previous','seekTo'].contains(method)) return false;
    try {
      socket.writeln(jsonEncode({'v': 2, 'kind': 'playback_control', 'method': method, 'args': args}));
      return true;
    } catch (_) { _receiverDisconnected(socket); return false; }
  }
  void _receivePlaybackControl(Map data) {
    if (!enabled || role != 'sender' || !_senderReceiverIdentityVerified) return;
    final method = data['method'];
    if (method is! String || !const ['play','pause','playPause','next','previous','seekTo'].contains(method)) return;
    final args = data['args'];
    if (method == 'seekTo' && (args is! int || args < 0 || args > 86400000)) return;
    final model = _model;
    if (model != null) unawaited(model.applyRemoteTransport(method, args).catchError((Object e) {
      debugPrint('VYBE Connect transport failed: $e');
    }));
  }
  String _lastPayload = '';
  String _lastTrack = '';
  // Sync full timed lyrics once per track (or when lookup finishes), never
  // on every 2-second metadata heartbeat. Reset on reconnect.
  String _lastSentLyricsTrack = '';
  List<LyricLine>? _lastSentLyrics;
  int _lastSentCoverflowRevision = -1;
  String coverflowTransferStatus = 'Not transferred';
  String prefetchTransferStatus = 'Waiting for real upcoming tracks';
  int prefetchAssetsReceived = 0;
  final Map<String, Uint8List> _preparedFanart = {};
  final Map<String, Uint8List> _preparedLogos = {};
  final Map<String, Uint8List> _receivedPreparedFanart = {};
  final Map<String, Uint8List> _receivedPreparedLogos = {};
  final Map<String, Uint8List> _prefetchSent = {};
  Socket? _prefetchSendingSocket;
  static const int maxLinkGallerySlides = 10;
  String _galleryArtist = '';
  List<Uint8List> _gallerySource = const [];
  List<Uint8List> _gallerySlides = const [];
  Socket? _gallerySocket;
  final Map<int, Uint8List> _gallerySent = {};
  final Map<int, Uint8List> _galleryReceived = {};
  bool _preferGallery = true;

  List<Uint8List> get receivedFanartGallery {
    final indices = _galleryReceived.keys.toList()..sort();
    return [for (final i in indices) _galleryReceived[i]!];
  }

  // Register once per gallery, not once per slideshow tick. A new receiver
  // receives the images ahead of time and controls its own slide clock.
  void registerFanartGallery(String artist, List<Uint8List> gallery) {
    final key = _prefetchArtistKey(artist);
    if (key.isEmpty || gallery.length < 2) return;
    if (_galleryArtist == key && identical(_gallerySource, gallery)) return;
    _galleryArtist = key;
    _gallerySource = gallery;
    _gallerySlides = gallery.where((bytes) => bytes.isNotEmpty)
        .take(maxLinkGallerySlides).toList(growable: false);
    _gallerySent.clear();
  }

  Future<bool> _sendNextGallerySlide() async {
    final socket = _socket, model = _model;
    if (socket == null || model == null || !enabled || role != 'sender' ||
        !_senderReceiverIdentityVerified || !model.active ||
        _galleryArtist != _prefetchArtistKey(model.artist) ||
        _lastTrack != '${model.title}|${model.artist}|${model.album}' ||
        identical(_prefetchSendingSocket, socket)) return false;
    if (!identical(_gallerySocket, socket)) {
      _gallerySocket = socket;
      _gallerySent.clear();
    }
    final artist = _galleryArtist;
    final source = _gallerySlides;
    for (var i = 0; i < source.length; i++) {
      final bytes = source[i];
      if (identical(_gallerySent[i], bytes)) continue;
      _prefetchSendingSocket = socket;
      try {
        final transfer = await _imageTransferBytes(bytes);
        if (transfer == null) {
          // Skip unsupported slide sizes, not the rest of the gallery.
          if (identical(source, _gallerySlides)) _gallerySent[i] = bytes;
          return true;
        }
        final payload = await compute(_encodePreparedArtwork, <String, Object>{
          'v': 2, 'kind': 'fanart_slide', 'artist': artist,
          'index': i, 'art': transfer,
        });
        if (!identical(socket, _socket) || !identical(source, _gallerySlides) ||
            artist != _prefetchArtistKey(_model?.artist ?? '')) return true;
        socket.write('$payload\n');
        await socket.flush();
        if (identical(socket, _socket) && identical(source, _gallerySlides)) {
          _gallerySent[i] = bytes;
        }
      } catch (error) {
        debugPrint('VYBE Connect gallery transfer: $error');
      } finally {
        if (identical(_prefetchSendingSocket, socket)) _prefetchSendingSocket = null;
      }
      return true;
    }
    return false;
  }
  String _artSentTrack = '';
  String videoLinkStatus = 'No video metadata sent or received';
  String videoReceiverStatus = 'No head-unit video report';
  String videoInternetStatus = 'Not checked';
  bool _checkingVideoInternet = false;

  Future<void> checkVideoInternet() async {
    if (_checkingVideoInternet) return;
    _checkingVideoInternet = true;
    videoInternetStatus = 'Checking YouTube from this device…';
    notifyListeners();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(Uri.parse('https://www.youtube.com/iframe_api'))
          .timeout(const Duration(seconds: 7));
      final response = await request.close().timeout(const Duration(seconds: 7));
      final status = response.statusCode;
      await response.drain<void>().timeout(const Duration(seconds: 7));
      videoInternetStatus = status == 200
          ? 'YouTube iframe API reachable (HTTP 200)'
          : 'YouTube returned HTTP $status';
    } catch (error) {
      videoInternetStatus = 'YouTube unreachable: $error';
    } finally {
      client.close(force: true);
      _checkingVideoInternet = false;
      notifyListeners();
    }
  }

  void reportVideoReceiver(String id, String state) {
    if (!enabled || role != 'receiver') return;
    final message = '${id.isEmpty ? "No video ID" : id}: $state';
    if (message == videoReceiverStatus) return;
    videoReceiverStatus = message;
    try {
      _socket?.writeln(jsonEncode({'v': 2, 'kind': 'video_status',
        'track': lastReceivedTrack, 'status': message}));
    } catch (_) {}
    notifyListeners();
  }

  void _readVideoReport(Map data) {
    if (data['track'] != _lastTrack) return;
    final message = data['status']?.toString() ?? '';
    if (message.isEmpty || message.length > 500 || message == videoReceiverStatus) return;
    videoReceiverStatus = message;
    notifyListeners();
  }

  String _embedTrack = '';
  String _embedId = '';
  bool _embedPlaying = false;
  int _embedPosition = 0;
  void publishVideoPlayback(String id, bool playing, int positionMs) {
    final model = _model;
    if (!enabled || role != 'sender' || model == null) return;
    final track = '${model.title}|${model.artist}|${model.album}';
    final valid = RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id) ? id : '';
    final changed = track != _embedTrack || valid != _embedId || playing != _embedPlaying;
    _embedTrack = track;
    _embedId = valid;
    _embedPlaying = valid.isNotEmpty && playing;
    _embedPosition = positionMs;
    if (changed) _send();
  }
  static String _prefetchArtistKey(String value) => value.trim().toLowerCase();
  static String _prefetchSongKey(String artist, String title) =>
      '${_prefetchArtistKey(artist)}|${title.trim().toLowerCase()}';

  void _retainPrefetch(Map<String, Uint8List> cache, String key, Uint8List bytes) {
    if (key.isEmpty || bytes.isEmpty || bytes.length > 6 * 1024 * 1024) return;
    cache.remove(key);
    cache[key] = bytes;
    while (cache.length > 3) { cache.remove(cache.keys.first); }
  }

  // Called only for actual positive queue slots by Smart Prefetch.
  void registerPreparedArtist(String artist, {Uint8List? fanart, Uint8List? clearlogo}) {
    if (!enabled || role != 'sender') return;
    final key = _prefetchArtistKey(artist);
    if (fanart != null) _retainPrefetch(_preparedFanart, key, fanart);
    if (clearlogo != null) _retainPrefetch(_preparedLogos, key, clearlogo);
  }

  void _resetReceivedPrefetch() {
    _receivedPreparedFanart.clear();
    _receivedPreparedLogos.clear();
    _galleryReceived.clear();
    _model?.resetLinkPrefetch();
    prefetchAssetsReceived = 0;
    prefetchTransferStatus = 'Waiting for prepared assets from phone';
    lastReceivedTrack = 'None';
    _rxGeneration++;
  }

  void _senderTick() {
    _send();
    // Interleave gallery preparation with upcoming-track assets. Only one
    // large background transfer is active, even if the link is slow.
    final galleryTurn = _preferGallery;
    _preferGallery = !_preferGallery;
    unawaited(() async {
      if (galleryTurn && await _sendNextGallerySlide()) return;
      await _sendNextPreparedAsset();
    }());
  }

  Future<void> _sendNextPreparedAsset() async {
    final socket = _socket, model = _model;
    if (socket == null || model == null || !enabled || role != 'sender' ||
        !_senderReceiverIdentityVerified || !model.active || !model.playing ||
        identical(_prefetchSendingSocket, socket)) return;
    final track = _lastTrack;
    if (track != '${model.title}|${model.artist}|${model.album}') return;
    final queue = model.smartPrefetchQueue;
    if (queue.isEmpty) {
      _prefetchSent.clear();
      return;
    }
    final valid = <String>{};
    for (final entry in queue) {
      final artistKey = _prefetchArtistKey(entry.artist);
      valid.add('album|${_prefetchSongKey(entry.artist, entry.title)}');
      valid.add('fanart|$artistKey');
      valid.add('clearlogo|$artistKey');
    }
    _prefetchSent.removeWhere((key, _) => !valid.contains(key));
    for (final entry in queue) {
      final artistKey = _prefetchArtistKey(entry.artist);
      final songKey = _prefetchSongKey(entry.artist, entry.title);
      // Current artwork remains first priority; send one future asset per
      // heartbeat, never an enormous bundle, and flush before the next.
      for (final kind in const ['album', 'fanart', 'clearlogo']) {
        final key = kind == 'album' ? '$kind|$songKey' : '$kind|$artistKey';
        final bytes = kind == 'album' ? model.preparedQueueAlbum(entry)
            : (kind == 'fanart' ? _preparedFanart[artistKey] : _preparedLogos[artistKey]);
        if (bytes == null || bytes.isEmpty ||
            bytes.length > _maxTransferImageBytes ||
            identical(_prefetchSent[key], bytes)) continue;
        if (kind != 'album' && artistKey == _prefetchArtistKey(model.artist)) continue;
        _prefetchSendingSocket = socket;
        try {
          final payload = await compute(_encodePreparedArtwork, <String, Object>{
            'v': 2, 'kind': 'prefetch', 'track': track,
            'asset': kind, 'artist': entry.artist, 'title': entry.title,
            'art': bytes,
          });
          if (!identical(socket, _socket) || !_senderReceiverIdentityVerified ||
              _lastTrack != track) return;
          socket.write('$payload\n');
          await socket.flush();
          if (identical(socket, _socket)) {
            _prefetchSent[key] = bytes;
            prefetchTransferStatus = 'Prepared $kind sent ahead: ${entry.artist} — ${entry.title}';
          }
        } catch (error) {
          debugPrint('VYBE Connect prefetch transfer: $error');
        } finally {
          if (identical(_prefetchSendingSocket, socket)) _prefetchSendingSocket = null;
        }
        if (identical(socket, _socket)) notifyListeners();
        return;
      }
    }
  }

  Future<void> _receivePreparedAsset(Map data, String track) async {
    if (track != lastReceivedTrack || data['art'] is! String) return;
    final kind = data['asset'];
    final artist = data['artist'];
    final title = data['title'];
    if (artist is! String || title is! String || artist.trim().isEmpty ||
        title.trim().isEmpty || artist.length > 1024 || title.length > 1024 ||
        !const ['album', 'fanart', 'clearlogo'].contains(kind)) return;
    final socket = _socket;
    if (socket == null) return;
    final bytes = base64Decode(data['art'] as String);
    if (bytes.isEmpty || bytes.length > _maxTransferImageBytes) return;
    if (kind == 'album') {
      final cached = await _model?.cacheLinkPrefetchedAlbum(artist, title, bytes);
      if (cached != true || !identical(socket, _socket)) return;
    } else {
      final key = _prefetchArtistKey(artist);
      if (key == _prefetchArtistKey(_model?.artist ?? '')) return;
      _retainPrefetch(kind == 'fanart' ? _receivedPreparedFanart : _receivedPreparedLogos,
          key, bytes);
      unawaited(LinkArtistArtworkCache.save(artist, kind as String, bytes));
    }
    prefetchAssetsReceived++;
    prefetchTransferStatus = 'Cached $kind ahead: $artist — $title';
    notifyListeners();
  }
  int lyricsReceived = 0;
  String lyricsTransferStatus = 'Not transferred';
  int _lastArtHash = 0;
  Socket? _failedAlbumSocket;
  String _failedAlbumTrack = '';
  int _failedAlbumHash = 0;
  final Stopwatch _albumRetryClock = Stopwatch();
  int _artGeneration = 0;
  int _rxGeneration = 0;
  String lastReceivedTrack = 'None';
  String artworkStatus = 'No artwork received';
  int metadataReceived = 0;
  int artworkReceived = 0;
  int artworkErrors = 0;
  Uint8List? receivedFanart;
  String receivedFanartArtist = '';
  String _sentFanartArtist = '';
  String _currentSenderArtist = '';
  int _sentFanartHash = 0;
  int _fanartGeneration = 0;
  Uint8List? receivedClearLogo;
  String receivedClearLogoArtist = '';
  String _sentClearLogoArtist = '';
  int _sentClearLogoHash = 0;
  int _clearLogoGeneration = 0;
  String _encodingClearLogoArtist = '';
  int _encodingClearLogoHash = 0;
  Timer? _clearLogoAckTimer;
  Socket? _logoAttemptSocket;
  String _logoAttemptArtist = '';
  int _logoAttemptHash = 0;
  int _logoAttempts = 0;
  final Stopwatch _logoRetryClock = Stopwatch();

  static const MethodChannel _linkBackground =
      MethodChannel('vybe/link_background');

  Future<void> _setLinkBackgroundEnabled(bool value) async {
    try {
      await _linkBackground.invokeMethod<bool>(
          'setEnabled', {'enabled': value});
    } catch (error) {
      // The metadata link still works in the foreground. Report the
      // background-specific problem without disconnecting a live socket.
      debugPrint('VYBE Connect background protection unavailable: $error');
    }
  }

  static const MethodChannel _direct = MethodChannel('vybe/direct');
  bool directAvailable = false;
  bool directActive = false;
  String directStatus = 'Not started';
  String directPairingDiagnostic = '';
  // Android 9 group owners cannot be forced into 5 GHz via the public API.
  String directBandMode = 'auto';
  String directActualBand = 'Not measured';
  int directFrequencyMHz = 0;
  int directAndroidSdk = 0;
  bool directBandSelectable = false;
  bool directBandVerified = false;
  bool directBandGroupFormed = false;
  int _bandRefreshRetries = 0;
  List<Map<String, String>> directPeers = [];
  bool _directRegistered = false;
  // Remember that Wi-Fi Direct was actually chosen, not just that TCP auto
  // reconnect is enabled. They are different network layers.
  bool _directPreferred = false;
  String _savedDirectPeerAddress = '';
  String _savedDirectPeerName = '';
  String _savedDirectReceiverId = '';
  // Older builds stored a receiver after Android merely accepted connect().
  // Only a receiver verified by its TCP hello counts as saved/paired.
  String get savedDirectReceiverId =>
      _hasConfirmedDirectReceiver ? pairedReceiverId : '';
  bool get hasSavedDirectReceiver => savedDirectReceiverId.length >= 6;
  bool get directPairingInProgress => _directPairingInProgress;
  String get savedDirectReceiverLabel => hasSavedDirectReceiver
      ? 'VYBE Head Unit · ${savedDirectReceiverId.substring(savedDirectReceiverId.length - 6).toUpperCase()}'
      : '';
  ServerSocket? _phoneDirectServer;
  bool _phoneListenerBusy = false;
  bool _phoneAdvertised = false;
  String phoneNetworkName = '';
  List<Map<String, String>> directRawPeers = [];
  bool directRawScan = false;
  bool directSearchActive = false;
  Timer? _directSearchTimer;
  String _selectedDirectPhoneCode = '';
  bool get phoneDirectReady => role == 'sender' && _directGroupConnected &&
      _phoneDirectServer != null && _phoneAdvertised;
  void _updatePhoneReady() {
    if (phoneDirectReady && _socket == null) {
      status = 'Phone network ready; select this phone on the head unit';
      directStatus = 'Ready for head-unit connection';
      activeTransport = 'Wi-Fi Direct host';
    }
  }
  Future<void> _publishPhoneHost() async {
    if (!enabled || !_directRequested || role != 'sender' ||
        _phoneDirectServer == null || !_directGroupConnected || _phoneAdvertised) return;
    try {
      final ok = await _direct.invokeMethod<bool>('publishHost', {'receiverId': localDeviceId});
      if (ok != true) directStatus = 'Phone advertisement not ready; retry Start';
    } catch (e) { directStatus = 'Phone advertisement failed: $e'; }
    notifyListeners();
  }
  void _startScanTimer() {
    _directSearchTimer?.cancel();
    directSearchActive = true;
    final epoch = _directEpoch;
    _directSearchTimer = Timer(Duration(seconds: _savedPhoneAutoRecovery
        ? SavedPhoneRecovery.discoverySeconds : 20), () {
      if (epoch != _directEpoch || role != 'receiver') return;
      directSearchActive = false;
      if (_socket == null && !_directPairingInProgress && !_directGroupConnected) {
        status = _canResumeSavedDirect
            ? 'Waiting for saved phone; automatic discovery continues'
            : directPeers.isEmpty && directRawPeers.isEmpty
                ? 'No phones found; scan again or try system devices'
                : 'Select a phone from the list';
        if (_canResumeSavedDirect) {
          if (_savedPhoneAutoRecovery && ++_savedPhoneEmptyScans >= 2) {
            _savedPhoneEmptyScans = 0;
            _retrySavedPhoneSoon(fresh: true);
          } else {
            _trySavedDirectPeer();
            if (!_directPairingInProgress) _resumeSavedDirect(immediately: true);
          }
        }
      }
      notifyListeners();
    });
  }
  Future<void> findSystemDirectDevices() async {
    if (role != 'receiver' || !enabled || _directResetInProgress || _directPairingInProgress) return;
    if (_directGroupConnected) {
      directStatus = 'Already joined a Wi-Fi Direct group; reset it before choosing another phone';
      notifyListeners(); return;
    }
    _directRequested = true;
    _directPreferred = true;
    await directInitialize();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('link_direct_preferred', true);
    directRawScan = true;
    _freshPhoneDiscovery = false;
    directPeers = [];
    directRawPeers = [];
    _manualPairDeadlineMs = DateTime.now().millisecondsSinceEpoch + 120000;
    status = 'Searching system Wi-Fi Direct devices';
    _startScanTimer(); notifyListeners();
    try {
      final ok = await _direct.invokeMethod<bool>('discoverRaw') ?? false;
      if (!ok) { directSearchActive = false; directStatus = 'Could not start system scan'; }
    } catch (e) { directSearchActive = false; directStatus = 'System scan failed: $e'; }
    notifyListeners();
  }
  Future<void> joinSystemDirectDevice(String address, String code) async {
    final normalized = code.trim().toLowerCase();
    if (role != 'receiver' || !directRawScan || !_directRequested ||
        !RegExp(r'^[0-9a-f]{6}$').hasMatch(normalized) ||
        !directRawPeers.any((p) => p['address'] == address) ||
        _directPairingInProgress || _directResetInProgress) return;
    _selectedDirectPhoneId = '';
    _selectedDirectPhoneCode = normalized;
    _manualPairDeadlineMs = DateTime.now().millisecondsSinceEpoch + 120000;
    _directPairingInProgress = true;
    directSearchActive = false;
    _directSearchTimer?.cancel();
    directStatus = 'Joining selected system device; will verify phone code';
    notifyListeners();
    try {
      final ok = await _direct.invokeMethod<bool>('connect', {
        'address': address, 'bandMode': 'auto', 'rawSelected': true}) ?? false;
      if (!ok) { _directPairingInProgress = false; directStatus = 'System device no longer available'; }
    } catch (e) { _directPairingInProgress = false; directStatus = 'Join failed: $e'; }
    notifyListeners();
  }
  bool _directDialBusy = false;
  bool _directRequested = false;
  int _directEpoch = 0;
  String _savedDirectPhoneId = '';
  String _selectedDirectPhoneId = '';
  bool _restartDirectAfterReset = false;
  String get savedDirectPhoneId => _savedDirectPhoneId;
  bool _directAuthorized() => autoConnect ||
      DateTime.now().millisecondsSinceEpoch < _manualPairDeadlineMs;
  bool _directGroupConnected = false;
  String _directGroupOwnerIp = '';
  bool _tcpConnectedViaDirect = false;
  bool _senderReceiverIdentityVerified = false;
  bool _staleDirectGroupResetBusy = false;
  bool _directResetInProgress = false;
  bool get directResetInProgress => _directResetInProgress;
  int _directTcpFailureCount = 0;
  bool _directRecoveryBusy = false;
  int _lastDirectRecoveryMs = 0;
  int _lastDirectPeerAttemptMs = 0;
  // A manual pair should retry its TCP handshake for a short bounded period
  // without silently switching on permanent auto-reconnect.
  int _manualPairDeadlineMs = 0;
  bool _directPairingInProgress = false;
  int _directPairingStartedMs = 0;
  String _pendingDirectReceiverId = '';
  String _pendingDirectPeerAddress = '';
  String _pendingDirectPeerName = '';
  bool _pendingDirectRemember = false;
  int _manualDirectRecoveryAttempts = 0;
  bool get _hasConfirmedDirectReceiver =>
      pairedReceiverId.length >= 16 &&
      (_savedDirectReceiverId.isEmpty ||
       _savedDirectReceiverId == pairedReceiverId);
  bool get _mayAutoPairDirect => enabled && autoConnect &&
      directBandMode == 'auto' &&
      _directPreferred && role == 'sender' && _hasConfirmedDirectReceiver;
  Timer? _directRecoveryTimer;
  Timer? _savedPhoneRetry;
  final _savedPhoneRecovery = SavedPhoneRecovery();
  bool _freshPhoneDiscovery = false;
  int _savedPhoneEmptyScans = 0;
  bool _automaticDirectReset = false;
  bool _automaticPhonePairing = false;
  bool? _directRadioEnabled;

  // Automatically resume only the previously verified Direct pairing.
  bool get _canResumeSavedDirect => enabled && autoConnect &&
      _directPreferred && !_directResetInProgress &&
      (role == 'sender' ? _hasConfirmedDirectReceiver :
          RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(_savedDirectPhoneId));

  bool get _savedPhoneAutoRecovery => role == 'receiver' &&
      _canResumeSavedDirect && !directRawScan &&
      _selectedDirectPhoneCode.isEmpty &&
      (_selectedDirectPhoneId.isEmpty || _selectedDirectPhoneId == _savedDirectPhoneId);

  void _retrySavedPhoneSoon({bool fresh = false}) {
    if (!_savedPhoneAutoRecovery || _socket != null) return;
    if (fresh) {
      _freshPhoneDiscovery = true;
      directPeers = [];
      directSearchActive = false;
      _directSearchTimer?.cancel();
      _lastDirectPeerAttemptMs = 0;
    }
    if (_savedPhoneRetry?.isActive == true) return;
    final epoch = _directEpoch;
    _savedPhoneRetry = Timer(const Duration(milliseconds: 700), () {
      if (epoch == _directEpoch && _savedPhoneAutoRecovery && _socket == null) {
        _resumeSavedDirect(immediately: true);
      }
    });
  }

  Future<void> _repairSavedPhoneSession(String reason) async {
    if (!_savedPhoneAutoRecovery || _socket != null ||
        !_savedPhoneRecovery.mayReset(DateTime.now().millisecondsSinceEpoch)) return;
    directPairingDiagnostic = 'Automatic recovery: $reason';
    await resetDirectSession(restart: true, automaticRecovery: true);
  }

  /// Ask Android for its real group state, even when a disconnect/radio
  /// broadcast was missed while the head unit was asleep.
  Future<bool> _refreshSavedPhoneRoute() async {
    final epoch = _directEpoch;
    bool current() => epoch == _directEpoch && _savedPhoneAutoRecovery &&
        _socket == null;
    Map<String, dynamic>? state;
    try {
      state = await _direct.invokeMapMethod<String, dynamic>('connectionSnapshot')
          .timeout(const Duration(milliseconds: 2600));
    } catch (_) {}
    if (!current()) return false;
    if (state == null || state['timeout'] == true) {
      if (_directRadioEnabled != false && _savedPhoneRecovery.snapshotFailed()) {
        await _repairSavedPhoneSession('Android group query unresponsive');
      }
      return false;
    }
    if (state['available'] != true) return false; // permissions/framework unavailable
    _savedPhoneRecovery.snapshotReceived();
    if (state['radioEnabled'] is bool) {
      _directRadioEnabled = state['radioEnabled'] == true;
    }
    if (_directRadioEnabled == false && state['radioEnabled'] == false) {
      _directGroupConnected = false;
      _directGroupOwnerIp = '';
      _directPairingInProgress = false;
      _automaticPhonePairing = false;
      _directPairingStartedMs = 0;
      directSearchActive = false;
      _directSearchTimer?.cancel();
      directPeers = [];
      _freshPhoneDiscovery = true;
      return false;
    }
    if (state['pending'] == true) return false;
    if (state['formed'] == true && state['owner'] == false &&
        (state['host']?.toString() ?? '').isNotEmpty) {
      final host = state['host']!.toString();
      if (!_directGroupConnected || _directGroupOwnerIp != host) {
        _savedPhoneRecovery.routeChanged();
      }
      _directGroupConnected = true;
      directActive = true;
      _directGroupOwnerIp = host;
      _directPairingInProgress = false;
      _automaticPhonePairing = false;
      _directPairingStartedMs = 0;
      directSearchActive = false;
      _directSearchTimer?.cancel();
      return true;
    }
    if (state['formed'] == true) {
      await _repairSavedPhoneSession('head unit has an incompatible Direct group');
      return false;
    }
    final lostGroup = _directGroupConnected;
    _directGroupConnected = false;
    _directGroupOwnerIp = '';
    if (_directPairingInProgress || lostGroup) {
      _directPairingInProgress = false;
      _directPairingStartedMs = 0;
      _automaticPhonePairing = false;
      _savedPhoneRecovery.routeChanged();
      _freshPhoneDiscovery = true;
      directPeers = [];
      directSearchActive = false;
      _directSearchTimer?.cancel();
      _lastDirectPeerAttemptMs = 0;
    }
    return _directRadioEnabled != false;
  }

  void _resumeSavedDirect({bool immediately = false}) {
    if (!_canResumeSavedDirect || _socket != null) return;
    _directRequested = true;
    if (_directRadioEnabled == false && !_savedPhoneAutoRecovery) return;
    unawaited(_recoverDirect(immediately: immediately));
  }

  Future<void> _resetUnverifiedDirectGroup(String reason) async {
    if (_staleDirectGroupResetBusy || !enabled || !_directPreferred ||
        !_directGroupConnected || role != 'sender') return;
    _staleDirectGroupResetBusy = true;
    directStatus = 'Repairing Wi-Fi Direct group: $reason';
    notifyListeners();
    try {
      final ok = await _direct.invokeMethod<bool>('resetGroup') ?? false;
      if (!ok) {
        directStatus = 'Android could not release the unverified P2P group';
        notifyListeners();
      }
    } catch (error) {
      directStatus = 'Wi-Fi Direct group reset failed: $error';
      notifyListeners();
    } finally {
      _staleDirectGroupResetBusy = false;
    }
  }

  /// Restore the head-unit's Direct group or discover the previously paired
  /// Wi-Fi Direct MAC. Only called when TCP is disconnected; never tears down
  /// a working socket, hotspot or manually established LAN connection.
  Future<void> _recoverDirect({bool immediately = false}) async {
    if (_directRadioEnabled == false && !_savedPhoneAutoRecovery) return;
    if (!enabled || !_directPreferred || !_directRequested ||
        _directResetInProgress || _directRecoveryBusy || _socket != null ||
        !_directAuthorized()) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final fast = _savedPhoneAutoRecovery;
    if (fast && _connecting) return;
    if (!immediately && now - _lastDirectRecoveryMs <
        (fast ? SavedPhoneRecovery.retryIntervalMs : 10000)) return;
    _lastDirectRecoveryMs = now;
    _directRecoveryBusy = true;
    try {
      // Do not let repeated Android "pairing" broadcasts extend a stalled
      // automatic invitation forever. Native pairing also has a timeout.
      if (fast && _automaticPhonePairing && _directPairingInProgress &&
          _directPairingStartedMs > 0 &&
          now - _directPairingStartedMs > SavedPhoneRecovery.pairingTimeoutMs) {
        _directPairingInProgress = false;
        _automaticPhonePairing = false;
        _directPairingStartedMs = 0;
        try { await _direct.invokeMethod<bool>('cancelAuto'); } catch (_) {}
        _retrySavedPhoneSoon(fresh: true);
        return;
      }
      if (fast && !(await _refreshSavedPhoneRoute())) return;
      if (!enabled || !_directAuthorized() || _socket != null ||
          !_directRequested || _directResetInProgress) return;
      if (_directGroupConnected) {
        if (role == 'sender') {
          await _openPhoneDirectListener();
          await _publishPhoneHost();
          _updatePhoneReady();
        } else {
          await _dialPhoneDirect();
        }
      } else {
        if (role == 'receiver' && !_directPairingInProgress &&
            !directRawScan && !_freshPhoneDiscovery) {
          _trySavedDirectPeer();
        }
        if (autoConnect && _directPairingInProgress && _directPairingStartedMs > 0 &&
            now - _directPairingStartedMs > 35000) {
          _directPairingInProgress = false;
          _directPairingStartedMs = 0;
          directSearchActive = false;
          _directSearchTimer?.cancel();
          try { await _direct.invokeMethod<bool>('cancelAuto'); } catch (_) {}
        }
        if (!_directPairingInProgress && !directRawScan && !directSearchActive) {
          await _startDirectNetwork();
        }
      }
    } catch (error) {
      directStatus = 'Wi-Fi Direct recovery: $error';
      notifyListeners();
    } finally {
      _directRecoveryBusy = false;
    }
  }

  void _trySavedDirectPeer() {
    if (role != 'receiver' || !enabled || !_directRequested || directRawScan ||
        !_directAuthorized() || _directResetInProgress ||
        _directGroupConnected || _directPairingInProgress || _socket != null ||
        _freshPhoneDiscovery) return;
    final id = _selectedDirectPhoneId.isNotEmpty
        ? _selectedDirectPhoneId : _savedDirectPhoneId;
    if (id.isEmpty) return; // New phones must be explicitly selected.
    final matches = directPeers.where((p) => p['id'] == id).toList();
    if (matches.length != 1) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastDirectPeerAttemptMs < (_savedPhoneAutoRecovery ? 3000 : 12000)) return;
    _lastDirectPeerAttemptMs = now;
    unawaited(directConnectPeer(matches.single['address'] ?? '',
        automaticRetry: _savedPhoneAutoRecovery));
  }

  Future<void> directInitialize() async {
    if (!_directRegistered) {
      _directRegistered = true;
      _direct.setMethodCallHandler((call) async {
        if (call.method != 'event') return;
        final data = Map<String, dynamic>.from(call.arguments as Map);
        final eventType = data['type']?.toString() ?? '';
        // A delayed broadcast from the OLD Android group must not restore
        // stale pairing state while the user is explicitly clearing it.
        if (_directResetInProgress && eventType != 'reset_complete' &&
            eventType != 'reset_failed' && eventType != 'state') return;
        if (!enabled && eventType != 'reset_complete' && eventType != 'reset_failed' && eventType != 'state') return;
        switch (eventType) {
          case 'reset_complete':
          case 'reset_failed':
            _directResetInProgress = false;
            _directGroupConnected = false;
            _directGroupOwnerIp = '';
            _directPairingInProgress = false;
            _directPairingStartedMs = 0;
            directPeers = [];
            directStatus = data['message']?.toString() ?? 'Wi-Fi Direct reset finished';
            final restart = _restartDirectAfterReset && eventType == 'reset_complete' &&
                (!_automaticDirectReset || autoConnect);
            final wasAutomatic = _automaticDirectReset;
            _restartDirectAfterReset = false;
            _automaticDirectReset = false;
            if (enabled && role == 'receiver' && _server == null && !restart) {
              unawaited(connect(manual: true));
            }
            status = !enabled ? 'Disabled' : (restart
                ? 'Restarting Wi-Fi Direct' : 'Ready for manual Wi-Fi Direct setup');
            if (enabled && restart) {
              final epoch = _directEpoch;
              if (wasAutomatic) _freshPhoneDiscovery = true;
              Future<void>.delayed(Duration(milliseconds: wasAutomatic ? 700 : 1500), () async {
                if (epoch != _directEpoch || !enabled || _directResetInProgress ||
                    (wasAutomatic && !autoConnect)) return;
                if (wasAutomatic) {
                  if (_connecting) return;
                  if (_server == null) await connect(manual: true);
                  if (epoch == _directEpoch) _resumeSavedDirect(immediately: true);
                } else {
                  await _startDirectNetwork();
                }
              });
            }
            break;
          case 'host_advertised':
            if (role == 'sender' && data['id'] == localDeviceId && _directGroupConnected) {
              _phoneAdvertised = true;
              _updatePhoneReady();
            }
            break;
          case 'host_network':
            if (role == 'sender') phoneNetworkName = data['name']?.toString() ?? '';
            break;
          case 'raw_peers':
            if (role == 'receiver' && directRawScan) {
              directRawPeers = (data['items'] as List).map((e) => Map<String, String>.from(e as Map)).toList();
              if (directRawPeers.isNotEmpty) status = 'Select your phone from system devices';
            }
            break;
          case 'peers':
            if (role != 'receiver' || !_directRequested || directRawScan) break;
            directPeers = (data['items'] as List).map((e) =>
                Map<String, String>.from(e as Map)).toList();
            directStatus = directPeers.isEmpty ? 'Searching for VYBE phones...'
                : 'Found ${directPeers.length} VYBE phone(s); select your phone';
            if (directPeers.isNotEmpty && !directRawScan && _socket == null) status = 'Select your VYBE phone';
            _trySavedDirectPeer();
            break;
          case 'connected':
            if (!_directRequested || !_directPreferred) break;
            final owner = data['owner'] == true;
            final host = data['host']?.toString() ?? '';
            if (owner != (role == 'sender') ||
                (!owner && _selectedDirectPhoneId.isEmpty && _savedDirectPhoneId.isEmpty && _selectedDirectPhoneCode.isEmpty)) {
              directStatus = 'Old Wi-Fi Direct group uses the previous connection direction; resetting';
              if (!_directResetInProgress) {
                unawaited(resetDirectSession(restart: true));
              }
              break;
            }
            _directPairingInProgress = false;
            _directPairingStartedMs = 0;
            _automaticPhonePairing = false;
            if (!_directGroupConnected || _directGroupOwnerIp != host) {
              _savedPhoneRecovery.routeChanged();
            }
            _directGroupConnected = true;
            _directGroupOwnerIp = host;
            directSearchActive = false;
            _directSearchTimer?.cancel();
            directActive = true;
            directStatus = owner ? 'Phone owns Wi-Fi Direct; waiting for head unit'
                : 'Joined phone Wi-Fi Direct; connecting data link';
            unawaited(refreshDirectBandInfo());
            if (owner) {
              unawaited(() async {
                await _openPhoneDirectListener();
                await _publishPhoneHost();
                _updatePhoneReady(); notifyListeners();
              }());
            } else if (_directAuthorized() &&
                (_selectedDirectPhoneId.isNotEmpty || _savedDirectPhoneId.isNotEmpty || _selectedDirectPhoneCode.isNotEmpty)) {
              unawaited(_dialPhoneDirect());
            }
            break;
          case 'disconnected':
          case 'channel_reset':
            final hadDirectGroup = _directGroupConnected || _tcpConnectedViaDirect;
            _directGroupConnected = false;
            _directGroupOwnerIp = '';
            _phoneAdvertised = false;
            phoneNetworkName = '';
            directBandGroupFormed = false;
            directBandVerified = false;
            directFrequencyMHz = 0;
            directActualBand = 'No Wi-Fi Direct group';
            if (eventType == 'channel_reset') {
              _directPairingInProgress = false;
              _directPairingStartedMs = 0;
              directPeers = [];
            }
            // A disconnected broadcast can also be emitted while hosting starts.
            if (_directPairingInProgress && eventType == 'disconnected') break;
            unawaited(_closePhoneDirectListener());
            if (_tcpConnectedViaDirect && _socket != null) {
              final peer = _socket!;
              if (role == 'sender') {
                _senderDisconnected(peer);
              } else {
                _receiverDisconnected(peer);
              }
              peer.destroy();
            }
            _tcpConnectedViaDirect = false;
            directStatus = 'Wi-Fi Direct disconnected';
            if (hadDirectGroup || eventType == 'channel_reset') {
              _savedPhoneRecovery.routeChanged();
              _retrySavedPhoneSoon(fresh: true);
            }
            break;
          case 'channel_recovered':
            directStatus = 'Android Wi-Fi Direct service ready again';
            unawaited(_recoverDirect(immediately: true));
            break;
          case 'pairing':
            if (!_directPairingInProgress || _directPairingStartedMs == 0) {
              _directPairingStartedMs = DateTime.now().millisecondsSinceEpoch;
            }
            _directPairingInProgress = true;
            directStatus = data['message']?.toString() ?? 'Pairing with VYBE phone';
            break;
          case 'manual':
          case 'pairing_failed':
          case 'pairing_timeout':
            final wasAutoPairing = _automaticPhonePairing;
            _automaticPhonePairing = false;
            _directPairingInProgress = false;
            _directPairingStartedMs = 0;
            directStatus = data['message']?.toString() ?? 'Pairing ended; tap to try again';
            if (wasAutoPairing) _retrySavedPhoneSoon(fresh: true);
            break;
          case 'diagnostic':
            directPairingDiagnostic = data['message']?.toString() ?? '';
            break;
          case 'band_info':
            directAndroidSdk = (data['sdk'] as num?)?.toInt() ?? directAndroidSdk;
            directBandGroupFormed = data['groupFormed'] == true;
            directBandVerified = data['verified'] == true;
            directFrequencyMHz = (data['frequencyMHz'] as num?)?.toInt() ?? 0;
            directActualBand = data['band']?.toString() ?? 'Unknown';
            break;
          case 'state':
            final radioEnabled = data['enabled'] == true;
            final wasDisabled = _directRadioEnabled != true;
            _directRadioEnabled = radioEnabled;
            if (!radioEnabled) {
              _directGroupConnected = false;
              _directGroupOwnerIp = '';
              _directPairingInProgress = false;
              _directPairingStartedMs = 0;
              _phoneAdvertised = false;
              phoneNetworkName = '';
              directSearchActive = false;
              _directSearchTimer?.cancel();
              directPeers = [];
              directRawScan = false;
              directRawPeers = [];
              _lastDirectPeerAttemptMs = 0;
              unawaited(_closePhoneDirectListener());
              if (_tcpConnectedViaDirect && _socket != null) {
                final peer = _socket!;
                if (role == 'sender') {
                  _senderDisconnected(peer);
                } else {
                  _receiverDisconnected(peer);
                }
                peer.destroy();
              }
              _tcpConnectedViaDirect = false;
            }
            directStatus = radioEnabled ? 'Wi-Fi Direct available' : 'Wi-Fi Direct disabled';
            if (radioEnabled && wasDisabled) {
              _lastDirectRecoveryMs = 0;
              _lastDirectPeerAttemptMs = 0;
              final epoch = _directEpoch;
              Future<void>.delayed(Duration(milliseconds: _savedPhoneAutoRecovery ? 500 : 1500), () {
                if (epoch == _directEpoch && _directRadioEnabled == true) {
                  _resumeSavedDirect(immediately: true);
                }
              });
            }
            break;
          case 'error':
            final failedAutoPairing = _automaticPhonePairing;
            _automaticPhonePairing = false;
            _directPairingInProgress = false;
            _directPairingStartedMs = 0;
            directStatus = data['message']?.toString() ?? 'Wi-Fi Direct error';
            if (_socket == null && !phoneDirectReady) status = directStatus;
            directSearchActive = false;
            _directSearchTimer?.cancel();
            if (failedAutoPairing) _retrySavedPhoneSoon(fresh: true);
            break;
          case 'status':
          case 'action':
            directStatus = data['message']?.toString() ?? directStatus;
            break;
        }
        notifyListeners();
      });
    }
    try {
      directAvailable = await _direct.invokeMethod<bool>('available') ?? false;
      final capability = await _direct.invokeMapMethod<String, dynamic>(
          'bandCapabilities');
      directAndroidSdk = (capability?['sdk'] as num?)?.toInt() ?? 0;
      directBandSelectable = capability?['canSelectBand'] == true;
      if (!directBandSelectable && directBandMode != 'auto') {
        directBandMode = 'auto';
      }
    } catch (e) {
      directStatus = 'Wi-Fi Direct unavailable: $e';
    }
    notifyListeners();
  }

  Future<void> refreshDirectBandInfo() async {
    try {
      final requested = await _direct.invokeMethod<bool>('refreshBandInfo');
      if (requested != true) {
        directActualBand = 'Wi-Fi Direct permission/service unavailable';
        directBandVerified = false;
        notifyListeners();
      }
    } catch (error) {
      directActualBand = 'Could not read P2P frequency: $error';
      directBandVerified = false;
      notifyListeners();
    }
  }

  Future<void> setDirectBandMode(String mode) async {
    if (!<String>['auto', '2ghz', '5ghz'].contains(mode)) return;
    if (mode != 'auto' && (!directBandSelectable || role != 'sender')) return;
    directBandMode = mode;
    _bandRefreshRetries = 0;
    if (_directGroupConnected) {
      // Existing P2P groups do not change channel merely because the
      // preference changed. Never silently disconnect a working group.
      directStatus = 'Band setting saved; current P2P group unchanged. '
          'Make a new connection to test the selected band.';
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('link_direct_band_mode', mode);
    } catch (error) {
      directStatus = 'Could not save Wi-Fi band selection: $error';
      notifyListeners();
    }
  }

  Future<void> directStart({required bool receiver}) async {
    if (_directResetInProgress) return;
    if (_socket != null && _tcpConnectedViaDirect) return;
    if (_directPairingInProgress && receiver) return;
    if (!receiver && phoneDirectReady) {
      _manualPairDeadlineMs = DateTime.now().millisecondsSinceEpoch + 120000;
      _updatePhoneReady(); notifyListeners();
      try {
        await _direct.invokeMethod<bool>('host', {'receiverId': localDeviceId});
      } catch (e) { directStatus = 'Could not check phone network: $e'; notifyListeners(); }
      return;
    }
    directRawScan = false;
    _freshPhoneDiscovery = false;
    _savedPhoneEmptyScans = 0;
    directRawPeers = [];
    _selectedDirectPhoneCode = '';
    if (_socket == null && role == 'sender') {
      _generation++; _retry?.cancel(); _retry = null; _connectPending = false;
    }
    _directRequested = true;
    _manualPairDeadlineMs = DateTime.now().millisecondsSinceEpoch + 120000;
    _lastDirectRecoveryMs = 0;
    _lastDirectPeerAttemptMs = 0;
    _directPreferred = true;
    _selectedDirectPhoneId = '';
    directBandMode = 'auto';
    status = receiver ? 'Looking for your VYBE phone' : 'Preparing phone Wi-Fi Direct network';
    directStatus = status;
    notifyListeners();
    if (role != (receiver ? 'receiver' : 'sender') || !enabled) {
      await configure(isEnabled: true, deviceRole: receiver ? 'receiver' : 'sender');
    }
    await directInitialize();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('link_direct_preferred', true);
    await prefs.setString('link_direct_band_mode', 'auto');
    await _startDirectNetwork(manual: true);
  }

  Future<void> _startDirectNetwork({bool manual = false}) async {
    if (!enabled || !_directRequested || _directResetInProgress || _socket != null) return;
    try {
      final ready = await _direct.invokeMethod<bool>('start') ?? false;
      if (!ready) {
        if (manual) await _direct.invokeMethod('requestPermission');
        directStatus = 'Allow Nearby devices / Location, then tap again';
        notifyListeners();
        return;
      }
      if (_directResetInProgress || !_directRequested || !enabled) return;
      directActive = true;
      final hosting = role == 'sender';
      if (hosting && _directGroupConnected) {
        await _openPhoneDirectListener();
        await _publishPhoneHost();
        _updatePhoneReady(); notifyListeners(); return;
      }
      if (!hosting && _directGroupConnected) {
        if (_savedDirectPhoneId.isNotEmpty || _selectedDirectPhoneId.isNotEmpty || _selectedDirectPhoneCode.isNotEmpty) {
          await _dialPhoneDirect();
        } else {
          await resetDirectSession(restart: true);
        }
        return;
      }
      final fresh = !hosting && _freshPhoneDiscovery && _savedPhoneAutoRecovery;
      if (!hosting) {
        _freshPhoneDiscovery = false;
        _startScanTimer();
      }
      directStatus = hosting ? 'Creating phone Wi-Fi Direct group...'
          : 'Searching only for VYBE phones...';
      notifyListeners();
      final ok = hosting
          ? await _direct.invokeMethod<bool>('host', {
              'receiverId': localDeviceId, 'refreshAdvertisement': manual})
          : await _direct.invokeMethod<bool>('discover', {
              'force': manual, 'fresh': fresh, 'automatic': _savedPhoneAutoRecovery});
      if (ok != true) {
        directStatus = 'Android could not start Wi-Fi Direct; tap again';
        status = directStatus; directSearchActive = false;
        if (fresh) _freshPhoneDiscovery = true;
      }
    } catch (e) { directStatus = 'Wi-Fi Direct setup failed: $e'; }
    notifyListeners();
  }

  Future<void> directConnectPeer(String address,
      {bool remember = true, bool manuallySelected = false, bool automaticRetry = false}) async {
    if (role != 'receiver' || !enabled || !_directRequested ||
        _directResetInProgress || _directPairingInProgress || address.isEmpty) return;
    final candidates = directPeers.where((p) =>
        p['address'] == address && (p['id'] ?? '').length == 32).toList();
    if (candidates.length != 1) return;
    if (manuallySelected) {
      _freshPhoneDiscovery = false;
      _savedPhoneEmptyScans = 0;
      _manualPairDeadlineMs = DateTime.now().millisecondsSinceEpoch + 120000;
    }
    _selectedDirectPhoneCode = '';
    _selectedDirectPhoneId = candidates.single['id']!;
    _automaticPhonePairing = automaticRetry;
    directSearchActive = false;
    _directSearchTimer?.cancel();
    _directPairingInProgress = true;
    _directPairingStartedMs = DateTime.now().millisecondsSinceEpoch;
    directStatus = 'Joining selected VYBE phone...';
    notifyListeners();
    try {
      final ok = await _direct.invokeMethod<bool>('connect',
          {'address': address, 'bandMode': 'auto', 'automatic': automaticRetry}) ?? false;
      if (!ok) {
        _directPairingInProgress = false;
        directStatus = 'Phone no longer available; searching again';
        if (automaticRetry) _retrySavedPhoneSoon(fresh: true);
      }
    } catch (e) {
      _directPairingInProgress = false;
      directStatus = 'Could not join phone: $e';
      if (automaticRetry) _retrySavedPhoneSoon(fresh: true);
    }
    notifyListeners();
  }

  Future<void> _closePhoneDirectListener() async {
    final server = _phoneDirectServer;
    _phoneDirectServer = null;
    _phoneAdvertised = false;
    await server?.close();
  }

  Future<void> _openPhoneDirectListener() async {
    if (_phoneListenerBusy || _phoneDirectServer != null ||
        !enabled || role != 'sender' || !_directRequested ||
        !_directGroupConnected || _directGroupOwnerIp.isEmpty) return;
    _phoneListenerBusy = true;
    final epoch = _directEpoch;
    final host = _directGroupOwnerIp;
    try {
      final server = await ServerSocket.bind(host, port);
      if (epoch != _directEpoch || !enabled || !_directGroupConnected ||
          role != 'sender' || !_directRequested) {
        await server.close();
        return;
      }
      _phoneDirectServer = server;
      status = 'Phone group created; advertising VYBE service';
      activeTransport = 'Wi-Fi Direct host';
      server.listen((peer) {
        if (epoch != _directEpoch || !enabled || !_directRequested ||
            !_directGroupConnected || _socket != null || role != 'sender') {
          peer.destroy();
          return;
        }
        // This listener is bound only to the actual P2P owner address.
        // The receiver must still prove its VYBE identity in the hello.
        _attachDirectSender(peer);
      }, onError: (Object error) {
        if (identical(_phoneDirectServer, server)) {
          unawaited(_closePhoneDirectListener());
          directStatus = 'Phone data listener failed: $error';
          notifyListeners();
        }
      });
    } catch (e) {
      directStatus = 'Could not open phone Wi-Fi Direct data listener: $e';
      status = directStatus;
    } finally {
      _phoneListenerBusy = false;
      notifyListeners();
    }
  }

  void _attachDirectSender(Socket peer) {
    final generation = ++_generation;
    _retry?.cancel(); _retry = null;
    _sendTimer?.cancel(); _sendTimer = null;
    _helloTimer?.cancel(); _helloTimer = null;
    _lastPayload = ''; _lastTrack = ''; _lastArtHash = 0;
    _lastMetadataState = ''; _lastMetadataSentAt = 0;
    _lastSentLyricsTrack = ''; _lastSentLyrics = null;
    _lastSentCoverflowRevision = -1;
    _prefetchSent.clear(); _artSentTrack = '';
    _artGeneration++; _fanartGeneration++; _clearLogoGeneration++;
    _sentFanartArtist = ''; _sentFanartHash = 0;
    _sentClearLogoArtist = ''; _sentClearLogoHash = 0;
    _encodingClearLogoArtist = ''; _encodingClearLogoHash = 0;
    _clearLogoAckTimer?.cancel(); _clearLogoAckTimer = null;
    _socket = peer;
    _tcpConnectedViaDirect = true;
    _tcpConnectedViaWired = false;
    activeTransport = 'Wi-Fi Direct';
    _peerHeartbeat.received(DateTime.now().millisecondsSinceEpoch);
    _senderReceiverIdentityVerified = false;
    status = 'Verifying head unit identity...';
    final address = peer.remoteAddress.address;
    try {
      peer.writeln(jsonEncode({'v': 2, 'kind': 'phone_hello', 'id': localDeviceId}));
    } catch (_) {
      _senderDisconnected(peer); peer.destroy(); return;
    }
    _helloTimer = Timer(const Duration(seconds: 10), () {
      if (identical(_socket, peer) && !_senderReceiverIdentityVerified) {
        _senderDisconnected(peer); peer.destroy();
        directStatus = 'Head unit did not confirm its identity'; notifyListeners();
      }
    });
    _socketSub = peer.cast<List<int>>().transform(utf8.decoder)
        .transform(const LineSplitter()).listen((line) {
      if (generation != _generation || !identical(_socket, peer)) return;
      try {
        final data = jsonDecode(line);
        if (data is! Map || data['v'] != 2) return;
        _peerHeartbeat.received(DateTime.now().millisecondsSinceEpoch);
        if (!_senderReceiverIdentityVerified) {
          if (data['kind'] != 'hello') return;
          final id = data['id']?.toString() ?? '';
          if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(id) ||
              (pairedReceiverId.isNotEmpty && pairedReceiverId != id)) {
            _senderDisconnected(peer); peer.destroy();
            directStatus = 'Different head unit; forget the old pairing on the phone first';
            notifyListeners(); return;
          }
          _helloTimer?.cancel(); _helloTimer = null;
          pairedReceiverId = id;
          _savedDirectReceiverId = id;
          receiverAddress = address;
          _senderReceiverIdentityVerified = true;
          status = 'Connected to head unit via phone Wi-Fi Direct';
          directStatus = status;
          unawaited(SharedPreferences.getInstance().then((p) async {
            await p.setString('link_paired_receiver', id);
            await p.setString('link_direct_receiver_id', id);
            await p.setString('link_address', address);
          }));
          _sendTimer = Timer.periodic(const Duration(seconds: 2), (_) => _senderTick());
          _send(); notifyListeners(); return;
        }
        if (data['kind'] == 'ping') {
          peer.writeln(jsonEncode({'v': 2, 'kind': 'pong'}));
        } else if (data['kind'] == 'playback_control') {
          _receivePlaybackControl(data);
        } else if (data['kind'] == 'video_status') {
          _readVideoReport(data);
        } else if (data['kind'] == 'genre_ack') {
          _receiveGenreAck(peer, data);
        } else if (data['kind'] == 'clearlogo_ack' &&
            data['artist'] == _sentClearLogoArtist && data['hash'] == _sentClearLogoHash) {
          _clearLogoAckTimer?.cancel(); _clearLogoAckTimer = null;
          artworkStatus = 'Clearlogo received by head unit'; notifyListeners();
        }
      } catch (_) {}
    }, onDone: () => _senderDisconnected(peer),
      onError: (_) => _senderDisconnected(peer), cancelOnError: true);
    notifyListeners();
  }

  Future<void> _dialPhoneDirect() async {
    if (_directDialBusy || _socket != null || role != 'receiver' ||
        (_savedPhoneAutoRecovery && _connecting) ||
        !_directGroupConnected || !_directRequested || !_directAuthorized() ||
        _directGroupOwnerIp.isEmpty) return;
    final code = _selectedDirectPhoneCode;
    final expected = _selectedDirectPhoneId.isNotEmpty
        ? _selectedDirectPhoneId : (code.isEmpty ? _savedDirectPhoneId : '');
    if (expected.isEmpty && code.isEmpty) return;
    _directDialBusy = true;
    final epoch = _directEpoch;
    try {
      final peer = await Socket.connect(_directGroupOwnerIp, port,
          timeout: Duration(seconds: _savedPhoneAutoRecovery ? 2 : 4));
      if (epoch != _directEpoch || !enabled || !_directGroupConnected ||
          role != 'receiver' || _socket != null || !_directRequested) {
        peer.destroy(); return;
      }
      _socket = peer;
      _tcpConnectedViaDirect = true;
      _peerHeartbeat.received(DateTime.now().millisecondsSinceEpoch);
      bool verified = false;
      status = 'Verifying VYBE phone...';
      _helloTimer?.cancel();
      _helloTimer = Timer(Duration(seconds: _savedPhoneAutoRecovery ? 5 : 10), () {
        if (identical(peer, _socket) && !verified) {
          _receiverDisconnected(peer); peer.destroy();
          directStatus = 'Phone did not confirm its identity'; notifyListeners();
          if (_savedPhoneAutoRecovery && _savedPhoneRecovery.routeFailed()) {
            unawaited(_repairSavedPhoneSession('phone hello timed out'));
          }
        }
      });
      _socketSub = peer.cast<List<int>>().transform(utf8.decoder)
          .transform(const LineSplitter()).listen((line) {
        if (!identical(peer, _socket) || epoch != _directEpoch) return;
        if (!verified) {
          try {
            final data = jsonDecode(line);
            if (data is! Map || data['v'] != 2 || data['kind'] != 'phone_hello') return;
            final id = data['id']?.toString().toLowerCase() ?? '';
            if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(id) ||
                (expected.isNotEmpty ? id != expected : !id.endsWith(code))) {
              _receiverDisconnected(peer); peer.destroy();
              _selectedDirectPhoneId = ''; _selectedDirectPhoneCode = '';
              directPairingDiagnostic = 'Phone identity did not match the selection. Choose the correct phone and pairing code.';
              directStatus = directPairingDiagnostic;
              notifyListeners();
              unawaited(resetDirectSession()); return;
            }
            verified = true;
            _peerHeartbeat.received(DateTime.now().millisecondsSinceEpoch);
            _savedPhoneRecovery.verified();
            _savedPhoneEmptyScans = 0;
            _automaticPhonePairing = false;
            _helloTimer?.cancel(); _helloTimer = null;
            _savedDirectPhoneId = id;
            _selectedDirectPhoneId = id;
            _selectedDirectPhoneCode = '';
            directRawScan = false;
            unawaited(SharedPreferences.getInstance().then((p) =>
                p.setString('link_direct_phone_id', id)).then<void>((_) {}));
            activeTransport = 'Wi-Fi Direct';
            status = 'Connected to VYBE phone';
            directStatus = status;
            _resetReceivedPrefetch();
            _model?.setLinkReceiverActive(true);
            peer.writeln(jsonEncode({'v': 2, 'kind': 'hello', 'id': localDeviceId}));
            notifyListeners();
          } catch (_) {}
          return;
        }
        _receive(line);
      }, onDone: () => _receiverDisconnected(peer),
        onError: (_) => _receiverDisconnected(peer), cancelOnError: true);
      notifyListeners();
    } catch (e) {
      directStatus = 'Phone data connection failed: $e';
      notifyListeners();
      if (epoch == _directEpoch && _savedPhoneAutoRecovery) {
        if (_savedPhoneRecovery.routeFailed()) {
          await _repairSavedPhoneSession('saved group cannot reach phone data listener');
        }
        _retrySavedPhoneSoon();
      }
    } finally {
      _directDialBusy = false;
    }
  }

  int _generation = 0;

  String? _wiredSourceFor(String address) {
    final parts = address.split('.');
    if (parts.length != 4) return null;
    for (final local in _wiredAddresses) {
      final segment = local.split('.');
      if (segment.length == 4 &&
          segment[0] == parts[0] &&
          segment[1] == parts[1] &&
          segment[2] == parts[2] &&
          local != address) return local;
    }
    return null;
  }

  bool _isWiredDestination(String address) =>
      _wiredSourceFor(address) != null;

  List<LinkReceiver> _matchingReceivers(List<LinkReceiver> devices) {
    if (pairedReceiverId.isNotEmpty) {
      return devices.where((d) => d.id == pairedReceiverId).toList();
    }
    // Never guess which head unit should be paired when several answer.
    return devices.length == 1 ? devices : <LinkReceiver>[];
  }

  /// Refresh without interrupting a healthy connection. The OS exposes
  /// RNDIS/NCM/USB ethernet once tethering is active; a charging-only cable
  /// is not a valid network link.
  Future<void> refreshWired({bool reconnect = true}) async {
    if (_wiredRefreshing) return;
    _wiredRefreshing = true;
    try {
      final addresses = await LinkDiscovery.wiredAddresses();
      final changed = addresses.join('|') != _wiredAddresses.join('|');
      _wiredAddresses = addresses;
      wiredAvailable = addresses.isNotEmpty;
      if (!wiredAvailable) {
        wiredStatus = 'No USB tethering network detected';
      } else if (activeTransport == 'USB tethering' && _socket != null) {
        wiredStatus = 'Connected over USB';
      } else {
        wiredStatus = 'USB network detected: ${addresses.join(', ')}';
      }
      if (changed) notifyListeners();
      if (!changed || !reconnect || !enabled || !autoConnect ||
          role != 'sender') return;
      if (!wiredAvailable && _tcpConnectedViaWired) {
        // Network disappeared before TCP noticed: reconnect over Wi-Fi.
        final peer = _socket;
        if (peer != null) {
          _senderDisconnected(peer);
          peer.destroy();
        }
      } else if (wiredAvailable && preferWired) {
        if (_socket == null && !_connecting) {
          unawaited(connect());
        } else if (_socket != null && !_tcpConnectedViaWired) {
          // Verify the trusted receiver responds over USB before switching.
          unawaited(_upgradeToWired());
        }
      }
    } finally {
      _wiredRefreshing = false;
    }
  }

  Future<void> _upgradeToWired() async {
    if (_wiredUpgradeBusy || !enabled || !autoConnect || !preferWired ||
        !wiredAvailable || role != 'sender' || _tcpConnectedViaWired ||
        _socket == null || _connecting) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastWiredUpgradeMs < 15000) return;
    _lastWiredUpgradeMs = now;
    _wiredUpgradeBusy = true;
    try {
      for (final local in _wiredAddresses) {
        final devices = await LinkDiscovery.scan(
            sourceAddress: local,
            timeout: const Duration(milliseconds: 1100));
        final matching = _matchingReceivers(devices);
        if (matching.isEmpty || _socket == null || !wiredAvailable) continue;
        final candidate = matching.first.address;
        if (!_isWiredDestination(candidate)) continue;
        _savedWiredReceiverIp = candidate;
        wiredStatus = 'Paired head unit found over USB; switching';
        notifyListeners();
        // The exact receiver ID was confirmed by its UDP reply. Keep the
        // existing Wi-Fi session until this point, not at cable insertion.
        await connect();
        return;
      }
      wiredStatus = 'USB network found, but paired head unit not discovered';
      notifyListeners();
    } catch (error) {
      wiredStatus = 'USB discovery failed: $error';
      notifyListeners();
    } finally {
      _wiredUpgradeBusy = false;
    }
  }

  Future<void> setPreferWired(bool value) async {
    preferWired = value;
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setBool('link_prefer_wired', value);
    if (value) await requestWiredConnection();
  }

  Future<void> requestWiredConnection() async {
    await refreshWired(reconnect: false);
    if (!enabled) {
      wiredStatus = 'Enable VYBE Connect to use USB';
      notifyListeners();
      return;
    }
    if (!wiredAvailable) {
      wiredStatus = 'Connect USB and enable USB tethering on the phone';
      notifyListeners();
      return;
    }
    if (role == 'receiver') {
      wiredStatus = activeTransport == 'USB tethering' && _socket != null
          ? 'Connected over USB'
          : (_server == null
              ? 'USB detected; starting receiver'
              : 'USB detected; listening for phone');
      notifyListeners();
      if (_server == null) await connect();
    } else if (_tcpConnectedViaWired && _socket != null) {
      wiredStatus = 'Connected over USB';
      notifyListeners();
    } else if (_socket != null) {
      // A manual Retry bypasses the normal automatic upgrade cooldown.
      _lastWiredUpgradeMs = 0;
      await _upgradeToWired();
    } else {
      await connect();
    }
  }

  Future<bool> openUsbTetheringSettings() async {
    try {
      return await _wired.invokeMethod<bool>('openTetherSettings') ?? false;
    } catch (error) {
      wiredStatus = 'Open Android Settings → Hotspot and tethering: $error';
      notifyListeners();
      return false;
    }
  }

  /// The built-in Android media session API is device-agnostic. A visible
  /// session is necessary for the public PLAY command; a proprietary head
  /// unit may require privileges that an ordinary app does not possess.
  Future<void> scanBluetoothSources() async {
    if (role != 'receiver') return;
    bluetoothSourceStatus = 'Inspecting Android media sessions...';
    notifyListeners();
    try {
      final result = await _bluetoothAudio.invokeMethod<dynamic>('scan');
      if (result is! Map) throw StateError('No session information returned');
      final response = Map<String, dynamic>.from(result);
      bluetoothSessionAccess = response['access'] == true;
      final raw = response['sessions'];
      bluetoothSources = raw is List ? raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      bluetoothDeviceDiagnostics = 'Audio active: ${response['musicActive'] == true}; '
          'routes: ${(response['devices'] as List?)?.length ?? 0}';
      final details = response['message']?.toString() ?? 'No result';
      final selected = bluetoothSources.where(
          (s) => s['package'] == bluetoothSourcePackage);
      bluetoothSourceStatus = selected.isNotEmpty
          ? 'Selected source detected: ${selected.first['name']}'
          : details;
    } catch (error) {
      bluetoothSessionAccess = false;
      bluetoothSources = <Map<String, dynamic>>[];
      bluetoothSourceStatus = 'Android media session check failed: $error';
    }
    notifyListeners();
  }

  Future<void> selectBluetoothSource(String packageName) async {
    if (role != 'receiver') return;
    // A source can be selected only from the Android sessions that the user
    // inspected. Do not allow hardcoded/guessed OEM package identities.
    if (!bluetoothSources.any((s) => s['package'] == packageName)) return;
    bluetoothSourcePackage = packageName;
    bluetoothSourceStatus = 'Saved Android media source: $packageName';
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('link_bluetooth_source', packageName);
  }

  Future<void> setBluetoothAutoResume(bool selected) async {
    if (role != 'receiver') return;
    if (selected && bluetoothSourcePackage.isEmpty) {
      bluetoothSourceStatus = 'Select a detected Android media source first';
      notifyListeners();
      return;
    }
    bluetoothAutoResume = selected;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('link_bluetooth_auto_resume', selected);
  }

  /// A request is not proof that Bluetooth audio is routed to speakers.
  /// Never retry continuously, take audio focus, or launch an arbitrary app.
  Future<void> requestBluetoothSourcePlay({bool automatic = false}) async {
    if (role != 'receiver' || _bluetoothRequestBusy) return;
    if (bluetoothSourcePackage.isEmpty) {
      bluetoothSourceStatus = 'Select an Android media source first';
      notifyListeners();
      return;
    }
    if (automatic && (!bluetoothAutoResume || !enabled)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (automatic && now - _lastBluetoothAutoMs < 20000) return;
    if (automatic) _lastBluetoothAutoMs = now;
    _bluetoothRequestBusy = true;
    try {
      final response = await _bluetoothAudio.invokeMethod<dynamic>(
          'requestPlay', <String, dynamic>{
        'package': bluetoothSourcePackage,
      });
      if (response is Map) {
        bluetoothSourceStatus =
            response['message']?.toString() ?? 'No response to play request';
      } else {
        bluetoothSourceStatus = 'Android did not return a play-request result';
      }
    } catch (error) {
      bluetoothSourceStatus = 'Android cannot activate the selected source: $error';
    } finally {
      _bluetoothRequestBusy = false;
      notifyListeners();
    }
  }

  /// Manual-only diagnostic. Android sends the key to whichever system
  /// media consumer currently holds it, which may be an unrelated player.
  Future<void> requestSystemMediaPlay() async {
    if (role != 'receiver') return;
    try {
      final response = await _bluetoothAudio.invokeMethod<dynamic>('systemPlay');
      bluetoothSourceStatus = response is Map
          ? (response['message']?.toString() ?? 'Media key dispatched')
          : 'No response from system media key';
    } catch (error) {
      bluetoothSourceStatus = 'System media key unavailable: $error';
    }
    notifyListeners();
  }

  Future<void> initialize(NowPlayingModel model) async {
    model.linkTransport = sendPlaybackControl;
    if (_initialized) {
      if (!identical(_model, model)) {
        _model?.removeListener(_onModel);
        _model = model;
        model.addListener(_onModel);
        model.setLinkLyricsSourceEnabled(enabled && role == 'sender');
        model.setLinkGenreSourceEnabled(enabled && role == 'sender' && _manualGenreSelection.isEmpty);
      }
      onResumed();
      return;
    }
    _initialized = true;
    _model = model;
    final p = await SharedPreferences.getInstance();
    enabled = p.getBool('link_enabled') ?? ((p.getString('vybe_device_type') ?? '') == 'head_unit');
    // Restore user-enabled background protection before starting discovery.
    // This service does not connect or capture audio; it only keeps the
    // existing Flutter networking process and Wi-Fi radio prioritized.
    if (enabled) unawaited(_setLinkBackgroundEnabled(true));
    // New installs choose this during onboarding. For existing users,
    // preserve their previously configured sender/receiver role.
    final savedRole = p.getString('link_role') ?? 'sender';
    deviceType = p.getString('vybe_device_type') ??
        (savedRole == 'receiver' ? 'head_unit' : 'phone');
    role = deviceType == 'head_unit' ? 'receiver' : 'sender';
    model.setLinkLyricsSourceEnabled(enabled && role == 'sender');
    model.setLinkGenreSourceEnabled(enabled && role == 'sender' && _manualGenreSelection.isEmpty);
    _autoPreferenceExplicit = p.getBool('link_auto') != null;
    autoConnect = p.getBool('link_auto') ?? (role == 'receiver');
    bluetoothSourcePackage = p.getString('link_bluetooth_source') ?? '';
    bluetoothAutoResume = p.getBool('link_bluetooth_auto_resume') ?? false;
    // Earlier builds experimented with USB tethering, now disabled.
    preferWired = false;
    _savedWiredReceiverIp = (p.getString('link_wired_address') ?? '').trim();
    receiverAddress = (p.getString('link_address') ?? '').trim();
    pairedReceiverId = p.getString('link_paired_receiver') ?? '';
    _savedDirectPeerAddress = p.getString('link_direct_peer') ?? '';
    _savedDirectPeerName = p.getString('link_direct_peer_name') ?? '';
    _savedDirectReceiverId = p.getString('link_direct_receiver_id') ?? '';
    _directPreferred = p.getBool('link_direct_preferred') ?? false;
    _savedDirectPhoneId = p.getString('link_direct_phone_id') ?? '';
    _directRequested = _canResumeSavedDirect;
    status = enabled ? (role == 'sender' ? 'Ready to start phone Wi-Fi Direct' :
        'Ready to find VYBE phone') : 'Disabled';
    directBandMode = 'auto';
    localDeviceId = p.getString('link_device_id') ?? '';
    if (localDeviceId.isEmpty) {
      final random = Random.secure();
      localDeviceId = List<int>.generate(16, (_) => random.nextInt(256))
          .map((value) => value.toRadixString(16).padLeft(2, '0')).join();
      await p.setString('link_device_id', localDeviceId);
    }
    model.addListener(_onModel);
    await directInitialize();
    await _updateAddresses();
    if (enabled && role == 'receiver') {
      // Finish binding the TCP listener BEFORE automatically publishing the
      // head unit's P2P group. A delayed ATOTO startup previously advertised
      // a receiver that couldn't answer the very first TCP hello.
      await connect();
    } else if (enabled && role == 'sender' && autoConnect &&
        !_directPreferred) {
      // Shared Wi-Fi uses its own discovery. Direct must form a P2P group
      // before we ever try connecting to the saved group-owner IP.
      unawaited(connect());
    }
    if (enabled && autoConnect && _directPreferred && directAvailable) {
      try { await _direct.invokeMethod<bool>('start'); } catch (_) {}
    }
    // Network auto-reconnect is not enough if Wi-Fi Direct itself vanished.
    // When the user has already chosen Direct, restore its group/peer without
    // asking for the IP again. A running LAN socket takes priority.
    _resumeSavedDirect(immediately: true);
    _directRecoveryTimer?.cancel();
    _directRecoveryTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_canResumeSavedDirect && _socket == null) {
        _resumeSavedDirect();
      } else if (enabled && _directPreferred && _directRequested && !_directResetInProgress && _socket == null && _directAuthorized()) {
        unawaited(_recoverDirect());
      }
    });
    // Android/network transitions may not generate a socket close event.
    // Periodically recover a missing connection without user interaction.
    _connectionWatchdog?.cancel();
    _lastWatchdogTick = DateTime.now().millisecondsSinceEpoch;
    _connectionWatchdog = Timer.periodic(const Duration(seconds: 3), (_) {
      // A long scheduler pause after switching apps is not evidence the
      // network socket failed. Give the remote one bounded response window.
      // Repeated scheduler pauses cannot indefinitely postpone recovery.
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastWatchdogTick > 6500 && _socket != null) {
        _peerHeartbeat.allowResumeProbe(now);
      }
      _lastWatchdogTick = now;
      // No USB tethering polling while this mode is disabled.
      final peer = _socket;
      if (peer != null) {
        if (_peerHeartbeat.expired(now,
            timeoutMs: role == 'receiver' && _tcpConnectedViaDirect ? 8000 : 11000)) {
          if (role == 'sender') _senderDisconnected(peer);
          else _receiverDisconnected(peer);
          peer.destroy();
          return;
        }
        try { peer.writeln(jsonEncode({'v': 2, 'kind': 'ping'})); }
        catch (_) { if (role == 'sender') _senderDisconnected(peer); else _receiverDisconnected(peer); }
      }
      if (!enabled || (role == 'sender' && !autoConnect)) return;
      // Keep UDP pairing discoverable even if it failed after TCP binding.
      if (role == 'receiver' && _server != null && _responder == null) {
        unawaited(_ensureResponder());
      }
      if (_canResumeSavedDirect && _socket == null) {
        _directRequested = true;
        if (role == 'receiver' && _server == null && !_connecting) {
          unawaited(connect());
        }
        if (_directGroupConnected || role == 'sender' || _server != null) {
          _resumeSavedDirect();
        }
        return;
      }
      if (_connecting || _retry?.isActive == true) return;
      if (_directPreferred && _directRequested) {
        if (_socket == null) unawaited(_recoverDirect());
        return;
      }
      if (role == 'sender' && _socket == null) {
        if (_directPreferred && !_directGroupConnected) {
          // No IP address is reachable until Android actually forms Direct.
          // Never race saved-IP TCP with P2P negotiation.
          _trySavedDirectPeer();
          if (_mayAutoPairDirect) unawaited(_recoverDirect());
          return;
        }
        if (_directPreferred && !_hasConfirmedDirectReceiver) return;
        connect();
      }
      if (role == 'receiver' && _server == null) connect();
    });
    notifyListeners();
  }

  /// Run discovery only when pairing is requested or a trusted receiver's
  /// saved IP stops working. No IP entry is needed for first-time pairing.
  Future<void> findReceivers() async {
    if (searchingReceivers) return;
    searchingReceivers = true;
    status = 'Searching for nearby VYBE receivers...';
    notifyListeners();
    final results = await LinkDiscovery.scan();
    receivers = results;
    searchingReceivers = false;
    discoveryStatus = results.isEmpty
        ? 'No UDP response on this network (Direct or saved IP may still work)'
        : 'Found ' + results.length.toString() + ' receiver(s)';
    if (_socket == null && role == 'sender') {
      status = results.isEmpty
          ? (autoConnect
              ? 'Shared Wi-Fi discovery unavailable; checking saved pairing'
              : 'No receiver found; manual pairing only')
          : 'Found ' + results.length.toString() + ' VYBE receiver(s)';
    }
    notifyListeners();
  }

  Future<void> pairReceiver(LinkReceiver receiver) async {
    _directRequested = false;
    _directPreferred = false;
    _directGroupConnected = false;
    _directGroupOwnerIp = '';
    directRawScan = false; directRawPeers = []; directSearchActive = false;
    _directSearchTimer?.cancel();
    _directEpoch++;
    if (_tcpConnectedViaDirect && _socket != null) {
      final peer = _socket!;
      _senderDisconnected(peer); peer.destroy();
    }
    await _closePhoneDirectListener();
    final settings = await SharedPreferences.getInstance();
    await settings.setBool('link_direct_preferred', false);
    pairedReceiverId = receiver.id;
    receiverAddress = receiver.address;
    _manualPairDeadlineMs =
        DateTime.now().millisecondsSinceEpoch + 40000;
    enabled = true;
    final p = await SharedPreferences.getInstance();
    await p.setString('link_paired_receiver', pairedReceiverId);
    await p.setString('link_address', receiverAddress);
    // Do not route pairing through configure(address:): it intentionally
    // clears the saved receiver identity for manual IP changes.
    await configure(isEnabled: true, deviceRole: 'sender');
    if (_socket == null) await connect(manual: true);
  }

  /// Called when the UI returns from another app. Background reconnect is
  /// best-effort: Android can suspend this Flutter process.
  void onResumed() {
    if (!enabled) return;
    unawaited(_setLinkBackgroundEnabled(true));
    // Give the existing socket a fresh heartbeat window after Android
    // suspended the UI. A slow resume must not be classified as link loss.
    if (_socket != null) {
      _peerHeartbeat.allowResumeProbe(DateTime.now().millisecondsSinceEpoch);
      try { _socket?.writeln(jsonEncode({'v': 2, 'kind': 'ping'})); }
      catch (error) {
        debugPrint('VYBE Link resume ping failed: $error');
        final peer = _socket;
        if (peer != null) {
          if (role == 'receiver') _receiverDisconnected(peer);
          else _senderDisconnected(peer);
          peer.destroy();
        }
      }
    }
    if (_canResumeSavedDirect) _directRequested = true;
    // Manual mode disables proactive pairing, not the receiver's listener.
    // An explicitly chosen phone cannot connect if the listener disappeared
    // when Android backgrounded or relaunched the head unit.
    if (role == 'receiver' && _server == null && !_connecting) {
      unawaited(() async {
        await connect(manual: true);
        if (enabled && _directAuthorized() && _directRequested && _directPreferred && _server != null) {
          await _recoverDirect(immediately: true);
        }
      }());
      return;
    }
    if (!_directAuthorized()) return;
    if (_directPreferred) {
      if (_canResumeSavedDirect ||
          DateTime.now().millisecondsSinceEpoch < _manualPairDeadlineMs) {
        _directRequested = true;
        unawaited(_recoverDirect(immediately: true));
      }
      return;
    }
    if (_connecting) return;
    if (role == 'sender' && _socket == null &&
        (!_directPreferred || _directGroupConnected)) connect();
  }

  /// One recovery action covers BOTH the underlying Wi-Fi Direct network and
  /// TCP transport. It never requires a numeric IP address.
  Future<void> reconnectAutomatically() async {
    if (_directResetInProgress || _socket != null) return;
    if (_directPreferred) {
      await directStart(receiver: role == 'receiver');
      return;
    }
    if (!enabled) await configure(isEnabled: true);
    if (role == 'receiver') {
      if (_server == null) await connect(manual: true);
      return;
    }
    _manualPairDeadlineMs = DateTime.now().millisecondsSinceEpoch + 40000;
    await findReceivers();
    await connect(manual: true);
  }

  /// Recover from a wedged Android pairing without reinstalling VYBE.
  /// Optional Forget clears ONLY the previously trusted receiver identity
  /// and network addresses; the device's own identity is preserved.
  Future<void> resetDirectSession({bool forgetSaved = false, bool restart = false,
      bool automaticRecovery = false}) async {
    if (_directResetInProgress) return;
    _directResetInProgress = true;
    _restartDirectAfterReset = restart;
    _automaticDirectReset = automaticRecovery;
    _automaticPhonePairing = false;
    _savedPhoneRetry?.cancel();
    _freshPhoneDiscovery = false;
    _savedPhoneEmptyScans = 0;
    _directRequested = restart;
    _directEpoch++;
    _phoneAdvertised = false;
    phoneNetworkName = '';
    directRawScan = false; directRawPeers = [];
    directSearchActive = false; _directSearchTimer?.cancel();
    if (!restart) { _selectedDirectPhoneId = ''; _selectedDirectPhoneCode = ''; }
    _generation++;
    unawaited(_closePhoneDirectListener());
    final oldServer = _server; _server = null;
    final oldResponder = _responder; _responder = null;
    try { await oldServer?.close(); } catch (_) {}
    try { await oldResponder?.close(); } catch (_) {}
    _retry?.cancel(); _retry = null;
    _helloTimer?.cancel(); _helloTimer = null;
    _sendTimer?.cancel(); _sendTimer = null;
    _clearLogoAckTimer?.cancel(); _clearLogoAckTimer = null;
    _connectPending = false;
    _directPairingInProgress = false;
    _directPairingStartedMs = 0;
    _manualPairDeadlineMs = restart && !automaticRecovery ? DateTime.now().millisecondsSinceEpoch + 120000 : 0;
    _manualDirectRecoveryAttempts = 0;
    _pendingDirectReceiverId = '';
    _pendingDirectPeerAddress = '';
    _pendingDirectPeerName = '';
    _pendingDirectRemember = false;
    _directRecoveryBusy = false;
    _directTcpFailureCount = 0;
    _lastDirectRecoveryMs = 0;
    _lastDirectPeerAttemptMs = 0;
    _directGroupConnected = false;
    _directGroupOwnerIp = '';
    _senderReceiverIdentityVerified = false;
    _staleDirectGroupResetBusy = false;
    _tcpConnectedViaDirect = false;
    _tcpConnectedViaWired = false;
    _socketSub?.cancel(); _socketSub = null;
    _socket?.destroy(); _socket = null;
    _model?.setLinkReceiverActive(false);
    activeTransport = role == 'receiver'
        ? 'Listening on available networks' : 'Disconnected';
    directPeers = [];
    if (forgetSaved && role == 'receiver') {
      _savedDirectPhoneId = '';
      autoConnect = false;
      _autoPreferenceExplicit = true;
      _directPreferred = false;
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString('link_direct_phone_id', '');
        await p.setBool('link_auto', false);
        await p.setBool('link_direct_preferred', false);
      } catch (e) { directPairingDiagnostic = 'Could not clear saved phone: $e'; }
    }
    if (forgetSaved && role == 'sender') {
      // Do not let auto-reconnect immediately select a device that the
      // user explicitly chose to forget.
      autoConnect = false;
      _autoPreferenceExplicit = true;
      _directPreferred = false;
      receiverAddress = '';
      pairedReceiverId = '';
      _savedDirectReceiverId = '';
      _savedDirectPeerAddress = '';
      _savedDirectPeerName = '';
      _savedWiredReceiverIp = '';
      receivers = [];
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('link_auto', false);
        await prefs.setBool('link_direct_preferred', false);
        for (final key in <String>[
          'link_address', 'link_paired_receiver', 'link_direct_receiver_id',
          'link_direct_peer', 'link_direct_peer_name', 'link_wired_address',
        ]) {
          await prefs.setString(key, '');
        }
      } catch (error) {
        directPairingDiagnostic = 'Could not clear saved receiver: $error';
      }
    }
    status = forgetSaved
        ? 'Old device identity forgotten; clearing Android Wi-Fi Direct'
        : 'Clearing stalled Wi-Fi Direct session';
    directStatus = status;
    notifyListeners();
    try {
      final accepted = await _direct.invokeMethod<bool>('resetSession') ?? false;
      if (!accepted && _directResetInProgress) {
        _directResetInProgress = false;
        directStatus = 'Android could not start a Wi-Fi Direct reset; check permissions';
        status = 'Reset unavailable; check Wi-Fi and Nearby devices permission';
      }
    } catch (error) {
      _directResetInProgress = false;
      directStatus = 'Wi-Fi Direct reset request failed: $error';
      status = 'Reset failed; check permissions and retry';
    }
    notifyListeners();
  }

  /// Choose the installed device once, instead of asking the user to pick
  /// sender/receiver again in Connect settings.
  Future<void> setDeviceType(String type) async {
    if (type != 'phone' && type != 'head_unit') return;
    deviceType = type;
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setString('vybe_device_type', type);
    await configure(deviceRole: type == 'head_unit' ? 'receiver' : 'sender',
      isEnabled: type == 'head_unit' && p.getBool('link_enabled') == null ? true : null,
      automatic: type == 'head_unit' && p.getBool('link_auto') == null ? true : null);
  }

  // Apply UI changes synchronously. Network and disk operations must never
  // delay the visual state of a switch or device-role control.
  Future<void> configure({bool? isEnabled, String? deviceRole, bool? automatic, String? address}) async {
    final endpointChanged = (isEnabled != null && isEnabled != enabled) ||
        (deviceRole != null && deviceRole != role) ||
        (address != null && address.trim() != receiverAddress);
    final disabledAuto = automatic == false && autoConnect;
    if (isEnabled != null && isEnabled != enabled) {
      // Foreground service life follows the user's Connect toggle, not the
      // automatic-reconnect toggle. Do not stop it when switching apps.
      unawaited(_setLinkBackgroundEnabled(isEnabled));
    }
    if (isEnabled != null) enabled = isEnabled;
    if (deviceRole != null && (deviceRole == 'sender' || deviceRole == 'receiver')) role = deviceRole;
    _model?.setLinkLyricsSourceEnabled(enabled && role == 'sender');
    _model?.setLinkGenreSourceEnabled(enabled && role == 'sender' && _manualGenreSelection.isEmpty);
    if (automatic != null) {
      autoConnect = automatic;
      _autoPreferenceExplicit = true;
    }
    if (!enabled || disabledAuto) {
      _savedPhoneRetry?.cancel();
      _automaticPhonePairing = false;
      _retry?.cancel();
      _retry = null;
      _connectPending = false;
      if (!enabled ||
          DateTime.now().millisecondsSinceEpoch >= _manualPairDeadlineMs) {
        _manualPairDeadlineMs = 0;
      }
      if (_connecting && _socket == null &&
          DateTime.now().millisecondsSinceEpoch >= _manualPairDeadlineMs) {
        // Invalidate any pending saved-IP/UDP attempt. It must not finish
        // after the user explicitly selected manual-only operation.
        _generation++;
      }
    }
    if (!enabled) {
      _directRequested = false; _directEpoch++;
      directSearchActive = false; directRawScan = false; directRawPeers = []; directPeers = [];
      _directSearchTimer?.cancel();
      _directGroupConnected = false; _directPairingInProgress = false;
      unawaited(_closePhoneDirectListener());
      try { await _direct.invokeMethod<bool>('cancelAuto'); } catch (_) {}
      if (directActive && !_directResetInProgress) {
        await resetDirectSession();
      }
    }
    if (disabledAuto &&
        DateTime.now().millisecondsSinceEpoch >= _manualPairDeadlineMs) {
      _directPairingInProgress = false;
      _directPairingStartedMs = 0;
      // Preference changes must not cancel an explicitly requested manual
      // pairing session while Android is still negotiating it.
      try { await _direct.invokeMethod<bool>('cancelAuto'); }
      catch (error) { debugPrint('VYBE could not cancel auto pairing: $error'); }
    }
    if (address != null) {
      final requested = address.trim();
      if (requested != receiverAddress) {
        pairedReceiverId = ''; // Manual new IP means explicitly pairing again.
      }
      receiverAddress = requested;
    }
    final manualWindow = DateTime.now().millisecondsSinceEpoch <
        _manualPairDeadlineMs;
    status = !enabled ? 'Disabled' :
        (_socket != null && role == 'sender')
            ? 'Connected to ${receiverAddress}' :
        (!autoConnect && !manualWindow && role == 'sender')
            ? 'Manual mode: start phone Wi-Fi Direct or find a shared Wi-Fi head unit' :
        'Connecting...';
    notifyListeners();
    // Turning off automatic reconnection must NOT call connect() again.
    // Receiver TCP listening is allowed in manual mode; sender discovery and
    // connection occur only after a deliberate manual action.
    final hasEndpoint = (role == 'sender' && _socket != null) ||
        (role == 'receiver' && _server != null);
    final shouldConnect = !enabled ||
        (role == 'receiver' && !hasEndpoint) ||
        (enabled && role == 'sender' && (autoConnect || manualWindow) &&
            (!_directPreferred || _directGroupConnected) &&
            (endpointChanged || !hasEndpoint));
    final connection = shouldConnect
        ? connect(manual: !autoConnect && manualWindow)
        : Future<void>.value();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool('link_enabled', enabled);
      await p.setString('link_role', role);
      await p.setBool('link_auto', autoConnect);
      await p.setString('link_address', receiverAddress);
      await p.setString('link_paired_receiver', pairedReceiverId);
    } catch (e) {
      status = 'Could not save settings: $e';
      notifyListeners();
    }
    await connection;
    if (enabled && (automatic == true || isEnabled == true)) {
      _resumeSavedDirect(immediately: true);
    }
  }

  /// The TCP server can be listening before the separate UDP discovery
  /// responder has bound. Retry discovery without restarting a working server.
  Future<void> _ensureResponder() async {
    if (_responder != null || _startingResponder || !enabled ||
        role != 'receiver' || _server == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastResponderAttemptMs < 5000) return;
    _lastResponderAttemptMs = now;
    _startingResponder = true;
    final generation = _generation;
    try {
      final started = await LinkDiscoveryResponder.start(localDeviceId);
      if (generation == _generation && enabled &&
          role == 'receiver' && _server != null) {
        _responder = started;
        discoveryStatus = 'UDP discovery responder ready';
      } else {
        await started.close();
      }
    } catch (error) {
      discoveryStatus = 'TCP ready but UDP discovery unavailable: $error';
      debugPrint('VYBE Connect discovery responder failed: $error');
    } finally {
      _startingResponder = false;
      notifyListeners();
    }
  }

  Future<void> _updateAddresses() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      localAddresses = interfaces.expand((i) => i.addresses)
          .where((a) => !a.isLoopback).map((a) => a.address).join(', ');
    } catch (_) { localAddresses = 'Unavailable'; }
  }

  /// Connection addresses are discovered from Android Wi-Fi Direct group
  /// information or from VYBE's UDP discovery. A user-entered IP is never
  /// required. Receiver identity is learned asynchronously without blocking
  /// the first metadata packet.
  Future<void> connect({bool manual = false}) async {
    if (enabled && role == 'sender' && _directPreferred) return;
    if (enabled && role == 'receiver' && _directRequested && _socket != null) return;
    if (_directResetInProgress && enabled) return;
    if (enabled && role == 'sender' && _directPreferred &&
        _directGroupConnected && directBandMode != 'auto') {
      final expected = directBandMode == '5ghz' ? '5 GHz' : '2.4 GHz';
      if (!directBandVerified || directActualBand != expected) {
        // Other watchdog/retry paths must not bypass the strict-band test.
        // Only the band's *actual* measured group frequency permits TCP.
        return;
      }
    }
    if (enabled && role == 'sender' && _directPreferred &&
        !_directGroupConnected) {
      // Wi-Fi Direct must complete group negotiation before TCP.
      return;
    }
    if (enabled && role == 'sender' && !autoConnect && !manual &&
        DateTime.now().millisecondsSinceEpoch >= _manualPairDeadlineMs) {
      return; // User explicitly chose manual-only mode.
    }
    if (enabled && role == 'sender' && _directPairingInProgress &&
        !_directGroupConnected) {
      status = 'Waiting for Wi-Fi Direct pairing to complete';
      notifyListeners();
      return; // Never race a TCP connection with group negotiation.
    }
    // A Wi-Fi Direct "connected" event can arrive while an old-IP attempt
    // is in progress. Do not discard it: run one fresh connection attempt
    // using Android's new group-owner IP as soon as the old attempt ends.
    if (_connecting) {
      _connectPending = true;
      return;
    }
    _connecting = true;
    try {
      do {
        _connectPending = false;
        await _connectInternal();
      // Native Direct broadcasts often arrive while TCP is connecting.
      // A queued retry must NEVER tear down a socket that just succeeded.
      } while (_connectPending && enabled &&
          (role == 'receiver' ? _server == null : _socket == null) &&
          (role != 'sender' || autoConnect ||
              DateTime.now().millisecondsSinceEpoch < _manualPairDeadlineMs));
    } finally {
      _connecting = false;
    }
  }

  Future<void> _connectInternal() async {
    final generation = ++_generation;
    _retry?.cancel(); _retry = null;
    _sendTimer?.cancel(); _sendTimer = null;
    _helloTimer?.cancel(); _helloTimer = null;
    _peerHeartbeat.received(0);
    await _socketSub?.cancel(); _socketSub = null;
    await _responder?.close(); _responder = null;
    _socket?.destroy(); _socket = null;
    await _server?.close(); _server = null;
    _lastPayload = ''; _lastTrack = ''; _lastArtHash = 0;
    _lastSentLyricsTrack = '';
    _lastSentLyrics = null;
    _lastSentCoverflowRevision = -1;
    _prefetchSent.clear(); _artSentTrack = '';
    _senderReceiverIdentityVerified = false;
    _artGeneration++; _rxGeneration++;
    _sentFanartArtist = ''; _currentSenderArtist = '';
    _sentFanartHash = 0; _fanartGeneration++;
    receivedFanart = null; receivedFanartArtist = '';
    _galleryReceived.clear();
    receivedClearLogo = null; receivedClearLogoArtist = '';
    _sentClearLogoArtist = ''; _sentClearLogoHash = 0; ++_clearLogoGeneration;
    _encodingClearLogoArtist = ''; _encodingClearLogoHash = 0;
    _clearLogoAckTimer?.cancel(); _clearLogoAckTimer = null;
    _lastMetadataSentAt = 0; _lastMetadataState = '';
    _remoteWasPlaying = false;
    // The sender must never clear its own media playback. A receiver retains
    // the current song briefly while the TCP session is being recovered.
    if (role != 'receiver' || !enabled) {
      _model?.setLinkReceiverActive(false, immediate: true);
    } else {
      _model?.setLinkReceiverActive(false);
    }
    await _updateAddresses();
    if (generation != _generation) return;
    if (!enabled) { status = 'Disabled'; notifyListeners(); return; }

    if (role == 'receiver') {
      activeTransport = 'Listening on available networks';
      try {
        final server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
        if (generation != _generation) { await server.close(); return; }
        _server = server;
        // Critical ordering: make the TCP listener accept immediately.
        // Starting the optional UDP LAN discovery responder can be slow on
        // the ATOTO. Awaiting it BEFORE server.listen previously let the
        // phone establish TCP while the head unit wasn't reading any hello,
        // producing timeouts and repeated failed initial connections.
        status = 'Listening on ${localAddresses.isEmpty ? "no network IP detected" : localAddresses}:$port';
        notifyListeners();
        server.listen((client) {
          if (generation != _generation || role != 'receiver' || !enabled) {
            client.destroy(); return;
          }
          if (_directRequested && (_tcpConnectedViaDirect || _directDialBusy)) { client.destroy(); return; }
          _socketSub?.cancel();
          _socket?.destroy();
          _socket = client;
          _peerHeartbeat.received(DateTime.now().millisecondsSinceEpoch);
          final overUsb = _isWiredDestination(client.remoteAddress.address);
          activeTransport = overUsb ? 'USB tethering' : 'Wi-Fi / LAN';
          if (overUsb) wiredStatus = 'Connected over USB';
          status = 'Connected via $activeTransport to ${client.remoteAddress.address}';
          _resetReceivedPrefetch();
          _model?.setLinkReceiverActive(true);
          notifyListeners();
          // Optional non-blocking identity message, useful for future
          // rediscovery but not required for metadata/artwork transfer.
          try {
            client.writeln(jsonEncode({'v': 2, 'kind': 'hello', 'id': localDeviceId}));
          } catch (_) {}
          final lines = client.cast<List<int>>()
              .transform(utf8.decoder).transform(const LineSplitter());
          _socketSub = lines.listen(
            _receive,
            onError: (_) => _receiverDisconnected(client),
            onDone: () => _receiverDisconnected(client),
            cancelOnError: true,
          );
        });
        // Start LAN discovery independently; Wi-Fi Direct joins and the
        // VYBE TCP handshake must never depend on this optional responder.
        unawaited(_ensureResponder());
      } catch (e) {
        if (generation == _generation) {
          status = 'Cannot listen for connections: $e';
          notifyListeners();
          if (autoConnect) {
            _retry?.cancel();
            _retry = Timer(const Duration(seconds: 8), () {
              if (generation == _generation && _server == null) connect();
            });
          }
        }
      }
      return;
    }

    if (_directPairingInProgress && !_directGroupConnected) {
      status = 'Waiting for Android to form Wi-Fi Direct group...';
      notifyListeners();
      return;
    }
    status = receiverAddress.isNotEmpty ? 'Connecting to saved head unit...' :
        'Searching for head unit...';
    notifyListeners();
    // Wired USB is the first choice, but never trust an arbitrary connected
    // device: discover its VYBE receiver ID before pairing. A saved wired
    // address is tried first only on the active USB subnet for fast startup.
    Socket? socket;
    String address = '';
    if (preferWired && _wiredAddresses.isNotEmpty) {
      status = 'Looking for head unit over USB tethering...';
      notifyListeners();
      if (_savedWiredReceiverIp.isNotEmpty &&
          _isWiredDestination(_savedWiredReceiverIp)) {
        try {
          socket = await Socket.connect(_savedWiredReceiverIp, port,
              sourceAddress: _wiredSourceFor(_savedWiredReceiverIp),
              timeout: const Duration(milliseconds: 1100));
          address = _savedWiredReceiverIp;
        } catch (_) {}
      }
      if (generation != _generation) { socket?.destroy(); return; }
      if (socket == null) {
        for (final source in _wiredAddresses) {
          try {
            final found = await LinkDiscovery.scan(
                sourceAddress: source,
                timeout: const Duration(milliseconds: 1100));
            if (generation != _generation) return;
            final matched = _matchingReceivers(found);
            if (matched.isEmpty ||
                !_isWiredDestination(matched.first.address)) continue;
            address = matched.first.address;
            try {
              socket = await Socket.connect(address, port,
                  sourceAddress: source,
                  timeout: const Duration(seconds: 2));
            } catch (_) {}
            if (socket != null) break;
          } catch (error) {
            wiredStatus = 'USB discovery: $error';
          }
        }
        if (generation != _generation) { socket?.destroy(); return; }
      }
    }

    // USB not ready or the receiver isn't reachable yet? If Wi-Fi Direct
    // is preferred we must only dial its live group-owner IP; shared-Wi-Fi
    // fallback could connect to an unrelated/stale endpoint mid-pairing.
    if (socket == null) {
      address = _directGroupConnected && _directGroupOwnerIp.isNotEmpty
          ? _directGroupOwnerIp : receiverAddress;
      if (address.isNotEmpty) {
        try {
          socket = await Socket.connect(address, port,
              timeout: const Duration(seconds: 2));
        } catch (_) {}
      }
    }
    if (generation != _generation) { socket?.destroy(); return; }

    // A Direct connection can form during the saved-IP attempt. Try the
    // new owner IP immediately rather than waiting for the next retry timer.
    if (socket == null && _directGroupConnected &&
        _directGroupOwnerIp.isNotEmpty && address != _directGroupOwnerIp) {
      address = _directGroupOwnerIp;
      try {
        socket = await Socket.connect(
            address, port, timeout: const Duration(seconds: 2));
      } catch (_) {}
      if (generation != _generation) { socket?.destroy(); return; }
    }

    if (socket == null && !(_directPreferred && _directGroupConnected)) {
      status = autoConnect
          ? 'Discovering VYBE head unit automatically...'
          : 'Checking selected VYBE head unit...';
      notifyListeners();
      try {
        final devices = await LinkDiscovery.scan();
        discoveryStatus = devices.isEmpty ? 'No UDP response yet'
            : 'Found ' + devices.length.toString() + ' receiver(s)';
        if (generation != _generation) return;
        // Reconnect ONLY to the paired receiver when its identity is known.
        // With one discovered receiver and no pairing, initial setup can
        // also connect without any IP entry.
        final matching = pairedReceiverId.isNotEmpty
            ? devices.where((d) => d.id == pairedReceiverId).toList()
            : (devices.length == 1 ? devices : <LinkReceiver>[]);
        if (matching.isNotEmpty) {
          address = matching.first.address;
          try {
            socket = await Socket.connect(
                address, port, timeout: const Duration(seconds: 3));
          } catch (_) {}
        }
      } catch (_) {}
    }
    if (generation != _generation) { socket?.destroy(); return; }
    if (socket == null) {
      if (_directPreferred && _directGroupConnected) {
        _directTcpFailureCount++;
        if (_directTcpFailureCount >= 3) {
          _directTcpFailureCount = 0;
          unawaited(_resetUnverifiedDirectGroup(
              'the head unit did not accept the TCP connection'));
        }
      }
      status = autoConnect
          ? 'Waiting for head unit; automatic discovery and reconnection active'
          : 'Selected head unit is not reachable; use Reconnect to try again';
      notifyListeners();
      if (autoConnect && _directPreferred && !_directGroupConnected)
        unawaited(_recoverDirect());
      _scheduleRetry(generation);
      return;
    }

    // The manual pairing session completes ONLY after verifying the TCP
    // hello, not when an arbitrary TCP port accepts a connection.
    _socket = socket;
    _tcpConnectedViaWired = _isWiredDestination(address);
    _tcpConnectedViaDirect = !_tcpConnectedViaWired &&
        _directGroupConnected &&
        _directGroupOwnerIp.isNotEmpty && address == _directGroupOwnerIp;
    activeTransport = _tcpConnectedViaWired ? 'USB tethering'
        : (_tcpConnectedViaDirect ? 'Wi-Fi Direct' : 'Wi-Fi / LAN');
    if (_tcpConnectedViaWired) {
      _savedWiredReceiverIp = address;
      wiredStatus = 'Connected over USB';
    }
    _peerHeartbeat.received(DateTime.now().millisecondsSinceEpoch);
    receiverAddress = address;
    // Persist automatically discovered network addresses for faster next
    // connection; still resolve them anew when the network changes.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('link_enabled', true);
      // Keep the user's persisted auto-connect preference unchanged.
      await prefs.setString('link_role', 'sender');
      // Save IP only after the receiver hello establishes its identity.
      if (_tcpConnectedViaWired) {
        await prefs.setString('link_wired_address', address);
      }
    } catch (e) {
      debugPrint('VYBE Link failed to persist working receiver IP: $e');
    }
    if (generation != _generation || !identical(socket, _socket)) return;
    _senderReceiverIdentityVerified = false;
    status = 'Verifying VYBE head unit identity...';
    // The selected receiver must send a valid hello before song data flows.
    final peer = socket;
    _helloTimer?.cancel();
    _helloTimer = Timer(const Duration(seconds: 7), () {
      if (identical(_socket, peer) && !_senderReceiverIdentityVerified) {
        status = 'Receiver did not confirm its VYBE identity';
        if (_tcpConnectedViaDirect) {
          unawaited(_resetUnverifiedDirectGroup('receiver hello timed out'));
        }
        peer.destroy();
        _senderDisconnected(peer);
      }
    });
    final lines = peer.cast<List<int>>()
        .transform(utf8.decoder).transform(const LineSplitter());
    _socketSub = lines.listen((line) {
      if (!identical(_socket, peer) || generation != _generation) return;
      try {
        final data = jsonDecode(line);
        if (data is! Map || data['v'] != 2) return;
        _peerHeartbeat.received(DateTime.now().millisecondsSinceEpoch);
        if (data['kind'] == 'ping') { peer.writeln(jsonEncode({'v': 2, 'kind': 'pong'})); return; }
        if (data['kind'] == 'playback_control') {
          _receivePlaybackControl(data);
          return;
        }
        if (data['kind'] == 'video_status') {
          if (_senderReceiverIdentityVerified) _readVideoReport(data);
          return;
        }
        if (data['kind'] == 'genre_ack') {
          _receiveGenreAck(peer, data);
          return;
        }
        if (data['kind'] == 'clearlogo_ack') {
          if (data['artist'] == _sentClearLogoArtist &&
              data['hash'] == _sentClearLogoHash) {
            _clearLogoAckTimer?.cancel();
            _clearLogoAckTimer = null;
            artworkStatus = 'Clearlogo received by head unit';
            notifyListeners();
          }
          return;
        }
        if (data['kind'] != 'hello') return;
        final id = (data['id'] as String?) ?? '';
        if (id.length < 16 || id.length > 128) return;
        final expectedReceiverId = _pendingDirectReceiverId.isNotEmpty
            ? _pendingDirectReceiverId : pairedReceiverId;
        if (expectedReceiverId.isNotEmpty && expectedReceiverId != id) {
          // A previously saved IP may now belong to another device. Never
          // keep reconnecting to that stale address forever; rediscover the
          // paired receiver by its stable identity on the next attempt.
          status = 'Saved IP belongs to a different receiver; rediscovering';
          receiverAddress = '';
          if (_tcpConnectedViaWired) _savedWiredReceiverIp = '';
          notifyListeners();
          unawaited(SharedPreferences.getInstance().then((prefs) async {
            await prefs.setString('link_address', '');
            if (_tcpConnectedViaWired) {
              await prefs.setString('link_wired_address', '');
            }
          }).catchError((Object error) {
            debugPrint('VYBE Link could not clear stale IP: $error');
          }));
          if (_tcpConnectedViaDirect) {
            unawaited(_resetUnverifiedDirectGroup('receiver identity mismatch'));
          }
          peer.destroy();
          _senderDisconnected(peer);
          return;
        }
        _helloTimer?.cancel();
        _helloTimer = null;
        pairedReceiverId = id;
        _directTcpFailureCount = 0;
        _senderReceiverIdentityVerified = true;
        status = 'Connected via $activeTransport to $address';
        if (_tcpConnectedViaDirect && _pendingDirectRemember &&
            _pendingDirectReceiverId == id) {
          _savedDirectReceiverId = id;
          _savedDirectPeerAddress = _pendingDirectPeerAddress;
          _savedDirectPeerName = _pendingDirectPeerName;
        }
        _pendingDirectReceiverId = '';
        _pendingDirectPeerAddress = '';
        _pendingDirectPeerName = '';
        _pendingDirectRemember = false;
        _manualDirectRecoveryAttempts = 0;
        _manualPairDeadlineMs = 0;
        _directPreferred = _directPreferred || _tcpConnectedViaDirect;
        if (!_autoPreferenceExplicit && _tcpConnectedViaDirect) {
          autoConnect = true;
        }
        _send();
        notifyListeners();
        SharedPreferences.getInstance().then((p) async {
          await p.setString('link_address', address);
          await p.setString('link_paired_receiver', id);
          if (_tcpConnectedViaDirect) {
            await p.setString('link_direct_receiver_id', id);
            await p.setString('link_direct_peer', _savedDirectPeerAddress);
            await p.setString('link_direct_peer_name', _savedDirectPeerName);
            await p.setBool('link_direct_preferred', true);
            if (!_autoPreferenceExplicit) await p.setBool('link_auto', true);
          }
        }).catchError((Object e) {
          debugPrint('VYBE Link could not remember receiver: $e');
        });
      } catch (_) {}
    }, onDone: () => _senderDisconnected(peer),
        onError: (_) => _senderDisconnected(peer), cancelOnError: true);
    _sendTimer = Timer.periodic(const Duration(seconds: 2), (_) => _senderTick());
    // The verified hello callback starts metadata delivery. 
    // Send cached clearlogos only after the first metadata packet, so the
    // receiver already knows which artist a logo belongs to.
    notifyListeners();
  }

  void _receiverDisconnected(Socket client) {
    if (!identical(client, _socket)) return;
    _helloTimer?.cancel(); _helloTimer = null;
    _tcpConnectedViaDirect = false;
    _socket = null; _model?.setLinkReceiverActive(false);
    _socketSub?.cancel(); _socketSub = null;
    client.destroy();
    _remoteWasPlaying = false;
    activeTransport = 'Listening on available networks';
    status = _savedPhoneAutoRecovery ? 'Connection lost; reconnecting to saved phone...' : 'Waiting for sender';
    notifyListeners();
    _retrySavedPhoneSoon();
  }
  void _senderDisconnected(Socket client) {
    if (!identical(client, _socket)) return;
    _socket = null;
    _tcpConnectedViaDirect = false;
    _tcpConnectedViaWired = false;
    _senderReceiverIdentityVerified = false;
    activeTransport = phoneDirectReady ? 'Wi-Fi Direct host' : 'Disconnected';
    _sendTimer?.cancel(); _sendTimer = null;
    _helloTimer?.cancel(); _helloTimer = null;
    _clearLogoAckTimer?.cancel(); _clearLogoAckTimer = null;
    status = phoneDirectReady ? 'Phone network ready; waiting for head unit' : (autoConnect
        ? 'Connection lost; reconnecting automatically...'
        : 'Connection lost; manual reconnection is enabled');
    notifyListeners();
    if (autoConnect) {
      if (_directPreferred) unawaited(_recoverDirect());
      _scheduleRetry(_generation);
    }
  }
  void _scheduleRetry(int generation) {
    if (!enabled || role != 'sender' ||
        (!autoConnect &&
            DateTime.now().millisecondsSinceEpoch >= _manualPairDeadlineMs))
      return;
    _retry?.cancel();
    // A head unit can finish booting its Wi-Fi and TCP server shortly after
    // the phone starts. Retry promptly without requiring the user to tap.
    _retry = Timer(const Duration(seconds: 4), () {
      if (generation == _generation) connect();
    });
  }
  /// This is a display selection, not a verified artist classification.
  /// Apply it immediately to Connect without modifying model.genre or caches.
  void setManualGenreSelection(String selection, {bool allAssociated = true,
      bool rotate = true, int rotationSeconds = 10}) {
    final normalized = GenreFanart.normalize(selection);
    final seconds = rotationSeconds.clamp(5, 300).toInt();
    if (_manualGenreSelection == normalized && _genreAllAssociated == allAssociated &&
        _genreRotate == rotate && _genreRotationSeconds == seconds) return;
    _manualGenreSelection = normalized;
    _genreAllAssociated = allAssociated;
    _genreRotate = rotate;
    _genreRotationSeconds = seconds;
    _model?.setLinkGenreSourceEnabled(enabled && role == 'sender' && normalized.isEmpty);
    if (enabled && role == 'sender') _send();
  }

  void _onModel() { if (enabled && role == 'sender') _send(); }

  // Metadata is never blocked by artwork encoding or a network artwork lookup.
  // Playback position is interpolated locally by NowPlayingModel, so don't
  // transmit position updates on every model notification.
  void _send() {
    final socket = _socket, model = _model;
    if (socket == null || model == null || !enabled || role != 'sender' ||
        !_senderReceiverIdentityVerified) return;
    // Automatic genre metadata is independent of the visible theme.
    // A manual phone selection overrides it only for this Connect session.
    final manualGenre = _manualGenreSelection.isNotEmpty &&
        model.active && !model.isSpotifyAdvertisement;
    model.setLinkGenreSourceEnabled(_manualGenreSelection.isEmpty);
    if (_manualGenreSelection.isEmpty) unawaited(model.resolveGenre());
    final genreFamilies = !model.active || model.isSpotifyAdvertisement
        ? const <String>[]
        : manualGenre ? <String>[_manualGenreSelection] : model.genreFamilies;
    // Legacy peers understand the original 19 parent IDs. New peers
    // receive the ordered verified family IDs alongside the parent.
    final genreValue = genreFamilies.isEmpty ? '' : GenreFanart.parentOf(genreFamilies.first);
    final genreFamilyKey = genreFamilies.join('|');
    final track = '${model.title}|${model.artist}|${model.album}';
    final changed = track != _lastTrack;
    if (changed) {
      _lastTrack = track;
      _prefetchSent.remove('album|${_prefetchSongKey(model.artist, model.title)}');
      _prefetchSent.remove('fanart|${_prefetchArtistKey(model.artist)}');
      _prefetchSent.remove('clearlogo|${_prefetchArtistKey(model.artist)}');
      _lastArtHash = 0;
      _artSentTrack = '';
      _artGeneration++;
      _lastSentLyricsTrack = '';
      _lastSentLyrics = null;
      _lastSentCoverflowRevision = -1;
    }
    // Limit timestamp-only changes to one send every 2 seconds. Flutter
    // visualizer/album updates can notify many times per second and used to
    // generate a new JSON packet on every notification.
    final now = DateTime.now().millisecondsSinceEpoch;
    final hasEmbed = _embedTrack == track && _embedId.isNotEmpty;
    final videoId = hasEmbed ? _embedId : model.sourceVideoId;
    videoLinkStatus = videoId.isEmpty
        ? 'Phone has no current video ID (${model.sourcePlayerPackage})'
        : 'Sending $videoId (${hasEmbed ? "VYBE player" : "Android media session"})';
    final videoPlaying = hasEmbed ? _embedPlaying : model.playing;
    final videoPosition = hasEmbed ? _embedPosition : model.positionMs;
    final genreStatus = manualGenre ? 'Manual phone selection' : model.genreLinkStatus;
    final state = '${model.active}|${model.playing}|$videoId|$videoPlaying|$genreValue|$manualGenre|$genreStatus|$genreFamilyKey|$_genreAllAssociated|$_genreRotate|$_genreRotationSeconds|${model.musicBpm != null}';
    if (changed || state != _lastMetadataState ||
        now - _lastMetadataSentAt >= 2000) {
      final payload = jsonEncode({
        'v': 2, 'kind': 'meta', 'track': track,
        'title': model.title, 'artist': model.artist, 'album': model.album,
        'genre': genreValue, 'genreStatus': genreStatus, 'genreManual': manualGenre,
        'genreFamilies': genreFamilies, 'genreAllAssociated': _genreAllAssociated,
        'genreRotate': _genreRotate, 'genreRotationSeconds': _genreRotationSeconds,
        'playing': model.playing, 'active': model.active,
        'duration': model.durationMs, 'position': model.positionMs,
        'musicTiming': model.musicTiming,
        'videoId': videoId, 'videoPlaying': videoPlaying,
        'videoPosition': videoPosition,
      });
      if (payload != _lastPayload) {
        try {
          socket.write('$payload\n');
          _lastPayload = payload;
          _lastMetadataSentAt = now;
          _lastMetadataState = state;
        } catch (_) { _senderDisconnected(socket); return; }
      }
    }
    // Deliver resolved genre before large artwork transfers. Confirm
    // application to the correct song, not merely a successful write.
    _sendGenre(socket, track, genreValue, genreFamilies, manualGenre, now);
    // Send the *whole* timed lyric sheet in a compact JSON message after
    // metadata, whenever the async lookup resolves. The receiver uses the
    // existing, interpolated playback position for line highlighting.
    final timedLyrics = model.lyrics;
    if (model.active && timedLyrics != null && timedLyrics.isNotEmpty &&
        timedLyrics.length <= 2500 &&
        (track != _lastSentLyricsTrack ||
            !identical(timedLyrics, _lastSentLyrics))) {
      try {
        final payload = jsonEncode({
          'v': 2,
          'kind': 'lyrics',
          'track': track,
          'lines': [
            for (final lyric in timedLyrics)
              {'ms': lyric.ms, 'text': lyric.text},
          ],
        });
        // Avoid giant or malformed lyric payloads interfering with artwork.
        if (payload.length <= 384 * 1024) {
          socket.write('$payload\n');
          _lastSentLyricsTrack = track;
          _lastSentLyrics = timedLyrics;
        }
      } catch (error) {
        debugPrint('VYBE Connect synced lyrics transfer error: $error');
      }
    }
    final art = model.art?.bytes;
    if (model.albumArtPriorityPending) return;
    if (art == null || art.isEmpty) {
      _sendCoverflowQueue(socket, track, model);
      return;
    }
    final hash = Object.hash(art.length, art.length > 16 ? art[8] : 0,
        art.length > 64 ? art[64] : 0, art.last);
    if (hash == _lastArtHash) {
      _sendCoverflowQueue(socket, track, model);
      return;
    }
    if (identical(_failedAlbumSocket, socket) &&
        _failedAlbumTrack == track && _failedAlbumHash == hash &&
        _albumRetryClock.elapsedMilliseconds < 10000) return;
    _lastArtHash = hash;
    final token = ++_artGeneration;
    // Give the current high-resolution cover transfer priority. The side
    // queue goes next, after the active artwork packet has been written.
    unawaited(_sendArtwork(socket, track, art, token).then((_) {
      if (identical(socket, _socket) && track == _lastTrack) {
        _sendCoverflowQueue(socket, track, model);
      }
    }));
  }

  void _sendCoverflowQueue(Socket socket, String track, NowPlayingModel model) {
    if (!identical(socket, _socket) || track != _lastTrack ||
        model.coverflowRevision == _lastSentCoverflowRevision) return;
    final covers = model.coverflowCovers.where((e) =>
        e.slot != 0 && e.slot.abs() <= 3 && e.thumb != null &&
        e.thumb!.isNotEmpty && e.thumb!.length <= 280 * 1024).toList()
      ..sort((a, b) => a.slot.abs().compareTo(b.slot.abs()));
    // Do not send a synthetic queue when the player has not supplied one.
    // A receiver remembers its own previously played covers as fallback.
    if (covers.isEmpty) {
      _lastSentCoverflowRevision = model.coverflowRevision;
      return;
    }
    try {
      // Always prioritize sharp nearest covers. With higher-resolution
      // JPEGs, a six-cover base64 packet may exceed the receiver limit.
      // Drop only farthest sleeves as needed rather than failing the
      // entire transfer (which used to show no side artwork).
      final selected = List<CoverflowCover>.of(covers);
      while (selected.isNotEmpty) {
        final payload = jsonEncode({
          'v': 2, 'kind': 'queue', 'track': track,
          'covers': [
            for (final cover in selected)
              {
                'id': cover.id, 'slot': cover.slot,
                'title': cover.title, 'artist': cover.artist,
                'art': base64Encode(cover.thumb!),
              },
          ],
        });
        if (payload.length <= 1900 * 1024) {
          socket.write('$payload\n');
          _lastSentCoverflowRevision = model.coverflowRevision;
          coverflowTransferStatus = 'Sent ${selected.length} sharp queue covers';
          return;
        }
        selected.removeLast();
      }
      coverflowTransferStatus = 'Side covers exceed safe link transfer size';
    } catch (error) {
      debugPrint('VYBE Coverflow queue transfer failed: $error');
    }
  }

  void _deferAlbumRetry(Socket socket, String track) {
    _failedAlbumSocket = socket;
    _failedAlbumTrack = track;
    _failedAlbumHash = _lastArtHash;
    _albumRetryClock..reset()..start();
    _lastArtHash = 0;
  }

  Future<void> _sendArtwork(Socket socket, String track, Uint8List bytes, int token) async {
    try {
      // The small cover shown on screen and the full-screen album-art
      // backdrop both need the original image. Never downsample to 320 px
      // merely because the receiver is a head unit.
      final transfer = await _imageTransferBytes(bytes);
      if (token != _artGeneration || !identical(socket, _socket) ||
          track != _lastTrack) return;
      if (transfer == null) {
        artworkStatus = 'Album artwork too large for transfer';
        _deferAlbumRetry(socket, track);
        notifyListeners();
        return;
      }
      final payload = await compute(_encodePreparedArtwork, <String, Object>{
        'v': 2, 'kind': 'art', 'track': track, 'art': transfer,
      });
      if (token != _artGeneration || !identical(socket, _socket) ||
          track != _lastTrack) return;
      socket.write('$payload\n');
      _artSentTrack = track;
      artworkStatus = identical(transfer, bytes)
          ? 'Original album artwork sent (${(transfer.length / 1024).round()} KB)'
          : 'Album artwork resized to fit transfer (${(transfer.length / 1024).round()} KB)';
      notifyListeners();
    } catch (error) {
      if (token == _artGeneration && identical(socket, _socket)) {
        _deferAlbumRetry(socket, track);
        artworkStatus = 'Sender artwork error: $error';
        notifyListeners();
      }
    }
  }

  /// Invalidate older artist encodes even while the new image downloads.
  void setFanartArtist(String artist) {
    if (role != 'sender' || !enabled || _currentSenderArtist == artist) return;
    _currentSenderArtist = artist;
    _sentFanartArtist = '';
    _sentFanartHash = 0;
    ++_fanartGeneration;
  }

  // Original JPEG/PNG bytes are usually small enough to send unchanged.
  // Keep the same cap for album art and artist fanart; only unusually large
  // local source images need a bounded, screen-quality fallback.
  static const int _maxTransferImageBytes = 6 * 1024 * 1024;

  Future<Uint8List?> _imageTransferBytes(Uint8List original) async {
    if (original.length <= _maxTransferImageBytes) {
      // No decode, resize or PNG conversion: highest quality, fastest send.
      return original;
    }
    // Unusually large local backgrounds still need a bounded payload.
    // Attempt HD first and step down only if the encoded PNG is too large.
    // Never default to a tiny 480 px image just to make the transfer work.
    for (final width in <int>[1600, 1280, 960, 720, 480]) {
      final codec = await ui.instantiateImageCodec(original, targetWidth: width);
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) continue;
          final reduced = data.buffer.asUint8List(
              data.offsetInBytes, data.lengthInBytes);
          if (reduced.length <= _maxTransferImageBytes) return reduced;
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
    return null;
  }

  Socket? _failedFanartSocket;
  int? _failedFanartHash;
  String _failedFanartArtist = '';
  final Stopwatch _fanartRetryClock = Stopwatch();

  void _deferFanartRetry(Socket socket, String artist, int hash) {
    _failedFanartSocket = socket;
    _failedFanartArtist = artist;
    _failedFanartHash = hash;
    _fanartRetryClock..reset()..start();
  }

  void sendFanart(String artist, Uint8List? bytes) {
    final socket = _socket;
    if (artist != _currentSenderArtist) return;
    if (socket == null || !enabled || role != 'sender' || artist.isEmpty ||
        !_senderReceiverIdentityVerified || _model?.artist.trim() != artist ||
        _lastTrack != '${_model?.title}|${_model?.artist}|${_model?.album}') return;
    if (bytes == null || bytes.isEmpty) return;
    final hash = Object.hash(bytes.length, bytes[0], bytes[bytes.length ~/ 2], bytes.last);
    if (_sentFanartArtist == artist && _sentFanartHash == hash) return;
    if (identical(_failedFanartSocket, socket) && _failedFanartArtist == artist &&
        _failedFanartHash == hash && _fanartRetryClock.elapsedMilliseconds < 10000) return;
    _sentFanartArtist = artist; _sentFanartHash = hash;
    final token = ++_fanartGeneration;
    () async {
      try {
        final transfer = await _imageTransferBytes(bytes);
        if (token != _fanartGeneration || !identical(socket, _socket) ||
            artist != _currentSenderArtist) return;
        if (transfer == null) {
          artworkStatus = 'Fanart too large to send at supported quality';
          _deferFanartRetry(socket, artist, hash);
          _sentFanartArtist = '';
          _sentFanartHash = 0;
          notifyListeners();
          return;
        }
        // JPEG and PNG bytes are both decoded by image signature, not by the
        // .png extension of the shared app-private Drive cache file.
        final payload = await compute(_encodePreparedArtwork, <String, Object>{
          'v': 2, 'kind': 'fanart', 'artist': artist, 'art': transfer,
        });
        if (token != _fanartGeneration || !identical(socket, _socket) ||
            artist != _currentSenderArtist) return;
        socket.write('$payload\n');
        artworkStatus = identical(transfer, bytes)
            ? 'Original fanart sent (${(transfer.length / 1024).round()} KB)'
            : 'HD fanart resized for transfer (${(transfer.length / 1024).round()} KB)';
        notifyListeners();
      } catch (e) {
        if (token == _fanartGeneration && identical(socket, _socket)) {
          _sentFanartArtist = '';
          _sentFanartHash = 0;
          artworkStatus = 'Fanart transfer error: $e';
          _deferFanartRetry(socket, artist, hash);
          notifyListeners();
        }
      }
    }();
  }

  /// Clearlogos use the SAME working TCP socket as covers and fanart.
  /// Keep PNG alpha, avoid unnecessary re-encoding of small cached PNGs,
  /// and only mark a logo as sent after bytes are written to the socket.
  void sendClearLogo(String artist, Uint8List? bytes) {
    final socket = _socket;
    if (socket == null || !enabled || role != 'sender' || artist.isEmpty ||
        !_senderReceiverIdentityVerified || _model?.artist.trim() != artist ||
        _lastTrack != '${_model?.title}|${_model?.artist}|${_model?.album}' ||
        bytes == null || bytes.isEmpty) return;
    final hash = Object.hash(bytes.length, bytes.first,
        bytes[bytes.length ~/ 2], bytes.last);
    if (_sentClearLogoArtist == artist && _sentClearLogoHash == hash) return;
    // Rapid model/link notifications must not invalidate an ongoing encode.
    if (_encodingClearLogoArtist == artist &&
        _encodingClearLogoHash == hash) return;
    // Bound retries for one logo on one connection. A changed artist,
    // image or socket starts a fresh attempt budget.
    if (!identical(_logoAttemptSocket, socket) ||
        _logoAttemptArtist != artist || _logoAttemptHash != hash) {
      _logoAttemptSocket = socket;
      _logoAttemptArtist = artist;
      _logoAttemptHash = hash;
      _logoAttempts = 0;
      _logoRetryClock..reset()..start();
    }
    if (_logoAttempts >= 3) return;
    if (_logoAttempts > 0 && _logoRetryClock.elapsedMilliseconds < 5000) return;
    _logoAttempts++;
    _logoRetryClock..reset()..start();
    _encodingClearLogoArtist = artist;
    _encodingClearLogoHash = hash;
    final token = ++_clearLogoGeneration;
    () async {
      try {
        Uint8List? compact;
        final png = isCompleteLogoPng(bytes);
        // Original transparent PNGs generally need no processing.
        if (png && bytes.length <= 950000) {
          compact = bytes;
        } else {
          // If needed, reduce resolution without losing transparency.
          // The 640px-only path previously failed silently for large PNGs.
          for (final width in <int>[480, 320, 240]) {
            final codec = await ui.instantiateImageCodec(
                bytes, targetWidth: width);
            final frame = await codec.getNextFrame();
            final data = await frame.image.toByteData(
                format: ui.ImageByteFormat.png);
            frame.image.dispose();
            codec.dispose();
            if (data == null) continue;
            final encoded = data.buffer.asUint8List(
                data.offsetInBytes, data.lengthInBytes);
            if (encoded.length <= 950000) {
              compact = encoded;
              break;
            }
          }
        }
        if (token != _clearLogoGeneration ||
            !identical(socket, _socket) || artist != _model?.artist.trim()) return;
        if (compact == null) {
          artworkStatus = 'Clearlogo could not fit transfer limit';
          notifyListeners();
          return;
        }
        final payload = await compute(_encodePreparedArtwork, <String, Object>{
          'v': 2, 'kind': 'clearlogo', 'artist': artist,
          'hash': hash, 'art': compact,
        });
        if (token != _clearLogoGeneration ||
            !identical(socket, _socket) || artist != _model?.artist.trim()) return;
        socket.write('$payload\n');
        // Mark as sent only after writing; receiver ACK confirms delivery.
        _sentClearLogoArtist = artist;
        _sentClearLogoHash = hash;
        _clearLogoAckTimer?.cancel();
        _clearLogoAckTimer = Timer(const Duration(seconds: 5), () {
          if (!identical(socket, _socket) ||
              _sentClearLogoArtist != artist || _sentClearLogoHash != hash) return;
          // A dead or overloaded peer must not cause unlimited transfers.
          if (_logoAttempts >= 3) {
            artworkStatus = 'Clearlogo not acknowledged after 3 attempts; retry on new connection or artwork';
            notifyListeners();
            return;
          }
          _sentClearLogoArtist = '';
          _sentClearLogoHash = 0;
          sendClearLogo(artist, bytes);
        });
      } catch (e) {
        artworkStatus = 'Clearlogo transfer error: $e';
        notifyListeners();
      } finally {
        if (token == _clearLogoGeneration) {
          _encodingClearLogoArtist = '';
          _encodingClearLogoHash = 0;
        }
      }
    }();
  }

  void _sendGenre(Socket socket, String track, String value, List<String> families, bool manual, int now) {
    final familyKey = families.join('|');
    if (!identical(_genreDeliverySocket, socket) ||
        _genreDeliveryTrack != track || _genreDeliveryValue != value ||
        _genreDeliveryFamilies != familyKey || _genreDeliveryManual != manual) {
      _genreDeliverySocket = socket;
      _genreDeliveryTrack = track;
      _genreDeliveryValue = value;
      _genreDeliveryFamilies = familyKey;
      _genreDeliveryManual = manual;
      _genreAcknowledged = false;
      _genreSentAt = 0;
      genreTransferStatus = value.isEmpty ? 'Phone: no resolved genre' : 'Sending $value';
    }
    if (value.isEmpty || _genreAcknowledged ||
        now - _genreSentAt < 2000) return;
    try {
      socket.writeln(jsonEncode({
        'v': 2, 'kind': 'genre', 'track': track, 'genre': value, 'genreManual': manual,
        'genreFamilies': families,
      }));
      _genreSentAt = now;
      genreTransferStatus = 'Sent $value; awaiting receiver acknowledgement';
      debugPrint('VYBE Connect genre TX: $value for $track');
    } catch (error) {
      genreTransferStatus = 'Genre send failed: $error';
    }
  }

  void _receiveGenreAck(Socket socket, Map data) {
    if (!_senderReceiverIdentityVerified || !identical(socket, _socket) ||
        !identical(socket, _genreDeliverySocket) ||
        data['track'] != _genreDeliveryTrack ||
        data['genre'] != _genreDeliveryValue || _genreDeliveryValue.isEmpty ||
        (data.containsKey('genreManual') && data['genreManual'] != _genreDeliveryManual) ||
        (data['genreFamilies'] is List && (data['genreFamilies'] as List).whereType<String>().join('|') != _genreDeliveryFamilies)) return;
    _genreAcknowledged = true;
    genreTransferStatus = 'Receiver confirmed $_genreDeliveryValue';
    debugPrint('VYBE Connect genre ACK: $_genreDeliveryValue for $_genreDeliveryTrack');
  }

  // Socket data is ordered, but asynchronous artwork decoding must not allow
  // an older cover to overwrite a newly selected track.
  void _receive(String line) {
    // 6 MB binary artwork becomes ~8 MB of base64. The previous 1.6M
    // character gate silently discarded higher-resolution covers/fanart.
    // Keep a bounded limit while accepting the full-quality transfer cap.
    if (!enabled || role != 'receiver' || line.length > 9 * 1024 * 1024) return;
    try {
      final data = jsonDecode(line);
      if (data is! Map || data['v'] != 2) return;
      _peerHeartbeat.received(DateTime.now().millisecondsSinceEpoch);
      if (data['kind'] == 'ping') { _socket?.writeln(jsonEncode({'v': 2, 'kind': 'pong'})); return; }
      if (data['kind'] == 'pong') return;
      final track = data['track'] is String ? data['track'] as String : '';
      if (data['kind'] == 'meta') {
        final changed = track != lastReceivedTrack;
        if (changed) {
          lastReceivedTrack = track;
          genreTransferStatus = 'Waiting for phone genre for current track';
          artworkStatus = 'Checking local artwork';
          _rxGeneration++;
          _localCoverTrack = track;
          _localCoverAvailable = false;
          final token = _rxGeneration;
          final artist = data['artist'] is String ? data['artist'] as String : '';
          final album = data['album'] is String ? data['album'] as String : '';
          LocalArtwork.instance.albumArt(artist, album).then((bytes) {
            if (token != _rxGeneration || track != lastReceivedTrack || bytes == null || bytes.isEmpty) return;
            _localCoverAvailable = true;
            _model?.applyLinkArtwork(bytes);
            artworkStatus = 'Local album artwork';
            notifyListeners();
          });
        }
        final incomingArtist = data['artist'] is String ? (data['artist'] as String).trim() : '';
        final artistKey = _prefetchArtistKey(incomingArtist);
        if (incomingArtist != receivedFanartArtist) {
          _galleryReceived.clear();
          receivedFanart = _receivedPreparedFanart.remove(artistKey);
          receivedFanartArtist = incomingArtist;
          final prepared = receivedFanart;
          if (prepared != null) unawaited(LinkArtistArtworkCache.save(incomingArtist, 'fanart', prepared));
        }
        if (incomingArtist != receivedClearLogoArtist) {
          receivedClearLogo = _receivedPreparedLogos.remove(artistKey);
          receivedClearLogoArtist = incomingArtist;
          final prepared = receivedClearLogo;
          if (prepared != null) unawaited(LinkArtistArtworkCache.save(incomingArtist, 'clearlogo', prepared));
        }
        metadataReceived++;
        final incomingVideoId = data['videoId']?.toString() ?? '';
        videoLinkStatus = incomingVideoId.isEmpty
            ? 'Phone metadata arrived without a video ID'
            : 'Received $incomingVideoId; playing=${data['videoPlaying'] == true}';
        // The phone's existing VYBE Connect playback state is an Android-
        // independent trigger. Only the first PLAYING transition requests
        // activation of the user-selected media session on the head unit.
        // Never dispatch global media keys automatically.
        final remotePlaying = data['playing'] == true && data['active'] == true;
        final remoteModel = _model;
        final incomingPosition = (data['position'] as num?)?.toInt() ?? 0;
        final hadTrack = remoteModel != null && remoteModel.active && remoteModel.title.isNotEmpty;
        final nearEnd = remoteModel != null && remoteModel.durationMs > 0 &&
            remoteModel.positionMs >= remoteModel.durationMs - 4500;
        final deliberateChange = changed && hadTrack && !nearEnd && incomingPosition < 10000;
        if (remotePlaying && (deliberateChange || (!_remoteWasPlaying && (hadTrack || incomingPosition < 5000)))) {
          if (remoteModel != null) unawaited(remoteModel.requestLinkAutoLaunch());
        }
        if (remotePlaying && !_remoteWasPlaying && bluetoothAutoResume &&
            bluetoothSourcePackage.isNotEmpty) {
          unawaited(requestBluetoothSourcePlay(automatic: true));
        }
        _remoteWasPlaying = remotePlaying;
        _model?.applyLinkMetadata(
          remoteTiming: data['musicTiming'],
          titleValue: data['title'] is String ? data['title'] : '',
          artistValue: data['artist'] is String ? data['artist'] : '',
          albumValue: data['album'] is String ? data['album'] : '',
          genreValue: data['genre'] is String ? data['genre'] : '',
          genreFamilyValues: data['genreFamilies'] is List
              ? (data['genreFamilies'] as List).whereType<String>().take(GenreFanart.ids.length).toList() : const [],
          remoteGenreAllAssociated: data['genreAllAssociated'] is bool ? data['genreAllAssociated'] as bool : null,
          remoteGenreRotate: data['genreRotate'] is bool ? data['genreRotate'] as bool : null,
          remoteGenreRotationSeconds: data['genreRotationSeconds'] is num ? (data['genreRotationSeconds'] as num).toInt() : null,
          remoteGenreStatus: data['genreStatus'] is String ? data['genreStatus'] : '',
           remoteGenreManual: data['genreManual'] == true,
          isPlaying: data['playing'] == true,
          isActive: data['active'] == true,
          duration: (data['duration'] as num?)?.toInt() ?? 0,
          position: (data['position'] as num?)?.toInt() ?? 0,
          remoteVideoId: data['videoId']?.toString() ?? '',
          remoteVideoPlaying: data['videoPlaying'] == true,
          remoteVideoPosition: (data['videoPosition'] as num?)?.toInt() ?? 0,
        );
        if (changed) notifyListeners();
      } else if (data['kind'] == 'genre' && track == lastReceivedTrack) {
        final value = GenreFanart.normalize(data['genre'] is String ? data['genre'] as String : '');
        if (value.isEmpty) return;
        final manual = data['genreManual'] == true;
        final families = data['genreFamilies'] is List
            ? GenreFanart.familiesForLabels((data['genreFamilies'] as List).whereType<String>().take(GenreFanart.ids.length))
            : const <String>[];
        if (_model?.applyLinkGenre(track, value, manual: manual, families: families) != true) {
          genreTransferStatus = 'Genre received; current track not ready';
          return; // No acknowledgement: sender retries.
        }
        genreTransferStatus = 'Received and applied $value';
        debugPrint('VYBE Connect genre RX: $value for $track');
        try {
          _socket?.writeln(jsonEncode({
            'v': 2, 'kind': 'genre_ack', 'track': track, 'genre': value,
             'genreManual': manual,
             if (data['genreFamilies'] is List) 'genreFamilies': families,
          }));
        } catch (_) {}
      } else if (data['kind'] == 'prefetch' && track == lastReceivedTrack) {
        unawaited(_receivePreparedAsset(data, track).catchError((Object error) {
          debugPrint('VYBE Connect prefetch decode: $error');
        }));
      } else if (data['kind'] == 'queue' && track == lastReceivedTrack &&
          data['covers'] is List) {
        final raw = data['covers'] as List;
        if (raw.length > 6 || line.length > 1900 * 1024) return;
        final covers = <CoverflowCover>[];
        for (final item in raw) {
          if (item is! Map || item['art'] is! String) return;
          final slot = (item['slot'] as num?)?.toInt();
          if (slot == null || slot == 0 || slot.abs() > 3) return;
          final bytes = base64Decode(item['art'] as String);
          if (bytes.isEmpty || bytes.length > 280 * 1024) return;
          covers.add(CoverflowCover(
            id: item['id']?.toString() ?? '',
            slot: slot,
            title: item['title']?.toString() ?? '',
            artist: item['artist']?.toString() ?? '',
            thumb: bytes,
          ));
        }
        _model?.applyLinkCoverflow(track, covers);
        coverflowTransferStatus = 'Received ${covers.length} real queue covers';
        notifyListeners();
      } else if (data['kind'] == 'lyrics' && track == lastReceivedTrack &&
          data['lines'] is List) {
        // Reject stale or oversized sheets; metadata must arrive first.
        // Packet timestamps are relative to this song, not wall-clock time.
        final raw = data['lines'] as List;
        if (raw.isEmpty || raw.length > 2500 || line.length > 384 * 1024) return;
        final parsed = <LyricLine>[];
        for (final item in raw) {
          if (item is! Map || item['ms'] is! num ||
              item['text'] is! String) return;
          final ms = (item['ms'] as num).toInt();
          final phrase = item['text'] as String;
          if (ms < 0 || ms > 86400000 || phrase.length > 2000) return;
          parsed.add(LyricLine(ms, phrase));
        }
        parsed.sort((a, b) => a.ms.compareTo(b.ms));
        _model?.applyLinkLyrics(track, parsed);
        lyricsReceived++;
        lyricsTransferStatus = 'Received ${parsed.length} synchronized lines';
        notifyListeners();
      } else if (data['kind'] == 'fanart_slide' && data['art'] is String &&
          data['artist'] is String &&
          _prefetchArtistKey(data['artist'] as String) == _prefetchArtistKey(receivedFanartArtist)) {
        final index = (data['index'] as num?)?.toInt();
        if (index == null || index < 0 || index >= maxLinkGallerySlides ||
            receivedFanartArtist.isEmpty) return;
        final bytes = base64Decode(data['art'] as String);
        if (bytes.isEmpty || bytes.length > _maxTransferImageBytes ||
            listEquals(_galleryReceived[index], bytes)) return;
        _galleryReceived[index] = bytes;
        unawaited(LinkArtistArtworkCache.saveSlide(receivedFanartArtist, index, bytes));
        notifyListeners();
      } else if (data['kind'] == 'fanart' && data['art'] is String &&
          data['artist'] is String &&
          _prefetchArtistKey(data['artist'] as String) == _prefetchArtistKey(receivedFanartArtist)) {
        try {
          final incoming = base64Decode(data['art'] as String);
          if (incoming.isEmpty || incoming.length > _maxTransferImageBytes) return;
          if (receivedFanart != null && listEquals(receivedFanart, incoming)) return;
          receivedFanart = incoming;
          // The separate Drive Flutter engine can't see this singleton's
          // memory. Publish the same artist-matched image via app storage.
          unawaited(LinkArtistArtworkCache.save(
              receivedFanartArtist, 'fanart', incoming));
          notifyListeners();
        } catch (_) { artworkErrors++; }
      } else if (data['kind'] == 'clearlogo' && data['art'] is String &&
          data['artist'] is String &&
          _prefetchArtistKey(data['artist'] as String) == _prefetchArtistKey(receivedClearLogoArtist)) {
        try {
          final incoming = base64Decode(data['art'] as String);
          if (incoming.length > _maxTransferImageBytes || !isCompleteLogoPng(incoming)) {
            artworkErrors++;
            artworkStatus = 'Invalid clearlogo payload rejected';
            notifyListeners();
            return;
          }
          if (receivedClearLogo == null || !listEquals(receivedClearLogo, incoming)) {
            receivedClearLogo = incoming;
            unawaited(LinkArtistArtworkCache.save(
                receivedClearLogoArtist, 'clearlogo', incoming));
            notifyListeners();
          }
          // Explicit confirmation prevents an unsuccessful send being
          // permanently suppressed after reconnect or dropped packets.
          try {
            _socket?.writeln(jsonEncode({'v': 2, 'kind': 'clearlogo_ack',
              'artist': receivedClearLogoArtist, 'hash': data['hash']}));
          } catch (_) {}
        } catch (_) { artworkErrors++; }
      } else if (data['kind'] == 'art' && track == lastReceivedTrack && data['art'] is String) {
        try {
          final bytes = base64Decode(data['art'] as String);
          if (track != lastReceivedTrack) return;
          if (!_localCoverAvailable) _model?.applyLinkArtwork(bytes);
          artworkReceived++;
          artworkStatus = 'Received (${(bytes.length / 1024).round()} KB)';
          notifyListeners();
        } catch (_) { artworkErrors++; artworkStatus = 'Artwork decode failed'; notifyListeners(); }
      }
    } catch (_) { artworkErrors++; notifyListeners(); }
  }
  Future<void> stop() async { await configure(isEnabled: false); }
  @override
  void dispose() {
    _retry?.cancel(); _connectionWatchdog?.cancel(); _heartbeat?.cancel();
    _sendTimer?.cancel(); _helloTimer?.cancel();
    _model?.removeListener(_onModel);
    _socketSub?.cancel(); _socket?.destroy(); _server?.close();
    _directRecoveryTimer?.cancel(); _directSearchTimer?.cancel(); _savedPhoneRetry?.cancel(); _phoneDirectServer?.close();
    _responder?.close();
    super.dispose();
  }
}
