import 'dart:convert';
import 'package:flutter/services.dart';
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
