import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'net.dart';
import 'artist_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Advance the family only after its image has had a full turn on screen.
/// The next image is loaded while the artist or cover is visible.
class MixedArtRotation {
  bool genreTurn = false;
  int nextFamily = 0;

  void advance({required bool genreReady, required bool hasCompanion}) {
    if (!genreReady) return;
    if (genreTurn || !hasCompanion) {
      nextFamily++;
      genreTurn = false;
    } else {
      genreTurn = true;
    }
  }

  String asset(List<String> families) => families.isEmpty ? '' :
      'assets/genre_fanart/${families[nextFamily % families.length]}_01.webp';
}

class GenreLookupResult {
  final String genre;
  final String status;
  final List<String> families;
  const GenreLookupResult(this.genre, this.status, [this.families = const []]);
  List<String> get familyIds => GenreFanart.familiesForLabels([genre, ...families]);
  bool get retryable => genre.isEmpty && (
      status.startsWith('Waiting for Wikidata') ||
      status.startsWith('Waiting to retry Wikidata') ||
      status.startsWith('Lookup failed: HTTP 5') ||
      status.startsWith('Lookup failed: HTTP 429') ||
      status.startsWith('Lookup failed: HTTP 408') ||
      status.startsWith('Lookup failed: network') ||
      status.startsWith('Lookup failed: Network') ||
      status.startsWith('Lookup failed: request timed out') ||
      status.startsWith('Lookup failed: invalid Wikidata') ||
      status.startsWith('Lookup failed: unexpected'));
}

class _GenreLookupFailure implements Exception {
  final String status;
  const _GenreLookupFailure(this.status);
}

class GenreFanart {
  // Preserve the first 12 manual-selection slots for saved profiles.
  // Former combined slots now select their primary genre; split genres append.
  static const parentIds = <String>['pop', 'rock', 'indie', 'hip_hop', 'rnb', 'electronic', 'lofi', 'ambient', 'jazz', 'country', 'metal', 'classical', 'alternative', 'soul', 'chillhop', 'new_age', 'blues', 'americana', 'orchestral'];
  static const electronicIds = <String>['house', 'deep_house', 'progressive_house', 'tech_house', 'techno', 'melodic_techno', 'trance', 'psytrance', 'drum_bass', 'dubstep', 'breakbeat', 'downtempo', 'synthwave', 'darksynth', 'vaporwave', 'chillwave', 'synthpop', 'nu_disco', 'festival_edm', 'future_bass', 'hard_dance'];
  // Append new IDs only: existing profiles persist the 1-based index.
  static const metalIds = <String>['heavy_metal', 'thrash_metal', 'death_metal', 'black_metal', 'doom_metal', 'power_metal', 'progressive_metal', 'symphonic_metal', 'metalcore', 'industrial_metal', 'nu_metal', 'folk_metal'];
  static const rockIds = <String>['classic_rock', 'gothic_rock', 'deathrock', 'post_punk', 'new_wave', 'darkwave', 'coldwave', 'hard_rock', 'progressive_rock', 'punk_rock', 'psychedelic_rock', 'glam_rock', 'southern_rock', 'blues_rock', 'folk_rock', 'soft_rock', 'garage_rock', 'rock_and_roll'];
  static const hipHopIds = <String>['trap', 'boom_bap', 'west_coast_hip_hop', 'east_coast_hip_hop', 'southern_hip_hop'];
  static const _parents = <String, String>{
    'dance_pop': 'pop',
    'k_pop': 'pop',
    'indie_pop': 'pop',
    'latin_pop': 'pop',
    'contemporary_rnb': 'rnb',
    'neo_soul': 'soul',
    'funk': 'soul',
    'disco': 'soul',
    'country_pop': 'country',
    'bluegrass': 'country',
    'outlaw_country': 'country',
    'country_rock': 'country',
    'smooth_jazz': 'jazz',
    'swing': 'jazz',
    'jazz_fusion': 'jazz',
    'latin_jazz': 'jazz',
    'delta_blues': 'blues',
    'chicago_blues': 'blues',
    'texas_blues': 'blues',
    'baroque': 'classical',
    'romantic_classical': 'classical',
    'chamber_music': 'classical',
    'opera': 'classical',
    'film_score': 'orchestral',
    'indie_rock': 'indie',
    'indie_folk': 'indie',
    'grunge': 'alternative',
    'shoegaze': 'alternative',
    'emo': 'alternative',
    'britpop': 'alternative',
    'alt_country': 'americana',
    'ambient_electronic': 'ambient',
    'dark_ambient': 'ambient',
    'meditation': 'new_age',
    'lofi_hip_hop': 'lofi',
  };
  static const ids = <String>[
    ...parentIds, ...electronicIds, ...metalIds, ...rockIds, ...hipHopIds,
    'dance_pop', 'k_pop', 'indie_pop', 'latin_pop', 'contemporary_rnb', 'neo_soul', 'funk', 'disco', 'country_pop', 'bluegrass', 'outlaw_country', 'country_rock', 'smooth_jazz', 'swing', 'jazz_fusion', 'latin_jazz', 'delta_blues', 'chicago_blues', 'texas_blues', 'baroque', 'romantic_classical', 'chamber_music', 'opera', 'film_score', 'indie_rock', 'indie_folk', 'grunge', 'shoegaze', 'emo', 'britpop', 'alt_country', 'ambient_electronic', 'dark_ambient', 'meditation', 'lofi_hip_hop',
  ];
  static const labels = <String>['Pop', 'Rock', 'Indie', 'Hip Hop', 'R&B', 'Electronic', 'Lofi', 'Ambient', 'Jazz', 'Country', 'Metal', 'Classical', 'Alternative', 'Soul', 'Chillhop', 'New Age', 'Blues', 'Americana', 'Orchestral', 'House', 'Deep House', 'Progressive House', 'Tech House', 'Techno', 'Melodic Techno', 'Trance', 'Psytrance', 'Drum & Bass', 'Dubstep', 'Breakbeat', 'Downtempo', 'Synthwave', 'Darksynth', 'Vaporwave', 'Chillwave', 'Synthpop', 'Nu-Disco', 'Festival EDM', 'Future Bass', 'Hard Dance',
    'Heavy Metal', 'Thrash Metal', 'Death Metal', 'Black Metal', 'Doom Metal', 'Power Metal', 'Progressive Metal', 'Symphonic Metal', 'Metalcore', 'Industrial Metal', 'Nu Metal', 'Folk Metal',
    'Classic Rock', 'Gothic Rock', 'Deathrock', 'Post-Punk', 'New Wave', 'Darkwave', 'Coldwave', 'Hard Rock', 'Progressive Rock', 'Punk Rock', 'Psychedelic Rock', 'Glam Rock', 'Southern Rock', 'Blues Rock', 'Folk Rock', 'Soft Rock', 'Garage Rock', 'Rock and Roll',
    'Trap', 'Boom Bap', 'West Coast Hip Hop', 'East Coast Hip Hop', 'Southern Hip Hop',
    'Dance Pop', 'K-Pop', 'Indie Pop', 'Latin Pop', 'Contemporary R&B', 'Neo-Soul', 'Funk', 'Disco', 'Country Pop', 'Bluegrass', 'Outlaw Country', 'Country Rock', 'Smooth Jazz', 'Swing', 'Jazz Fusion', 'Latin Jazz', 'Delta Blues', 'Chicago Blues', 'Texas Blues', 'Baroque', 'Romantic Classical', 'Chamber Music', 'Opera', 'Film Scores', 'Indie Rock', 'Indie Folk', 'Grunge', 'Shoegaze', 'Emo', 'Britpop', 'Alternative Country', 'Ambient Electronic', 'Dark Ambient', 'Meditation', 'Lo-Fi Hip Hop',
  ];
  static String label(String id) {
    final i = ids.indexOf(id);
    return i < 0 ? id : labels[i];
  }
  static String parentOf(String id) {
    if (electronicIds.contains(id)) return 'electronic';
    if (metalIds.contains(id)) return 'metal';
    if (rockIds.contains(id)) return 'rock';
    if (hipHopIds.contains(id)) return 'hip_hop';
    return _parents[id] ?? id;
  }

