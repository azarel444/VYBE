import 'dart:async';

import 'package:flutter/material.dart';

import 'settings.dart';
import 'genre_fanart.dart';
import 'now_playing_model.dart';

/// Opens only from the floating Customize button. The host bottom-sheet route
/// supplies the upward entrance/exit animation; no persistent pull handle.
class QuickCustomizeSheet extends StatefulWidget {
  final AppSettings settings;
  final NowPlayingModel? model;
  final Color accent;
  final bool headUnit;
  final VoidCallback onOpenFx;
  final VoidCallback onOpenRiotEditor;

  const QuickCustomizeSheet({
    super.key,
    required this.settings,
    this.model,
    required this.accent,
    this.headUnit = false,
    required this.onOpenFx,
    required this.onOpenRiotEditor,
  });

  @override
  State<QuickCustomizeSheet> createState() => _QuickCustomizeSheetState();
}

class _QuickCustomizeSheetState extends State<QuickCustomizeSheet> {
  AppSettings get s => widget.settings;
  Timer? _genreStatusClock;
  // Some album palettes are almost black; keep slider tracks and selected
  // chips visible without abandoning the artwork-derived accent.
  Color get _controlAccent =>
      Color.lerp(widget.accent, Colors.white, .52)!;

  // Coverflow uses the cinematic fanart/album background renderer too.
  // Otherwise Customize edits bgContrast while the renderer reads
  // cinematicContrast, and its contrast/blur sliders appear broken.
  bool get _fanartTheme =>
      s.theme == AppSettings.tCinematic ||
      s.theme == AppSettings.tEditorial ||
      s.theme == AppSettings.tCoverflow ||
      s.theme == AppSettings.tMusicVideo;

  int get _backgroundChoice {
    if (_fanartTheme) {
      if (!s.fanartOverride) return s.fanartGenreMix ? 3 : 0;
      return s.fanartFallbackSource == 1 ? 2 : 1;
    }
    return s.backgroundSource == 6 || (s.backgroundSource == 0 && s.fanartMode == 1)
        ? (s.fanartGenreMix ? 3 : 0) : s.backgroundSource == 0 ? 1 : 2;
  }

  bool get _usingFanart => _backgroundChoice == 0 || _backgroundChoice == 3;

