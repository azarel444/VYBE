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
