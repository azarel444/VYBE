#!/usr/bin/env python3
"""Retrieve a filtered Wikidata seed, respecting public Query Service limits.

One request at a time; 16 UUID prefix slices avoid the public endpoint's
60-second query timeout. Additional slices cover artists without MBIDs using
explicit musical group/occupation or other music-database identifiers.
Each response must be complete; error/timeout bodies are never published.
For broader multilingual and taxonomy-based coverage, the companion builder
can instead process a canonical Wikidata JSON dump locally.
"""
import argparse
import pathlib
import re
import subprocess
import time

HEADER = '?artist\t?name\t?genre\t?genreName\t?mbid\t?alias'
ROW = re.compile(r'^<http://www.wikidata.org/entity/Q[1-9][0-9]*>\t')
TERMS = '''
  ?artist rdfs:label ?name. FILTER(LANG(?name)="en" || LANG(?name)="mul")
  ?genre rdfs:label ?genreName. FILTER(LANG(?genreName)="en")
  OPTIONAL { ?artist skos:altLabel ?alias. FILTER(LANG(?alias)="en" || LANG(?alias)="mul") }
'''
SELECT='SELECT ?artist ?name ?genre ?genreName ?mbid ?alias WHERE {\n'
def query(identity, missing=False):
    return SELECT + identity + ('\n  FILTER NOT EXISTS { ?artist wdt:P434 ?otherMbid }\n  BIND("" AS ?mbid)\n' if missing else '') + TERMS + '}\n'

def slices():
    yield 'music_genres', """SELECT DISTINCT ?genre ?name WHERE {
  { ?genre wdt:P31 wd:Q188451. } UNION { ?genre wdt:P279+ wd:Q188451. }
  ?genre rdfs:label ?name. FILTER(LANG(?name)="en")
}"""
    yield 'genre_parents', """SELECT DISTINCT ?genre ?name ?parent ?parentName WHERE {
  { ?genre wdt:P31 wd:Q188451. } UNION { ?genre wdt:P279+ wd:Q188451. }
  ?genre wdt:P279 ?parent; rdfs:label ?name. FILTER(LANG(?name)="en")
  ?parent rdfs:label ?parentName. FILTER(LANG(?parentName)="en")
}"""
    for prefix in '0123456789abcdef':
        yield 'prefix'+prefix, query('  ?artist wdt:P136 ?genre; wdt:P434 ?mbid.\n  FILTER(STRSTARTS(STR(?mbid),"'+prefix+'"))')
    groups=['Q215380','Q2088357','Q5741069','Q216337','Q13474373']
    occupations=[
        ['Q639669','Q177220','Q488205'],
        ['Q753110','Q183945','Q486748','Q2405480'],
        ['Q130857','Q36834','Q2252262','Q158852'],
        ['Q855091','Q713200','Q2643890'],
    ]
    yield 'groups',query('  VALUES ?kind { '+' '.join('wd:'+g for g in groups)+' }\n  ?artist wdt:P31 ?kind; wdt:P136 ?genre.',True)
    for n,chunk in enumerate(occupations):
        yield 'occupations'+str(n), query('  VALUES ?kind { '+' '.join('wd:'+g for g in chunk)+' }\n  ?artist wdt:P106 ?kind; wdt:P136 ?genre.',True)
    for prop in ('P1953','P1902','P1728','P2850','P2722'):
        yield 'identifier_'+prop,query('  ?artist wdt:'+prop+' ?otherId; wdt:P136 ?genre.',True)

def valid(p):
    expected={'music_genres':('?genre\t?name',2),
              'genre_parents':('?genre\t?name\t?parent\t?parentName',4)}
    header,columns=expected.get(p.stem,(HEADER,6))
    try:
        with p.open(encoding='utf-8') as f:
            if f.readline().rstrip('\n')!=header: return False
            for line in f:
                if not ROW.match(line) or len(line.rstrip('\n').split('\t'))!=columns:
                    return False
            return True # Header-only is a valid empty slice.
    except (OSError, UnicodeError):
        return False

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--output',type=pathlib.Path,required=True)
    ap.add_argument('--user-agent',required=True,help='Descriptive user agent with maintainer contact details')
    ap.add_argument('--only',help='Optional slice-name prefix, for controlled refreshes')
    args=ap.parse_args()
    args.output.mkdir(parents=True,exist_ok=True)
    for name,rq in slices():
        if args.only and not name.startswith(args.only):
            continue
        out=args.output/(name+'.tsv')
        if valid(out):
            print(f'{name}: complete existing slice',flush=True)
            continue
        tmp=out.with_suffix('.tmp')
        start=time.monotonic()
        result=subprocess.run(['curl','--fail','--silent','--show-error',
            '--max-time','110','-G','https://query.wikidata.org/sparql',
            '-H','Accept: text/tab-separated-values','-H','User-Agent: '+args.user_agent,
            '--data-urlencode','query='+rq,'-o',str(tmp)])
        if result.returncode or not valid(tmp):
            raise SystemExit(f'{name}: request failed or incomplete; resume later (no rapid retries)')
        tmp.replace(out)
        elapsed=time.monotonic()-start
        print(f'{name}: {out.stat().st_size:,} bytes in {elapsed:.1f}s',flush=True)
        # Requests remain sequential. Allow other users of the public service
        # time between queries, and never automatically retry failed queries.
        time.sleep(max(3,elapsed*.15))

if __name__=='__main__':
    main()
