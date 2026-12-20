import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'net.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  static const ids = <String>[...parentIds, ...electronicIds];
  static const labels = <String>['Pop', 'Rock', 'Indie', 'Hip Hop', 'R&B', 'Electronic', 'Lofi', 'Ambient', 'Jazz', 'Country', 'Metal', 'Classical', 'Alternative', 'Soul', 'Chillhop', 'New Age', 'Blues', 'Americana', 'Orchestral', 'House', 'Deep House', 'Progressive House', 'Tech House', 'Techno', 'Melodic Techno', 'Trance', 'Psytrance', 'Drum & Bass', 'Dubstep', 'Breakbeat', 'Downtempo', 'Synthwave', 'Darksynth', 'Vaporwave', 'Chillwave', 'Synthpop', 'Nu-Disco', 'Festival EDM', 'Future Bass', 'Hard Dance'];
  static String label(String id) {
    final i = ids.indexOf(id);
    return i < 0 ? id : labels[i];
  }
  static String parentOf(String id) => electronicIds.contains(id) ? 'electronic' : id;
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
    final clean = key.replaceAll('&', ' and ').replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    final specific = _electronicAliases[clean] ??
        _electronicAliases[clean.replaceFirst(RegExp(r' music$'), '')];
    if (specific != null) return specific;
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
  /// Electronic parent art is only a fallback when no built-in electronic
  /// subgenre artwork matches. Keep other independently verified families.
  static List<String> familiesForLabels(Iterable<String> values) {
    final found = <String>{};
    for (final value in values) {
      for (final item in value.split(RegExp(r'[;,|/+]'))) {
        final id = normalize(item);
        if (id.isNotEmpty) found.add(id);
      }
    }
    if (found.any(electronicIds.contains)) found.remove('electronic');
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
  static GenreLookupResult? _cached(SharedPreferences? p,String key,{bool allowOldElectronic=true}){
    try{
      final raw=p?.getString(key);
      if(raw==null)return null;
      final e=jsonDecode(raw);
      if(e is! Map||!_qid(e['qid']?.toString()??'')||e['genres'] is! List)return null;
      final labels=(e['genres'] as List).whereType<String>().toList();
      final families=familiesForLabels(labels);
      if(families.isEmpty)return null;
      // A legacy parent-only Electronic cache may have discarded unknown
      // subgenre labels. Revalidate it on a future online lookup, while
      // retaining the old verified result for an offline/failed request.
      if(!allowOldElectronic && !e.containsKey('families') &&
          families.contains('electronic'))return null;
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
    final cached=_cached(p,tk,allowOldElectronic:false)??_cached(p,ak,allowOldElectronic:false);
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
  static Future<GenreLookupResult> _lookup(String name,String title,String album,{bool force=false,bool interactive=true}) async{
    final key=_trackKey(name,title,album);
    // Share verified cache entries, not failure state or in-flight work,
    // between the interactive and speculative lookup lanes.
    final laneKey=(interactive?'current:':'prefetch:')+key;
    final pending=_pending[laneKey];if(pending!=null)return pending;
    final future=()async{
      SharedPreferences? p;
      try{p=await SharedPreferences.getInstance();}catch(_){}
      final cached=_cached(p,key,allowOldElectronic:false)??_cached(p,_artistKey(name),allowOldElectronic:false);
      if(cached!=null)return cached;
      final legacy=_cached(p,key)??_cached(p,_artistKey(name));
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
    if(result.genre.isNotEmpty||result.retryable)return result;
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
), '')];
    if (specific != null) return specific;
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
  /// Electronic parent art is only a fallback when no built-in electronic
  /// subgenre artwork matches. Keep other independently verified families.
  static List<String> familiesForLabels(Iterable<String> values) {
    final found = <String>{};
    for (final value in values) {
      for (final item in value.split(RegExp(r'[;,|]'))) {
        final id = normalize(item);
        if (id.isNotEmpty) found.add(id);
      }
    }
    if (found.any(electronicIds.contains)) found.remove('electronic');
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
      artworkFamilies(families).values.fold(0, (sum, paths) => sum + paths.length);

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
  static GenreLookupResult? _cached(SharedPreferences? p,String key,{bool allowOldElectronic=true}){
    try{
      final raw=p?.getString(key);
      if(raw==null)return null;
      final e=jsonDecode(raw);
      if(e is! Map||!_qid(e['qid']?.toString()??'')||e['genres'] is! List)return null;
      final labels=(e['genres'] as List).whereType<String>().toList();
      final families=familiesForLabels(labels);
      if(families.isEmpty)return null;
      // A legacy parent-only Electronic cache may have discarded unknown
      // subgenre labels. Revalidate it on a future online lookup, while
      // retaining the old verified result for an offline/failed request.
      if(!allowOldElectronic && !e.containsKey('families') &&
          families.contains('electronic'))return null;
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
    final cached=_cached(p,tk,allowOldElectronic:false)??_cached(p,ak,allowOldElectronic:false);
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
        final artistLabels=labels.isEmpty?await _genres(performers.first.value,interactive:interactive):labels;
        if(artistLabels.isNotEmpty)return _remember(p,tk,performers.first.key,artistLabels,
            labels.isEmpty?'verified performer':'recording/release');
      }
    }
    if(exactIdentities.isEmpty)return const GenreLookupResult('','Wikidata searched: no exact artist match');
    if(candidates.length>1||hitIds.contains('incomplete'))return const GenreLookupResult('','Wikidata searched: ambiguous artist');
    return const GenreLookupResult('','Wikidata searched: no verified supported genre');
  }
  static Future<GenreLookupResult> _lookup(String name,String title,String album,{bool force=false,bool interactive=true}) async{
    final key=_trackKey(name,title,album);
    // Share verified cache entries, not failure state or in-flight work,
    // between the interactive and speculative lookup lanes.
    final laneKey=(interactive?'current:':'prefetch:')+key;
    final pending=_pending[laneKey];if(pending!=null)return pending;
    final future=()async{
      SharedPreferences? p;
      try{p=await SharedPreferences.getInstance();}catch(_){}
      final cached=_cached(p,key,allowOldElectronic:false)??_cached(p,_artistKey(name),allowOldElectronic:false);
      if(cached!=null)return cached;
      final legacy=_cached(p,key)??_cached(p,_artistKey(name));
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
    if(result.genre.isNotEmpty||result.retryable)return result;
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
