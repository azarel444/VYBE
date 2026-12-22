import 'local_artwork_scan.dart';
import 'ambient_sync.dart';
import 'freeze_diagnostics.dart';
import 'performance_diagnostics.dart';
import 'vybe_link_settings.dart';
import 'integration_diagnostics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/services.dart';
import 'native_preferences.dart';

import 'native.dart';
import 'now_playing_model.dart';
import 'onboarding.dart';
import 'settings.dart';
import 'fx_library.dart';
import 'media_cache.dart';
import 'portable_media_cache.dart';
import 'artist_fanart.dart';
import 'local_artwork.dart';

const _cyan = Color(0xFFFF005E);
// Expose the temporary Song / Video MediaSession comparison while testing.
// This is read-only and does not send playback controls.
const bool _showDiagnostics = true;

/// Full-screen settings page with large touch targets for head units.
/// Split into tabs so each page stays short.
class SettingsScreen extends StatelessWidget {
  final AppSettings settings;
  final NowPlayingModel model;
  final VoidCallback? onOpenRiotEditor;

  const SettingsScreen({super.key, required this.settings,
    required this.model, this.onOpenRiotEditor});

  static const _tabNames = [
    'General',
    'Visuals',
    'Launch',
    'Navigation',
    'Permissions',
    'VYBE Link',
    'Ambient Sync',
    if (_showDiagnostics) 'Integrations',
  ];

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: _tabNames.length,
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0B0F),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 12, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          SvgPicture.asset('assets/vybe_edgy_logo.svg', height: 34),
                          const SizedBox(width: 18),
                          const Flexible(
                            child: Text('Settings',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 28, fontWeight: FontWeight.w300)),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      iconSize: 38,
                      padding: const EdgeInsets.all(12),
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              TabBar(
                isScrollable: true,
                indicatorColor: _cyan,
                labelColor: _cyan,
                unselectedLabelColor: Colors.white60,
                labelStyle: const TextStyle(fontSize: 19),
                tabs: [for (final t in _tabNames) Tab(text: t)],
              ),
              Expanded(
                child: AnimatedBuilder(
                  animation: Listenable.merge([settings, model]),
                  builder: (context, _) => TabBarView(
                    children: [
                      _page(_general(context)),
                      _page(_visuals(context)),
                      _page(_launch(context)),
                      _page(_navigation(context)),
                      _page(_permissions(context)),
                      const VybeLinkSettings(),
                      const AmbientSyncPage(),
                      if (_showDiagnostics) const IntegrationDiagnostics(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _page(List<Widget> children) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
            children: children,
          ),
        ),
      );

  // ------------------------------------------------------------------ pages

  List<Widget> _general(BuildContext context) {
    final s = settings;
    return [
      _section('Online (needs an internet connection)'),
      _switch('Find missing album art',
          'Searches online when a player does not send a cover',
          s.artLookup, (v) => s.setLaunchOrContentChoice('artLookup', v)),
      _switch('Show lyrics',
          'When off, themes use the available space for artwork and song details',
          s.lyrics, (v) => s.setLaunchOrContentChoice('lyrics', v)),
      if (_showDiagnostics) ...[
      _section('Stability diagnostics'),
      _action('Performance capture',
          'Start capture, reproduce lag, return here to stop and save a report to your memory card.',
          'Performance report', () => PerformanceDiagnostics.showPanel(context)),
      _action('Crash & freeze report',
          'View the last detected UI hang and recent Android process exits. Save the report to a memory card or USB drive after restarting VYBE.',
          'View report', () => FreezeDiagnostics.showReport(context)),
      _section('Settings storage diagnostics'),
      _action('Inspect saved settings',
          'Show current, Flutter, and Android values on screen',
          'Inspect Settings', () async {
            final report = StringBuffer('VYBE settings diagnostics\\n');
            Map<String, dynamic>? native;
            SharedPreferences? p;
            try {
              p = await SharedPreferences.getInstance();
              await p.reload();
            } catch (e) {
              report.writeln('Flutter read error: $e');
            }
            try {
              native = await AppSettings.contentChoicesChannel
                  .invokeMapMethod<String, dynamic>('getContentChoices');
            } catch (e) {
              report.writeln('Android read error: $e');
            }
            for (final key in ['artLookup', 'lyrics', 'bootStart', 'musicStart']) {
              final bool ui;
              if (key == 'artLookup') {
                ui = s.artLookup;
              } else if (key == 'lyrics') {
                ui = s.lyrics;
              } else if (key == 'bootStart') {
                ui = s.bootStart;
              } else {
                ui = s.musicStart;
              }
              report.writeln('$key: UI=$ui Flutter=${p?.getBool(key)} Android=${native?[key]}');
            }
            if (!context.mounted) return;
            final diagnostics = report.toString();
            await showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('Settings diagnostics'),
                content: SingleChildScrollView(
                  child: SelectableText(diagnostics),
                ),
                actions: [
                  TextButton(
                    onPressed: () async {
                      try {
                        await Clipboard.setData(ClipboardData(text: diagnostics));
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                            const SnackBar(content: Text('Diagnostics copied')));
                        }
                      } catch (e) {
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext).showSnackBar(
                            SnackBar(content: Text('Copy failed: $e')));
                        }
                      }
                    },
                    child: const Text('Copy'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          }),
      ],
      _section('Saved Artwork Library'),
      _action('Choose saved artwork location',
          'Choose an independent Documents, internal storage, SD or USB folder. Downloaded covers, artist backgrounds and clearlogos, lyrics, and imported artwork are copied to its VYBE Cache subfolder, independently of your music library.',
          'Choose location', () async {
            final selected = await PortableMediaCache.chooseLocation();
            if (!context.mounted) return;
            if (selected) {
              await PortableMediaCache.backupExisting();
              await LocalArtwork.instance.reconnectSavedArtwork();
              final copied = await LocalArtwork.instance.mirrorIndexedArtwork();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text('Saved artwork location updated. $copied indexed images backed up.')));
            } else {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Saved artwork location not changed.')));
            }
          }),
      _action('Inspect artwork storage',
          'See which folders are used for local music and saved artwork, and the saved image count.',
          'View locations', () async {
            final locations = await PortableMediaCache.storageLocations();
            if (!context.mounted) return;
            final music = locations['music']?.toString() ?? '';
            final cache = locations['effectiveCache']?.toString() ?? '';
            final independent = locations['independent'] == true;
            await showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('Artwork storage locations'),
                content: SingleChildScrollView(child: SelectableText(
                    'Local music: ${music.isEmpty ? "Not selected" : music}\n\n'
                    'Saved artwork: ${cache.isEmpty ? "Not selected" : cache}\n'
                    'Separate destination: ${independent ? "Yes" : "No (uses the music folder)"}\n'
                    'Backed-up local images: ${LocalArtwork.instance.savedArtworkCount}\n\n'
                    'Select a permanent folder such as Documents to protect artwork if a removable music drive is lost.')),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Close')),
                ],
              ),
            );
          }),
      _section('Local music & artwork'),
      _action('Choose artwork folder and scan',
          'Index local album covers, artist fanart and clearlogos',
          'Choose folder', () async {
            try {
              final selected = await LocalArtwork.instance.chooseFolder();
              if (!context.mounted || !selected) return;
              await showLocalArtworkScan(context);
              if (context.mounted) s.update(() {}, persist: false);
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Folder selection failed: $e')));
            }
          }),
      _action('Rescan local artwork',
          'Refresh the index after adding or changing artwork files',
          'Rescan', () async {
            await showLocalArtworkScan(context);
            if (context.mounted) s.update(() {}, persist: false);
          }),
      if (_showDiagnostics) _action('Verify saved VYBE Cache artwork',
          'Check current artist fanart and clearlogo without any download',
          'Check cache', () async {
            final artist = model.artist.trim();
            String report;
            if (artist.isEmpty) {
              report = 'Play a song first to select an artist.';
            } else {
              final started = Stopwatch()..start();
              final fanart = await PortableMediaCache.get('fanart', artist);
              final fanartResult = PortableMediaCache.lastReadStatus;
              final clearlogo = await PortableMediaCache.get('clearlogo', artist);
              final clearlogoResult = PortableMediaCache.lastReadStatus;
              report = 'Artist: $artist\n\n'
                  'Fanart: ${fanart == null ? "NOT FOUND" : "FOUND (${fanart.length} bytes)"}\n'
                  '$fanartResult\n\n'
                  'Clearlogo: ${clearlogo == null ? "NOT FOUND" : "FOUND (${clearlogo.length} bytes)"}\n'
                  '$clearlogoResult\n\n'
                  'Last portable cache write:\n'
                  '${PortableMediaCache.lastWriteStatus}\n\n'
                  'Cache-only check completed in ${started.elapsedMilliseconds} ms.\n'
                  'No online artwork lookup was made by this check.';
            }
            if (!context.mounted) return;
            await showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('VYBE Cache verification'),
                content: SingleChildScrollView(
                    child: SelectableText(report)),
                actions: [
                  TextButton(
                    onPressed: () => Clipboard.setData(
                        ClipboardData(text: report)),
                    child: const Text('Copy'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          }),
      if (_showDiagnostics) ...[
      _action('Diagnose local fanart',
          'Check matching images and whether this theme will display them',
          'Test fanart', () async {
            final artist = model.artist.trim();
            String report;
            if (artist.isEmpty) {
              report = 'Play a song with an artist name, then run this check.';
            } else {
              try {
                final gallery = await LocalArtwork.instance.fanartGallery(artist);
                final isFanartTheme = s.theme == AppSettings.tCinematic ||
                    s.theme == AppSettings.tEditorial;
                final enabled = isFanartTheme
                    ? !s.fanartOverride
                    : s.backgroundSource == 6 ||
                        (s.backgroundSource == 0 && s.fanartMode == 1);
                report = 'Artist: $artist\n'
                    'Indexed images: ${LocalArtwork.instance.count}\n'
                    'Readable matching fanart: ${gallery.length}\n'
                    'Current theme uses fanart: ${enabled ? "yes" : "no"}\n'
                    'Scan status: ${LocalArtwork.instance.status}\n\n'
                    'Expected filenames: artistnamefanart.jpg, '
                    'artistnamefanart2.jpg, or Artist/fanart.jpg. '
                    'Select the parent music folder and rescan after adding files.';
              } catch (error) {
                report = 'Local fanart lookup failed for $artist: $error';
              }
            }
            if (!context.mounted) return;
            await showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('Local fanart diagnostics'),
                content: SingleChildScrollView(child: SelectableText(report)),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          }),
      if (_showDiagnostics) ...[
      ],
      _section('Auto-launch diagnostics'),
      _action('Inspect auto-launch events',
          'Playback and track-change events, launch attempts, and suppression reasons',
          'Show Launch Log', () async {
            String report;
            try {
              report = await const MethodChannel('nowplaying/control')
                  .invokeMethod<String>('launchDiagnostics') ?? 'No events yet.';
            } catch (e) {
              report = 'Unable to read launch log: $e';
            }
            if (!context.mounted) return;
            showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('Auto-launch diagnostics'),
                content: SizedBox(
                  width: double.maxFinite,
                  child: SingleChildScrollView(child: SelectableText(report)),
                ),
                actions: [
                  TextButton(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: report));
                    },
                    child: const Text('Copy Log'),
                  ),
                  TextButton(
                    onPressed: () async {
                      await const MethodChannel('nowplaying/control')
                          .invokeMethod<void>('clearLaunchDiagnostics');
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                    },
                    child: const Text('Clear Log'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          }),
      if (_showDiagnostics) ...[
      ],
      if (_showDiagnostics) ...[
      _section('Artwork diagnostics'),
      _action('Mark as Placeholder',
          'Remember the current music player image and reject identical images in future sessions',
          'Mark Placeholder', () async {
            final marked = await model.markCurrentSessionArtAsPlaceholder();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(marked
                  ? 'Placeholder remembered. Searching for real album artwork.'
                  : 'No music player artwork available to mark.')));
          }),
      _action('Copy artwork diagnostics',
          'Track, media-session artwork, cache/online lookup and failure details',
          'Copy Diagnostics', () async {
            await Clipboard.setData(ClipboardData(text: model.artworkDiagnostics));
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Artwork diagnostics copied')));
          }),
      Text(model.artworkDiagnostics,
          style: const TextStyle(fontSize: 13, color: Colors.white70)),
      if (_showDiagnostics) ...[
      ],
      _section('Fanart diagnostics'),
      _action('Copy fanart diagnostics',
          'Timing of cache, MusicBrainz, Fanart.tv and image downloads',
          'Copy Fanart Diagnostics', () async {
            await Clipboard.setData(
              ClipboardData(text: ArtistFanartCache.artworkDiagnostics));
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Fanart diagnostics copied')));
          }),
      Text(ArtistFanartCache.artworkDiagnostics,
          style: const TextStyle(fontSize: 13, color: Colors.white70)),
      ],
      ],
      _section('Offline media cache'),
      _action('Clear cached artwork and lyrics',
          'Delete downloaded artwork and synced lyrics stored on this device',
          'Clear Cache', () async { await MediaCache.clear(); }),
      _section('Screen care'),
      _choices(
        'Night mode',
        const ['Off', 'Scheduled', 'Always on'],
        s.night,
        (i) => s.update(() => s.night = i),
      ),
      if (s.night == 1) ...[
        _action('Night mode starts',
            AppSettings.formatClockMinutes(s.nightStartMinutes),
            'Set start', () async {
              final selected = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(
                    hour: s.nightStartMinutes ~/ 60,
                    minute: s.nightStartMinutes % 60),
              );
              if (selected != null) {
                s.update(() => s.nightStartMinutes =
                    selected.hour * 60 + selected.minute);
              }
            }),
        _action('Night mode ends',
            AppSettings.formatClockMinutes(s.nightEndMinutes),
            'Set end', () async {
              final selected = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(
                    hour: s.nightEndMinutes ~/ 60,
                    minute: s.nightEndMinutes % 60),
              );
              if (selected != null) {
                s.update(() => s.nightEndMinutes =
                    selected.hour * 60 + selected.minute);
              }
            }),
      ],
      _switch('Burn-in protection',
          'Moves the layout a few pixels over time',
          s.burnIn, (v) => s.update(() => s.burnIn = v)),
      _section('Welcome'),
      _action(
        'Floating toolbar guide',
        'See what each Standard and Drive control does',
        'View Guide',
        () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (ctx) => Scaffold(
            appBar: AppBar(title: const Text('VYBE Controls')),
            body: SafeArea(child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: const ToolbarGuide(),
            )),
          ),
        )),
      ),
      _action(
        'Welcome tour',
        'Replay the explanation of each permission',
        'Replay',
        () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (ctx) => OnboardingScreen(
            settings: settings,
            onDone: () => Navigator.of(ctx).pop(),
          ),
        )),
      ),
    ];
  }

  List<Widget> _visuals(BuildContext context) {
    final s = settings;
    final isFanartTheme = s.theme == AppSettings.tCinematic ||
        s.theme == AppSettings.tEditorial;
    return [
      _section('Artist typography'),
      _choices('Artist font', AppSettings.artistFontNames, s.artistFont,
        (i) => s.update(() {
          s.artistFont = i;
          s.useArtistClearLogo = false;
        })),
      if (onOpenRiotEditor != null && s.artistFont == 0) ...[
        _section('VYBE Riot typography'),
        _action('Riot Spacing Editor',
          'Adjust uppercase letters, numbers, punctuation and symbols. '
          'Tune pair spacing and each character\'s horizontal/vertical '
          'placement. Original font and artwork stay unchanged.',
          'Open editor', onOpenRiotEditor!),
      ],
      _section('Artist Logo FX'),
      const Text('GPU surface materials for the generated artist name. '
          'These effects do not alter downloaded clearlogos or the selected font. '
          'Each visual theme remembers its own font and finish.'),
      _choices('Artist wordmark material',
        s.artistFont == 0 ? AppSettings.artistLogoFxNames :
            ['Original', ...AppSettings.artistLogoFxNames.skip(1)], s.artistLogoFx,
        (i) => s.update(() {
          s.artistLogoFx = i;
          if (i > 0) s.useArtistClearLogo = false;
        })),
      if (s.artistLogoFx > 0) ...[
        _slider('Relief / emboss depth',
          '${(s.artistLogoDepth * 100).round()}%',
          s.artistLogoDepth, 0, 1,
          (v) => s.update(() => s.artistLogoDepth = v, persist: false),
          s.save),
        _slider('Colored edge lighting',
          '${(s.artistLogoEdge * 100).round()}%',
          s.artistLogoEdge, 0, 1,
          (v) => s.update(() => s.artistLogoEdge = v, persist: false),
          s.save),
        _slider('Album color intensity',
          '${(s.artistLogoColor * 100).round()}%',
          s.artistLogoColor, 0, 1,
          (v) => s.update(() => s.artistLogoColor = v, persist: false),
          s.save),
        _slider('Moving reflections',
          s.artistLogoMotion == 0 ? 'Off' :
              '${s.artistLogoMotion.toStringAsFixed(2)}x',
          s.artistLogoMotion, 0, 2,
          (v) => s.update(() => s.artistLogoMotion = v, persist: false),
          s.save),
        _switch('Bass-reactive logo lighting',
          'Modulate subtle highlights with real FFT bass transients',
          s.artistLogoBeat, (v) => s.update(() => s.artistLogoBeat = v)),
      ],
      const Text('Selecting a material hides downloaded clearlogos for '
          'testing. You can re-enable Clearlogo from Quick Customize.'),
      _section('Backgrounds & visual effects'),
      const Text('Choose a theme in the Theme Library on the playback controls. Use Customize for the most common adjustments; these advanced visual settings remain available here.'),
      // Animation colors and speed are adjusted from floating Customize.
      // Live source, tone and motion-speed controls are in Quick Customize.
      // Clearlogo visibility and size now live in Quick Customize.
      _section('Artist fanart slideshow'),
      const Text('Randomly cycle through available artist images. Applies to every theme using artist fanart and to fanart sent over VYBE Connect.'),
        _choices('Change artist image every',
          const ['5 sec', '10 sec', '15 sec', '30 sec', '60 sec', '2 min', '5 min'],
          const [5, 10, 15, 30, 60, 120, 300].indexOf(s.fanartCycleSeconds).clamp(0, 6),
          (i) => s.update(() => s.fanartCycleSeconds = const [5, 10, 15, 30, 60, 120, 300][i])),
      if (isFanartTheme) ...[
        _section('Fanart backgrounds'),
        const Text('Bigfan and Muzine display artist fanart whenever it is '
            'available. Select what to show when it is unavailable.'),
        _choices('If fanart is unavailable',
          const ['Album Art', 'Animated Background'],
          s.fanartFallbackSource,
          (i) => s.update(() => s.fanartFallbackSource = i)),
        // Source override is now the Fanart/Album/Animated choice in Customize.
        const Text('If Album Art is selected but no usable cover exists, '
            'the VYBE artwork placeholder is used.'),
        // Fanart blur and contrast are available on the playback screen.
      ],
      _section('Visualizer'),
      // The VYBE/album color switch is in Quick Customize.
      _switch('Show visualizer', 'Turn the bars and ring off completely',
        s.visualizer, (v) => s.update(() => s.visualizer = v)),
      const Text('Waveform type and number of bars are in floating Customize.'),
      _section('Visual effects'),
      _action('FX Library',
        'Configure each effect: blend mode, intensity, size and opacity',
        'Open library', () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => FxLibraryScreen(settings: settings)))),
      _switch('VHS vaporwave colors',
        'Use pink and cyan instead of colors from album artwork',
        s.vhsVaporwave, (v) => s.update(() => s.vhsVaporwave = v)),
      _section('Clock'),
      _switch('Show clock with playback controls',
        'Only visible while the popup controls are open; no theme clock',
        s.showClock, (v) => s.update(() => s.showClock = v)),
      if (s.showClock)
        _switch('24-hour time', 'Off uses 12-hour time with AM/PM',
          s.clock24h, (v) => s.update(() => s.clock24h = v)),
      _section('Performance'),
      _choices('FX quality',
        const ['Auto', 'Performance', 'Maximum'],
        s.fxPerformanceMode,
        (i) => s.update(() {
          s.fxPerformanceMode = i;
          s.performance = false;
          if (i == 0) s.autoFxQuality = true;
        })),
      _switch('Legacy performance override',
        'Apply the conservative FX budget without stopping animations',
        s.performance, (v) => s.update(() => s.performance = v)),
    ];
  }

  List<Widget> _launch(BuildContext context) {
    final s = settings;
    return [
      _section('When VYBE opens by itself'),
      _switch('Open when the unit starts',
          'Some units have their own auto-start manager that must also allow this app',
          s.bootStart, (v) => s.setLaunchOrContentChoice('bootStart', v)),
      _switch('Open when music starts',
          'Opens VYBE whenever you start or change a song. It does not open when a song simply ends and the next one plays on its own',
          s.musicStart, (v) => s.setLaunchOrContentChoice('musicStart', v)),
      const _BatteryOptimizationPanel(),
      _choices(
        'After music has been paused, play opens VYBE again after',
        const ['Any pause', '15 seconds', '30 seconds', '1 minute'],
        const [0, 15, 30, 60].indexOf(s.graceSec).clamp(0, 3).toInt(),
        (i) => s.update(() => s.graceSec = const [0, 15, 30, 60][i]),
      ),
      _switch("Don't open while navigation is guiding",
          'Looks for the navigation notification, so VYBE never covers your map. Tapping a song yourself still counts, but the map wins while guiding',
          s.avoidNav, (v) => s.update(() => s.avoidNav = v)),
      _section('Which apps may open VYBE'),
      _switch('Also open for video apps',
          'Off by default: only music players open VYBE',
          s.allowVideo, (v) => s.update(() => s.allowVideo = v)),
      _switch('Also open for navigation audio',
          'Off by default: voice prompts from a map never open VYBE',
          s.allowNavAudio, (v) => s.update(() => s.allowNavAudio = v)),
      _action(
        'Players that may open VYBE',
        'Every player VYBE has seen, with a switch for each',
        'Manage',
        () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => const PlayersScreen(),
        )),
      ),
    ];
  }

  List<Widget> _navigation(BuildContext context) {
    final s = settings;
    return [
      _section('Drive: VYBE over your map'),
      const Padding(
        padding: EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Text(
          'Choosing the Drive theme opens your navigation app and puts the '
          'fully themed VYBE screen in front of it, with a window in the '
          'middle where the live map shows. Tap the screen for controls: the '
          'map button hides VYBE so you can use the map, and the X goes back '
          'to normal VYBE.',
          style: TextStyle(fontSize: 15, color: Colors.white60, height: 1.4),
        ),
      ),
      _action(
        'Navigation app',
        s.navLabel.isEmpty
            ? 'Automatic: the first known navigation app found'
            : s.navLabel,
        'Choose',
        () => _pickNavApp(context),
      ),
      _section('Drive artwork & layout'),
      _slider(
        'Map area width',
        '${(s.driveCardWidth * 100).round()}%',
        s.driveCardWidth,
        0.35,
        0.65,
        (v) => s.update(() => s.driveCardWidth = v, persist: false),
        s.save,
      ),
      _slider(
        'Visualizer height',
        '${(s.driveBarsH * 100).round()}%',
        s.driveBarsH,
        0.08,
        0.26,
        (v) => s.update(() => s.driveBarsH = v, persist: false),
        s.save,
      ),
      _section('Drive behavior & controls'),
      _switch('Return to VYBE button',
          'A labeled Return to VYBE edge tab over the map while VYBE is hidden. Tap to return; drag to move. Requires display-over-other-apps permission',
          s.driveBubble, (v) => s.update(() => s.driveBubble = v)),
      _switch('Close Drive when guidance ends',
          'Removes the overlay shortly after your navigation app stops guiding',
          s.driveAutoClose, (v) => s.update(() => s.driveAutoClose = v)),
      _action(
        'Stop Drive',
        'Removes the overlay now. You can also tap the X on it',
        'Stop',
        () => Native.stopDrive(),
      ),
    ];
  }

  List<Widget> _permissions(BuildContext context) => [
        _section('Permissions and privacy'),
        const _PermissionsPanel(),
      ];

  /// A toggle with its own strength slider underneath while it is on.
  Widget _fx(String title, String sub, bool on, void Function(bool) setOn,
      double k, void Function(double) setK) {
    final s = settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _switch(title, sub, on, (v) => s.update(() => setOn(v))),
        if (on)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 8, 6),
            child: Row(
              children: [
                const Text('Intensity',
                    style: TextStyle(fontSize: 16, color: Colors.white60)),
                Expanded(
                  child: Slider(
                    value: k.clamp(0.0, 1.0).toDouble(),
                    activeColor: _cyan,
                    onChanged: (v) => s.update(() => setK(v), persist: false),
                    onChangeEnd: (_) => s.save(),
                  ),
                ),
                SizedBox(
                  width: 52,
                  child: Text('${(k * 100).round()}%',
                      textAlign: TextAlign.end,
                      style:
                          const TextStyle(fontSize: 16, color: Colors.white70)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _action(
          String title, String sub, String button, VoidCallback onPressed) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
        child: Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 20)),
                  const SizedBox(height: 2),
                  Text(sub,
                      style: const TextStyle(
                          fontSize: 15, color: Colors.white60)),
                ],
              ),
            ),
            ElevatedButton(
              onPressed: onPressed,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Text(button, style: const TextStyle(fontSize: 16)),
              ),
            ),
          ],
        ),
      );

  Future<void> _pickNavApp(BuildContext context) async {
    final apps = await Native.getInstalledApps();
    if (!context.mounted) return;
    final choice = await showDialog<AppInfo>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Navigation app'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, const AppInfo('', '')),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('Automatic', style: TextStyle(fontSize: 20)),
            ),
          ),
          for (final a in apps)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, a),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(a.label, style: const TextStyle(fontSize: 20)),
              ),
            ),
        ],
      ),
    );
    if (choice == null) return;
    settings.update(() {
      settings.navPkg = choice.pkg;
      settings.navLabel = choice.label;
    });
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 28, 8, 6),
        child: Text(
          t.toUpperCase(),
          style: const TextStyle(fontSize: 14, letterSpacing: 2, color: _cyan),
        ),
      );

  Widget _switch(String title, String sub, bool value, ValueChanged<bool> on) =>
      SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        title: Text(title, style: const TextStyle(fontSize: 20)),
        subtitle: Text(sub,
            style: const TextStyle(fontSize: 15, color: Colors.white60)),
        value: value,
        onChanged: on,
      );

  Widget _slider(String title, String label, double value, double min,
          double max, ValueChanged<double> onChanged, VoidCallback onEnd) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(title, style: const TextStyle(fontSize: 20)),
                Text(label,
                    style:
                        const TextStyle(fontSize: 18, color: Colors.white70)),
              ],
            ),
            Slider(
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              activeColor: _cyan,
              onChanged: onChanged,
              onChangeEnd: (_) => onEnd(),
            ),
          ],
        ),
      );

  /// Compact, scroll-friendly selector. Preserves the exact stored integer values.
  Widget _choices(String title, List<String> labels, int selected,
      ValueChanged<int> onSelect) {
    if (labels.isEmpty) return const SizedBox.shrink();
    final current = selected.clamp(0, labels.length - 1).toInt();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 20)),
          const SizedBox(height: 8),
          DropdownButtonFormField<int>(
            key: ValueKey('selector_$title'),
            value: current,
            isExpanded: true,
            dropdownColor: const Color(0xFF2B0A5E),
            style: const TextStyle(fontSize: 18, color: Colors.white),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: const Color(0xFF15101F),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
            items: [for (var i = 0; i < labels.length; i++)
              DropdownMenuItem<int>(value: i, child: Text(labels[i],
                overflow: TextOverflow.ellipsis))],
            onChanged: (i) { if (i != null && i != current) onSelect(i); },
          ),
        ],
      ),
    );
  }

}

