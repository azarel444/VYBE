import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/artist_catalog.dart';
import 'package:now_playing/genre_fanart.dart';

class TestCatalogBundle extends CachingAssetBundle {
  final Map<String, ByteData> files = {};
  int loads = 0;
  void put(String name, List<dynamic> rows) {
    final key = ArtistCatalog.key(name);
    final path = ArtistCatalog.pathForShard(ArtistCatalog.shardForKey(key));
    final current = files[path];
    final existing = current == null ? <String, dynamic>{} :
        jsonDecode(utf8.decode(gzip.decode(current.buffer.asUint8List()))) as Map<String, dynamic>;
    existing[key] = rows;
    files[path] = ByteData.sublistView(Uint8List.fromList(
        gzip.encode(utf8.encode(jsonEncode(existing)))));
  }
  @override
  Future<ByteData> load(String key) async {
    loads++;
    final result = files[key];
    if (result == null) throw StateError('missing shard');
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const mbid = '12345678-abcd-1234-abcd-123456789abc';
  test('exact normalized match retains all tags and artist ID', () async {
    final bundle = TestCatalogBundle();
    bundle.put('Example Duo', [
      ['Q123', 'Example Duo', [mbid], ['Electronic music','Trance','Psytrance']]
    ]);
    final catalog = ArtistCatalog(bundle: bundle);
    final result = await catalog.lookup('  EXAMPLE   DUO ');
    expect(result?.id, 'Q123');
    expect(result?.musicBrainzIds, [mbid]);
    expect(GenreFanart.familiesForLabels(result!.genres), ['trance','psytrance']);
    expect((await catalog.lookup('example duo'))?.name, 'Example Duo');
    expect(bundle.loads, 1);
  });
  test('catalog parent graph supplies only verified ancestor labels', () async {
    final bundle = TestCatalogBundle();
    bundle.files['assets/artist_catalog/genre_parents.json'] = ByteData.sublistView(
        Uint8List.fromList(utf8.encode(jsonEncode({
          'narrow style': [['Techno'], ['Electronic music']]
        }))));
    final catalog = ArtistCatalog(bundle: bundle);
    expect(await catalog.parentGenreLevels(['Narrow style']), [
      ['Techno'], ['Electronic music']
    ]);
    expect(await catalog.parentGenreLevels(['Unknown']), [[], []]);
  });
  test('duplicate names never pick an arbitrary artist', () async {
    final bundle = TestCatalogBundle();
    bundle.put('Shared Name', [
      ['Q123', 'Shared Name', [mbid], ['Jazz']],
      ['Q124', 'Shared Name', [], ['Rock']]
    ]);
    final catalog = ArtistCatalog(bundle: bundle);
    expect(await catalog.lookup('Shared Name'), isNull);
    expect((await catalog.lookup('Shared Name', verifiedMbid: mbid))?.id, 'Q123');
    expect(await catalog.lookup('Shared Name',verifiedMbid:'wrong'),isNull);
  });
  test('damaged or missing shard is a recoverable miss', () async {
    final bundle = TestCatalogBundle();
    final catalog = ArtistCatalog(bundle: bundle);
    expect(await catalog.lookup('Missing artist'), isNull);
    bundle.put('Missing artist', [['Q123','Missing artist',[],['Pop']]]);
    expect((await catalog.lookup('Missing artist'))?.id, 'Q123');
  });
  test('curated goth and electronic artists resolve offline', () async {
    final bauhaus = await ArtistCatalog.instance.lookup('Bauhaus');
    expect(bauhaus?.id, 'Q180582');
    expect(bauhaus?.musicBrainzIds, ['0688add2-c282-4ee2-ba61-223ffdb3c201']);
    expect(GenreFanart.familiesForLabels(bauhaus!.genres),
        containsAll(['gothic_rock', 'post_punk']));
    expect((await ArtistCatalog.instance.lookup('Bauhaus 1919'))?.id, bauhaus.id);
    final result = await GenreFanart.lookupDetailed('Dark Entries','Bauhaus','In the Flat Field');
    expect(result.status, startsWith('VYBE catalog •'));
    expect(result.familyIds, containsAll(['gothic_rock','post_punk']));
    final twinTribes = await ArtistCatalog.instance.lookup('Twin Tribes');
    expect(twinTribes, isNotNull);
    expect(GenreFanart.familiesForLabels(twinTribes!.genres),
        containsAll(['darkwave','post_punk']));
    expect((await ArtistCatalog.instance.lookup('Kaelan Mikla'))?.id, 'Q54943913');
    expect((await ArtistCatalog.instance.lookup('Caligula’s Horse'))?.id, 'Q25189199');
    final bohmer = await ArtistCatalog.instance.lookup('Ben Bohmer');
    expect(bohmer?.name, 'Ben Böhmer');
    expect(GenreFanart.familiesForLabels(bohmer!.genres), contains('progressive_house'));
    final inzo = await ArtistCatalog.instance.lookup('INZO');
    expect(GenreFanart.familiesForLabels(inzo!.genres), contains('future_bass'));
  });
  test('directory discoveries distinguish same-name artists and subgenres', () async {
    expect(await ArtistCatalog.instance.lookup('Robert Parker'), isNull);
    final parker = await ArtistCatalog.instance.lookup('Robert Parker',
        verifiedMbid: '8d37411f-60fd-46ae-b8da-f788d45da46a');
    expect(GenreFanart.familiesForLabels(parker!.genres), contains('synthwave'));
    final other = await ArtistCatalog.instance.lookup('Robert Parker',
        verifiedMbid: '44c4b4a8-12a8-461b-b166-a1ccb704695c');
    expect(GenreFanart.familiesForLabels(other!.genres), contains('rnb'));
    final diskette = await ArtistCatalog.instance.lookup('Diskette Park');
    expect(GenreFanart.familiesForLabels(diskette!.genres), contains('vaporwave'));
    final dan = await ArtistCatalog.instance.lookup('Dan Terminus');
    expect(GenreFanart.familiesForLabels(dan!.genres), contains('darksynth'));
    final unusualName = await ArtistCatalog.instance.lookup('</body>');
    expect(GenreFanart.familiesForLabels(unusualName!.genres), contains('vaporwave'));
  });
  test('full-directory pass resolves Lazerhawk and broad artist associations', () async {
    final lazerhawk = await ArtistCatalog.instance.lookup('Lazerhawk');
    expect(lazerhawk?.musicBrainzIds,
        ['b9e46d1a-9068-4615-9200-90b3d5eae68b']);
    expect(GenreFanart.familiesForLabels(lazerhawk!.genres), contains('synthwave'));
    expect((await ArtistCatalog.instance.lookup('Lazer Hawk'))?.id, lazerhawk.id);
    final retro = await ArtistCatalog.instance.lookup('Elay Arson');
    expect(GenreFanart.familiesForLabels(retro!.genres), contains('synthwave'));
    final vapor = await ArtistCatalog.instance.lookup('The Isles of Eternal Chill');
    expect(GenreFanart.familiesForLabels(vapor!.genres), contains('vaporwave'));
    expect(vapor.musicBrainzIds, isEmpty);
    expect(await ArtistCatalog.instance.lookup('Robert Parker'), isNull);
  });
  test('bundled data resolves a real artist offline', () async {
    final record = await ArtistCatalog.instance.lookup('Metallica');
    expect(record, isNotNull);
    expect(record!.musicBrainzIds, isNotEmpty);
    expect(GenreFanart.familiesForLabels(record.genres), contains('thrash_metal'));
    final result = await GenreFanart.lookupDetailed('Master of Puppets','Metallica','Master of Puppets');
    expect(result.status, startsWith('VYBE catalog •'));
    expect(result.familyIds, contains('thrash_metal'));
    final next = await GenreFanart.prefetchRecording('Sea','Roosevelt');
    expect(next.status, startsWith('VYBE catalog •'));
    expect(next.familyIds, contains('synthpop'));
    expect((await ArtistCatalog.instance.lookup('Marius Lauber'))?.name, 'Roosevelt');
    final symphony = await GenreFanart.lookupDetailed('Sea of Lies','Symphony X','The Divine Wings of Tragedy');
    expect(symphony.status, startsWith('VYBE catalog •'));
    expect(symphony.familyIds, contains('progressive_metal'));
  });
}