  // Reuse the nearest supported artwork for narrower genre tags.
  static const _related = <String, String>{
    'dancepop': 'dance_pop', 'kpop': 'k_pop', 'korean pop': 'k_pop',
    'contemporary r and b': 'contemporary_rnb', 'contemporary r b': 'contemporary_rnb',
    'contemporary rhythm and blues': 'contemporary_rnb', 'modern rnb': 'contemporary_rnb',
    'neosoul': 'neo_soul', 'pop country': 'country_pop', 'outlaw': 'outlaw_country',
    'swing jazz': 'swing', 'big band swing': 'swing', 'jazz rock': 'jazz_fusion',
    'jazz rock fusion': 'jazz_fusion', 'afro cuban jazz': 'latin_jazz',
    'romantic': 'romantic_classical', 'romantic era': 'romantic_classical',
    'baroque classical': 'baroque', 'chamber': 'chamber_music',
    'film scores': 'film_score', 'movie score': 'film_score',
    'cinematic score': 'film_score', 'film soundtrack': 'film_score',
    'shoegazing': 'shoegaze', 'brit pop': 'britpop', 'emo rock': 'emo',
    'alternative country': 'alt_country', 'electronic ambient': 'ambient_electronic',
    'ambient electronica': 'ambient_electronic', 'meditative': 'meditation',
    'lo fi hip hop': 'lofi_hip_hop', 'lo fi beats': 'lofi_hip_hop',
    'lofi beats': 'lofi_hip_hop',
    'traditional heavy metal': 'heavy_metal', 'nwobhm': 'heavy_metal',
    'thrash': 'thrash_metal', 'crossover thrash': 'thrash_metal',
    'melodic death metal': 'death_metal', 'melodeath': 'death_metal',
    'technical death metal': 'death_metal', 'brutal death metal': 'death_metal',
    'atmospheric black metal': 'black_metal', 'symphonic black metal': 'black_metal',
    'funeral doom metal': 'doom_metal', 'stoner doom': 'doom_metal',
    'symphonic power metal': 'power_metal', 'prog metal': 'progressive_metal',
    'djent': 'progressive_metal', 'metal core': 'metalcore',
    'melodic metalcore': 'metalcore', 'deathcore': 'metalcore',
    'nu metalcore': 'metalcore', 'new metal': 'nu_metal',
    'numetal': 'nu_metal',
    'celtic metal': 'folk_metal', 'goth rock': 'gothic_rock',
    'goth': 'gothic_rock', 'death rock': 'deathrock',
    'postpunk': 'post_punk', 'post punk revival': 'post_punk',
    'newwave': 'new_wave',
    'dark wave': 'darkwave', 'ethereal wave': 'darkwave',
    'ethereal darkwave': 'darkwave', 'cold wave': 'coldwave',
    'prog rock': 'progressive_rock', 'prog': 'progressive_rock',
    'punk': 'punk_rock', 'pop punk': 'punk_rock', 'hardcore punk': 'punk_rock',
    'acid rock': 'psychedelic_rock', 'psych rock': 'psychedelic_rock',
    'glitter rock': 'glam_rock', 'rock n roll': 'rock_and_roll',
    'rock roll': 'rock_and_roll', 'rockabilly': 'rock_and_roll',
    'rocknroll': 'rock_and_roll',
    'trap rap': 'trap', 'trap hip hop': 'trap', 'boombap': 'boom_bap',
    'west coast rap': 'west_coast_hip_hop', 'g funk': 'west_coast_hip_hop',
    'east coast rap': 'east_coast_hip_hop', 'southern rap': 'southern_hip_hop',
    'dirty south': 'southern_hip_hop', 'chopped and screwed': 'southern_hip_hop',
  };
  // Exact, curated artwork aliases take precedence over broad parent
  // heuristics. No substring alias matching (e.g. synthpop != pop).
  static const _electronicAliases = <String, String>{
    'house': 'house', 'house music': 'house', 'classic house': 'house', 'chicago house': 'house',
    'funky house': 'house', 'soulful house': 'house', 'acid house': 'house', 'vocal house': 'house',
    'deep house': 'deep_house', 'organic house': 'deep_house', 'tropical house': 'deep_house',
    'progressive house': 'progressive_house', 'melodic house': 'progressive_house',
    'melodic house and techno': 'melodic_techno', 'melodic house techno': 'melodic_techno',
    'tech house': 'tech_house', 'techno': 'techno', 'techno music': 'techno',
    'minimal techno': 'techno', 'detroit techno': 'techno', 'industrial techno': 'techno',
    'acid techno': 'techno', 'melodic techno': 'melodic_techno',
    'trance': 'trance', 'trance music': 'trance', 'uplifting trance': 'trance',
    'vocal trance': 'trance', 'progressive trance': 'trance', 'euro trance': 'trance',
    'psytrance': 'psytrance', 'psychedelic trance': 'psytrance', 'goa trance': 'psytrance',
    'drum and bass': 'drum_bass', 'drum n bass': 'drum_bass', 'drum bass': 'drum_bass',
    'drum n bass music': 'drum_bass', 'dnb': 'drum_bass', 'd b': 'drum_bass',
    'liquid drum and bass': 'drum_bass', 'liquid funk': 'drum_bass', 'jungle': 'drum_bass',
    'neurofunk': 'drum_bass', 'jump up': 'drum_bass',
    'dubstep': 'dubstep', 'brostep': 'dubstep', 'riddim dubstep': 'dubstep', 'melodic dubstep': 'dubstep',
    'breakbeat': 'breakbeat', 'breakbeats': 'breakbeat', 'breaks': 'breakbeat',
    'big beat': 'breakbeat', 'nu skool breaks': 'breakbeat',
    'downtempo': 'downtempo', 'down tempo': 'downtempo', 'trip hop': 'downtempo', 'triphop': 'downtempo',
    'chill out': 'downtempo', 'chillout': 'downtempo',
    'synthwave': 'synthwave', 'synth wave': 'synthwave', 'retrowave': 'synthwave',
    'retro wave': 'synthwave', 'outrun': 'synthwave', 'dreamwave': 'synthwave',
    'darksynth': 'darksynth', 'dark synth': 'darksynth', 'dark synthwave': 'darksynth',
    'vaporwave': 'vaporwave', 'vapor wave': 'vaporwave', 'mallsoft': 'vaporwave',
    'future funk': 'vaporwave', 'chillwave': 'chillwave', 'chill wave': 'chillwave',
    'glo fi': 'chillwave', 'synthpop': 'synthpop', 'synth pop': 'synthpop',
    'electropop': 'synthpop', 'electro pop': 'synthpop', 'futurepop': 'synthpop',
    'nu disco': 'nu_disco', 'nudisco': 'nu_disco', 'disco house': 'nu_disco',
    'festival edm': 'festival_edm', 'festival house': 'festival_edm', 'big room': 'festival_edm',
    'big room house': 'festival_edm', 'festival progressive house': 'festival_edm',
    'future bass': 'future_bass', 'hard dance': 'hard_dance', 'hardstyle': 'hard_dance',
    'hard style': 'hard_dance', 'hardcore techno': 'hard_dance', 'gabber': 'hard_dance',
    'hard house': 'hard_dance', 'rawstyle': 'hard_dance', 'happy hardcore': 'hard_dance',
    'hardcore electronic dance music': 'hard_dance', 'hardcore dance': 'hard_dance',
  };
  static int count(String genre) => 1;
  static String normalize(String raw) {
    final key = raw.trim().toLowerCase();
    if (ids.contains(key)) return key;
    // Compatibility with older VYBE Connect peers and saved combined IDs.
    const legacy = <String, String>{
      'rnb_soul': 'rnb', 'lofi_chillhop': 'lofi',
      'ambient_new_age': 'ambient', 'jazz_blues': 'jazz',
      'country_americana': 'country', 'classical_orchestral': 'classical',
    };
    if (legacy.containsKey(key)) return legacy[key]!;
    final clean = key.replaceAll('ü', 'u').replaceAll('&', ' and ').replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    if (clean == 'film music') return 'film_score';
    final specific = _electronicAliases[clean] ??
        _electronicAliases[clean.replaceFirst(RegExp(r' music$'), '')];
    if (specific != null) return specific;
    final tag = clean.replaceFirst(RegExp(r' music$'), '')
        .replaceAll(RegExp(r'\bhiphop\b'), 'hip hop');
    final alias = _related[tag];
    if (alias != null) return alias;
    final candidate = tag.replaceAll(' ', '_');
    if (_parents.containsKey(candidate) || metalIds.contains(candidate) || rockIds.contains(candidate) ||
        hipHopIds.contains(candidate)) return candidate;
    final s = ' ' + clean + ' ';
    bool has(String pattern) => RegExp(' ($pattern) ').hasMatch(s);
    if (has(r'chillhop|chill hop')) return 'chillhop';
    if (has(r'lo fi|lofi')) return 'lofi';
    if (has(r'metal|metalcore|deathcore|grindcore|djent|thrash|doom metal')) return 'metal';
    if (has(r'hip hop|hiphop|rap|trap|boom bap|grime|gangsta rap')) return 'hip_hop';
    if (has(r'house|techno|trance|dubstep|drum and bass|drum n bass|dnb|synthwave|breakbeat|uk garage|nu disco|nudisco|electro|id m|idm|breakcore|garage music')) return 'electronic';
    if (has(r'r b|r and b|rnb|rhythm and blues')) return 'rnb';
    if (has(r'soul|funk|motown')) return 'soul';
    if (has(r'new age|meditation')) return 'new_age';
    if (has(r'ambient|relaxation')) return 'ambient';
    if (has(r'blues') && has(r'rock')) return 'rock';
    if (has(r'jazz|bebop|swing')) return 'jazz';
    if (has(r'blues')) return 'blues';
    if (has(r'classical|opera|baroque|chamber')) return 'classical';
    if (has(r'orchestral|orchestra|symphony|symphonic|film score|film music|movie score|cinematic score|game score|video game music|soundtrack')) return 'orchestral';
    if (has(r'americana')) return 'americana';
    if (has(r'country|bluegrass|honky tonk')) return 'country';
    if (has(r'indie|dream pop|folk')) return 'indie';
    if (has(r'alternative|alt rock|grunge|shoegaze|post punk')) return 'alternative';
    if (has(r'folk rock|psychedelic rock|acid rock|hard rock|classic rock|progressive rock|southern rock')) return 'rock';
    if (has(r'electronic|electronica|edm|dance|disco|progressive house')) return 'electronic';
    if (has(r'rock|punk|rockabilly')) return 'rock';
    if (has(r'pop|k pop|j pop')) return 'pop';
    return '';
  }
  /// One ordered set of verified families; aliases do not get extra votes.
  /// Suppress only the parents of matched subgenres.
  static List<String> familiesForLabels(Iterable<String> values) {
    final found = <String>{};
    for (final value in values) {
      for (final item in value.split(RegExp(r'[;,|/+\n\r\x00]'))) {
        final id = normalize(item);
        if (id.isNotEmpty) found.add(id);
      }
    }
    for (final id in found.toList()) {
      final parent = parentOf(id);
      if (parent != id) found.remove(parent);
    }
    return List<String>.unmodifiable(found);
  }