/// Show actual Android exemption state, not a locally saved switch.
class _BatteryOptimizationPanel extends StatefulWidget {
  const _BatteryOptimizationPanel();

  @override
  State<_BatteryOptimizationPanel> createState() => _BatteryOptimizationPanelState();
}

class _BatteryOptimizationPanelState extends State<_BatteryOptimizationPanel>
    with WidgetsBindingObserver {
  bool? _exempt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final permissions = await Native.permissionStatus();
    if (mounted) setState(() => _exempt = permissions['batteryExempt']);
  }

  @override
  Widget build(BuildContext context) {
    final exempt = _exempt == true;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(exempt ? Icons.check_circle : Icons.battery_alert,
            color: exempt ? Colors.greenAccent : Colors.orangeAccent),
          const SizedBox(width: 12),
          Expanded(child: Text(exempt ? 'Battery optimization disabled'
              : _exempt == false ? 'Battery optimization enabled'
              : 'Battery optimization status unavailable',
              style: const TextStyle(fontSize: 20))),
        ]),
        const SizedBox(height: 6),
        const Text('Recommended for music auto-launch and persistent Connect. '
            'Android may restrict background operation when VYBE is optimized. '
            'Exemption may increase battery use.',
            style: TextStyle(color: Colors.white70, fontSize: 15)),
        if (!exempt)
          Padding(padding: const EdgeInsets.only(top: 8),
            child: FilledButton.icon(
              icon: const Icon(Icons.battery_charging_full),
              label: const Text('Disable battery optimization'),
              onPressed: () async {
                final opened = await Native.requestBatteryExemption();
                if (!mounted) return;
                if (!opened) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Open Android Settings > Apps > VYBE > Battery and allow unrestricted background use.')));
                }
                await _refresh();
              },
            )),
      ]),
    );
  }
}

