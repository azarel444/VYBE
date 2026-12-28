#!/usr/bin/env python3
"""Validate the exact bundled artist catalog before publishing or building."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
from build_artist_catalog import SHARDS, bucket, key, QID, MBID

def verify(root: Path):
    manifest=json.loads((root/'manifest.json').read_text())
    assert manifest['schema']==1 and manifest['shard_count']==SHARDS
    assert len(manifest['shards'])==SHARDS
    assert manifest['artist_count']>0
    all_ids={}
    all_genres=set()
    total_keys=ambiguous=compressed_bytes=0
    for i,entry in enumerate(manifest['shards']):
        expected=f'{i:02x}.json.gz'
        assert entry['file']==expected
        raw=(root/expected).read_bytes()
        assert len(raw)==entry['bytes']
        assert hashlib.sha256(raw).hexdigest()==entry['sha256']
        compressed_bytes+=len(raw)
        shard=json.loads(gzip.decompress(raw))
        assert isinstance(shard,dict) and len(shard)==entry['keys']
        total_keys+=len(shard)
        for name,rows in shard.items():
            assert name and key(name)==name and bucket(name)==i
            assert isinstance(rows,list) and rows
            ids=set()
            for row in rows:
                assert len(row)==4
                ident,canonical,mbids,genres=row
                assert QID.fullmatch(ident) or ident.startswith('vybe:')
                assert key(canonical) and (genres or mbids)
                assert all(MBID.fullmatch(m) for m in mbids)
                assert all(isinstance(g,str) and g.strip() for g in genres)
                assert ident not in ids, f'Duplicate identity at {name}'
                ids.add(ident)
                if ident in all_ids:
                    assert all_ids[ident]==row, f'Inconsistent alias record {ident}'
                else:
                    all_ids[ident]=row
                    all_genres.update(genres)
            ambiguous+=len(rows)>1
    assert manifest['name_key_count']==total_keys
    assert manifest['ambiguous_name_keys']==ambiguous
    assert manifest['artist_count']==len(all_ids)
    if 'directory_seed_count' in manifest:
        directory_rows=[row for ident,row in all_ids.items() if ident.startswith('vybe:directory-')]
        assert len(directory_rows)==manifest['directory_seed_count']
        assert all(not row[2] and row[3] and set(row[3]) <= {'synthwave','vaporwave'} for row in directory_rows)
    assert manifest['artists_with_mbid']==sum(bool(row[2]) for row in all_ids.values())
    assert manifest['genre_label_count']==len(all_genres)
    assert manifest['compressed_bytes']==compressed_bytes
    assert set(p.name for p in root.glob('*.json.gz'))=={e['file'] for e in manifest['shards']}
    graph_info=manifest.get('parent_graph')
    if graph_info:
        raw=(root/graph_info['file']).read_bytes()
        assert len(raw)==graph_info['bytes']
        assert hashlib.sha256(raw).hexdigest()==graph_info['sha256']
        graph=json.loads(raw)
        assert len(graph)==graph_info['keys']
        assert all(key(k)==k and isinstance(v,list) and len(v)==2 for k,v in graph.items())
    print(f'Catalog verified: {len(all_ids):,} artists, {total_keys:,} keys, '
          f'{ambiguous:,} ambiguous names, {len(all_genres):,} labels, {compressed_bytes:,} bytes.')

if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('root',type=Path)
    verify(ap.parse_args().root)
