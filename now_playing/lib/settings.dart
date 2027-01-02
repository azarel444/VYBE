import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'native_preferences.dart';

import 'palette.dart';
import 'genre_fanart.dart';

/// A local visual profile. Playback, network and device choices are not part
/// of a profile and never change when switching.
class VybeProfile {
  final String id;
  final String name;
  const VybeProfile(this.id, this.name);
}

/// All user-adjustable options, saved on the device.

class AppSettings extends ChangeNotifier {
  static const themeNames = [
    'Focused',
    'Side by Side',
    'VHS',
    'Edge to Edge',
    'Drive',
    'Fan',
    'Diagonal',
    'Record Cut',
    'Typo',
    'Orbit',
    'Bigfan',
    'Muzine',
    'Coverflow',
    'MVP',
  ];

  /// Theme numbers, so the screen does not rely on bare digits.
  static const int tFan = 5;
  static const int tDiagonal = 6;
  static const int tRecord = 7;
  static const int tTypo = 8;
  static const int tOrbit = 9;
  static const int tCinematic = 10;
  static const int tEditorial = 11;
  static const int tCoverflow = 12;
  static const int tMusicVideo = 13;

  /// The bundled screenshot filenames for Focused and Orbit are historically
  /// reversed relative to their actual rendered themes. Keep this explicit:
  /// Focused (ID 0) shows orbit_*.jpg; Orbit (ID 9) shows focused_*.jpg.
  /// Use this single mapping in both the Theme Library and Settings picker.
  static const Map<int, String> themePreviewAssets = {
    0: 'orbit', 1: 'side_by_side', 3: 'edge_to_edge',
    4: 'drive', 5: 'fan', 6: 'diagonal', 7: 'record_cut',
    8: 'typo', 9: 'focused', 10: 'cinematic', 11: 'musiczine',
  };

  /// Number 2 was the VHS theme. It is now an effect, so it is no longer
  /// offered as a theme; the other numbers stay as they were.
  static const int tRemovedVhs = 2;

  /// The themes that can be picked, in order.
  static const List<int> pickable = [0, 1, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13];
  static const accentNames = [
    'Auto (from art)',
    'Vaporwave',
    'Sunset',
    'Ocean',
    'Forest',
    'White',
    'Cosmic',
    'Ember',
    'Aurora',
    'Rose Gold',
    'Electric Lime',
    'Midnight',
    'Ice',
    'Ruby',
    'Golden Hour',
    'Neon Ribbons',
    'Monochrome',
  ];

  /// Index 0 (Auto) is null: the colors come from the album art.
  static const List<ArtPalette?> accents = [
    null,
    ArtPalette(Color(0xFF8A00FF), Color(0xFFFF71CE), Color(0xFFB967FF)),
    ArtPalette(Color(0xFFFF9A5A), Color(0xFFFF5C8A), Color(0xFFD65CFF)),
    ArtPalette(Color(0xFFFF005E), Color(0xFF3D8BFF), Color(0xFF7C5CFF)),
    ArtPalette(Color(0xFF7CFF8A), Color(0xFF00E5B0), Color(0xFFE5FF5C)),
    ArtPalette(Color(0xFFFFFFFF), Color(0xFFD0D8E8), Color(0xFF9AA8C0)),
    ArtPalette(Color(0xFF9B5CFF), Color(0xFFFF4CD8), Color(0xFF417DFF)), // Cosmic
    ArtPalette(Color(0xFFFF552E), Color(0xFFFFA332), Color(0xFFFFD16B)), // Ember
    ArtPalette(Color(0xFF39FFB1), Color(0xFF23C9FF), Color(0xFF9B79FF)), // Aurora
    ArtPalette(Color(0xFFFFC7A8), Color(0xFFE890A8), Color(0xFFB97885)), // Rose Gold
    ArtPalette(Color(0xFFB8FF24), Color(0xFF49FF68), Color(0xFF00DDBB)), // Electric Lime
    ArtPalette(Color(0xFF3450A3), Color(0xFF617AC9), Color(0xFF93B0ED)), // Midnight
    ArtPalette(Color(0xFFB9F5FF), Color(0xFF6DDCFF), Color(0xFF8EABFF)), // Ice
    ArtPalette(Color(0xFFFF365C), Color(0xFFCE164B), Color(0xFFFF8699)), // Ruby
    ArtPalette(Color(0xFFFFD05C), Color(0xFFFF9A39), Color(0xFFFF6250)), // Golden Hour
    ArtPalette(Color(0xFFC46BFF), Color(0xFF8153F5), Color(0xFFEA76E9)), // Ultraviolet
    ArtPalette(Color(0xFFF0F0F0), Color(0xFFB6B6B6), Color(0xFF737373)), // Monochrome
  ];

  /// Used by the VHS effect when the accent is left on Auto.
  static const vaporwave =
      ArtPalette(Color(0xFF8A00FF), Color(0xFFFF71CE), Color(0xFFB967FF));

  static const barCounts = [32, 48, 64, 96];

  // Shared persisted profile for the separate Drive Flutter engine.
  bool headUnitDevice = false;
  int theme = 0; // index into themeNames
  bool visualizer = true;
  int diagonalWaveStyle = 0; // 0 bars, 1 smooth wave, 2 dot wave
  int cinematicWaveStyle = 1; // 0 bars, 1 smooth wave, 2 dot wave
  // Beta only: project key is bundled so testers never enter credentials.
  // IMPORTANT: replace with a developer-managed proxy before public release.
  static const String bundledFanartProjectKey = String.fromEnvironment(
    'FANART_PROJECT_KEY',
    defaultValue: 'a5663b830e451594869e3892dbaaa551',
  );
  int fanartMode = 2; // Non-Cinematic artwork preference
  int cinematicFallback = 1; // Legacy preference (fanart now falls back album then animation)
  // Bigfan/Muzine use artist fanart automatically. When unavailable the user
  // chooses album artwork or an animated scene. Override skips fanart entirely.
  int fanartFallbackSource = 0; // 0 album art, 1 animated scene
  bool fanartOverride = false;
  int genreFanartMode = 1;
  bool fanartGenreMix = false;
  int genreFanartSelection = 0;
  bool genreFanartRotate = true;
  bool genreAllAssociated = true;
  bool genreMatchAlbumColors = false;
  double genreMatchIntensity = .65;
  bool useArtistClearLogo = true; // Per-theme artist-name replacement.
  double artistLogoScale = 1.0; // Fraction of the padded artist slot, 0 .. 1.
  // GPU-treated Riot artist wordmark, distinct from downloaded clearlogos.
  // 0 original, 1 chrome, 2 neon, 3 extruded 3D, 4 emboss,
  // 5 electric, 6 holographic. Each theme saves its own treatment.
  // Keep the original Deftone ID so existing saved profiles remain compatible.
  // It is the sole generated artist wordmark font in this build.
  static const int defaultArtistFont = 2;
  int get artistFont => defaultArtistFont;
  String get artistFontFamily => 'VYBEDeftoneStylus';
  static const albumFrameNames = <String>[
    'Open Corners', 'Turbo Stripes', 'Neon Glass',
    'Signal Bars', 'Laser Underline', 'Arcade Chrome',
  ];
  int albumFrame = 0;
  int artistLogoFx = 0;
  double artistLogoDepth = 0.65;
  double artistLogoEdge = 0.75;
  double artistLogoColor = 1.0; // 0 monochrome, 1 extracted album colors
  double artistLogoMotion = 0.25; // 0 freezes lighting, 2 accelerates it.
  bool artistLogoBeat = true;
  static const artistLogoFxNames = <String>[
    'Original Riot', 'Sculpted Chrome', 'Neon Edge',
    '3D Text', 'Deep Emboss', 'Electric Energy',
    'Holographic',
  ];
  int fanartCycleSeconds = 10; // Random artist background interval, minimum 5 seconds.
  // Legacy storage key; used only to migrate existing per-theme selections.
  int fanartThemeSource = 0; // 0 auto fanart, 1 forced album, 2 forced animation
  bool animationUseAlbumColors = false; // false: scene default, true: artwork palette
  // Stable stored IDs: the retired Rave scene (18) stays unused so removing
  // it does not renumber existing users' saved animated backgrounds.
  static const premiumSceneIds = <int>[14, 15, 16, 17, 19,
    22, 23, 24, 26, 27, 28, 29, 30];
  // Every available premium scene has a dedicated offline video loop.
  static const premiumVideoSceneIds = premiumSceneIds;
  static const premiumSceneNames = <String>[
    'Golden Hour', 'Neon Ribbons', 'Club Stage', 'Neon Corridor', 'Neon Club',
    'Nebula',
    'Pulse Pyramid',
    'Prism',
    'Hyperspace',
    'Bioluminescence',
    'Golden Cascade',
    'Mirrorball',
    'Lightshow',
  ];
  int cinematicPalette = 15;
  double cinematicDarkness = 0.0;
  double cinematicBlur = 0.0; // Fanart blur; photos remain sharp by default.
  double cinematicAlbumBlur = 6.0; // Album backdrop: 6 matches prior visual; 0 = no blur.
  double cinematicContrast = 1.0;
  double cinematicAnimationSpeed = 1.0; // shared album-art and fanart motion speed (0..3)
  // Per-theme artwork/fanart motion. 0 classic drift, 1 Ken Burns,
  // 2 orbit, 3 pendulum, 4 horizontal pan, 5 breathing, 6 parallax.
  int artworkMotionType = 0;
  String fanartApiKey = '';
  String fanartProjectKey = bundledFanartProjectKey;
  double sensitivity = 0.5; // Fixed visualizer gain (no user control).
  int vizStyle = 1; // Legacy Focused visualizer preference.
  int focusedPortraitStyle = 0; // Ring by default in portrait.
  int focusedLandscapeStyle = 1; // Side bars by default in landscape.