/// Live status of each permission, with a button to change it.
class _PermissionsPanel extends StatefulWidget {
  const _PermissionsPanel();

  @override
  State<_PermissionsPanel> createState() => _PermissionsPanelState();
}

class _PermissionsPanelState extends State<_PermissionsPanel>
    with WidgetsBindingObserver {
  Map<String, bool> _p = const {
    'notification': false,
    'audio': false,
    'overlay': false,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final r = await Native.permissionStatus();
    if (mounted) setState(() => _p = r);
  }

  Widget _row(String title, String why, bool on, String button,
      Future<void> Function() act) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(on ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: on ? Colors.greenAccent : Colors.white38),
              const SizedBox(width: 12),
              Expanded(
                child: Text(title, style: const TextStyle(fontSize: 20)),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(36, 4, 0, 0),
            child: Text(why,
                style: const TextStyle(fontSize: 15, color: Colors.white60)),
          ),
          if (!on)
            Padding(
              padding: const EdgeInsets.fromLTRB(36, 8, 0, 0),
              child: ElevatedButton(
                onPressed: () async {
                  await act();
                  _refresh();
                },
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  child: Text(button, style: const TextStyle(fontSize: 16)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _row(
          'Notification access',
          'Reads the title, artist, album and cover of what is playing. In '
              'Drive mode it also reads the text of your navigation '
              'notification to show turn-by-turn directions. Required.',
          _p['notification'] == true,
          'Open settings',
          Native.openAccessSettings,
        ),
        _row(
          'Audio access',
          'Only for the live visualizer. VYBE does not use the microphone or '
              'record anything.',
          _p['audio'] == true,
          'Allow',
          () async {
            await Native.requestAudio();
          },
        ),
        _row(
          'Display over other apps',
          'Lets VYBE open itself when you start music, and draw the Drive '
              'panels and the small "return to VYBE" button over your map. '
              'Nothing is drawn over other apps unless you start Drive.',
          _p['overlay'] == true,
          'Open settings',
          Native.openOverlaySettings,
        ),
        const _BatteryOptimizationPanel(),
        const Padding(
          padding: EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Text(
            'The internet is used only if album art search or lyrics are on, '
            'and sends just the song title and artist. Everything else stays '
            'on this device.',
            style: TextStyle(fontSize: 15, color: Colors.white54, height: 1.4),
          ),
        ),
      ],
    );
  }
}