  @override
  void initState() {
    super.initState();
    s.addListener(_refresh);
    _genreStatusClock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && s.musicSyncMode != 0) {
        setState(() {});
        return;
      }
      if (mounted && _usingFanart && s.genreFanartSelection == 0 &&
          (widget.model?.genreLookupStatus.contains('Auto retry') ?? false)) setState(() {});
    });
  }

  @override
  void dispose() {
    _genreStatusClock?.cancel();
    s.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _chooseBackground(int choice) {
    s.update(() {
      final fan = choice == 0 || choice == 3;
      s.fanartGenreMix = choice == 3;
      if (_fanartTheme) {
        s.fanartOverride = !fan;
        // Selecting Fanart defaults to album fallback. Set animated fallback explicitly below.
        s.fanartFallbackSource = fan ? 0 : choice == 2 ? 1 : 0;
      } else {
        s.backgroundSource = fan ? 6 : choice == 1 ? 0 : 1;
        s.fanartMode = fan ? 1 : 0;
        if (fan) s.fanartFallbackSource = 0;
      }
    });
  }

  Widget _compactSlider(String label, double value, double min, double max,
      String valueLabel, ValueChanged<double> change) {
    return SizedBox(
      height: widget.headUnit ? 58 : 47,
      child: Row(children: [
        SizedBox(width: 110, child: Text(label, maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: Colors.white))),
        Expanded(child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: RoundSliderThumbShape(enabledThumbRadius: widget.headUnit ? 11 : 7),
            overlayShape: RoundSliderOverlayShape(overlayRadius: widget.headUnit ? 22 : 13),
          ),
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            activeColor: _controlAccent,
            inactiveColor: Colors.white24,
            onChanged: (v) => s.update(() => change(v), persist: false),
            onChangeEnd: (_) => s.save(),
          ),
        )),
        SizedBox(width: 43, child: Text(valueLabel, textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12, color: Colors.white70))),
      ]),
    );
  }

  /// The scene picker appears only while Animated is selected and uses
  /// stable scene IDs stored as part of each theme's appearance profile.
  Widget _animatedSceneDropdown() {
    final current = AppSettings.premiumSceneIds.contains(s.cinematicPalette)
        ? s.cinematicPalette : AppSettings.premiumSceneIds[1];
    return Padding(
      padding: const EdgeInsets.only(top: 5, bottom: 3),
      child: Row(children: [
        const SizedBox(width: 110, child: Text('Scene',
            style: TextStyle(color: Colors.white, fontSize: 13))),
        Expanded(child: Container(
          height: widget.headUnit ? 58 : 43,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0xB5242832),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: Colors.white30, width: .8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: current,
              isExpanded: true,
              isDense: !widget.headUnit,
              itemHeight: widget.headUnit ? 58 : 48,
              dropdownColor: const Color(0xFF242833),
              style: const TextStyle(color: Colors.white, fontSize: 14),
              icon: const Icon(Icons.keyboard_arrow_down_rounded,
                  color: Colors.white70),
              items: [
                for (var i = 0; i < AppSettings.premiumSceneIds.length; i++)
                  DropdownMenuItem<int>(
                    value: AppSettings.premiumSceneIds[i],
                    child: Text(AppSettings.premiumSceneNames[i],
                        overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (scene) {
                if (scene != null) {
                  s.update(() => s.cinematicPalette = scene);
                }
              },
            ),
          ),
        )),
      ]),
    );
  }

  Widget _sourceChip(int index, String label) {
    final selected = _backgroundChoice == index;
    return ChoiceChip(
      label: Text(label, style: TextStyle(
          fontSize: 13, color: selected ? Colors.black : Colors.white)),
      selected: selected,
      materialTapTargetSize: widget.headUnit ? MaterialTapTargetSize.padded : MaterialTapTargetSize.shrinkWrap,
      padding: widget.headUnit ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8) : null,
      showCheckmark: false,
      selectedColor: _controlAccent,
      backgroundColor: const Color(0xFF242833),
      side: const BorderSide(color: Colors.white24),
      visualDensity: widget.headUnit ? VisualDensity.standard : VisualDensity.compact,
      onSelected: (_) => _chooseBackground(index),
    );
  }

  Widget _optionRow(String label, List<String> labels, int value, ValueChanged<int> onChange) {
    return Padding(padding: EdgeInsets.symmetric(vertical: widget.headUnit ? 6 : 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 5),
        Wrap(spacing: widget.headUnit ? 12 : 6, runSpacing: widget.headUnit ? 8 : 3,
          children: [for (var i=0; i<labels.length; i++)
            ChoiceChip(label: Text(labels[i]), selected: value == i,
              selectedColor: _controlAccent, showCheckmark: false,
              labelStyle: TextStyle(color: value == i ? Colors.black : Colors.white),
              padding: widget.headUnit ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10) : null,
              visualDensity: widget.headUnit ? VisualDensity.standard : VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => onChange(i)),
          ]),
      ]));
  }

  Widget _genrePicker() {
    final model = widget.model;
    final families = model?.genreFamilies ?? const <String>[];
    final id = families.isEmpty ? '' : families.first;
    final index = GenreFanart.ids.indexOf(id);
    final phoneManual = model?.linkGenreIsManual == true && index >= 0;
    final selected = phoneManual ? id : s.genreFanartSelection > 0 && s.genreFanartSelection <= GenreFanart.ids.length
        ? GenreFanart.ids[s.genreFanartSelection - 1] : '';
    final parent = GenreFanart.parentOf(selected);
    final parentIndex = GenreFanart.parentIds.indexOf(parent) + 1;
    final status = model?.genreLookupStatus ?? '';
    final canRetry = model != null && !model.isLinkReceiver && index < 0 &&
        (status.startsWith('Lookup failed') || status.startsWith('Wikidata searched:') ||
         status.startsWith('Ambiguous') || status.startsWith('No ') ||
         status.startsWith('Artist identity'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const SizedBox(width: 110, child: Text('Genre', style: TextStyle(fontSize: 13))),
        Expanded(child: DropdownButton<int>(
          value: parentIndex,
          isExpanded: true,
          itemHeight: widget.headUnit ? 58 : 48,
          dropdownColor: const Color(0xFF242833),
          items: [
            const DropdownMenuItem(value: 0, child: Text('Automatic')),
            for (var i = 0; i < GenreFanart.parentIds.length; i++)
              DropdownMenuItem(value: i + 1, child: Text(GenreFanart.label(GenreFanart.parentIds[i]))),
          ],
          onChanged: phoneManual ? null : (i) {
            if (i != null) s.update(() => s.genreFanartSelection = i);
          },
        )),
      ]),
      if (parent == 'electronic') Row(children: [
        const SizedBox(width: 110, child: Text('Electronic style', style: TextStyle(fontSize: 13))),
        Expanded(child: DropdownButton<String>(
          value: selected,
          isExpanded: true,
          itemHeight: widget.headUnit ? 58 : 48,
          dropdownColor: const Color(0xFF242833),
          items: [
            const DropdownMenuItem(value: 'electronic', child: Text('General Electronic')),
            for (final id in GenreFanart.electronicIds)
              DropdownMenuItem(value: id, child: Text(GenreFanart.label(id))),
          ],
          onChanged: phoneManual ? null : (value) {
            if (value != null) s.update(() => s.genreFanartSelection = GenreFanart.ids.indexOf(value) + 1);
          },
        )),
      ]),
      if (phoneManual)
        const Text('Selected on the connected phone. Change it there, or set the phone to Automatic.',
          style: TextStyle(fontSize: 12, color: Colors.white60))
      else if (s.genreFanartSelection == 0 && model != null)
        Row(children: [
          Expanded(child: Text(index < 0 ? 'Genre: ' + status :
            'Detected genres: ' + families.map(GenreFanart.label).join(' • ') + ' • ' + status,
            style: const TextStyle(fontSize: 12, color: Colors.white60))),
          if (canRetry) TextButton(
            onPressed: () { model.resolveGenre(force: true); },
            child: const Text('Retry')),
        ]),
    ]);
  }

  Widget _genreControls() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!s.fanartGenreMix)
        _optionRow('Genre fanart', const ['Off', 'Fallback', 'Prefer genre'],
          s.genreFanartMode, (i) => s.update(() => s.genreFanartMode = i)),
      if (s.fanartGenreMix)
        const Text('Alternates artist and genre artwork using the fanart rotation interval.',
          style: TextStyle(fontSize: 12, color: Colors.white60)),
      if (s.fanartGenreMix || s.genreFanartMode != 0) ...[
        if (widget.model == null)
          _genrePicker()
        else
          AnimatedBuilder(animation: widget.model!, builder: (context, _) => _genrePicker()),
        if (s.genreFanartSelection == 0) ...[
          if (widget.model?.isLinkReceiver == true && widget.model?.linkGenreAllAssociated != null)
            const Text('Automatic genre rotation follows the connected phone.',
              style: TextStyle(fontSize: 12, color: Colors.white60))
          else
            _optionRow('Genre artwork rotation', const ['All associated genres', 'Primary genre only'],
              s.genreAllAssociated ? 0 : 1,
              (i) => s.update(() { s.genreAllAssociated = i == 0; if (i == 0) s.genreFanartRotate = true; })),
        ],
        if (GenreFanart.ids.any((id) => GenreFanart.count(id) > 1))
          SwitchListTile(contentPadding: EdgeInsets.zero,
            title: const Text('Rotate genre artwork'),
            value: s.genreFanartRotate,
            onChanged: (v) => s.update(() => s.genreFanartRotate = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero,
          title: const Text('Match album colors'),
          subtitle: const Text('Tint genre artwork only'),
          value: s.genreMatchAlbumColors,
          onChanged: (v) => s.update(() => s.genreMatchAlbumColors = v)),
        if (s.genreMatchAlbumColors)
          _compactSlider('Color match', s.genreMatchIntensity, 0, 1,
            '${(s.genreMatchIntensity * 100).round()}%',
            (v) => s.genreMatchIntensity = v),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final fanartPhotoControls = _fanartTheme || _usingFanart;
    final blur = _usingFanart
        ? (s.bgBlur - 6).clamp(0.0, 12.0).toDouble()
        : s.bgBlur;
    final blurMax = _usingFanart ? 12.0 : 18.0;
    final contrast = _fanartTheme ? s.cinematicContrast : s.bgContrast;

    final sliders = <Widget>[
      _compactSlider('Darkness', s.bgOverlay, 0, 1,
        (s.bgOverlay * 100).round().toString() + '%',
        (v) => s.bgOverlay = v),
      // Album fallback formerly had 6 points of blur permanently added
      // after the slider. Show the real effective value (default 6), and
      // allow exactly zero to render the original sharp cover.
      if (_fanartTheme) ...[
        _compactSlider('Album blur', s.cinematicAlbumBlur, 0, 18,
          s.cinematicAlbumBlur == 0
              ? 'Off' : s.cinematicAlbumBlur.round().toString(),
          (v) => s.cinematicAlbumBlur = v),
        // Fanart retains its separate original, sharp-by-default setting.
        _compactSlider('Fanart blur', s.cinematicBlur, 0, 18,
          s.cinematicBlur == 0
              ? 'Off' : s.cinematicBlur.round().toString(),
          (v) => s.cinematicBlur = v),
      ] else
        _compactSlider('Blur', blur, 0, blurMax,
          blur == 0 ? 'Off' : blur.round().toString(),
          (v) => s.bgBlur = _usingFanart ? v + 6 : v),
      _compactSlider('Contrast', contrast, 1, 2,
        (contrast * 100).round().toString() + '%',
        (v) {
          if (_fanartTheme) {
            s.cinematicContrast = v;
          } else {
            s.bgContrast = v;
          }
        }),
      _compactSlider('Logo size', s.artistLogoScale, .5, 2,
        (s.artistLogoScale * 100).round().toString() + '%',
        (v) => s.artistLogoScale = v),
      // MVP keeps its video-specific overlay. Other themes control the
      // same saved VHS effect and strength as the FX library.
      _compactSlider('VHS effect',
        s.theme == AppSettings.tMusicVideo ? s.musicVideoVhs :
            (s.fxVhs ? s.vhsEffects : 0.0), 0, 1,
        s.theme == AppSettings.tMusicVideo
          ? (s.musicVideoVhs == 0 ? 'Off' :
              '${(s.musicVideoVhs * 100).round()}%')
          : (!s.fxVhs || s.vhsEffects == 0 ? 'Off' :
              '${(s.vhsEffects * 100).round()}%'),
        (v) {
          if (s.theme == AppSettings.tMusicVideo) {
            s.musicVideoVhs = v;
          } else {
            s.vhsEffects = v;
            s.fxVhs = v > 0;
          }
        }),
      if (fanartPhotoControls)
        _compactSlider('Fanart dim', s.cinematicDarkness, 0, 1,
          (s.cinematicDarkness * 100).round().toString() + '%',
          (v) => s.cinematicDarkness = v),
      // One motion speed drives both album-art and artist-fanart backgrounds.
      _compactSlider('Artwork speed', s.cinematicAnimationSpeed, 0, 3,
        s.cinematicAnimationSpeed == 0
            ? 'Off' : s.cinematicAnimationSpeed.toStringAsFixed(1) + 'x',
        (v) => s.cinematicAnimationSpeed = v),
      // Shader scenes retain their independent animation clock and speed.
      _compactSlider(s.musicSyncMode == 0 ? 'Animated speed' : 'Base speed', s.templateBackgroundMotion, 0, 1,
        s.templateBackgroundMotion == 0
            ? 'Off' : (s.templateBackgroundMotion * 100).round().toString() + '%',
        (v) => s.templateBackgroundMotion = v),
    ];

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xEB11141D),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: const Color(0x45FFFFFF), width: .7),
          boxShadow: const [
            BoxShadow(
              color: Color(0xB8000000),
              blurRadius: 26, spreadRadius: 2, offset: Offset(0, -9)),
            BoxShadow(
              color: Color(0x77000000),
              blurRadius: 20, offset: Offset(0, 12)),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Same neon gradient as the controls bar, but floating
            // inside a softly rounded translucent card.
            Container(height: 3,
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: [
                  Color(0xFFFF27A8), Color(0xFF995CFF),
                  Color(0xFF05E2F3)]))),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * (widget.headUnit ? .84 : .72)),
              child: Padding(
            padding: EdgeInsets.fromLTRB(widget.headUnit ? 24 : 18, 12, widget.headUnit ? 24 : 18, 10),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(Icons.tune_rounded, color: _controlAccent, size: 22),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Quick Customize',
                      style: TextStyle(fontSize: 19,
                        fontWeight: FontWeight.w700))),
                    IconButton(
                      tooltip: 'Close customization',
                      constraints: widget.headUnit ? const BoxConstraints(minWidth: 60, minHeight: 60) : null,
                      iconSize: widget.headUnit ? 30 : 24,
                      visualDensity: widget.headUnit ? VisualDensity.standard : VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ]),
                  Text('This theme: ' + AppSettings.themeNames[s.theme],
                    style: const TextStyle(
                      color: Colors.white60, fontSize: 12)),
                  const SizedBox(height: 8),
                  Row(children: [
                    const Text('Background', style: TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 13)),
                    const SizedBox(width: 10),
                    Expanded(child: Wrap(alignment: WrapAlignment.end,
                      spacing: 6, runSpacing: 0, children: [
                        _sourceChip(0, 'Fanart'),
                        _sourceChip(3, 'Fanart + Genre'),
                        _sourceChip(1, 'Album'),
                        _sourceChip(2, 'Animated'),
                      ])),
                  ]),
                  if (_usingFanart) ...[
                    _genreControls(),
                    _optionRow('If fanart is unavailable', const ['Album Art', 'Animated Background'],
                      s.fanartFallbackSource, (i) => s.update(() => s.fanartFallbackSource = i)),
                  ],
                  if (_backgroundChoice == 2 || (_usingFanart && s.fanartFallbackSource == 1))
                    _animatedSceneDropdown(),
                  _optionRow('Music Sync', const ['Manual', 'BPM Sync', 'Beat Sync'],
                    s.musicSyncMode, (i) => s.update(() => s.musicSyncMode = i)),
                  if (s.musicSyncMode != 0)
                    Text(s.templateBackgroundMotion == 0 ? 'Base speed is zero'
                        : widget.model?.playing != true ? 'Waiting for playback'
                        : widget.model?.musicBpm == null
                            ? 'Using base speed until a steady beat is detected'
                            : '${widget.model?.musicBpm?.round()} BPM  •  ${s.musicSyncMode == 2 ? "Speed and accents" : "Speed only"}',
                      style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  _optionRow('Animation colors', const ['Default', 'Use album colors'],
                    s.animationUseAlbumColors ? 1 : 0,
                    (i) => s.update(() => s.animationUseAlbumColors = i == 1)),
                  const Divider(height: 14, color: Colors.white24),
                  const Text('VISUALIZER', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFFF6BB5))),
                  SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show visualizer'),
                    value: s.visualizer, onChanged: (v) => s.update(() => s.visualizer = v)),
                  if (s.visualizer) ...[
                    if (s.theme == AppSettings.tCinematic || s.theme == AppSettings.tEditorial)
                      _optionRow('Waveform type', const ['Bars', 'Smooth Wave', 'Dot Wave'],
                        s.cinematicWaveStyle, (i) => s.update(() => s.cinematicWaveStyle = i))
                    else
                      _optionRow('Waveform type', const ['Bars', 'Smooth Wave', 'Dot Wave'],
                        s.diagonalWaveStyle, (i) => s.update(() => s.diagonalWaveStyle = i)),
                    if (s.theme == 0)
                      _optionRow('Focused style (current orientation)', const ['Ring', 'Bars'],
                        s.focusedStyleFor(MediaQuery.sizeOf(context).height > MediaQuery.sizeOf(context).width * 1.1),
                        (i) => s.setFocusedStyleFor(MediaQuery.sizeOf(context).height > MediaQuery.sizeOf(context).width * 1.1, i)),
                    _optionRow('Number of bars', AppSettings.barCounts.map((e) => '$e').toList(),
                      AppSettings.barCounts.indexOf(s.barCount),
                      (i) => s.update(() => s.barCount = AppSettings.barCounts[i])),
                  ],
                  const SizedBox(height: 5),
                  LayoutBuilder(builder: (context, bounds) {
                    final twoColumns = bounds.maxWidth >= 570;
                    final cellWidth = twoColumns
                        ? (bounds.maxWidth - 10) / 2
                        : bounds.maxWidth;
                    return Wrap(spacing: 10, runSpacing: 0,
                      children: [
                        for (final slider in sliders)
                          SizedBox(width: cellWidth, child: slider),
                      ],
                    );
                  }),
                  const Divider(height: 14, color: Colors.white24),
                  const Text('ARTIST LOGO FX',
                    style: TextStyle(fontSize: 12,
                      fontWeight: FontWeight.w700, letterSpacing: 1.3,
                      color: Color(0xFFFF6BB5))),
                  Row(children: [
                    const SizedBox(width: 98,
                      child: Text('Artist font', style: TextStyle(fontSize: 13))),
                    Expanded(child: DropdownButton<int>(
                      value: s.artistFont,
                      isExpanded: true,
                      itemHeight: widget.headUnit ? 60 : 48,
                      dropdownColor: const Color(0xFF1B1F2D),
                      items: [
                        for (var i = 0; i < AppSettings.artistFontNames.length; i++)
                          DropdownMenuItem<int>(value: i,
                            child: Text(AppSettings.artistFontNames[i],
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontFamily: AppSettings.artistFontFamilies[i],
                                fontSize: 20))),
                      ],
                      onChanged: (i) {
                        if (i == null) return;
                        s.update(() {
                          s.artistFont = i;
                          s.useArtistClearLogo = false;
                        });
                      },
                    )),
                  ]),
                  Row(children: [
                    const SizedBox(width: 98,
                      child: Text('Logo finish', style: TextStyle(fontSize: 13))),
                    Expanded(child: DropdownButton<int>(
                      value: s.artistLogoFx,
                      isExpanded: true,
                      itemHeight: widget.headUnit ? 60 : 48,
                      dropdownColor: const Color(0xFF1B1F2D),
                      items: [
                        for (var i=0; i<AppSettings.artistLogoFxNames.length; i++)
                          DropdownMenuItem<int>(
                            value: i,
                            child: Text(i == 0 && s.artistFont != 0 ? 'Original' : AppSettings.artistLogoFxNames[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14))),
                      ],
                      onChanged: (i) {
                        if (i == null) return;
                        s.update(() {
                          s.artistLogoFx = i;
                          // Show the synthetic Riot logo rather than the
                          // downloaded clearlogo while comparing treatments.
                          if (i > 0) s.useArtistClearLogo = false;
                        });
                      },
                    )),
                  ]),
                  if (s.artistLogoFx > 0) ...[
                    LayoutBuilder(builder: (context, bounds) {
                      final cell = bounds.maxWidth >= 570
                          ? (bounds.maxWidth - 10) / 2
                          : bounds.maxWidth;
                      return Wrap(spacing: 10, children: [
                        SizedBox(width: cell, child: _compactSlider(
                          'Relief depth', s.artistLogoDepth, 0, 1,
                          '${(s.artistLogoDepth * 100).round()}%',
                          (v) => s.artistLogoDepth = v)),
                        SizedBox(width: cell, child: _compactSlider(
                          'Edge light', s.artistLogoEdge, 0, 1,
                          '${(s.artistLogoEdge * 100).round()}%',
                          (v) => s.artistLogoEdge = v)),
                        SizedBox(width: cell, child: _compactSlider(
                          'Album colors', s.artistLogoColor, 0, 1,
                          '${(s.artistLogoColor * 100).round()}%',
                          (v) => s.artistLogoColor = v)),
                        SizedBox(width: cell, child: _compactSlider(
                          'Light speed', s.artistLogoMotion, 0, 2,
                          s.artistLogoMotion == 0 ? 'Off' :
                              '${s.artistLogoMotion.toStringAsFixed(2)}x',
                          (v) => s.artistLogoMotion = v)),
                      ]);
                    }),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Bass-reactive highlights',
                        style: TextStyle(fontSize: 13)),
                      subtitle: const Text('Uses real audio FFT onsets',
                        style: TextStyle(fontSize: 11)),
                      value: s.artistLogoBeat,
                      onChanged: (v) => s.update(() => s.artistLogoBeat = v),
                    ),
                  ],
                  const Text(
                    'Selecting a font or FX finish turns Clearlogo off so the '
                    'generated artist wordmark is visible. Turn Clearlogo back '
                    'on below to restore downloaded artist logos.',
                    style: TextStyle(color: Colors.white54, fontSize: 11)),
                  const Divider(height: 14, color: Colors.white24),
                  Wrap(spacing: widget.headUnit ? 14 : 10, runSpacing: widget.headUnit ? 10 : 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilterChip(
                        label: const Text('Clearlogo'),
                        selected: s.useArtistClearLogo,
                        onSelected: (v) =>
                            s.update(() => s.useArtistClearLogo = v),
                        visualDensity: widget.headUnit ? VisualDensity.standard : VisualDensity.compact),
                      FilterChip(
                        label: const Text('VYBE palette'),
                        selected: s.useVybePalette,
                        onSelected: (v) =>
                            s.update(() => s.useVybePalette = v),
                        visualDensity: widget.headUnit ? VisualDensity.standard : VisualDensity.compact),
                      OutlinedButton.icon(
                        onPressed: widget.onOpenFx,
                        icon: const Icon(Icons.auto_awesome, size: 17),
                        label: const Text('FX Gallery'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: widget.headUnit ? const Size(64, 56) : null,
                          visualDensity: widget.headUnit ? VisualDensity.standard : VisualDensity.compact,
                        ),
                      ),
                      if (s.artistFont == 0) OutlinedButton.icon(
                        onPressed: widget.onOpenRiotEditor,
                        icon: const Icon(Icons.text_fields, size: 17),
                        label: const Text('Riot Spacing Editor'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: widget.headUnit ? const Size(64, 56) : null,
                          visualDensity: widget.headUnit ? VisualDensity.standard : VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
          ],
        ),
      ),
    ),
  );
  }
}