  /// Base catalogue. Future installed and entitlement-verified pack assets
  /// can be supplied by family; the selector deduplicates the asset IDs.
  static Map<String, List<String>> artworkFamilies(Iterable<String> families,
      {Map<String, List<String>> ownedPackAssets = const {}}) {
    final out = <String, List<String>>{};
    final seen = <String>{};
    for (final id in familiesForLabels(families)) {
      final images = <String>[
        'assets/genre_fanart/${id}_01.webp',
        ...?ownedPackAssets[id],
      ].where((path) => path.isNotEmpty && seen.add(path)).toList();
      if (images.isNotEmpty) out[id] = images;
    }
    return out;
  }
  static int imageCount(Iterable<String> families) =>
      artworkFamilies(families).values.fold<int>(0, (sum, paths) => sum + paths.length);

  // Deterministic round-robin across families with an independent image
  // cycle per family. A family with ten pack images never crowds out one
  // with a single image. Shared track identity and position sync Connect.
  static String assetForFamilies(Iterable<String> families, String track,
      int positionMs, int seconds, bool rotate, {int stride = 1,
      Map<String, List<String>> ownedPackAssets = const {}}) {
    final options = artworkFamilies(families, ownedPackAssets: ownedPackAssets);
    if (options.isEmpty) return '';
    if (!rotate) return options.values.first.first;
    var hash = 0;
    for (final unit in track.codeUnits) { hash = (hash * 31 + unit) & 0x7fffffff; }
    final interval = seconds.clamp(5, 300).toInt() * 1000 * stride.clamp(1, 2).toInt();
    final step = hash + (positionMs < 0 ? 0 : positionMs ~/ interval);
    final pool = options.values.toList();
    final images = pool[step % pool.length];
    return images[(step ~/ pool.length) % images.length];
  }
  static String asset(String genre, String track, int positionMs, int seconds, bool rotate) =>
      assetForFamilies([genre], track, positionMs, seconds, rotate);
  static String _key(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'),' ');
  static String _clean(String s) => s.replaceAll(RegExp(r'\s*[\(\[][^\)\]]*(?:remaster(?:ed)?|official(?: music)? video|lyric video|radio edit|visualizer)[^\)\]]*[\)\]]',caseSensitive:false),'').trim();
  static bool _qid(String s) => RegExp(r'^Q[1-9][0-9]*$').hasMatch(s);
  static String _artistKey(String name) => 'vybe_wikidata_artist_v1_'+_key(name);
  static String _trackKey(String name,String title,String album) =>
      'vybe_wikidata_track_v1_'+jsonEncode([_key(name),_key(title),_key(album)]);
  static final Map<String,Future<GenreLookupResult>> _pending={};
  static final Map<String,DateTime> _retryAfter={};
  static final Map<String,GenreLookupResult> _failures={};
  // Do not cache raw search pages or entity claims across lookups.
  // Incomplete searches and empty genre claims previously became permanent
  // session-wide negative results, including after pressing Retry.
  static final Map<String,Future<GenreLookupResult>> _artistPending={};
  static Future<void> _gate=Future<void>.value();
  static DateTime _cooldown=DateTime.fromMillisecondsSinceEpoch(0);
  static DateTime _prefetchCooldown=DateTime.fromMillisecondsSinceEpoch(0);
  static DateTime _next=DateTime.fromMillisecondsSinceEpoch(0);
  static int _throttleCount=0;

  static String _lastServiceFailure = '';
  static Duration get cooldownRemaining {
    final remaining=_cooldown.difference(DateTime.now());
    return remaining>Duration.zero?remaining:Duration.zero;
  }
  // maxlag is requested only by background work. A replication-lag
  // response must not place an interactive search in that lane's backoff.
  static Duration get prefetchCooldownRemaining {
    final local=_prefetchCooldown.difference(DateTime.now());
    final global=cooldownRemaining;
    return local>global?local:global;
  }
  static String get _prefetchCooldownStatus => cooldownRemaining>Duration.zero
      ? _cooldownStatus : 'Waiting for Wikidata background prefetch cooldown (maxlag)';
  static String get _cooldownStatus =>
      'Waiting for Wikidata cooldown (previous: $_lastServiceFailure; no new request)';
  static DateTime? _serverRetryUntil(String? retryAfter,DateTime now) {
    final seconds=int.tryParse(retryAfter??'');
    if(seconds!=null&&seconds>=0)return now.add(Duration(seconds:seconds));
    if(retryAfter!=null){
      try{return HttpDate.parse(retryAfter);}catch(_){}
    }
    return null;
  }
  static void _throttle(String reason,String? retryAfter,{bool backgroundLag=false}) {
    final now=DateTime.now();
    final serverUntil=_serverRetryUntil(retryAfter,now);
    if(backgroundLag){
      // Respect the maxlag Retry-After for further background requests.
      // It is not a rate-limit on interactive requests (which omit maxlag).
      var until=now.add(const Duration(seconds:30));
      if(serverUntil!=null&&serverUntil.isAfter(until))until=serverUntil;
      if(until.isAfter(_prefetchCooldown))_prefetchCooldown=until;
      return;
    }
    // Real HTTP failures and explicit rate limits remain shared.
    const delays=[5,15,30,60,120];
    var until=now.add(Duration(seconds:delays[_throttleCount]));
    if(serverUntil!=null&&serverUntil.isAfter(until))until=serverUntil;
    if(until.isAfter(_cooldown))_cooldown=until;
    _lastServiceFailure=reason;
    if(_throttleCount<delays.length-1)_throttleCount++;
  }
  static Future<Map> _api(Map<String,String> args,{required bool interactive}) async {
    final previous=_gate;
    final done=Completer<void>();
    _gate=done.future;
    try {
      await previous;
      if(cooldownRemaining>Duration.zero)throw _GenreLookupFailure(_cooldownStatus);
      if(!interactive&&prefetchCooldownRemaining>Duration.zero)throw _GenreLookupFailure(_prefetchCooldownStatus);
      final wait=_next.difference(DateTime.now());
      if(wait>Duration.zero)await Future<void>.delayed(wait);
      var reason='Network unavailable';
      String? retryAfter;
      final action=args['action']??'request';
      final body=await httpGetString(Uri.https('www.wikidata.org','/w/api.php',{
        'format':'json','formatversion':'2',if(!interactive)'maxlag':'5',...args,
      }),onFailure:(r)=>reason=r,onResponse:(code,header)=>retryAfter=header);
      _next=DateTime.now().add(const Duration(milliseconds:1150));
      if(body==null){
        if(reason.startsWith('HTTP 429')||reason.startsWith('HTTP 5'))_throttle('$reason ($action)',retryAfter);
        throw _GenreLookupFailure('Lookup failed: $reason (Wikidata $action)');
      }
      final data=jsonDecode(body);
      if(data is! Map)throw const _GenreLookupFailure('Lookup failed: invalid Wikidata response');
      if(data['error'] is Map){
        final code=data['error']['code']?.toString()??'unknown';
        if(['maxlag','ratelimited','readonly'].contains(code)){
          _throttle('$code ($action)',retryAfter,backgroundLag:!interactive&&code=='maxlag');
          throw _GenreLookupFailure('Waiting for Wikidata ($code; $action)');
        }
        throw _GenreLookupFailure('Lookup failed: Wikidata API $code ($action)');
      }
      // Any successful API response ends the consecutive service-failure
      // streak, even if the artist has no supported genre.
      _throttleCount=0;
      return data;
    }finally{done.complete();}
  }

  static String _term(Map e,String field,String language){
    final terms=e[field];
    final term=terms is Map?terms[language]:null;
    return term is Map?term['value']?.toString()??'':'';
  }
  static String _label(Map e){
    final en=_term(e,'labels','en');
    return en.isNotEmpty?en:_term(e,'labels','mul');
  }
  static bool _matches(Map e,String name){
    final wanted=_key(name);
    for(final language in ['en','mul']){
      if(_key(_term(e,'labels',language))==wanted)return true;
      final aliases=e['aliases'];
      final values=aliases is Map?aliases[language]:null;
      if(values is List&&values.whereType<Map>().any((a)=>_key(a['value']?.toString()??'')==wanted))return true;
    }
    return false;
  }
  static List<dynamic> _values(Map e,String p){
    final claims=e['claims'];
    final list=claims is Map?claims[p]:null;
    if(list is! List)return [];
    final valid=list.whereType<Map>().where((c)=>c['rank']!='deprecated').toList();
    final preferred=valid.where((c)=>c['rank']=='preferred').toList();
    final out=<dynamic>[];
    for(final claim in preferred.isEmpty?valid:preferred){
      final snak=claim['mainsnak'];
      if(snak is! Map||snak['snaktype']!='value')continue;
      final value=snak['datavalue'];
      if(value is Map)out.add(value['value']);
    }
    return out;
  }
  static List<String> _items(Map e,String p)=>_values(e,p).whereType<Map>()
    .map((v)=>v['id']?.toString()??'').where(_qid).toSet().toList();
  static bool _artist(Map e){
    if(['P434','P1953','P1902','P1728','P2850','P2722'].any((p)=>_values(e,p).any((v)=>v is String)))return true;
    if(_items(e,'P31').any((id)=>const ['Q215380','Q2088357','Q5741069','Q216337','Q13474373'].contains(id)))return true;
    if(_items(e,'P106').any((id)=>const ['Q639669','Q177220','Q488205','Q753110','Q183945','Q486748','Q2405480','Q130857','Q36834','Q2252262','Q158852','Q855091','Q713200','Q2643890'].contains(id)))return true;
    // Wikidata has many music-specific occupations and group subclasses.
    // A catalog genre claim plus an explicit musical identity description
    // is also evidence; a genre claim alone could belong to a film or album.
    final description=_term(e,'descriptions','en').toLowerCase();
    final musicRole=RegExp(r'\b(?:band|musical group|music group|musical duo|music duo|musical ensemble|music ensemble|orchestra|choir|singer|songwriter|rapper|musician|music producer|record producer|disc jockey|dj|composer|vocalist|guitarist|pianist|recording artist|music artist)\b');
    final workDescription=RegExp(r'\b(?:album|song|single|soundtrack|music video|film|episode|novel|compilation)\b');
    return _items(e,'P136').isNotEmpty&&musicRole.hasMatch(description)&&!workDescription.hasMatch(description);
  }
  static bool _exactSearchHit(Map h,String key){
    final match=h['match'];
    final display=h['display'];
    final label=display is Map?display['label']:null;
    final aliases=h['aliases'];
    return _key(h['label']?.toString()??'')==key||
        (label is Map&&_key(label['value']?.toString()??'')==key)||
        (match is Map&&_key(match['text']?.toString()??'')==key)||
        (aliases is List&&aliases.whereType<String>().any((value)=>_key(value)==key));
  }
  static Future<List<String>> _search(String name,{required bool interactive}) async{
    final key=_key(name);
    final ids=<String>{};
    int? offset;
    bool incomplete=false;
    // The endpoint is a prefix search, not an exact-name query. Additional
    // partial matches do not make a single exact musical identity ambiguous.
    // If exact names fill the page, inspect another page before accepting.
    for(var page=0;page<2;page++){
      final data=await _api({'action':'wbsearchentities','search':name,'language':'en','uselang':'en','type':'item','limit':'30',if(offset!=null)'continue':offset.toString()},interactive:interactive);
      final hits=data['search'];
      if(hits is! List)throw const _GenreLookupFailure('Lookup failed: invalid Wikidata search');
      final rows=hits.whereType<Map>().toList();
      final exact=rows.where((h)=>_exactSearchHit(h,key)).toList();
      for(final h in exact){
        final id=h['id']?.toString()??'';
        if(_qid(id))ids.add(id);
      }
      final next=int.tryParse(data['search-continue']?.toString()??'');
      incomplete=next!=null&&next>0&&rows.isNotEmpty&&
          (exact.length>=15||_exactSearchHit(rows.last,key));
      if(!incomplete||next==offset)break;
      offset=next;
    }
    return [...ids,if(incomplete)'incomplete'];
  }
  static Future<Map<String,Map>> _entities(Iterable<String> ids,{required bool interactive}) async{
    final wanted=ids.where(_qid).toSet().toList();
    final result=<String,Map>{};
    for(var i=0;i<wanted.length;i+=20){
      final data=await _api({'action':'wbgetentities','ids':wanted.skip(i).take(20).join('|'),'props':'labels|aliases|descriptions|claims','languages':'en|mul','languagefallback':'1'},interactive:interactive);
      final entities=data['entities'];
      if(entities is! Map)throw const _GenreLookupFailure('Lookup failed: invalid Wikidata entities');
      for(final e in entities.entries){
        if(e.value is Map&&!(e.value as Map).containsKey('missing')){
          result[e.key.toString()]=e.value as Map;
        }
      }
    }
    return result;
  }
  static Future<List<String>> _genres(Map e,{required bool interactive}) async{
    final ids=_items(e,'P136');
    final entities=await _entities(ids,interactive:interactive);
    final labels=ids.map((id)=>_label(entities[id]??{})).where((s)=>s.isNotEmpty).toSet();
    if(familiesForLabels(labels).isNotEmpty)return labels.toList();
    // Some subgenres use specialized labels. Resolve only explicitly
    // declared parent genres (P279), never infer from unrelated text.
    var frontier=entities.values.expand((e)=>_items(e,'P279')).toSet();
    final seen=ids.toSet();
    for(var depth=0;depth<2&&frontier.isNotEmpty;depth++){
      final next=frontier.where((id)=>!seen.contains(id)).take(20).toList();
      if(next.isEmpty)break;
      seen.addAll(next);
      final parents=await _entities(next,interactive:interactive);
      labels.addAll(parents.values.map(_label).where((s)=>s.isNotEmpty));
      if(familiesForLabels(labels).isNotEmpty)break;
      frontier=parents.values.expand((e)=>_items(e,'P279')).toSet();
    }
    return labels.toList();
  }
  static GenreLookupResult? _cached(SharedPreferences? p,String key,{bool allowOldParent=true}){
    try{
      final raw=p?.getString(key);
      if(raw==null)return null;
      final e=jsonDecode(raw);
      if(e is! Map||!_qid(e['qid']?.toString()??'')||e['genres'] is! List)return null;
      final labels=(e['genres'] as List).whereType<String>().toList();
      final families=familiesForLabels(labels);
      if(families.isEmpty)return null;
      // A legacy parent-only cache may have discarded unknown
      // subgenre labels. Revalidate it on a future online lookup, while
      // retaining the old verified result for an offline/failed request.
      if(!allowOldParent && !e.containsKey('families') &&
          families.any((id) => const {'electronic', 'metal', 'rock', 'hip_hop'}.contains(id)))return null;
      return GenreLookupResult(families.first,'Cached Wikidata '+(e['scope']?.toString()??'artist')+' • '+labels.join(', '),families);
    }catch(_){return null;}
  }
  static Future<GenreLookupResult> _remember(SharedPreferences? p,String key,String qid,List<String> labels,String scope) async{
    final families=familiesForLabels(labels);
    if(families.isEmpty)return const GenreLookupResult('','No supported Wikidata genre');
    try{await p?.setString(key,jsonEncode({'qid':qid,'genres':labels,'families':families,'scope':scope,'source':'Wikidata','savedAt':DateTime.now().toIso8601String()}));}catch(_){}
    return GenreLookupResult(families.first,'Wikidata '+scope+' • '+labels.join(', '),families);
  }
  static Future<GenreLookupResult> _resolve(String name,String title,String album,SharedPreferences? p,{required bool interactive}) async{
    final ak=_artistKey(name),tk=_trackKey(name,title,album);
    final cached=_cached(p,tk,allowOldParent:false)??_cached(p,ak,allowOldParent:false);
    if(cached!=null)return cached;
    final hitIds=await _search(name,interactive:interactive);
    final entities=await _entities(hitIds,interactive:interactive);
    // Search IDs already matched the exact requested label/alias. A match
    // may be an alias in a language not included in the fetched en/mul
    // terms. Keep those IDs, and verify their musical identity separately.
    final exactIdentities=entities.entries.where((e)=>
        hitIds.contains(e.key)||_matches(e.value,name)).toList();
    final candidates=exactIdentities.where((e)=>_artist(e.value)).toList();
    // Unique exact musical identity. Ignore unrelated non-musician homonyms.
    // Crowded exact-name searches still require a recording confirmation.
    if(candidates.length==1&&!hitIds.contains('incomplete')){
      final artistLane=(interactive?'current:':'prefetch:')+ak;
      final existing=_artistPending[artistLane];
      if(existing!=null){final result=await existing;if(result.genre.isNotEmpty)return result;}
      else{
        final e=candidates.first;
        final future=()async{
          final labels=await _genres(e.value,interactive:interactive);
          return _remember(p,ak,e.key,labels,'artist');
        }();
        _artistPending[artistLane]=future;
        try{final result=await future;if(result.genre.isNotEmpty)return result;}
        finally{_artistPending.remove(artistLane);}
      }
    }
    // Disambiguate by verified performer QID, not title alone.
    if(exactIdentities.isNotEmpty){
      final works=<String>{_clean(title),album.trim()}..removeWhere((s)=>s.isEmpty);
      for(final work in works){
        final hits=await _search(work,interactive:interactive);
        final items=await _entities(hits,interactive:interactive);
        final verified=items.entries.where((e)=>(hits.contains(e.key)||_matches(e.value,work))&&
            exactIdentities.any((a)=>_items(e.value,'P175').contains(a.key))).toList();
        if(verified.length!=1)continue;
        final workEntity=verified.first.value;
        final performers=exactIdentities.where((a)=>_items(workEntity,'P175').contains(a.key)).toList();
        if(performers.length!=1)continue;
        final labels=await _genres(workEntity,interactive:interactive);
        final recordingKnown=familiesForLabels(labels).isNotEmpty;
        final artistLabels=recordingKnown?labels:await _genres(performers.first.value,interactive:interactive);
        if(familiesForLabels(artistLabels).isNotEmpty)return _remember(p,tk,performers.first.key,artistLabels,
            recordingKnown?'recording/release':'verified performer');
      }
    }
    if(exactIdentities.isEmpty)return const GenreLookupResult('','Wikidata searched: no exact artist match');
    if(candidates.length>1||hitIds.contains('incomplete'))return const GenreLookupResult('','Wikidata searched: ambiguous artist');
    return const GenreLookupResult('','Wikidata searched: no verified supported genre');
  }
  /// Local artist/alias resolution is always tried first, including for queue
  /// prefetch. A hit never touches Wikidata, its throttle gate, or preferences.
  static Future<GenreLookupResult?> _fromArtistCatalog(String name) async {
    var record = await ArtistCatalog.instance.lookup(name);
    if (record == null) {
      // Only split explicit featured credits, never ordinary duos, bands or
      // artist names containing an ampersand or comma.
      final lead = name.split(RegExp(r'\s+(?:feat(?:uring)?\.?|ft\.?)\s+',caseSensitive:false)).first.trim();
      if (_key(lead) != _key(name)) {
        record = await ArtistCatalog.instance.lookup(lead);
      }
    }
    if (record == null || record.genres.isEmpty) return null;
    var families = familiesForLabels(record.genres);
    final detail = record.genres.take(12).join(', ');
    if (families.isEmpty) {
      // As with the old Wikidata resolver, only explicitly declared parent
      // genre relationships may fill missing supported subgenres.
      final levels = await ArtistCatalog.instance.parentGenreLevels(record.genres);
      for (final parents in levels) {
        families = familiesForLabels(parents);
        if (families.isNotEmpty) {
          return GenreLookupResult(families.first,
              'VYBE catalog • $detail (verified parent genre)', families);
        }
      }
      // Keep player tags and don't go online merely because a verified genre
      // has no supported artwork. The explicit Retry button can revalidate it.
      return GenreLookupResult('', 'VYBE catalog • no supported artwork: $detail');
    }
    return GenreLookupResult(families.first,
        'VYBE catalog • $detail', families);
  }

  static Future<GenreLookupResult> _lookup(String name,String title,String album,{bool force=false,bool interactive=true}) async{
    final key=_trackKey(name,title,album);
    // Share verified cache entries, not failure state or in-flight work,
    // between the interactive and speculative lookup lanes.
    final laneKey=(interactive?'current:':'prefetch:')+key;
    final pending=_pending[laneKey];if(pending!=null)return pending;
    final future=()async{
      final local = await _fromArtistCatalog(name);
      if (local != null && local.genre.isNotEmpty) return local;
      // A true catalog miss, ambiguous identity, or explicit Retry on an
      // unsupported record retains the existing verified-cache/online path.
      SharedPreferences? p;
      try{p=await SharedPreferences.getInstance();}catch(_){}
      final cached=_cached(p,key,allowOldParent:false)??_cached(p,_artistKey(name),allowOldParent:false);
      if(cached!=null)return cached;
      final legacy=_cached(p,key)??_cached(p,_artistKey(name));
      if (local != null && !force) return legacy ?? local;
      if(cooldownRemaining>Duration.zero)return legacy??GenreLookupResult('',_cooldownStatus);
      if(!interactive&&prefetchCooldownRemaining>Duration.zero)return legacy??GenreLookupResult('',_prefetchCooldownStatus);
      if(!force&&(_retryAfter[laneKey]?.isAfter(DateTime.now())??false)){
        final failure=_failures[laneKey];
        if(failure?.retryable==true)return legacy??GenreLookupResult('','Waiting to retry Wikidata (previous: ${failure!.status})');
      }
      GenreLookupResult result;
      try{result=await _resolve(name,title,album,p,interactive:interactive);}
      on _GenreLookupFailure catch(e){result=GenreLookupResult('',e.status);}
      catch(_){result=const GenreLookupResult('','Lookup failed: unexpected Wikidata error');}
      // Only a transient service failure may be held for retry. Unverified
      // results are never cached; revisiting the track makes a fresh request.
      if(result.retryable){
        if(_retryAfter.length>=300){final oldest=_retryAfter.keys.first;_retryAfter.remove(oldest);_failures.remove(oldest);}
        final pause=interactive?cooldownRemaining:prefetchCooldownRemaining;
        _retryAfter[laneKey]=DateTime.now().add(pause>Duration.zero?pause:const Duration(seconds:5));
        _failures[laneKey]=result;
      }else{
        _retryAfter.remove(laneKey);
        _failures.remove(laneKey);
        if(result.genre.isNotEmpty)_throttleCount=0;
      }
      return result.genre.isEmpty && legacy!=null ? legacy : result;
    }();
    _pending[laneKey]=future;
    try{return await future;}finally{_pending.remove(laneKey);}
  }
  static Future<GenreLookupResult> lookupDetailed(String title,String artist,String album,{bool force=false}) async{
    final name=artist.trim();
    if(name.isEmpty)return const GenreLookupResult('','Waiting for artist metadata');
    final result=await _lookup(name,title,album,force:force);
    if(result.genre.isNotEmpty||result.retryable||result.status.startsWith('VYBE catalog •'))return result;
    final lead=name.split(RegExp(r'\s+(?:feat(?:uring)?\.?|ft\.?)\s+',caseSensitive:false)).first.trim();
    if (_key(lead) == _key(name)) return result;
    return await _lookup(lead, title, album, force: force);
  }
  static Future<GenreLookupResult> prefetchRecording(String title,String artist)async{
    if(title.trim().isEmpty||artist.trim().isEmpty)return const GenreLookupResult('','Waiting for queue metadata');
    return _lookup(artist.trim(),title,'',interactive:false);
  }
  static Future<String> lookup(String title,String artist,String album)async=>
      (await lookupDetailed(title,artist,album)).genre;
}
