import 'package:flutter_test/flutter_test.dart';
import 'package:now_playing/track_tempo.dart';

void main() {
  test('Remote metadata with missing album can match one recording', () {
    final cache = <String, double>{'Track|Artist|Album': 128};
    expect(cachedTrackTempo(cache, ' track |ARTIST|'), 128);
    expect(cachedTrackTempo(cache, 'Track|Artist|Live'), isNull);
    expect(cachedTrackTempo(cache, 'Track|Other|'), isNull);
    expect(cachedTrackTempo(cache, 'Track||'), isNull);
    cache['Track|Artist|Live'] = 119;
    expect(cachedTrackTempo(cache, 'Track|Artist|'), isNull);
    expect(cachedTrackTempo(cache, 'Track|Artist|Album'), 128);
  });
}
