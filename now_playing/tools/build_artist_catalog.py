#!/usr/bin/env python3
"""Compile VYBE's artist catalog into deterministic, indexed gzip shards.

Input is verified Wikidata TSV query output (see fetch_wikidata_catalog.py),
a full Wikidata JSON entity dump, or independently researched JSONL additions.
Only artist records, labels, aliases, identifiers and genre facts are bundled.
"""
from __future__ import annotations
import argparse
import bz2
import gzip
import hashlib
import json
import re
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

SHARDS = 64
HEADER = '?artist\t?name\t?genre\t?genreName\t?mbid\t?alias'
QID = re.compile(r'Q[1-9][0-9]*\Z')
MBID = re.compile(r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\Z')
ENTITY = re.compile(r'<https?://www.wikidata.org/entity/(Q[1-9][0-9]*)>\Z')
LITERAL = re.compile(r'("(?:(?:\\.)|[^"\\])*")(?:@([A-Za-z0-9-]+)|\^\^<[^>]+>)?\Z')
MUSIC_TYPES = {'Q215380','Q2088357','Q5741069','Q216337','Q13474373'}
MUSIC_OCCUPATIONS = {'Q639669','Q177220','Q488205','Q753110','Q183945','Q486748',
                     'Q2405480','Q130857','Q36834','Q2252262','Q158852',
                     'Q855091','Q713200','Q2643890'}
MUSIC_IDS = ('P434','P1953','P1902','P1728','P2850','P2722')
# Some legitimate musical forms aren't explicitly classified under music
# genre (Q188451). Keep a small reviewed exception list, not a substring guess.
MUSIC_FORMS = {'hip hop culture','song','ballad','zarzuela','operetta',
    'anime song','estrada',"children's song",'dansband','musical theatre',
    'musical theater','film music','film score','video game music',
    'electronic dance music','electropop','ambient music','bass music'}
MUSIC_ROLE = re.compile(r'\b(?:band|musical group|music group|musical duo|music duo|musical ensemble|music ensemble|orchestra|choir|singer|songwriter|rapper|musician|music producer|record producer|disc jockey|dj|composer|vocalist|guitarist|pianist|recording artist|music artist)\b', re.I)
WORK = re.compile(r'\b(?:album|song|single|soundtrack|music video|film|episode|novel|compilation)\b', re.I)

def key(value: str) -> str:
    # Exactly the same normalization as ArtistCatalog.key in Dart. Do not
    # remove punctuation or "the", which can conflate independent artists.
    return ' '.join(value.lower().strip().split())

def bucket(value: str) -> int:
    h = 2166136261
    for b in value.encode('utf-8'):
        h = ((h ^ b) * 16777619) & 0xffffffff
    return h % SHARDS

def literal(value: str) -> tuple[str, str]:
    if not value:
        return '', ''
    m = LITERAL.fullmatch(value)
    if not m:
        raise ValueError('Malformed TSV RDF literal: ' + value[:120])
    return json.loads(m.group(1)), m.group(2) or ''

def entity(value: str) -> str:
    m = ENTITY.fullmatch(value)
    if not m:
        raise ValueError('Malformed TSV Wikidata entity: ' + value[:120])
    return m.group(1)

@dataclass
class Artist:
    identity: str
    names: set[tuple[int, str]] = field(default_factory=set)
    aliases: set[str] = field(default_factory=set)
    mbids: set[str] = field(default_factory=set)
    genres: set[str] = field(default_factory=set)
    genre_ids: set[str] = field(default_factory=set)

    def primary_name(self) -> str:
        return min(self.names, default=(3, ''))[1]

    def all_names(self) -> set[str]:
        return self.aliases | {v for _, v in self.names}

def read_genre_taxonomy(path: Path) -> set[str]:
    result=set()
    with path.open(encoding='utf-8') as f:
        if f.readline().rstrip('\n') != '?genre\t?name':
            raise ValueError(f'{path}: invalid genre taxonomy header')
        for n,line in enumerate(f,2):
            parts=line.rstrip('\n').split('\t')
            if len(parts)!=2:
                raise ValueError(f'{path}:{n}: invalid genre taxonomy row')
            result.add(entity(parts[0]))
            literal(parts[1])
    if len(result)<100:
        raise ValueError('Genre taxonomy missing or incomplete')
    return result

def read_tsv(path: Path, artists: dict[str, Artist], music_genres: set[str] | None = None) -> int:
    count = 0
    invalid_ids = 0
    nonmusic = 0
    with path.open(encoding='utf-8') as f:
        if f.readline().rstrip('\n') != HEADER:
            raise ValueError(f'{path}: unexpected TSV header')
        for line_no, line in enumerate(f, 2):
            try:
                values = line.rstrip('\n').split('\t')
                if len(values) != 6:
                    raise ValueError('Incomplete row (query timeout or corrupt response)')
                raw_qid, name, raw_gid, genre, mbid, alias = values
                qid, gid = entity(raw_qid), entity(raw_gid)
                name, lang = literal(name)
                genre, _ = literal(genre)
                mbid, _ = literal(mbid)
                alias, _ = literal(alias)
                if not key(name) or not genre.strip():
                    raise ValueError('Empty artist or genre')
                if music_genres is not None and gid not in music_genres and key(genre) not in MUSIC_FORMS:
                    # P136 also describes films, books, video games, etc.
                    # Such a row cannot establish a musical artist genre.
                    nonmusic += 1
                    continue
                if mbid and not MBID.fullmatch(mbid.lower()):
                    # Bad upstream identifiers are not identity evidence.
                    invalid_ids += 1
                    continue
                artist = artists.setdefault(qid, Artist(qid))
                artist.names.add((0 if lang == 'en' else 1, name))
                if alias.strip():
                    artist.aliases.add(alias)
                if mbid:
                    artist.mbids.add(mbid.lower())
                artist.genres.add(genre)
                artist.genre_ids.add(gid)
                count += 1
            except (ValueError, TypeError) as e:
                raise ValueError(f'{path}:{line_no}: {e}') from e
    if invalid_ids:
        print(f'{path.name}: skipped {invalid_ids} malformed MBID rows')
    if nonmusic:
        print(f'{path.name}: excluded {nonmusic} rows outside the music taxonomy')
    return count

def terms(e: dict, field: str) -> dict:
    return e.get(field, {}) or {}

def labels(e: dict) -> list[tuple[int, str]]:
    return [(0 if lang == 'en' else 1 if lang == 'mul' else 2, obj['value'])
            for lang, obj in terms(e, 'labels').items()
            if isinstance(obj, dict) and isinstance(obj.get('value'), str)
            and key(obj['value'])]

def claims(e: dict, prop: str) -> list:
    valid = [c for c in e.get('claims', {}).get(prop, [])
             if c.get('rank') != 'deprecated']
    preferred = [c for c in valid if c.get('rank') == 'preferred']
    return [c['mainsnak']['datavalue']['value'] for c in (preferred or valid)
            if c.get('mainsnak', {}).get('snaktype') == 'value'
            and 'datavalue' in c['mainsnak']]

def item_ids(e: dict, prop: str) -> set[str]:
    return {v['id'] for v in claims(e, prop) if isinstance(v, dict)
            and isinstance(v.get('id'), str) and QID.fullmatch(v['id'])}

def is_artist(e: dict) -> bool:
    if any(any(isinstance(v, str) for v in claims(e,p)) for p in MUSIC_IDS):
        return True
    if item_ids(e,'P31') & MUSIC_TYPES or item_ids(e,'P106') & MUSIC_OCCUPATIONS:
        return True
    desc = terms(e,'descriptions').get('en', {}).get('value','')
    return bool(MUSIC_ROLE.search(desc) and not WORK.search(desc))

def dump_items(path: Path):
    # Wikidata's canonical JSON dump has one complete entity per line.
    opener = gzip.open if path.suffix == '.gz' else bz2.open if path.suffix == '.bz2' else open
    with opener(path, 'rt', encoding='utf-8') as f:
        for line in f:
            line = line.strip().rstrip(',')
            if line in ('[',']',''):
                continue
            e = json.loads(line)
            if e.get('type') == 'item':
                yield e

def read_dump(path: Path, artists: dict[str, Artist], music_genres: set[str] | None = None):
    # Two streaming passes: collect artist claims, then resolve only the
    # referenced genre entity labels; no in-memory copy of Wikidata.
    needed = set()
    for e in dump_items(path):
        gids = item_ids(e,'P136')
        if not gids or not is_artist(e):
            continue
        qid = e.get('id','')
        names = labels(e)
        if not QID.fullmatch(qid) or not names:
            continue
        a = artists.setdefault(qid, Artist(qid))
        a.names.update(names)
        for lang, values in terms(e,'aliases').items():
            if lang in ('en','mul'):
                a.aliases.update(v['value'] for v in values
                    if isinstance(v.get('value'),str) and key(v['value']))
        a.mbids.update(v.lower() for v in claims(e,'P434')
                       if isinstance(v,str) and MBID.fullmatch(v.lower()))
        a.genre_ids.update(gids)
        needed.update(gids)
    names_by_id = {}
    for e in dump_items(path):
        qid = e.get('id')
        if qid in needed:
            names = labels(e)
            if names:
                names_by_id[qid] = min(names)[1]
    for a in artists.values():
        a.genres.update(names_by_id[g] for g in a.genre_ids if g in names_by_id
            and (music_genres is None or g in music_genres or key(names_by_id[g]) in MUSIC_FORMS))
    if music_genres is not None:
        # The filtered dump must not make a non-musical P136 association an
        # artist's genre. Keep only records with music genres from this source.
        for qid in list(artists):
            if not artists[qid].genres:
                del artists[qid]

def curated(path: Path, artists: dict[str, Artist]):
    # Independently curated additions must include provenance. Corrections can
    # explicitly replace tags, never silently overwrite a Wikidata artist.
    with path.open(encoding='utf-8') as f:
        for line_no,line in enumerate(f,1):
            if not line.strip():
                continue
            e = json.loads(line)
            ident = e['id']
            if not (QID.fullmatch(ident) or re.fullmatch(r'vybe:[a-z0-9_.-]+',ident)):
                raise ValueError(f'{path}:{line_no}: invalid ID')
            if not isinstance(e.get('source'),str) or not e['source'].strip():
                raise ValueError(f'{path}:{line_no}: missing research source')
            if not isinstance(e.get('name'),str) or not key(e['name']):
                raise ValueError(f'{path}:{line_no}: invalid name')
            ids={x.lower() for x in e.get('mbids',[]) if isinstance(x,str) and MBID.fullmatch(x.lower())}
            # If an independently researched artist later appears in Wikidata,
            # merge using a unique verified identifier, never the name alone.
            matching=[a for a in artists.values() if a.mbids & ids] if ident.startswith('vybe:') and ids else []
            if len(matching)>1:
                raise ValueError(f'{path}:{line_no}: curated MBID matches multiple identities')
            a = matching[0] if matching else artists.setdefault(ident,Artist(ident))
            a.names.add((0,e['name']))
            a.aliases.update(x for x in e.get('aliases',[]) if isinstance(x,str) and key(x))
            a.mbids.update(x.lower() for x in e.get('mbids',[]) if isinstance(x,str) and MBID.fullmatch(x.lower()))
            if e.get('replace_genres') is True:
                a.genres.clear()
            a.genres.update(x.strip() for x in e.get('genres',[]) if isinstance(x,str) and x.strip())

def directory_seeds(paths: list[Path], artists: dict[str, Artist]) -> int:
    """Add only directory-listed names absent from higher-confidence sources.

    The directory provides a broad artwork-family association, not a verified
    MusicBrainz identity or comprehensive artist genre classification. Never
    merge a name-only seed into a verified record. Later Wikidata/curated hits
    automatically suppress a matching seed on regeneration.
    """
    known = {key(n) for a in artists.values() for n in a.all_names() if key(n)}
    seen = set()
    added = 0
    for path in paths:
        with path.open(encoding='utf-8') as f:
            for line_no,line in enumerate(f,1):
                if not line.strip():
                    continue
                e = json.loads(line)
                name = e.get('name')
                genres = e.get('genres')
                source = e.get('source')
                if not isinstance(name,str) or not key(name) or '://' in name:
                    raise ValueError(f'{path}:{line_no}: invalid directory name')
                if not isinstance(genres,list) or not genres or any(g not in ('synthwave','vaporwave') for g in genres):
                    raise ValueError(f'{path}:{line_no}: unsupported directory genre')
                if not isinstance(source,str) or not source.startswith('https://'):
                    raise ValueError(f'{path}:{line_no}: missing directory source')
                normalized = key(name)
                if normalized in seen:
                    raise ValueError(f'{path}:{line_no}: duplicate directory name')
                seen.add(normalized)
                if normalized in known:
                    continue
                ident = 'vybe:directory-' + hashlib.sha256(normalized.encode('utf-8')).hexdigest()[:24]
                if ident in artists:
                    raise ValueError(f'{path}:{line_no}: directory identity collision')
                a = Artist(ident)
                a.names.add((0,name))
                a.genres.update(genres)
                artists[ident] = a
                added += 1
    print(f'Directory seeds: {added:,} new names; {len(seen)-added:,} already resolved or ambiguous in higher-confidence sources')
    return added

def build_parent_graph(path: Path, output: Path) -> dict:
    labels_by_id = {}
    parents_by_id = defaultdict(set)
    with path.open(encoding='utf-8') as f:
        if f.readline().rstrip('\n') != '?genre\t?name\t?parent\t?parentName':
            raise ValueError('Invalid genre parent header')
        for n,line in enumerate(f,2):
            parts=line.rstrip('\n').split('\t')
            if len(parts)!=4:
                raise ValueError(f'{path}:{n}: incomplete genre parent row')
            child,name,parent,parent_name=parts
            child,parent=entity(child),entity(parent)
            name,_=literal(name)
            parent_name,_=literal(parent_name)
            if not key(name) or not key(parent_name):
                continue
            labels_by_id[child]=name
            labels_by_id[parent]=parent_name
            if child!=parent:
                parents_by_id[child].add(parent)
    names_to_ids=defaultdict(set)
    for ident,name in labels_by_id.items():
        names_to_ids[key(name)].add(ident)
    graph={}
    for name,ids in names_to_ids.items():
        # Don't merge unrelated concepts sharing the same text label.
        if len(ids)!=1:
            continue
        ident=next(iter(ids))
        one=parents_by_id[ident]
        two={g for p in one for g in parents_by_id.get(p,set())}-{ident}-one
        if one:
            graph[name]=[sorted({labels_by_id[g] for g in one if g in labels_by_id}),
                         sorted({labels_by_id[g] for g in two if g in labels_by_id})]
    if len(graph)<100:
        raise ValueError('Genre parent graph missing or incomplete')
    raw=json.dumps(graph,ensure_ascii=False,separators=(',',':'),sort_keys=True).encode('utf-8')
    target=output/'genre_parents.json'
    target.write_bytes(raw)
    return {'file':target.name,'keys':len(graph),'bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest()}

def build(artists: dict[str, Artist], output: Path, scope: str, inputs: list[str], rows: int, snapshot_date: str, parent_file: Path | None = None):
    output.mkdir(parents=True, exist_ok=True)
    shards = [defaultdict(list) for _ in range(SHARDS)]
    kept = 0
    ids = 0
    genre_labels = set()
    for a in sorted(artists.values(), key=lambda a: a.identity):
        name = a.primary_name()
        if not key(name) or (not a.genres and not a.mbids):
            continue
        kept += 1
        ids += bool(a.mbids)
        genres = sorted(a.genres, key=lambda s: (s.casefold(),s))
        genre_labels.update(genres)
        record = [a.identity,name,sorted(a.mbids),genres]
        for normalized in sorted({key(n) for n in a.all_names() if key(n)}):
            shards[bucket(normalized)][normalized].append(record)
    if not kept:
        raise ValueError('Refusing to publish an empty catalog')
    report = []
    for i,shard in enumerate(shards):
        data = json.dumps(shard,ensure_ascii=False,separators=(',',':'),sort_keys=True).encode('utf-8')
        zipped = gzip.compress(data,compresslevel=9,mtime=0)
        path = output/f'{i:02x}.json.gz'
        path.write_bytes(zipped)
        report.append({'file':path.name,'keys':len(shard),'bytes':len(zipped),
                       'sha256':hashlib.sha256(zipped).hexdigest()})
    manifest = {'schema':1,'shard_count':SHARDS,'hash':'fnv1a32-utf8-mod64',
        'snapshot_date':snapshot_date,'source':'Wikidata CC0 + separately documented curated additions and directory associations',
        'scope':scope,'inputs':inputs,'query_rows':rows,'artist_count':kept,'artists_with_mbid':ids,
        'directory_seed_count':sum(a.identity.startswith('vybe:directory-') for a in artists.values()),
        'genre_label_count':len(genre_labels),'name_key_count':sum(len(s) for s in shards),
        'ambiguous_name_keys':sum(len(v)>1 for s in shards for v in s.values()),
        'compressed_bytes':sum(r['bytes'] for r in report),'shards':report}
    if parent_file:
        manifest['parent_graph']=build_parent_graph(parent_file,output)
    elif (output/'genre_parents.json').exists():
        (output/'genre_parents.json').unlink()
    (output/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')
    print(json.dumps({k:v for k,v in manifest.items() if k!='shards'},indent=2))
    return manifest

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tsv',type=Path,nargs='*',default=[])
    parser.add_argument('--dump',type=Path)
    parser.add_argument('--genre-taxonomy',type=Path,help='Wikidata music-genre taxonomy TSV, recommended for production')
    parser.add_argument('--genre-parents',type=Path,help='Verified P279 parent-genre graph TSV')
    parser.add_argument('--curated',type=Path,nargs='*',default=[])
    parser.add_argument('--directory',type=Path,nargs='*',default=[],help='Lower-priority broad directory associations, never merged by name')
    parser.add_argument('--output',type=Path,required=True)
    parser.add_argument('--scope',required=True,help='Honest description of actual input coverage')
    parser.add_argument('--snapshot-date',required=True)
    args=parser.parse_args()
    if not (args.tsv or args.dump or args.curated or args.directory):
        parser.error('Provide at least one data source')
    artists={}
    music_genres=read_genre_taxonomy(args.genre_taxonomy) if args.genre_taxonomy else None
    rows=sum(read_tsv(p,artists,music_genres) for p in args.tsv)
    if args.dump:
        read_dump(args.dump,artists,music_genres)
    for p in args.curated:
        curated(p,artists)
    if args.directory:
        directory_seeds(args.directory, artists)
    build(artists,args.output,args.scope,[p.name for p in args.tsv+args.curated+args.directory]+([args.dump.name] if args.dump else [])+([args.genre_taxonomy.name] if args.genre_taxonomy else [])+([args.genre_parents.name] if args.genre_parents else []),rows,args.snapshot_date,args.genre_parents)
if __name__=='__main__':
    main()
