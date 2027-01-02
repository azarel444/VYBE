import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:now_playing/album_frame.dart';
import 'package:now_playing/clear_logo_box.dart';
import 'package:now_playing/palette.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final disk = <String, dynamic>{};
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const preferences = MethodChannel('vybe/preferences');
  const control = MethodChannel('nowplaying/control');

  setUp(() {
    disk.clear();
    messenger.setMockMethodCallHandler(preferences, (call) async {
      if (call.method == 'getAll') return Map<String, dynamic>.of(disk);
      if (call.method == 'set') {
        final args = call.arguments as Map;
        disk[args['key'] as String] = args['value'];
        return true;
      }
      throw MissingPluginException(call.method);
    });
    messenger.setMockMethodCallHandler(control, (call) async {
      if (call.method == 'getContentChoices') return <String, dynamic>{};
      return true;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(preferences, null);
    messenger.setMockMethodCallHandler(control, null);
  });

  test('migrates current appearance, isolates named profiles, restores on restart', () async {
    disk.addAll({
      'theme': 10, 'cinematicAnimationSpeed': 2.25,
      'genreFanartSelection': 11, 'focusedPortraitStyle': 1,
      'focusedLandscapeStyle': 0, 'focusedIndependentV2': true,
      'visualizer': false, 'fxPerformanceMode': 1, 'link_enabled': true,
    });
    final s = AppSettings();
    await s.load();
    expect(s.activeUserProfileName, 'Default');
    expect(s.genreAllAssociated, true);
    expect(s.theme, 10);
    expect(s.cinematicAnimationSpeed, 2.25);
    expect(s.genreFanartSelection, 11);
    expect(s.focusedPortraitStyle, 1);
    expect(s.focusedLandscapeStyle, 0);
    expect(s.visualizer, false);
    final original = s.activeUserProfile;

    // Capture settings for another theme in the same profile.
    s.update(() => s.theme = 0);
    s.update(() => s.bgBlur = 13.0);
    await s.save();
    s.update(() => s.theme = 10);
    await s.save();
    await s.createUserProfile('Partner');
    final partner = s.activeUserProfile;
    expect(s.theme, 0);
    expect(s.visualizer, true);
    expect(s.focusedPortraitStyle, 0);
    expect(s.fxPerformanceMode, 1);
    s.update(() {
      s.bgBlur = 2;
      s.focusedLandscapeStyle = 0;
      s.cinematicPalette = 23;
      s.genreAllAssociated = false;
    });
    await s.save();

    await s.selectUserProfile(original);
    expect(s.genreAllAssociated, true);
    expect(s.theme, 10);
    expect(s.genreFanartSelection, 11);
    expect(s.cinematicAnimationSpeed, 2.25);
    expect(s.visualizer, false);
    expect(s.focusedPortraitStyle, 1);
    s.update(() => s.theme = 0);
    expect(s.bgBlur, 13);
    await s.save();

    await s.selectUserProfile(partner);
    expect(s.genreAllAssociated, false);
    expect(s.bgBlur, 2);
    expect(s.cinematicPalette, 23);
    expect(s.focusedLandscapeStyle, 0);
    await s.createUserProfile('Night Drive', copyFrom: original);
    final duplicate = s.activeUserProfile;
    expect(s.bgBlur, 13);
    s.update(() => s.bgBlur = 4);
    await s.save();
    await s.renameUserProfile(duplicate, 'Evening');
    await s.deleteUserProfile(partner);
    expect(s.userProfiles.length, 2);
    expect(disk['link_enabled'], true);
    expect(s.fxPerformanceMode, 1);

    final restored = AppSettings();
    await restored.load();
    expect(restored.activeUserProfile, duplicate);
    expect(restored.activeUserProfileName, 'Evening');
    expect(restored.bgBlur, 4);
    await restored.selectUserProfile(original);
    expect(restored.bgBlur, 13);
    expect(restored.userProfiles.map((p) => p.name), containsAll(['Default', 'Evening']));
    expect(restored.userProfiles.any((p) => p.name == 'Partner'), false);
  });

  test('album frame defaults, per-theme selection and restart', () async {
    final s = AppSettings();
    await s.load();
    final original = s.theme;
    expect(s.albumFrame, 0);
    expect(AppSettings.albumFrameNames.length, 6);
    s.update(() => s.albumFrame = 5);
    await s.save();
    s.update(() => s.theme = original == 10 ? 0 : 10);
    expect(s.albumFrame, 0);
    s.update(() => s.albumFrame = 2);
    await s.save();
    final restored = AppSettings();
    await restored.load();
    expect(restored.albumFrame, 2);
    restored.update(() => restored.theme = original);
    expect(restored.albumFrame, 5);
    await restored.save();
  });

  test('album frame colors switch from synthwave to actual artwork', () {
    const cover = ArtPalette(Colors.red, Colors.red, Colors.red);
    expect(albumFrameColors(true, cover), albumFrameColors(true, null));
    expect(albumFrameColors(true, null).toSet().length, 4);
    expect(albumFrameColors(false, cover).toSet().length, 1);
    for (final color in albumFrameColors(false, null)) {
      expect(color.red, color.green);
      expect(color.blue, color.green);
    }
  });

  testWidgets('all album frames align the text viewport and handle long titles',
      (tester) async {
    const slot = ValueKey('album-slot');
    for (final align in [Alignment.centerLeft, Alignment.center, Alignment.centerRight]) {
      for (int i = 0; i < AppSettings.albumFrameNames.length; i++) {
        for (final title in ['MICROWORLDS', 'A VERY LONG ALBUM NAME ' * 6]) {
          await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
            child: SizedBox(key: slot, width: 240, child: AlbumFrame(
              design: i, alignment: align, colors: albumFrameColors(i.isEven, null),
              style: const TextStyle(fontSize: 14, color: Colors.white),
              title: title, animation: const AlwaysStoppedAnimation<double>(0),
              elapsedSeconds: () => 0.0,
            )),
          ))));
          expect(tester.takeException(), isNull);
          final outer = tester.getRect(find.byKey(slot));
          final text = tester.getRect(find.text(title));
          if (title == 'MICROWORLDS') {
            expect(align.withinRect(text).dx,
                closeTo(align.withinRect(outer).dx, .1));
          } else {
            expect(find.byType(ShaderMask), findsOneWidget);
          }
        }
      }
    }
  });

  testWidgets('album lettering stays white across frame and palette changes',
      (tester) async {
    const art = ArtPalette(Colors.pink, Colors.red, Colors.purple);
    for (var i = 0; i < AppSettings.albumFrameNames.length; i++) {
      for (final vybe in [true, false]) {
        for (final title in ['RAINBOW BRAIN', 'RAINBOW BRAIN ' * 8]) {
          await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
            child: SizedBox(width: 320, child: AlbumFrame(
              design: i, alignment: Alignment.centerLeft,
              colors: albumFrameColors(vybe, art),
              style: const TextStyle(fontSize: 14, color: Colors.pink),
              title: title, animation: const AlwaysStoppedAnimation<double>(0),
              elapsedSeconds: () => 0,
            )),
          ))));
          final ink = tester.widget<Text>(find.text(title)).style!;
          expect(ink.color, Colors.white);
          expect(ink.foreground, isNull);
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets('album capital letters stay centered in all six frames',
      (tester) async {
    const slot = ValueKey('frame-box');
    for (final em in [10.0, 20.0]) {
      for (int design = 0; design < AppSettings.albumFrameNames.length; design++) {
        for (final title in ['RAINBOW BRAIN', 'RAINBOW BRAIN ' * 8]) {
          await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
            child: SizedBox(key: slot, width: 420, child: AlbumFrame(
              design: design, alignment: Alignment.centerLeft,
              colors: albumFrameColors(true, null),
              style: TextStyle(fontSize: em, fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w700, letterSpacing: em * .14),
              title: title, animation: const AlwaysStoppedAnimation<double>(0),
              elapsedSeconds: () => 0,
            )),
          ))));
          final label = find.text(title);
          final style = tester.widget<Text>(label).style!;
          final metrics = TextPainter(text: TextSpan(text: title, style: style),
              textDirection: TextDirection.ltr, maxLines: 1)..layout();
          final baseline = tester.getTopLeft(label).dy +
              metrics.computeLineMetrics().first.baseline;
          metrics.dispose();
          final center = tester.getCenter(find.byKey(slot)).dy;
          expect(baseline - em * .3555, closeTo(center, .5),
              reason: 'design $design, size $em, length ${title.length}');
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  test('old oversize logos cap at full fit and zero survives restart', () async {
    disk.addAll({
      'theme': 0,
      'themeAppearancesV1': jsonEncode({
        '0': {'artistLogoScale': 2.0}, '10': {'artistLogoScale': .75},
      }),
    });
    final settings = AppSettings();
    await settings.load();
    expect(settings.artistLogoScale, 1.0);
    settings.update(() => settings.artistLogoScale = 0.0);
    await settings.save();
    final restored = AppSettings();
    await restored.load();
    expect(restored.artistLogoScale, 0.0);
    restored.update(() => restored.theme = 10);
    expect(restored.artistLogoScale, 0.0);
    restored.update(() => restored.artistLogoScale = .6);
    restored.update(() => restored.theme = 0);
    expect(restored.artistLogoScale, .6);
    await restored.save();
  });

  testWidgets('logos use all space after fixed metadata and artwork', (tester) async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    for (final reserved in [110.0, 235.0]) {
      for (final scale in [.5, 1.0]) {
        await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(
          width: 640, height: 540,
          child: Column(children: [
            Flexible(child: ClearLogoBox(bytes: png, scale: scale)),
            SizedBox(height: reserved),
          ]),
        ))));
        final slot = tester.getSize(find.byType(ClearLogoBox));
        expect(slot.height, 540 - reserved);
        final image = tester.getSize(find.byType(Image));
        expect(image.height, (slot.height - 2 * ClearLogoBox.inset(slot)) * scale);
      }
    }
  });

  testWidgets('logo scale uses the padded box once at every anchor', (tester) async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    for (final anchor in [Alignment.topLeft, Alignment.center, Alignment.bottomRight]) {
      for (final scale in [0.0, .25, .5, 1.0]) {
        await tester.pumpWidget(MaterialApp(home: Center(
          child: SizedBox(width: 300, height: 100, child: ClearLogoBox(
            bytes: png, scale: scale, alignment: anchor)),
        )));
        final slot = tester.getRect(find.byType(ClearLogoBox));
        expect(slot.size, const Size(300, 100));
        if (scale == 0) {
          expect(find.byType(Image), findsNothing);
          continue;
        }
        final logo = tester.getRect(find.byType(Image));
        expect(logo.size, Size(290 * scale, 90 * scale));
        expect(anchor.withinRect(logo), anchor.withinRect(slot.deflate(5)));
        final fit = tester.widget<Image>(find.byType(Image)).fit!;
        expect(fit, BoxFit.contain);
        for (final source in const [Size(600, 80), Size(80, 300), Size(100, 100)]) {
          final drawn = applyBoxFit(fit, source, logo.size).destination;
          expect(drawn.aspectRatio, closeTo(source.aspectRatio, .001));
          expect(drawn.width == logo.width || drawn.height == logo.height, isTrue);
        }
      }
    }
  });

  test('Deftone is the only artist font without changing clearlogo or finish', () async {
    disk.addAll({
      'theme': 0,
      'themeAppearancesV1': jsonEncode({
        '0': {'artistFont': 3, 'artistFontDefaultV2': true,
          'useArtistClearLogo': true, 'artistLogoFx': 2},
        '10': {'artistFont': 1, 'artistFontDefaultV2': true,
          'useArtistClearLogo': false, 'artistLogoFx': 3},
      }),
    });
    final settings = AppSettings();
    await settings.load();
    expect(settings.artistFont, AppSettings.defaultArtistFont);
    expect(settings.artistFontFamily, 'VYBEDeftoneStylus');
    expect(settings.useArtistClearLogo, isTrue);
    expect(settings.artistLogoFx, 2);
    settings.update(() => settings.artistLogoFx = 4);
    expect(settings.useArtistClearLogo, isTrue);
    await settings.save();
    settings.update(() => settings.theme = 10);
    expect(settings.artistFont, AppSettings.defaultArtistFont);
    expect(settings.useArtistClearLogo, isFalse);
    expect(settings.artistLogoFx, 3);
    await settings.save();

    final restored = AppSettings();
    await restored.load();
    expect(restored.artistFont, AppSettings.defaultArtistFont);
    expect(restored.useArtistClearLogo, isFalse);
    restored.update(() => restored.theme = 0);
    expect(restored.artistFont, AppSettings.defaultArtistFont);
    expect(restored.useArtistClearLogo, isTrue);
    expect(restored.artistLogoFx, 4);
    await restored.save();
  });

  test('a stale second engine cannot overwrite the active profile', () async {
    final main = AppSettings();
    await main.load();
    final original = main.activeUserProfile;
    final drive = AppSettings();
    await drive.load();
    await main.createUserProfile('Other driver');
    final other = main.activeUserProfile;
    main.update(() => main.bgBlur = 3);
    await main.save();
    drive.update(() => drive.bgBlur = 17);
    await drive.save();
    final reload = AppSettings();
    await reload.load();
    expect(reload.activeUserProfile, other);
    expect(reload.bgBlur, 3);
    await reload.selectUserProfile(original);
    expect(reload.bgBlur, 17);
  });
}
