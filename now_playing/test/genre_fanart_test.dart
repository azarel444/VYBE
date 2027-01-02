import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/genre_fanart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('existing 19 manual genre slots are unchanged', () {
    expect(GenreFanart.ids.take(19), ['pop','rock','indie','hip_hop','rnb',
      'electronic','lofi','ambient','jazz','country','metal','classical',
      'alternative','soul','chillhop','new_age','blues','americana','orchestral']);
    expect(GenreFanart.ids.length, 110);
    expect(GenreFanart.labels.length, GenreFanart.ids.length);
    expect(GenreFanart.electronicIds.length, 21);
  });

  test('verified specific labels and alias families retain their identity', () {
    expect(GenreFanart.normalize('Melodic Techno'), 'melodic_techno');
    expect(GenreFanart.normalize('Progressive House music'), 'progressive_house');
    expect(GenreFanart.normalize('Drum & Bass'), 'drum_bass');
    expect(GenreFanart.normalize('Psychedelic trance'), 'psytrance');
    expect(GenreFanart.normalize('Electropop'), 'synthpop');
    expect(GenreFanart.normalize('Nu-Disco'), 'nu_disco');
    expect(GenreFanart.normalize('Hardcore techno'), 'hard_dance');
    expect(GenreFanart.normalize('UK Garage'), 'electronic');
    expect(GenreFanart.normalize('R&B'), 'rnb');
    expect(GenreFanart.normalize('unrecognized'), '');
    expect(GenreFanart.familiesForLabels(
      ['Electronic', 'Synthwave', 'Retrowave', 'Outrun', 'Chillwave', 'Downtempo']),
      ['synthwave','chillwave','downtempo']);
    expect(GenreFanart.familiesForLabels(['Electronic music','UK Garage']), ['electronic']);
    expect(GenreFanart.familiesForLabels(['Synthwave / Chillwave; Trip Hop']),
      ['synthwave','chillwave','downtempo']);
    const result = GenreLookupResult('synthwave','verified',['outrun','chillwave','downtempo']);
    expect(result.familyIds,['synthwave','chillwave','downtempo']);
  });

  test('New Wave and Darkwave resolve to separate artwork', () {
    for (final tag in ['New Wave', 'New-Wave', 'Newwave', 'New Wave music']) {
      expect(GenreFanart.normalize(tag), 'new_wave');
    }
    expect(GenreFanart.familiesForLabels(['New Wave', 'Dark Wave', 'Darkwave']),
        ['new_wave', 'darkwave']);
  });

  test('new display labels resolve and parent fallbacks stay local', () {
    for (final entry in {
      'metal': GenreFanart.metalIds,
      'rock': GenreFanart.rockIds,
      'hip_hop': GenreFanart.hipHopIds,
    }.entries) {
      for (final id in entry.value) {
        expect(GenreFanart.parentOf(id), entry.key);
        expect(GenreFanart.familiesForLabels(
          [entry.key, GenreFanart.label(id), id]), [id]);
      }
    }
    expect(GenreFanart.familiesForLabels([
      'Metal', 'Nü-metal', 'Melodic Death Metal', 'Rock', 'Goth Rock',
      'Ethereal Wave', 'Darkwave', 'Hip Hop', 'East Coast Rap',
      'Boom-Bap', 'East Coast Hip-Hop', 'Jazz',
    ]), ['nu_metal', 'death_metal', 'gothic_rock', 'darkwave',
      'east_coast_hip_hop', 'boom_bap', 'jazz']);
    expect(GenreFanart.normalize('Rock & Roll'), 'rock_and_roll');
    expect(GenreFanart.normalize('Southern HipHop'), 'southern_hip_hop');
    expect(GenreFanart.normalize('Trap music'), 'trap');
    expect(GenreFanart.normalize('Gothic Metal'), 'metal');
  });

  test('rotation gives each associated family a turn without repeats', () {
    final families = ['synthwave','retrowave','chillwave','downtempo'];
    final first = List.generate(6, (i) => GenreFanart.assetForFamilies(
      families,'song|artist|album',i*10000,10,true));
    expect(first.take(3).toSet().length,3);
    expect(first.take(3),first.skip(3));
    for(var i=1;i<first.length;i++) { expect(first[i],isNot(first[i-1])); }
    expect(GenreFanart.assetForFamilies(families,'track',20000,10,false),
      'assets/genre_fanart/synthwave_01.webp');
    final alternating = List.generate(3, (i) => GenreFanart.assetForFamilies(
      families,'track',i*20000,10,true,stride:2));
    expect(alternating.toSet().length,3);
  });

  test('optional owned pack catalogue deduplicates images and balances family turns', () {
    final extra = {'synthwave': ['pack/a.webp','pack/a.webp','pack/b.webp'],
                   'chillwave': ['pack/a.webp']};
    final pool = GenreFanart.artworkFamilies(['retrowave','synthwave','chillwave'],
        ownedPackAssets: extra);
    expect(pool['synthwave']!.length,3);
    expect(pool['chillwave']!.length,1);
    final sequence = List.generate(8,(i)=>GenreFanart.assetForFamilies(
      ['synthwave','chillwave'],'track',i*10000,10,true,ownedPackAssets:extra));
    expect(sequence.where((p)=>p.endsWith('chillwave_01.webp')).length,4);
    expect(sequence.toSet().containsAll(['pack/a.webp','pack/b.webp']),isTrue);
  });

  test('additional display names, aliases and multiple player tags', () {
    for (final id in GenreFanart.ids.skip(74)) {
      final parent = GenreFanart.parentOf(id);
      expect(GenreFanart.parentIds, contains(parent));
      expect(GenreFanart.normalize(GenreFanart.label(id)), id, reason: id);
      expect(GenreFanart.familiesForLabels([parent, id]), [id]);
    }
    expect(GenreFanart.familiesForLabels([
      'K-Pop / Kpop; Latin Pop|Pop', 'Chicago Blues\u0000Grunge\nIndie Rock',
      'R&B; Contemporary R&B; Neo-Soul', 'Lo-Fi Hip Hop',
    ]), ['k_pop','latin_pop','chicago_blues','grunge','indie_rock',
        'contemporary_rnb','neo_soul','lofi_hip_hop']);
  });

  test('mixed turns visit even and odd pools without a playback clock', () {
    for (final size in [1,2,3,4]) {
      for (final companion in ['artist', 'album']) {
        final pool = GenreFanart.ids.take(size).toList();
        final rotation = MixedArtRotation();
        final sequence = <String>[];
        for (var i = 0; i < size * 4; i++) {
          sequence.add(rotation.genreTurn ? rotation.asset(pool) : companion);
          rotation.advance(genreReady: true, hasCompanion: true);
        }
        expect(sequence, [
          for (var round = 0; round < 2; round++)
            for (final id in pool) ...[companion, GenreFanart.asset(id,'',0,10,false)],
        ]);
      }
    }
  });

  test('late metadata, missing covers and arrival of fanart', () {
    final rotation = MixedArtRotation();
    rotation.advance(genreReady: false, hasCompanion: true);
    expect(rotation.genreTurn, isFalse);
    expect(rotation.nextFamily, 0);
    rotation.advance(genreReady: true, hasCompanion: false);
    expect(rotation.nextFamily, 1);
    rotation.advance(genreReady: true, hasCompanion: true);
    expect(rotation.genreTurn, isTrue);
    rotation.advance(genreReady: true, hasCompanion: true);
    expect(rotation.genreTurn, isFalse);
    expect(rotation.nextFamily, 2);
  });

  test('every registered parent and subgenre has bundled WebP art', () async {
    final manifest = jsonDecode(await rootBundle.loadString(
      'assets/genre_fanart/manifest.json')) as Map<String, dynamic>;
    expect(manifest.keys.toSet(),GenreFanart.ids.toSet());
    for (final id in GenreFanart.ids) {
      final path = GenreFanart.asset(id,'track',0,10,false);
      expect(manifest[id],contains(path));
      final bytes = await rootBundle.load(path);
      expect(bytes.lengthInBytes,greaterThan(10000));
    }
  });
}
