#!/usr/bin/env python3
"""Audit names from a local artist list against VYBE's bundled catalog.

Names are supplied one per line. No network requests or personal-list uploads.
Output JSON distinguishes missing identities, collisions, missing genres, and
missing or conflicting MusicBrainz artist IDs. The source list is not changed.
"""
from __future__ import annotations
import argparse
import gzip
import json
import sys
from pathlib import Path
from build_artist_catalog import bucket, key


def audit(root: Path, names: list[str]) -> dict:
    manifest = json.loads((root / 'manifest.json').read_text(encoding='utf-8'))
    if manifest['schema'] != 1:
        raise ValueError('Unsupported artist catalog schema')
    shards = {}
    report = {k: [] for k in ('resolved', 'missing', 'ambiguous', 'no_genres', 'no_unique_mbid')}
    seen = set()
    for name in names:
        name = name.strip()
        lookup = key(name)
        if not lookup or lookup in seen:
            continue
        seen.add(lookup)
        shard = bucket(lookup)
        if shard not in shards:
            with gzip.open(root / f'{shard:02x}.json.gz', 'rt', encoding='utf-8') as f:
                shards[shard] = json.load(f)
        rows = shards[shard].get(lookup, [])
        if not rows:
            report['missing'].append(name)
        elif len(rows) > 1:
            report['ambiguous'].append({'query': name, 'candidates': [
                {'id': ident, 'name': canonical, 'mbids': mbids, 'genres': genres}
                for ident, canonical, mbids, genres in rows]})
        else:
            ident, canonical, mbids, genres = rows[0]
            record = dict(query=name, id=ident, name=canonical, mbids=mbids, genres=genres)
            if not genres:
                report['no_genres'].append(record)
            else:
                report['resolved'].append(record)
            if len(mbids) != 1:
                report['no_unique_mbid'].append(record)
    return {'schema': 1, 'snapshot_date': manifest['snapshot_date'],
            'summary': {'distinct_queries': len(seen), **{k: len(v) for k,v in report.items()}},
            **report}


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('names', help='UTF-8 artist list, one name per line; use - for stdin')
    ap.add_argument('--catalog', type=Path, default=Path(__file__).resolve().parents[1] / 'assets/artist_catalog')
    ap.add_argument('--output', type=Path, help='Output report (default: stdout)')
    args = ap.parse_args()
    lines = (sys.stdin.read() if args.names == '-' else
             Path(args.names).read_text(encoding='utf-8-sig')).splitlines()
    result = json.dumps(audit(args.catalog, lines), ensure_ascii=False, indent=2) + '\n'
    if args.output:
        args.output.write_text(result, encoding='utf-8')
    else:
        print(result, end='')