  int focusedStyleFor(bool portrait) =>
      portrait ? focusedPortraitStyle : focusedLandscapeStyle;

  void setFocusedStyleFor(bool portrait, int style) {
    update(() {
      if (portrait) {
        focusedPortraitStyle = style;
      } else {
        focusedLandscapeStyle = style;
      }
      vizStyle = style; // Keep legacy preference compatible.
    });
  }

  // Explicitly set both orientations only when the caller requests that;
  // the theme gallery always edits/saves them independently.
  void setFocusedStyleBoth(int style) {
    update(() {
      focusedPortraitStyle = style;
      focusedLandscapeStyle = style;
      vizStyle = style;
      visualizer = true;
    });
  }
  int barCount = 96;
  int accent = 0;
  double vhsEffects = 0.7; // VHS look strength 0 .. 1
  // Dedicated Music Video effect: independent of global VHS, OFF by default.
  double musicVideoVhs = 0.0;
  int clubBlendMode = 0; // 0 Normal, 1 Add, 2 Screen, 3 Lighten, 4 Overlay, 5 Soft light, 6 Difference, 7 Exclusion, 8 Color dodge, 9 Hard light
  int backgroundSource = 0; // 0 artwork, 1 palette, 2 club, 3 album + club, 4 laser tunnel, 5 album + tunnel
  bool animatedTemplateBackground = false; // alternative to blurred album art
  int musicSyncMode = 0; // Manual, BPM Sync, Beat Sync
  double templateBackgroundMotion = 0.65; // animated scene playback speed (0 = still)
  bool bgEffects = true; // slow drift + beat pulse
  bool particles = false;
  bool fxNebula = false;
  bool fxGrid = false;
  bool fxStars = false;
  double kNebula = 0.65;
  double kGrid = 0.5;
  double kStars = 0.6;
  bool showClock = true;
  bool clock24h = false;
  // Strength of each effect, 0 .. 1. Every effect has its own slider.
  double kGlow = 0.7;
  double kSweep = 0.7;
  double kRays = 0.7;
  // Light Rays only. 1.0 = old fast rotation (~17 s/turn);
  // default 0.35 = gentle ~47 s/turn; 0 pauses rotation.
  double rayRotationSpeed = 0.35;
  double kRipples = 0.7;
  double kWater = 0.7;
  double kBloom = 0.7;
  double kParticles = 1.0;
  double kMotion = 1.0; // slow drift and beat pulse
  bool performance = false;
  int night = 1; // 0 off, 1 scheduled, 2 always
  int nightStartMinutes = 20 * 60; // default: 8 PM
  int nightEndMinutes = 6 * 60; // default: 6 AM
  static String formatClockMinutes(int minutes) {
    final hour = (minutes ~/ 60) % 24;
    final minute = minutes % 60;
    final twelve = hour % 12 == 0 ? 12 : hour % 12;
    return '$twelve:${minute.toString().padLeft(2, "0")} ${hour < 12 ? "AM" : "PM"}';
  }

  bool isScheduledNight(int minuteOfDay) {
    final start = nightStartMinutes;
    final end = nightEndMinutes;
    if (start == end) return true; // equal times mean a 24-hour schedule
    return start < end
        ? minuteOfDay >= start && minuteOfDay < end
        : minuteOfDay >= start || minuteOfDay < end;
  }
  int fxPerformanceMode = 0; // 0 auto, 1 performance, 2 maximum visuals
  bool autoFxQuality = true; // live frame-time quality governor
  // UI-only flag, never persisted. Sliders commit the final profile on release.
  bool fxLibraryEditing = false;
  bool burnIn = true;
  bool artLookup = true; // search online when a player sends no cover
  bool lyrics = false; // synced lyrics from LRCLIB
  bool bootStart = false;
  bool musicStart = true;
  bool useVybePalette = false; // Optional fixed brand palette; album colors by default.
  bool vhsVaporwave = false; // VHS: pink/cyan instead of album colors
  bool fxGlow = false;
  bool fxSweep = false;
  bool fxRays = false;
  bool fxRipples = false;
  bool fxWater = false;
  bool fxBloom = false;
  static const extraFxNames = [
    'Liquid Refraction', 'Bass Shockwave', 'Aurora Curtains', 'Vortex Tunnel',
    'Electric Arcs', 'Prism Shards', 'Light Trails', 'Morphing Wireframe',
    'Particle Currents', 'Holographic Interference',
  ];
  static const allFxNames = <String>[
    'VHS', 'Background Motion', 'Floating Particles', 'Nebula Haze',
    'Perspective Grid', 'Twinkling Stars', 'Moving Bokeh', 'Aurora Sweep',
    'Light Rays', 'Beat Ripples', 'Water Shimmer', 'Cover Bloom',
    ...extraFxNames,
  ];
  final Map<String, bool> extraFx = {for (final n in extraFxNames) n: false};
  final Map<String, double> extraStrength = {for (final n in extraFxNames) n: 0.8};
  bool fxVhs = false; // VHS look over any theme (strength: vhsEffects)

  bool onboarded = false; // the first-launch tour has been shown
  String navPkg = ''; // navigation app (empty = find one automatically)
  String navLabel = '';
  bool driveAlbumCover = false; // Drive: square cover instead of spinning vinyl
  bool layoutSwap = false; // Per-theme left/right panel arrangement
  bool driveSwap = false; // Drive theme: navigation card on the left
  double driveCardWidth = 0.5; // Drive: share of the screen left open for the map, 0.35 .. 0.65
  int graceSec = 0; // a pause shorter than this does not reopen VYBE (0 = any pause reopens)
  bool driveControls = true; // Drive overlay: show prev/play/next
  bool driveAutoClose = true; // Drive overlay: close when guidance ends
  bool allowVideo = false; // let video apps open VYBE
  bool allowNavAudio = false; // let navigation audio open VYBE
  bool avoidNav = true; // never open VYBE while navigation is active
  bool driveBubble = true; // floating "return to VYBE" button while VYBE is hidden
  double driveBarsH = 0.14; // Drive: visualizer height along the bottom, share of screen height
  double bgOverlay = 0.30; // direct black overlay opacity: 0% to 100%
  final Map<String, int> fxBlendMode = <String, int>{};
  final Map<String, double> fxSize = <String, double>{};
  final Map<String, double> fxBlendOpacity = <String, double>{};
  double bgBlur = 6.0; // Original album blur = 6; fanart originally sharp.
  double bgContrast = 1.4; // blurred background contrast, 1.0 (normal) .. 2.0

  // Each visual theme owns its own appearance. The legacy unprefixed settings
  // remain as the active theme's working values for existing renderers.
  // Device-wide playback, navigation, night-mode and performance controls
  // intentionally stay global.
  static const String _appearanceProfilesKey = 'themeAppearancesV1';
  final Map<int, Map<String, dynamic>> _appearanceProfiles = {};
  // Only modified themes are written, so the separate Drive engine cannot
  // overwrite other themes' newer appearance profiles with stale copies.
  final Set<int> _dirtyAppearanceThemes = <int>{};
  int? _activeAppearanceTheme;
  int _persistedTheme = 0;

