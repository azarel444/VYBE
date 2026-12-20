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
    expect(GenreFanart.ids.length, 40);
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
