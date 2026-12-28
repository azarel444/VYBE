# VYBE artist catalog (schema 1)

VYBE uses a built-in, phone/head-unit friendly index rather than live artist
queries for known, unambiguous artists. The same asset format and public
`ArtistCatalog` reader can be used by VYBE Setter when that feature is built.

## Snapshot and coverage

The bundled December 27, 2026 snapshot is an actual filtered Wikidata Query
Service extraction, not a hand-written sample or a complete Wikidata dump:
16 MBID-prefix slices; musical groups, explicit music occupations and
music-database identifiers for artists without MBIDs; English and multilingual
artist labels/aliases and English genre labels. The Wikidata music-genre
taxonomy (Q188451) and a short reviewed list of musical-form exceptions exclude
unrelated film, literary and other genre claims. A separate P279 graph supplies
verified parent genres. Independently researched additions and their sources
are in `artist_catalog_curated.jsonl`.

See `assets/artist_catalog/manifest.json` for exact counts, scope, snapshot
date, per-shard byte sizes and SHA-256 hashes. Artist and alias associations
come from Wikidata's CC0 structured data:
https://www.wikidata.org/wiki/Wikidata:Database_download .
MusicBrainz IDs in Wikidata or individually verified core artist identities are
CC0; the MusicBrainz supplemental genre-tag dataset has not been copied.
https://musicbrainz.org/doc/MusicBrainz_Database .
Genres for curated additions are independently researched using the listed
public label/artist sources.

## Runtime

* Case/whitespace-normalized exact names or aliases, not fuzzy guesses.
  Multiple distinct identities return an unresolved result unless a trusted
  MusicBrainz artist ID is already available.
* Read a single one of 64 compressed JSON shards using FNV-1a (UTF-8,
  low six bits). Decode off the UI isolate and retain at most four shards.
  No startup import, external database library or full-catalog memory load.
* Each name key maps to one or more [identity, canonical name, MBIDs, raw
  genre labels] rows. Aliases never become separate artist identities.
* Existing genre normalization, deduplication, primary/all rotation, player
  tags and verified Connect transfer remain authoritative. The genre snapshot
  does not imply a ranking of an artist's genres. Sorted raw labels give a
  stable order; parents are used only when no direct genre maps to artwork.
* A catalog hit bypasses the Wikidata service and cooldown. Misses or ambiguous
  names retain the previous verified cache and online lookup path. A known
  artist with no supported image family returns a local unsupported status;
  an explicit Retry can revalidate. Artwork caches take precedence, and a
  single catalog MBID skips the MusicBrainz artist-ID search for fanart and
  clearlogos. Release/album artwork still uses its existing verified lookup.
* Setter can call the same reader on distinct artist names and go directly
  to fanart retrieval for records with one verified MBID. This commit adds
  the reusable data and reader, not a separate Setter UI or online updater.

## Regenerate the catalog

Run from `now_playing` on a development machine with Internet access.
The public Wikidata service is shared: no parallel requests or aggressive
retries. Each response is validated and saved as an independent checkpoint.

```bash
python3 tools/fetch_wikidata_catalog.py --output catalog-query-cache \
  --user-agent 'VYBEArtistCatalog/1.0 (maintainer contact or project URL)'
python3 tools/build_artist_catalog.py \
  --tsv catalog-query-cache/prefix*.tsv catalog-query-cache/groups.tsv \
        catalog-query-cache/occupations*.tsv catalog-query-cache/identifier*.tsv \
  --genre-taxonomy catalog-query-cache/music_genres.tsv \
  --genre-parents catalog-query-cache/genre_parents.tsv \
  --curated tools/artist_catalog_curated.jsonl \
  --directory tools/catalog_directory/*.jsonl \
  --snapshot-date YYYY-MM-DD \
  --scope 'Describe only completed query slices and name/genre language coverage' \
  --output assets/artist_catalog
python3 tools/verify_artist_catalog.py assets/artist_catalog
flutter test test/artist_catalog_test.dart test/genre_fanart_test.dart
```

For a larger Wikidata snapshot, `build_artist_catalog.py --dump path.json.gz`
can stream the canonical item dump twice to resolve artist claims and genre
labels. This requires much more time and bandwidth and is not performed on the
phone or during each APK build. The full dump path has not been used for this
snapshot. Retain taxonomy input to exclude unrelated claims.

Missing artist genre coverage can be expanded by adding sourced JSONL records
with stable QIDs or VYBE IDs, verified names/aliases and MBIDs, and independently
researched genre labels. A curated entry merges with a unique existing MBID
where present; name-only collisions are never silently merged. Future versions
should audit collisions with verified release credits and publish the exact
catalog as an independently versioned update rather than forcing an APK update.

## Finding remaining gaps

A missing artist is a catalog coverage gap, not evidence that the artist is
obscure. Audit real artist-name lists locally, without contacting a provider:

```bash
python3 tools/audit_artist_catalog.py artists.txt --output catalog-gaps.json
```

Supply one artist name per line. The report separates unknown names,
ambiguous identities, absent genre data and absent or non-unique MBIDs.
The last category is independent of genre coverage: a valid offline genre
match does not require an MBID, but an unambiguous MBID can speed artwork
retrieval. Research the unresolved cases using artist biographies, label
pages and verified core identifiers, then add documented curated records.
Do not resolve same-name artists by assuming the most popular candidate.
The December 27 refinement adds overlooked darkwave, synthwave, bass music
and melodic electronic acts, updates Bauhaus with post-punk and Bauhaus 1919,
and handles two reviewed spelling/punctuation variants. This is a targeted
coverage pass, not a claim that every artist is represented.

### Directory-led research

Discovery leads for the next passes:
- https://record.club/genres/vaporwave/artists?page=3 — audit the paginated
  directory; its classifications are leads, not authoritative identities or
  genre assignments. The initial targeted pass researched the 30 names on
  page 3 through independent label, artist and editorial sources.
- https://www.retrosynthrecords.com/synthwave-directory/synthwave-artists-a-z/
  — extensive alphabetic directory with direct artist links. Start with an
  audit of names, then verify specific genres on the linked artist pages.
  A first 12-artist sample has been checked. Do not assume every entry is
  strictly synthwave, or merge identically named artists by name alone.

The same-name R&B performer and Swedish synthwave producer Robert Parker
are separate identities. Both are cataloged; without verified identity data
the exact name returns an unresolved result rather than incorrect genre art.


### Full-directory coverage pass

On December 27 the entire RetroSynth A–Z listing was audited (2,370 distinct
normalized artist names; 2,200 were absent by name before this pass).
The public Record Club vaporwave list was accessible through page 5, giving
150 names. Page 6 redirected to login, so pages 6–14 have not been audited.
Their 261 advertised remaining listings are not assumed to be covered.

Directory-level associations are stored separately in
`tools/catalog_directory/*.jsonl`. They are broad scene classifications
reported by the named directories, NOT individually verified subgenre
profiles or MusicBrainz artist identifiers. The source page and, when
available, its linked artist page are documented per entry. The import is
lower priority than the independently verified data: a matching known name
or alias (including an ambiguous key) is never overwritten. A later
Wikidata or individually curated match suppresses the same-name seed when
the catalog is regenerated. Directory seeds do not invent MBIDs.

The directory pass audits exact names rather than claiming all identities
behind common artist names have been verified. Same-name collisions remain
unresolved pending stronger identity evidence. Individually researched
Lazerhawk and other corrections take precedence over directory seeds.