  static const _profileDirectoryKey = 'vybeUserProfilesV1';
  static const _defaultProfileId = 'default';
  static String _profileRecordKey(String id) => 'vybeUserProfileV1:$id';
  final Map<String, String> _profileNames = {_defaultProfileId: 'Default'};
  String _activeUserProfile = _defaultProfileId;
  bool _profilesLoaded = false;
  bool _profileBusy = false;
  Map<String, dynamic> _profileVisualBaseline = {};
  int _profileThemeBaseline = 0;

  List<VybeProfile> get userProfiles => List.unmodifiable(
      _profileNames.entries.map((e) => VybeProfile(e.key, e.value)));
  String get activeUserProfile => _activeUserProfile;
  String get activeUserProfileName => _profileNames[_activeUserProfile] ?? 'Default';
  bool get userProfilesReady => _profilesLoaded && !_profileBusy;

  // These settings were shared between themes before named profiles.
  // Preserve both Focused orientations and the Drive presentation, while
  // keeping connection, navigation and performance settings device-wide.
  Map<String, dynamic> _captureProfileVisuals() => {
    'artistLogoScale': artistLogoScale,
    'visualizer': visualizer,
    'diagonalWaveStyle': diagonalWaveStyle,
    'cinematicWaveStyle': cinematicWaveStyle,
    'vizStyle': vizStyle,
    'focusedPortraitStyle': focusedPortraitStyle,
    'focusedLandscapeStyle': focusedLandscapeStyle,
    'barCount': barCount,
    'accent': accent,
    'showClock': showClock,
    'clock24h': clock24h,
    'driveAlbumCover': driveAlbumCover,
    'driveSwap': driveSwap,
    'driveCardWidth': driveCardWidth,
    'driveControls': driveControls,
    'driveBarsH': driveBarsH,
  };

  void _applyProfileVisuals(Map<String, dynamic> v) {
    int integer(String key, int fallback, int lo, int hi) =>
        v[key] is num ? (v[key] as num).toInt().clamp(lo, hi).toInt() : fallback;
    double number(String key, double fallback, double lo, double hi) =>
        v[key] is num ? (v[key] as num).toDouble().clamp(lo, hi).toDouble() : fallback;
    bool flag(String key, bool fallback) => v[key] is bool ? v[key] as bool : fallback;
    artistLogoScale = number('artistLogoScale', 1.0, 0.0, 1.0);
    visualizer = flag('visualizer', true);
    diagonalWaveStyle = integer('diagonalWaveStyle', 0, 0, 2);
    cinematicWaveStyle = integer('cinematicWaveStyle', 1, 0, 2);
    vizStyle = integer('vizStyle', 1, 0, 1);
    focusedPortraitStyle = integer('focusedPortraitStyle', 0, 0, 1);
    focusedLandscapeStyle = integer('focusedLandscapeStyle', 1, 0, 1);
    final bars = integer('barCount', 96, 32, 96);
    barCount = barCounts.contains(bars) ? bars : 96;
    accent = integer('accent', 0, 0, accents.length - 1);
    showClock = flag('showClock', true);
    clock24h = flag('clock24h', false);
    driveAlbumCover = flag('driveAlbumCover', false);
    driveSwap = flag('driveSwap', false);
    driveCardWidth = number('driveCardWidth', .5, .35, .65);
    driveControls = flag('driveControls', true);
    driveBarsH = number('driveBarsH', .14, .08, .26);
  }