/// Which players may open VYBE: Auto follows the rules, or force it.
class PlayersScreen extends StatefulWidget {
  const PlayersScreen({super.key});

  @override
  State<PlayersScreen> createState() => _PlayersScreenState();
}

class _PlayersScreenState extends State<PlayersScreen> {
  List<PlayerInfo>? _players;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Native.getPlayers();
    if (mounted) setState(() => _players = r);
  }

  Future<void> _set(PlayerInfo p, String mode) async {
    await Native.setPlayerOverride(p.pkg, mode);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _players;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0B0F),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 12, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Players that may open VYBE',
                        style:
                            TextStyle(fontSize: 26, fontWeight: FontWeight.w300)),
                  ),
                  IconButton(
                    iconSize: 38,
                    padding: const EdgeInsets.all(12),
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: list == null
                      ? const Center(child: CircularProgressIndicator())
                      : list.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.all(32),
                              child: Text(
                                'No players seen yet. Start music in a player '
                                'app and it will appear here.',
                                style: TextStyle(
                                    fontSize: 19, color: Colors.white70),
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                              children: [
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(8, 4, 8, 8),
                                  child: Text(
                                    'Auto lets music players open VYBE and keeps '
                                    'video and navigation apps out. Allow or '
                                    'Block overrides that for one app.',
                                    style: TextStyle(
                                        fontSize: 15, color: Colors.white60),
                                  ),
                                ),
                                for (final p in list) _playerRow(p),
                              ],
                            ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _playerRow(PlayerInfo p) {
    const modes = ['auto', 'allow', 'block'];
    const names = ['Auto', 'Allow', 'Block'];
    final sel = modes.indexOf(p.override).clamp(0, 2).toInt();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.label, style: const TextStyle(fontSize: 20)),
          const SizedBox(height: 2),
          Text(
            p.kindLabel + (p.allowed ? ' · can open VYBE' : ' · will not open VYBE'),
            style: TextStyle(
                fontSize: 15,
                color: p.allowed ? Colors.greenAccent : Colors.white54),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            children: List<Widget>.generate(
              3,
              (i) => ChoiceChip(
                label: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Text(names[i], style: const TextStyle(fontSize: 17)),
                ),
                selected: i == sel,
                onSelected: (_) => _set(p, modes[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