  static Map<String, dynamic>? _readProfileMap(String? raw) {
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) { return null; }
  }

  Map<String, dynamic>? _readUserProfile(SharedPreferences p, String id) {
    final record = _readProfileMap(p.getString(_profileRecordKey(id)));
    if (record == null || record['visual'] is! Map || record['appearances'] is! Map) return null;
    return record;
  }

  Map<String, dynamic> _userProfileSnapshot() => {
    'theme': _persistedTheme,
    'visual': _captureProfileVisuals(),
    'appearances': {for (final e in _appearanceProfiles.entries) e.key.toString(): e.value},
  };

  Future<void> _writeProfileDirectory(SharedPreferences p, Map<String, String> names, String active) async {
    if (!await p.setString(_profileDirectoryKey, jsonEncode({'active': active, 'names': names}))) {
      throw StateError('Could not save VYBE profiles');
    }
  }

  void _installUserProfile(SharedPreferences p, String id, Map<String, dynamic> record) {
    _activeUserProfile = id;
    final selected = record['theme'];
    theme = selected is int && pickable.contains(selected) ? selected : 0;
    final visual = Map<String, dynamic>.from(record['visual'] as Map);
    _applyProfileVisuals(visual);
    _loadAppearances(p, stored: _decodeAppearances(jsonEncode(record['appearances'])),
        migrateLogo: visual['artistLogoScale'] is! num);
    _profileVisualBaseline = _captureProfileVisuals();
    if (visual['artistLogoScale'] is! num) _profileVisualBaseline.remove('artistLogoScale');
    _profileThemeBaseline = _persistedTheme;
  }

  Future<bool> _loadUserProfiles(SharedPreferences p) async {
    final dir = _readProfileMap(p.getString(_profileDirectoryKey));
    final names = <String, String>{};
    final rawNames = dir?['names'];
    if (rawNames is Map) {
      for (final e in rawNames.entries) {
        final id = e.key.toString();
        final name = e.value;
        if (RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id) && name is String &&
            name.trim().isNotEmpty && _readUserProfile(p, id) != null) names[id] = name;
      }
    }
    // Initial upgrade: preserve the existing whole theme collection and all
    // visual preferences as Default. Record is committed before the directory.
    if (names.isEmpty) {
      final interrupted = _readUserProfile(p, _defaultProfileId);
      if (interrupted != null) {
        _installUserProfile(p, _defaultProfileId, interrupted);
      } else {
        _activeUserProfile = _defaultProfileId;
        _loadAppearances(p);
        if (!await p.setString(_profileRecordKey(_defaultProfileId), jsonEncode(_userProfileSnapshot()))) {
          throw StateError('Could not migrate current VYBE appearance');
        }
        _profileVisualBaseline = _captureProfileVisuals();
        _profileThemeBaseline = _persistedTheme;
        _dirtyAppearanceThemes.clear();
      }
      names[_defaultProfileId] = 'Default';
      await _writeProfileDirectory(p, names, _defaultProfileId);
      _profileNames..clear()..addAll(names);
      _profilesLoaded = true;
      return false;
    }
    final active = dir?['active'];
    final id = active is String && names.containsKey(active) ? active : names.keys.first;
    _profileNames..clear()..addAll(names);
    _installUserProfile(p, id, _readUserProfile(p, id)!);
    _profilesLoaded = true;
    if (active != id) await _writeProfileDirectory(p, names, id);
    return _dirtyAppearanceThemes.isNotEmpty;
  }

  String _checkedProfileName(String name, {String? except}) {
    final value = name.trim();
    if (value.isEmpty || value.length > 32) throw ArgumentError('Enter a name of 1–32 characters.');
    if (_profileNames.entries.any((e) => e.key != except && e.value.toLowerCase() == value.toLowerCase())) {
      throw ArgumentError('A profile with that name already exists.');
    }
    return value;
  }

  Future<void> _profileOperation(Future<void> Function() action) async {
    if (!_profilesLoaded || _profileBusy) throw StateError('Profiles are not ready yet.');
    _profileBusy = true;
    notifyListeners();
    try {
      // Wait for every previously queued save before replacing working values.
      await save();
      await action();
    } finally {
      _profileBusy = false;
      notifyListeners();
    }
  }

  Future<void> selectUserProfile(String id) async {
    if (id == _activeUserProfile) return;
    await _profileOperation(() async {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final record = _readUserProfile(p, id);
      if (!_profileNames.containsKey(id) || record == null) throw StateError('Profile unavailable.');
      await _writeProfileDirectory(p, _profileNames, id);
      _installUserProfile(p, id, record);
      await p.setInt('theme', _persistedTheme);
    });
  }

  /// Create a fresh profile or duplicate an existing profile. Both activate
  /// the new profile so changes immediately go to the intended collection.
  Future<void> createUserProfile(String name, {String? copyFrom}) async {
    final label = _checkedProfileName(name);
    await _profileOperation(() async {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      Map<String, dynamic> record;
      if (copyFrom != null) {
        final original = _readUserProfile(p, copyFrom);
        if (original == null) throw StateError('Profile unavailable.');
        record = original;
      } else {
        final defaults = AppSettings();
        record = {
          'theme': 0,
          'visual': defaults._captureProfileVisuals(),
          'appearances': {'0': defaults._captureAppearance()},
        };
        defaults.dispose();
      }
      final id = 'p${DateTime.now().microsecondsSinceEpoch}';
      if (!await p.setString(_profileRecordKey(id), jsonEncode(record))) {
        throw StateError('Could not save the new profile.');
      }
      final names = {..._profileNames, id: label};
      await _writeProfileDirectory(p, names, id);
      _profileNames..clear()..addAll(names);
      _installUserProfile(p, id, record);
      await p.setInt('theme', _persistedTheme);
    });
  }

  Future<void> renameUserProfile(String id, String name) async {
    final label = _checkedProfileName(name, except: id);
    await _profileOperation(() async {
      if (!_profileNames.containsKey(id)) throw StateError('Profile unavailable.');
      final p = await SharedPreferences.getInstance();
      final names = {..._profileNames, id: label};
      await _writeProfileDirectory(p, names, _activeUserProfile);
      _profileNames..clear()..addAll(names);
    });
  }

  Future<void> deleteUserProfile(String id) async {
    if (id == _activeUserProfile) throw ArgumentError('Switch profiles before deleting the active profile.');
    await _profileOperation(() async {
      if (!_profileNames.containsKey(id)) return;
      final p = await SharedPreferences.getInstance();
      final names = {..._profileNames}..remove(id);
      await _writeProfileDirectory(p, names, _activeUserProfile);
      _profileNames..clear()..addAll(names);
      // Native committed preference store has no remove operation. Empty the
      // deleted record's payload so no appearance data remains.
      await p.setString(_profileRecordKey(id), '');
    });
  }

  Map<String, dynamic> _captureAppearance() => <String, dynamic>{
    'backgroundSource': backgroundSource,
    'fanartMode': fanartMode,
    'fanartFallbackSource': fanartFallbackSource,
    'fanartOverride': fanartOverride,
    'fanartCycleSeconds': fanartCycleSeconds,
    'genreFanartMode': genreFanartMode,
    'fanartGenreMix': fanartGenreMix,
    'genreFanartSelection': genreFanartSelection,
    'genreFanartRotate': genreFanartRotate,
    'genreAllAssociated': genreAllAssociated,
    'genreMatchAlbumColors': genreMatchAlbumColors,
    'genreMatchIntensity': genreMatchIntensity,
    'useArtistClearLogo': useArtistClearLogo,
    'artistFont': artistFont,
    'artistFontDefaultV2': true,
    'albumFrame': albumFrame,
    'artistLogoFx': artistLogoFx,
    'artistLogoDepth': artistLogoDepth,
    'artistLogoEdge': artistLogoEdge,
    'artistLogoColor': artistLogoColor,
    'artistLogoMotion': artistLogoMotion,
    'artistLogoBeat': artistLogoBeat,
    'layoutSwap': layoutSwap,
    'cinematicFallback': cinematicFallback,
    'animationUseAlbumColors': animationUseAlbumColors,
    'cinematicPalette': cinematicPalette,
    'cinematicDarkness': cinematicDarkness,
    'cinematicBlur': cinematicBlur,
    'cinematicAlbumBlur': cinematicAlbumBlur,
    'cinematicContrast': cinematicContrast,
    'cinematicAnimationSpeed': cinematicAnimationSpeed,
    'artworkMotionType': artworkMotionType,
    'clubBlendMode': clubBlendMode,
    'templateBackgroundMotion': templateBackgroundMotion,
    'musicSyncMode': musicSyncMode,
    'bgOverlay': bgOverlay,
    'bgBlur': bgBlur,
    'bgContrast': bgContrast,
    'bgEffects': bgEffects,
    'particles': particles,
    'fxNebula': fxNebula,
    'fxGrid': fxGrid,
    'fxStars': fxStars,
    'kNebula': kNebula,
    'kGrid': kGrid,
    'kStars': kStars,
    'kGlow': kGlow,
    'kSweep': kSweep,
    'kRays': kRays,
    'rayRotationSpeed': rayRotationSpeed,
    'kRipples': kRipples,
    'kWater': kWater,
    'kBloom': kBloom,
    'kParticles': kParticles,
    'kMotion': kMotion,
    'vhsEffects': vhsEffects,
    'musicVideoVhs': musicVideoVhs,
    'useVybePalette': useVybePalette,
    'vhsVaporwave': vhsVaporwave,
    'fxGlow': fxGlow,
    'fxSweep': fxSweep,
    'fxRays': fxRays,
    'fxRipples': fxRipples,
    'fxWater': fxWater,
    'fxBloom': fxBloom,
    'fxVhs': fxVhs,
    'extraFx': {for (final n in extraFxNames) n: extraFx[n] ?? false},
    'extraStrength': {
      for (final n in extraFxNames) n: extraStrength[n] ?? 0.8,
    },
    'fxSize': {for (final n in allFxNames) n: fxSize[n] ?? 1.0},
    'fxBlendMode': {for (final n in allFxNames) n: fxBlendMode[n] ?? 0},
    'fxBlendOpacity': {
      for (final n in allFxNames) n: fxBlendOpacity[n] ?? 1.0,
    },
  };

  Map<String, dynamic> _freshAppearance() =>
      AppSettings()._captureAppearance();

  void _applyAppearance(Map<String, dynamic> profile) {
    int integer(String key, int fallback, int min, int max) {
      final v = profile[key];
      return (v is num ? v.toInt() : fallback).clamp(min, max).toInt();
    }
    double number(String key, double fallback, double min, double max) {
      final v = profile[key];
      return (v is num ? v.toDouble() : fallback).clamp(min, max).toDouble();
    }
    bool flag(String key, bool fallback) {
      final v = profile[key];
      return v is bool ? v : fallback;
    }
    Map<String, dynamic> entries(String key) {
      final v = profile[key];
      if (v is! Map) return <String, dynamic>{};
      return v.map((k, value) => MapEntry(k.toString(), value));
    }
    backgroundSource = integer('backgroundSource', 0, 0, 6);
    animatedTemplateBackground = backgroundSource == 1;
    fanartMode = integer('fanartMode', 2, 0, 2);
    // Old profiles used a three-way source selector. Keep a previously
    // explicitly forced Album Art/Animation view as an override, but migrate
    // the old default Fanart choice to automatic fanart with album fallback.
    final oldFanartSource = integer('fanartThemeSource', 0, 0, 2);
    fanartFallbackSource = integer('fanartFallbackSource',
        oldFanartSource == 2 ? 1 : 0, 0, 1);
    fanartOverride = flag('fanartOverride', oldFanartSource != 0);
    fanartCycleSeconds = integer('fanartCycleSeconds', 10, 5, 300);
    genreFanartMode = integer('genreFanartMode', 1, 0, 2);
    fanartGenreMix = flag('fanartGenreMix', false);
    genreFanartSelection = integer('genreFanartSelection', 0, 0, GenreFanart.ids.length);
    genreFanartRotate = flag('genreFanartRotate', true);
    genreAllAssociated = flag('genreAllAssociated', true);
    genreMatchAlbumColors = flag('genreMatchAlbumColors', false);
    genreMatchIntensity = number('genreMatchIntensity', .65, 0.0, 1.0);
    useArtistClearLogo = flag('useArtistClearLogo', true);
    albumFrame = integer('albumFrame', 0, 0, albumFrameNames.length - 1);
    artistLogoFx = integer('artistLogoFx', 0, 0, artistLogoFxNames.length - 1);
    artistLogoDepth = number('artistLogoDepth', .65, 0.0, 1.0);
    artistLogoEdge = number('artistLogoEdge', .75, 0.0, 1.0);
    artistLogoColor = number('artistLogoColor', 1.0, 0.0, 1.0);
    artistLogoMotion = number('artistLogoMotion', .25, 0.0, 2.0);
    artistLogoBeat = flag('artistLogoBeat', true);
    layoutSwap = flag('layoutSwap', false);
    cinematicFallback = integer('cinematicFallback', 1, 0, 2);
    animationUseAlbumColors = flag('animationUseAlbumColors', false);
    cinematicPalette = integer('cinematicPalette', 15, 14, premiumSceneIds.last);
    if (cinematicPalette == 18) cinematicPalette = 16;
    if (!premiumSceneIds.contains(cinematicPalette)) cinematicPalette = 15;
    cinematicDarkness = number('cinematicDarkness', 0.0, 0.0, 1.0);
    cinematicBlur = number('cinematicBlur', 0.0, 0.0, 18.0);
    // Preserve the old album rendering's effective blur of 6 while
    // finally allowing a true zero. Prior cinematicBlur settings were
    // independent fanart softness and should not modify album sharpness.
    cinematicAlbumBlur = number('cinematicAlbumBlur', 6.0, 0.0, 18.0);
    cinematicContrast = number('cinematicContrast', 1.0, 1.0, 2.0);
    cinematicAnimationSpeed =
        number('cinematicAnimationSpeed', 1.0, 0.0, 3.0);
    artworkMotionType = integer('artworkMotionType', 0, 0, 6);
    clubBlendMode = integer('clubBlendMode', 0, 0, 9);
    templateBackgroundMotion =
        number('templateBackgroundMotion', 0.65, 0.0, 1.0);
    musicSyncMode = integer('musicSyncMode', 0, 0, 2);
    bgOverlay = number('bgOverlay', 0.30, 0.0, 1.0);
    bgBlur = number('bgBlur', 6.0, 0.0, 18.0);
    bgContrast = number('bgContrast', 1.4, 1.0, 2.0);
    bgEffects = flag('bgEffects', true);
    particles = flag('particles', false);
    fxNebula = flag('fxNebula', false);
    fxGrid = flag('fxGrid', false);
    fxStars = flag('fxStars', false);
    kNebula = number('kNebula', 0.65, 0.0, 1.0);
    kGrid = number('kGrid', 0.5, 0.0, 1.0);
    kStars = number('kStars', 0.6, 0.0, 1.0);
    kGlow = number('kGlow', 0.7, 0.0, 1.0);
    kSweep = number('kSweep', 0.7, 0.0, 1.0);
    kRays = number('kRays', 0.7, 0.0, 1.0);
    rayRotationSpeed = number('rayRotationSpeed', 0.35, 0.0, 2.0);
    kRipples = number('kRipples', 0.7, 0.0, 1.0);
    kWater = number('kWater', 0.7, 0.0, 1.0);
    kBloom = number('kBloom', 0.7, 0.0, 1.0);
    kParticles = number('kParticles', 1.0, 0.0, 1.0);
    kMotion = number('kMotion', 1.0, 0.0, 1.0);
    vhsEffects = number('vhsEffects', 0.7, 0.0, 1.0);
    musicVideoVhs = number('musicVideoVhs', 0.0, 0.0, 1.0);
    useVybePalette = flag('useVybePalette', false);
    vhsVaporwave = flag('vhsVaporwave', false);
    fxGlow = flag('fxGlow', false);
    fxSweep = flag('fxSweep', false);
    fxRays = flag('fxRays', false);
    fxRipples = flag('fxRipples', false);
    fxWater = flag('fxWater', false);
    fxBloom = flag('fxBloom', false);
    fxVhs = flag('fxVhs', false);
    final extra = entries('extraFx');
    final strengths = entries('extraStrength');
    final sizes = entries('fxSize');
    final blends = entries('fxBlendMode');
    final opacities = entries('fxBlendOpacity');
    for (final n in extraFxNames) {
      extraFx[n] = extra[n] is bool ? extra[n] as bool : false;
      extraStrength[n] = ((strengths[n] is num)
          ? (strengths[n] as num).toDouble()
          : 0.8).clamp(0.0, 1.0).toDouble();
    }
    for (final n in allFxNames) {
      fxSize[n] = ((sizes[n] is num) ? (sizes[n] as num).toDouble() : 1.0)
          .clamp(0.5, 2.5).toDouble();
      fxBlendMode[n] = ((blends[n] is num) ? (blends[n] as num).toInt() : 0)
          .clamp(0, 23).toInt();
      fxBlendOpacity[n] = ((opacities[n] is num)
          ? (opacities[n] as num).toDouble()
          : 1.0).clamp(0.0, 1.0).toDouble();
    }
  }

  Map<int, Map<String, dynamic>> _decodeAppearances(String? encoded) {
    final result = <int, Map<String, dynamic>>{};
    if (encoded == null || encoded.isEmpty) return result;
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final id = int.tryParse(entry.key.toString());
          if (id != null && pickable.contains(id) && entry.value is Map) {
            result[id] = Map<String, dynamic>.from(entry.value as Map);
          }
        }
      }
    } catch (error) {
      debugPrint('VYBE theme appearance profiles unreadable: $error');
    }
    return result;
  }

  Future<void> _saveAppearanceProfiles(SharedPreferences preferences) async {
    if (!_profilesLoaded) return;
    final visual = _captureProfileVisuals();
    final visualChanges = visual.keys.where((k) => visual[k] != _profileVisualBaseline[k]).toList();
    final selected = _persistedTheme;
    if (_dirtyAppearanceThemes.isEmpty && visualChanges.isEmpty && selected == _profileThemeBaseline) return;
    // Separate Flutter engines reload and merge only the changed fields of
    // their own named profile. A stale Drive window cannot save into a
    // different currently active profile or resurrect a deleted profile.
    await preferences.reload();
    final record = _readUserProfile(preferences, _activeUserProfile);
    if (record == null) return;
    final merged = _decodeAppearances(jsonEncode(record['appearances']));
    final mergedVisual = Map<String, dynamic>.from(record['visual'] as Map);
    for (final key in visualChanges) { mergedVisual[key] = visual[key]; }
    final snapshots = <int, String>{};
    for (final id in _dirtyAppearanceThemes) {
      final current = _appearanceProfiles[id];
      if (current == null) continue;
      merged[id] = current;
      snapshots[id] = jsonEncode(current);
    }
    final mergedTheme = selected == _profileThemeBaseline ? record['theme'] : selected;
    final updated = {
      'theme': mergedTheme,
      'visual': mergedVisual,
      'appearances': {for (final e in merged.entries) e.key.toString(): e.value},
    };
    if (!await preferences.setString(_profileRecordKey(_activeUserProfile), jsonEncode(updated))) {
      throw StateError('Could not save VYBE profile');
    }
    for (final entry in snapshots.entries) {
      if (jsonEncode(_appearanceProfiles[entry.key]) == entry.value) {
        _dirtyAppearanceThemes.remove(entry.key);
      }
    }
    _profileVisualBaseline = visual;
    _profileThemeBaseline = selected;
    for (final e in merged.entries) {
      _appearanceProfiles.putIfAbsent(e.key, () => e.value);
    }
  }

  void _rememberAppearance() {
    final selected = _activeAppearanceTheme;
    if (selected == null) return;
    final snapshot = _captureAppearance();
    if (jsonEncode(snapshot) != jsonEncode(_appearanceProfiles[selected])) {
      _appearanceProfiles[selected] = snapshot;
      _dirtyAppearanceThemes.add(selected);
    }
  }

  void _switchAppearance(int selectedTheme) {
    if (_activeAppearanceTheme == selectedTheme) return;
    _rememberAppearance();
    _activeAppearanceTheme = selectedTheme;
    if (!_appearanceProfiles.containsKey(selectedTheme)) {
      _appearanceProfiles[selectedTheme] = _freshAppearance();
      _dirtyAppearanceThemes.add(selectedTheme);
    }
    _applyAppearance(_appearanceProfiles[selectedTheme]!);
  }

  // Migrate once: the user's previous global appearance becomes their active
  // theme's initial profile. Other themes start with independent defaults.
  bool _loadAppearances(SharedPreferences preferences, {Map<int, Map<String, dynamic>>? stored, bool migrateLogo = true}) {
    _appearanceProfiles
      ..clear()
      ..addAll(stored ?? _decodeAppearances(
          preferences.getString(_appearanceProfilesKey)));
    _dirtyAppearanceThemes.clear();
    // Carry the active theme's size into this profile once.
    final oldScale = _appearanceProfiles[theme]?['artistLogoScale'];
    if (migrateLogo && oldScale is num) {
      artistLogoScale = oldScale.clamp(0.0, 1.0).toDouble();
    }
    // Migrate all saved theme appearances to the one supported artist font.
    // Preserve Clearlogo, finish, and every unrelated preference.
    for (final entry in _appearanceProfiles.entries) {
      final profile = entry.value;
      if (profile.remove('artistLogoScale') != null) _dirtyAppearanceThemes.add(entry.key);
      if (profile['artistFont'] != defaultArtistFont ||
          profile['artistFontDefaultV2'] != true) {
        profile['artistFont'] = defaultArtistFont;
        profile['artistFontDefaultV2'] = true;
        _dirtyAppearanceThemes.add(entry.key);
      }
    }
    // Migrate the old device-wide flip only into the theme that was active.
    // Other themes start unflipped, then remember their own choice.
    if (_appearanceProfiles.isNotEmpty &&
        _appearanceProfiles[theme] != null &&
        !_appearanceProfiles[theme]!.containsKey('layoutSwap')) {
      _appearanceProfiles[theme]!['layoutSwap'] = layoutSwap;
      _dirtyAppearanceThemes.add(theme);
    }
    _activeAppearanceTheme = theme;
    _persistedTheme = theme;
    if (_appearanceProfiles.isEmpty) {
      _appearanceProfiles[theme] = _captureAppearance();
      _dirtyAppearanceThemes.add(theme);
      return true;
    }
    if (!_appearanceProfiles.containsKey(theme)) {
      _appearanceProfiles[theme] = _freshAppearance();
      _dirtyAppearanceThemes.add(theme);
      _applyAppearance(_appearanceProfiles[theme]!);
      return true;
    }
    _applyAppearance(_appearanceProfiles[theme]!);
    return _dirtyAppearanceThemes.isNotEmpty;
  }

  ArtPalette? get accentPalette =>
      (accent > 0 && accent < accents.length) ? accents[accent] : null;

  static Future<void> _pendingChoiceWrite = Future<void>.value();

  static const MethodChannel contentChoicesChannel = MethodChannel('nowplaying/control');

  static Future<void> persistContentChoice(String key, bool value) {
    // Serialize individual writes across onboarding and settings screens.
    final next = _pendingChoiceWrite.catchError((Object e) {
      debugPrint('VYBE previous choice write failed: $e');
    }).then((_) async {
      // Android's committed store is authoritative across Flutter engines and restarts.
      // Commit there first; a Flutter cache failure must not lose the choice.
      final committed = await contentChoicesChannel.invokeMethod<bool>(
          'setContentChoice', {'key': key, 'value': value});
      if (committed != true) {
        throw StateError('Native preference commit failed: $key');
      }
      final p = await SharedPreferences.getInstance();
      final saved = await p.setBool(key, value);
      if (!saved) {
        debugPrint('VYBE Flutter preference mirror failed: $key');
      }
    });
    _pendingChoiceWrite = next;
    return next;
  }

  Future<void> load() async {
    if (_profileBusy) return;
    await _pendingChoiceWrite.catchError((Object e) {
      debugPrint('VYBE choice synchronization failed: $e');
    });
    await _pendingSave.catchError((Object e) {
      debugPrint('VYBE settings synchronization failed: $e');
    });
    final p = await SharedPreferences.getInstance();
    // The Drive overlay uses a separate Flutter engine with its own cache.
    // Refresh from Android storage before reading changes made by that engine.
    await p.reload();
    headUnitDevice = (p.getString('vybe_device_type') ??
        (p.getString('link_role') == 'receiver' ? 'head_unit' : 'phone')) == 'head_unit';
    theme = _int(p, 'theme', 0, 0, themeNames.length - 1);
    visualizer = p.getBool('visualizer') ?? true;
    diagonalWaveStyle = _int(p, 'diagonalWaveStyle', 0, 0, 2);
    cinematicWaveStyle = _int(p, 'cinematicWaveStyle', 1, 0, 2);
    fanartMode = _int(p, 'fanartMode', 2, 0, 2);
    cinematicFallback = _int(p, 'cinematicFallback', 1, 0, 1);
    fanartThemeSource = _int(p, 'fanartThemeSource', 0, 0, 2);
    fanartFallbackSource = _int(p, 'fanartFallbackSource',
        fanartThemeSource == 2 ? 1 : 0, 0, 1);
    fanartOverride = p.getBool('fanartOverride') ??
        (fanartThemeSource != 0);
    fanartCycleSeconds = _int(p, 'fanartCycleSeconds', 10, 5, 300);
    genreFanartMode = _int(p, 'genreFanartMode', 1, 0, 2);
    fanartGenreMix = p.getBool('fanartGenreMix') ?? false;
    genreFanartSelection = _int(p, 'genreFanartSelection', 0, 0, GenreFanart.ids.length);
    genreFanartRotate = p.getBool('genreFanartRotate') ?? true;
    genreAllAssociated = p.getBool('genreAllAssociated') ?? true;
    genreMatchAlbumColors = p.getBool('genreMatchAlbumColors') ?? false;
    genreMatchIntensity = (p.getDouble('genreMatchIntensity') ?? .65).clamp(0.0, 1.0).toDouble();
    useArtistClearLogo = p.getBool('useArtistClearLogo') ?? true;
    artistLogoScale = (p.getDouble('artistLogoScale') ?? 1.0).clamp(0.0, 1.0).toDouble();
    albumFrame = (p.getInt('albumFrame') ?? 0)
        .clamp(0, albumFrameNames.length - 1).toInt();
    artistLogoFx = (p.getInt('artistLogoFx') ?? 0)
        .clamp(0, artistLogoFxNames.length - 1).toInt();
    artistLogoDepth = (p.getDouble('artistLogoDepth') ?? .65)
        .clamp(0.0, 1.0).toDouble();
    artistLogoEdge = (p.getDouble('artistLogoEdge') ?? .75)
        .clamp(0.0, 1.0).toDouble();
    artistLogoColor = (p.getDouble('artistLogoColor') ?? 1.0)
        .clamp(0.0, 1.0).toDouble();
    artistLogoMotion = (p.getDouble('artistLogoMotion') ?? .25)
        .clamp(0.0, 2.0).toDouble();
    artistLogoBeat = p.getBool('artistLogoBeat') ?? true;
    animationUseAlbumColors = p.getBool('animationUseAlbumColors') ?? false;
    cinematicPalette = _int(p, 'cinematicPalette', 15, 1, premiumSceneIds.last);
    // Users who previously selected Rave land on Club Stage rather than
    // silently showing an unrelated scene or retaining a hidden option.
    if (cinematicPalette == 18) cinematicPalette = 16;
    if (!premiumSceneIds.contains(cinematicPalette)) cinematicPalette = 15;
    cinematicDarkness = (p.getDouble('cinematicDarkness') ?? 0.0).clamp(0.0, 1.0).toDouble();
    cinematicBlur = (p.getDouble('cinematicBlur') ?? 0.0).clamp(0.0, 18.0).toDouble();
    cinematicAlbumBlur = (p.getDouble('cinematicAlbumBlur') ?? 6.0)
        .clamp(0.0, 18.0).toDouble();
    cinematicContrast = (p.getDouble('cinematicContrast') ?? 1.0).clamp(1.0, 2.0).toDouble();
    cinematicAnimationSpeed = (p.getDouble('cinematicAnimationSpeed') ?? 1.0).clamp(0.0, 3.0).toDouble();
    artworkMotionType = (p.getInt('artworkMotionType') ?? 0).clamp(0, 6).toInt();
    // Ignore stale locally saved keys. All beta builds use the bundled key.
    fanartApiKey = '';
    fanartProjectKey = bundledFanartProjectKey;
    sensitivity = 0.5; // Ignore legacy saved amplification choices.
    vizStyle = _int(p, 'vizStyle', 1, 0, 1);
    // Focused has SEPARATE defaults: portrait Ring (0), landscape Bars (1).
    // A legacy global vizStyle must not affect either orientation's default.
    focusedPortraitStyle = _int(p, 'focusedPortraitStyle', 0, 0, 1);
    focusedLandscapeStyle = _int(p, 'focusedLandscapeStyle', 1, 0, 1);
    // Previous theme-gallery builds accidentally wrote the chosen style into
    // BOTH saved orientation fields. Repair that regression exactly once
    // when the two saved values match. The migration marker ensures that
    // future intentional Ring/Ring or Bars/Bars choices are never reset.
    if (p.getBool('focusedIndependentV2') != true) {
      if (p.getInt('focusedPortraitStyle') != null &&
          p.getInt('focusedLandscapeStyle') != null &&
          focusedPortraitStyle == focusedLandscapeStyle) {
        focusedPortraitStyle = 0;
        focusedLandscapeStyle = 1;
        vizStyle = 1;
        await p.setInt('focusedPortraitStyle', focusedPortraitStyle);
        await p.setInt('focusedLandscapeStyle', focusedLandscapeStyle);
        await p.setInt('vizStyle', vizStyle);
      }
      await p.setBool('focusedIndependentV2', true);
    }
    final bc = p.getInt('barCount') ?? 96;
    barCount = barCounts.contains(bc) ? bc : 96;
    accent = 0; // Album-art colors replace the retired manual color palettes.
    final oldFx = p.getDouble('effects') ?? 0.7;
    // Older versions had one slider; start the VHS one at that value.
    vhsEffects =
        (p.getDouble('vhsEffects') ?? oldFx).clamp(0.0, 1.0).toDouble();
    musicVideoVhs = (p.getDouble('musicVideoVhs') ?? 0.0)
        .clamp(0.0, 1.0).toDouble();
    double k(String key, double def) =>
        (p.getDouble(key) ?? def).clamp(0.0, 1.0).toDouble();
    kGlow = k('kGlow', oldFx);
    kSweep = k('kSweep', oldFx);
    kRays = k('kRays', oldFx);
    rayRotationSpeed = (p.getDouble('rayRotationSpeed') ?? 0.35)
        .clamp(0.0, 2.0).toDouble();
    kRipples = k('kRipples', oldFx);
    kWater = k('kWater', oldFx);
    kBloom = k('kBloom', oldFx);
    kParticles = k('kParticles', 1.0);
    kMotion = k('kMotion', 1.0);
    animatedTemplateBackground = p.getBool('animatedTemplateBackground') ?? false;
    clubBlendMode = (p.getInt('clubBlendMode') ?? 0).clamp(0, 9).toInt();
    backgroundSource = (p.getInt('backgroundSource') ?? (animatedTemplateBackground ? 1 : 0)).clamp(0, 6).toInt();
    templateBackgroundMotion = (p.getDouble('templateBackgroundMotion') ?? 0.65).clamp(0.0, 1.0).toDouble();
    musicSyncMode = _int(p, 'musicSyncMode', 0, 0, 2);
    bgEffects = p.getBool('bgEffects') ?? true;
    particles = p.getBool('particles') ?? false;
    fxNebula = p.getBool('fxNebula') ?? false;
    fxGrid = p.getBool('fxGrid') ?? false;
    fxStars = p.getBool('fxStars') ?? false;
    kNebula = k('kNebula', 0.65);
    kGrid = k('kGrid', 0.5);
    kStars = k('kStars', 0.6);
    showClock = p.getBool('showClock') ?? true;
    clock24h = p.getBool('clock24h') ?? false;
    performance = p.getBool('performance') ?? false;
    autoFxQuality = p.getBool('autoFxQuality') ?? true;
    fxPerformanceMode = _int(p, 'fxPerformanceMode', 0, 0, 2);
    // New installations start with live Auto quality enabled. Existing
    // explicitly saved quality choices are preserved.
    if (p.getInt('fxPerformanceMode') == null) {
      fxPerformanceMode = 0;
      autoFxQuality = true;
      performance = false;
    }
    night = _int(p, 'night', 1, 0, 2);
    nightStartMinutes = _int(p, 'nightStartMinutes', 1200, 0, 1439);
    nightEndMinutes = _int(p, 'nightEndMinutes', 360, 0, 1439);
    burnIn = p.getBool('burnIn') ?? true;
    artLookup = p.getBool('artLookup') ?? true;
    lyrics = p.getBool('lyrics') ?? false;
    bootStart = p.getBool('bootStart') ?? false;
    musicStart = p.getBool('musicStart') ?? true;
    // Native committed choices win even when Flutter has stale cached keys.
    // This is shared by onboarding, the main UI, and the Drive Flutter engine.
    try {
      final native = await contentChoicesChannel
          .invokeMapMethod<String, dynamic>('getContentChoices');
      if (native != null) {
        if (native['artLookup'] is bool) artLookup = native['artLookup'] as bool;
        if (native['lyrics'] is bool) lyrics = native['lyrics'] as bool;
        if (native['bootStart'] is bool) bootStart = native['bootStart'] as bool;
        if (native['musicStart'] is bool) musicStart = native['musicStart'] as bool;
      }
    } catch (e) {
      debugPrint('VYBE native preference load failed: $e');
    }
    useVybePalette = p.getBool('useVybePalette') ?? false;
    vhsVaporwave = p.getBool('vhsVaporwave') ?? false;
    fxGlow = p.getBool('fxGlow') ?? false;
    fxSweep = p.getBool('fxSweep') ?? false;
    fxRays = p.getBool('fxRays') ?? false;
    fxRipples = p.getBool('fxRipples') ?? false;
    fxWater = p.getBool('fxWater') ?? false;
    fxBloom = p.getBool('fxBloom') ?? false;
    fxVhs = p.getBool('fxVhs') ?? false;
    for (final n in extraFxNames) {
      extraFx[n] = p.getBool('extraFx:$n') ?? false;
      extraStrength[n] = k('extraStrength:$n', 0.8);
    }
    var migrated = false;
    if (theme == tRemovedVhs) {
      // VHS used to be a theme. Keep the look as an effect on Focused.
      theme = 0;
      fxVhs = true;
      migrated = true;
    }
    onboarded = p.getBool('onboarded') ?? false;
    navPkg = p.getString('navPkg') ?? '';
    navLabel = p.getString('navLabel') ?? '';
    driveAlbumCover = p.getBool('driveAlbumCover') ?? false;
    driveSwap = p.getBool('driveSwap') ?? false;
    layoutSwap = p.getBool('layoutSwap') ?? false;
    driveCardWidth =
        (p.getDouble('driveCardWidth') ?? 0.5).clamp(0.35, 0.65).toDouble();
    final g = p.getInt('graceSec') ?? 0;
    graceSec = const [0, 15, 30, 60].contains(g) ? g : 0;
    driveControls = p.getBool('driveControls') ?? true;
    driveAutoClose = p.getBool('driveAutoClose') ?? true;
    allowVideo = p.getBool('allowVideo') ?? false;
    allowNavAudio = p.getBool('allowNavAudio') ?? false;
    avoidNav = p.getBool('avoidNav') ?? true;
    driveBubble = p.getBool('driveBubble') ?? true;
    driveBarsH = (p.getDouble('driveBarsH') ?? 0.14).clamp(0.08, 0.26).toDouble();
    bgOverlay = (p.getDouble('bgOverlay') ?? 0.30).clamp(0.0, 1.0).toDouble();
    for (final n in allFxNames) {
      fxSize[n] = (p.getDouble('fxSize:$n') ?? 1.0).clamp(0.5, 2.5).toDouble();
      fxBlendMode[n] = (p.getInt('fxBlendMode:$n') ?? 0).clamp(0, 23);
      fxBlendOpacity[n] = (p.getDouble('fxBlendOpacity:$n') ?? 1.0).clamp(0.0, 1.0).toDouble();
    }
    bgBlur = (p.getDouble('bgBlur') ?? 6.0).clamp(0.0, 18.0).toDouble();
    bgContrast = (p.getDouble('bgContrast') ?? 1.4).clamp(1.0, 2.0).toDouble();
    if (await _loadUserProfiles(p)) migrated = true;
    notifyListeners();
    if (migrated) save();
  }

  int _int(SharedPreferences p, String key, int def, int lo, int hi) {
    final v = p.getInt(key) ?? def;
    return (v < lo || v > hi) ? def : v;
  }

  Future<void> saveFocusedStyle() {
    final next = _pendingSave.catchError((Object error) {
      debugPrint('VYBE previous settings save failed: $error');
    }).then((_) async {
      final p = await SharedPreferences.getInstance();
      await _saveAppearanceProfiles(p);
      await p.setInt('vizStyle', vizStyle);
      await p.setInt('focusedPortraitStyle', focusedPortraitStyle);
      await p.setInt('focusedLandscapeStyle', focusedLandscapeStyle);
    });
    _pendingSave = next;
    return next;
  }

  Future<void> _mirrorSelectedTheme(SharedPreferences p, int selected) async {
    await p.reload();
    final directory = _readProfileMap(p.getString(_profileDirectoryKey));
    if (!_profilesLoaded || directory?['active'] == _activeUserProfile) {
      await p.setInt('theme', selected);
    }
  }

  Future<void> saveTheme() {
    // The theme gallery applies without scheduling a full settings save,
    // because Drive and the main window use independent Flutter engines.
    // Persist the new theme and both profiles together in write order.
    _rememberAppearance();
    final selected = theme;
    _persistedTheme = selected;
    final next = _pendingSave.catchError((Object error) {
      debugPrint('VYBE previous settings save failed: $error');
    }).then((_) async {
      final p = await SharedPreferences.getInstance();
      await _saveAppearanceProfiles(p);
      await _mirrorSelectedTheme(p, selected);
    });
    _pendingSave = next;
    return next;
  }

  // Keep writes ordered: multiple toggles must not race whole-settings saves.
  Future<void> _pendingSave = Future<void>.value();

  Future<void> save() {
    _rememberAppearance();
    final next = _pendingSave.catchError((Object error) {
      debugPrint('VYBE previous settings save failed: $error');
    }).then((_) => _saveToDisk());
    _pendingSave = next;
    return next;
  }

  Future<void> _saveToDisk() async {
    final p = await SharedPreferences.getInstance();
    await _saveAppearanceProfiles(p);
    // A transient Drive-window theme must not replace the user's preferred
    // theme in the normal full-screen window.
    await _mirrorSelectedTheme(p, _persistedTheme);
    await p.setBool('visualizer', visualizer);
    await p.setInt('diagonalWaveStyle', diagonalWaveStyle);
    await p.setInt('cinematicWaveStyle', cinematicWaveStyle);
    await p.setInt('fanartMode', fanartMode);
    await p.setInt('cinematicFallback', cinematicFallback);
    await p.setInt('fanartFallbackSource', fanartFallbackSource);
    await p.setBool('fanartOverride', fanartOverride);
    await p.setInt('fanartCycleSeconds', fanartCycleSeconds);
    await p.setInt('genreFanartMode', genreFanartMode);
    await p.setBool('fanartGenreMix', fanartGenreMix);
    await p.setInt('genreFanartSelection', genreFanartSelection);
    await p.setBool('genreFanartRotate', genreFanartRotate);
    await p.setBool('genreAllAssociated', genreAllAssociated);
    await p.setBool('genreMatchAlbumColors', genreMatchAlbumColors);
    await p.setDouble('genreMatchIntensity', genreMatchIntensity);
    await p.setBool('useArtistClearLogo', useArtistClearLogo);
    await p.setDouble('artistLogoScale', artistLogoScale);
    await p.setInt('artistFont', artistFont);
    await p.setBool('artistFontDefaultV2', true);
    await p.setInt('albumFrame', albumFrame);
    await p.setInt('artistLogoFx', artistLogoFx);
    await p.setDouble('artistLogoDepth', artistLogoDepth);
    await p.setDouble('artistLogoEdge', artistLogoEdge);
    await p.setDouble('artistLogoColor', artistLogoColor);
    await p.setDouble('artistLogoMotion', artistLogoMotion);
    await p.setBool('artistLogoBeat', artistLogoBeat);
    // Keep the old key meaningful for users upgrading from older builds.
    await p.setInt('fanartThemeSource',
        fanartOverride ? (fanartFallbackSource == 1 ? 2 : 1) : 0);
    await p.setBool('animationUseAlbumColors', animationUseAlbumColors);
    await p.setInt('cinematicPalette', cinematicPalette);
    await p.setDouble('cinematicDarkness', cinematicDarkness);
    await p.setDouble('cinematicBlur', cinematicBlur);
    await p.setDouble('cinematicAlbumBlur', cinematicAlbumBlur);
    await p.setDouble('cinematicContrast', cinematicContrast);
    await p.setDouble('cinematicAnimationSpeed', cinematicAnimationSpeed);
    await p.setInt('artworkMotionType', artworkMotionType);
    await p.setDouble('sensitivity', 0.5);
    await p.setInt('vizStyle', vizStyle);
    await p.setInt('focusedPortraitStyle', focusedPortraitStyle);
    await p.setInt('focusedLandscapeStyle', focusedLandscapeStyle);
    await p.setInt('barCount', barCount);
    await p.setInt('accent', accent);
    await p.setDouble('kGlow', kGlow);
    await p.setDouble('kSweep', kSweep);
    await p.setDouble('kRays', kRays);
    await p.setDouble('rayRotationSpeed', rayRotationSpeed);
    await p.setDouble('kRipples', kRipples);
    await p.setDouble('kWater', kWater);
    await p.setDouble('kBloom', kBloom);
    await p.setDouble('kParticles', kParticles);
    await p.setDouble('kMotion', kMotion);
    await p.setDouble('vhsEffects', vhsEffects);
    await p.setDouble('musicVideoVhs', musicVideoVhs);
    await p.setBool('animatedTemplateBackground', backgroundSource == 1);
    await p.setInt('backgroundSource', backgroundSource);
    await p.setInt('clubBlendMode', clubBlendMode);
    await p.setDouble('templateBackgroundMotion', templateBackgroundMotion);
    await p.setInt('musicSyncMode', musicSyncMode);
    await p.setBool('bgEffects', bgEffects);
    await p.setBool('particles', particles);
    await p.setBool('fxNebula', fxNebula);
    await p.setBool('fxGrid', fxGrid);
    await p.setBool('fxStars', fxStars);
    await p.setDouble('kNebula', kNebula);
    await p.setDouble('kGrid', kGrid);
    await p.setDouble('kStars', kStars);
    await p.setBool('showClock', showClock);
    await p.setBool('clock24h', clock24h);
    await p.setBool('performance', performance);
    await p.setBool('autoFxQuality', autoFxQuality);
    await p.setInt('fxPerformanceMode', fxPerformanceMode);
    await p.setInt('night', night);
    await p.setInt('nightStartMinutes', nightStartMinutes);
    await p.setInt('nightEndMinutes', nightEndMinutes);
    await p.setBool('burnIn', burnIn);
    // These four preferences have dedicated writes. A Drive engine or an
    // in-flight full save must never overwrite onboarding/user selections.
    await p.setBool('useVybePalette', useVybePalette);
    await p.setBool('vhsVaporwave', vhsVaporwave);
    await p.setBool('fxGlow', fxGlow);
    await p.setBool('fxSweep', fxSweep);
    await p.setBool('fxRays', fxRays);
    await p.setBool('fxRipples', fxRipples);
    await p.setBool('fxWater', fxWater);
    await p.setBool('fxBloom', fxBloom);
    await p.setBool('fxVhs', fxVhs);
    for (final n in extraFxNames) {
      await p.setBool('extraFx:$n', extraFx[n] ?? false);
      await p.setDouble('extraStrength:$n', extraStrength[n] ?? 0.8);
    }
    // Onboarding completion is owned by _RootState._finish in main.dart.
    // Never overwrite its persisted flag from a stale AppSettings instance.
    await p.setString('navPkg', navPkg);
    await p.setString('navLabel', navLabel);
    await p.setBool('driveAlbumCover', driveAlbumCover);
    await p.setBool('driveSwap', driveSwap);
    await p.setBool('layoutSwap', layoutSwap);
    await p.setDouble('driveCardWidth', driveCardWidth);
    await p.setInt('graceSec', graceSec);
    await p.setBool('driveControls', driveControls);
    await p.setBool('driveAutoClose', driveAutoClose);
    await p.setBool('allowVideo', allowVideo);
    await p.setBool('allowNavAudio', allowNavAudio);
    await p.setBool('avoidNav', avoidNav);
    await p.setBool('driveBubble', driveBubble);
    await p.setDouble('driveBarsH', driveBarsH);
    await p.setDouble('bgOverlay', bgOverlay);
    for (final n in allFxNames) {
      await p.setDouble('fxSize:$n', fxSize[n] ?? 1.0);
      await p.setInt('fxBlendMode:$n', fxBlendMode[n] ?? 0);
      await p.setDouble('fxBlendOpacity:$n', fxBlendOpacity[n] ?? 1.0);
    }
    await p.setDouble('bgBlur', bgBlur);
    await p.setDouble('bgContrast', bgContrast);
  }

  // Persist the exact user selection, rather than a snapshot of an entire
  // settings instance (the Drive overlay runs a separate Flutter engine).
  Future<void> setLaunchOrContentChoice(String key, bool value) async {
    switch (key) {
      case 'artLookup': artLookup = value; break;
      case 'lyrics': lyrics = value; break;
      case 'bootStart': bootStart = value; break;
      case 'musicStart': musicStart = value; break;
      default: throw ArgumentError.value(key, 'key');
    }
    notifyListeners();
    // Persist the individual switch immediately; do not queue behind an
    // unrelated multi-setting save or let a stale instance overwrite it.
    await persistContentChoice(key, value);

  }

  /// Apply a change, tell listeners, and (by default) save it.
  void update(VoidCallback change, {bool persist = true}) {
    final before = theme;
    change();
    if (theme != before) {
      _switchAppearance(theme);
      if (persist) _persistedTheme = theme;
    } else if (persist || !fxLibraryEditing) {
      _rememberAppearance();
    }
    notifyListeners();
    if (persist) save();
  }
}
