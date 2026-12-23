# Searchlight

[![Pub Version](https://img.shields.io/pub/v/searchlight)](https://pub.dev/packages/searchlight)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)
[![style: very good analysis](https://img.shields.io/badge/style-very_good_analysis-B22C89.svg)](https://pub.dev/packages/very_good_analysis)
[![Repository](https://img.shields.io/badge/repository-Jason--Holt--Digital%2Fsearchlight-24292f)](https://github.com/Jason-Holt-Digital/searchlight)
[![Publisher](https://img.shields.io/badge/publisher-jasonholtdigital.com-2b7cff)](https://pub.dev/publishers/jasonholtdigital.com)

Searchlight is a pure Dart full-text search package for Dart and Flutter apps.
It runs locally without a server, platform channels, or bundled native binaries,
with five direct dependencies (`cbor`, `ffi`, `meta`, `snowball_stemmer`,
`unorm_dart`).

All four layers share one query parser (`Query`) and one text analyzer
(`Tokenizer`). Queries such as `"magic missile"` or `grid-based` match the same
way across plain strings, in-memory structured records (`Searchlight`),
crash-safe on-disk segments (`DiskCollection`), and multi-source search filtered
by group and kind (`SearchIndex`).

## Choosing an API

| Use case | API | Platforms |
| --- | --- | --- |
| Filter or mark matches in in-memory strings (titles, tags, bookmarks) | `Query.parse` + `Query.matches` / `Query.ranges` | All Dart platforms (including web) |
| Search structured records with filters, facets, sorting, grouping, pinning, or snapshots | `Searchlight` | All Dart platforms (including web) |
| Search large page corpora on disk (books, manuals, thousands of pages) | `DiskCollection` | Native only (`dart:io` and `dart:ffi`); blocking I/O |
| Search across multiple stores, filtered by group (such as a book) and kind | `SearchIndex` | Records on all platforms; disk pages native only |

## Installation

Requires Dart `^3.14.0`. Add `searchlight` to `pubspec.yaml`.

```yaml
dependencies:
  searchlight: ^0.4.2
```

Add it from the command line instead.

```bash
dart pub add searchlight

# or in a Flutter project
flutter pub add searchlight
```

Import `package:searchlight/searchlight.dart`, the single public library.

## Quick Start

Create an in-memory `Searchlight` database, insert records, search with
`Query.parse`, and slice matched UTF-16 ranges from `hit.matches`.

```dart
import 'package:searchlight/searchlight.dart';

void main() {
  final db = Searchlight.create(
    tokenizer: Tokenizer(stemming: true, useDefaultStopWords: true),
    schema: Schema({
      'title': const TypedField(SchemaType.string),
      'content': const TypedField(SchemaType.string),
      'type': const TypedField(SchemaType.enumType),
    }),
  )
    ..insert({
      'id': 'ember-lance',
      'title': 'Ember Lance',
      'content': 'A focused lance of heat that ignites dry brush.',
      'type': 'spell',
    })
    ..insert({
      'id': 'iron-boar',
      'title': 'Iron Boar',
      'content': 'A plated beast known for explosive charges.',
      'type': 'monster',
    });

  final results = db.search(
    query: Query.parse('igniting bru'),
    properties: const ['title', 'content'],
  );

  for (final hit in results.hits) {
    final title = hit.document.getString('title');
    final content = hit.document.getString('content');
    final ranges = hit.matches['content'] ?? const <({int start, int end})>[];
    final words = [
      for (final r in ranges) content.substring(r.start, r.end),
    ];
    print('$title (${hit.score.toStringAsFixed(2)}): $words');
    // Ember Lance (...): [ignites, brush]
  }
}
```

### Tokenizer Defaults

Each entry point sets its own default analyzer options.

| Entry point | Default `language` | Default `stemming` | Default stop words |
| --- | --- | --- | --- |
| `Query.parse` | `'english'` | `true` | Built-in English |
| `DiskCollection.open` | `'english'` | `true` | Built-in English (pages indexed with stop words kept) |
| `Searchlight.create` | `'english'` | `false` | None |
| `Tokenizer()` | `'english'` | `false` | None |

Pass `tokenizer: Tokenizer(stemming: true, useDefaultStopWords: true)` to
`Searchlight.create` so `Searchlight`, `Query.parse`, and `DiskCollection.open`
match identically. `tokenizer` is the only text-analysis parameter on
`Searchlight.create`, and snapshots record it. A custom `stemmer` callback
cannot be recorded. `toJson`, `serialize`, and `persist` throw
`SerializationException` for it, and `DiskCollection.open` throws
`ArgumentError` for a custom `stemmer` or skip properties.

## Queries and Text Analysis

### Query Rules (`Query.parse`)

`Query.parse(input, {Tokenizer? tokenizer})` parses user input into
`QueryClause` entries evaluated identically by `Query.matches`, `Query.ranges`,
`Searchlight.search`, `DiskCollection.search`, and `SearchIndex.search`.

- **Every word is required.** A document or page matches when at least one field
  satisfies every clause.
- **Quoted text is a phrase.** Straight (`"..."`) or curly (`“...”`) quotes
  require words in order at the same spacing (dropped stop words still advance
  word position). An unclosed quote runs to the end of input.
- **Hyphenated words act as phrases.** `grid-based` (using `-`, `U+2010`, or
  `U+2011` between letters) parses as a phrase of its parts and matches both
  `grid-based` and `grid based`. Indexing also emits the joined form
  (`gridbased`), so searching `gridbased` matches `grid-based`.
- **Only the last unquoted clause matches as a prefix.** `fire bal` matches
  `ball` and `ballista`, while `fir ball` requires whole-word `fir`. Trailing
  punctuation and stop words keep the prefix on the last real word (`fireb ?`
  and `bag of` prefix-match `fireb` and `bag`). Quote a word (`"fire"`) to
  disable prefix matching.
- **Punctuation splits words and is otherwise ignored.** `d12+` searches for
  `d12`; `str/dex` searches for both `str` and `dex`; `owlbear's` splits into
  `owlbear` and `s`.
- **Stop words drop out unless they make up the entire query.** A query like
  `the` or `a` searches for that exact word with no prefix.
- **Blank or punctuation-only input produces an empty query.** `query.isEmpty`
  is `true`, and an empty query matches nothing.

### Matching Strings and Finding Ranges (`Query.matches`, `Query.ranges`)

Call `Query.matches` on strings in memory without maintaining an index. Call
`Query.ranges` to get sorted, merged UTF-16 ranges of matched words using the
same tokenizer, including stemmed and diacritic-folded forms. Unlike `matches`,
`ranges` includes matches for any clause even when another clause does not match
in that string, so partial excerpts keep their highlights.

```dart
import 'package:searchlight/searchlight.dart';

void main() {
  final titles = [
    'Grid-Based Combat',
    'Magic Missile and Other Spells',
    'The Wandering Merchant',
  ];

  final query = Query.parse('"magic missile"');
  for (final title in titles) {
    if (!query.matches(title)) continue;
    final words = [
      for (final r in query.ranges(title)) title.substring(r.start, r.end),
    ];
    print('$title -> $words');
    // Magic Missile and Other Spells -> [Magic, Missile]
  }
}
```

### Tokenizer Configuration (`Tokenizer`)

`Tokenizer` splits text into runs of Unicode letters, combining marks, and
digits across 30 supported languages. Passing an unsupported language throws
`ArgumentError`.

- **Language names and codes.** `Tokenizer(language: ...)` accepts full names
  (`'english'`, `'german'`) or 11 two-letter codes (`en`, `de`, `es`, `fi`,
  `fr`, `it`, `nl`, `no`, `pt`, `ru`, `sv`). `Tokenizer.language` and
  `Searchlight.language` return the full name. `Tokenizer.tokenize(language:)`
  also accepts two-letter codes and throws `ArgumentError` if the language does
  not match the tokenizer.
- **Diacritic folding runs before stemming.** Combining marks strip across
  Unicode and `ß` folds to `ss` (`Jérémie` matches `jeremie`; `Straße` matches
  `strasse`).
- **Hyphenated words.** `analyze` emits the joined form (`joined: true`)
  followed by each part (`grid-based` yields `gridbased`, `grid`, and `based`).
- **Built-in Snowball stemmers.** Built-in stemmers cover 25 languages. For the
  5 supported languages without one (`bulgarian`, `czech`, `sanskrit`,
  `slovenian`, `ukrainian`), `stemming: true` leaves `stemmingEnabled == false`
  unless you pass a custom `stemmer` callback.
- **Stop words.** Built-in lists cover 28 languages via `stopWordsForLanguage`
  (all supported languages except `czech` and `slovenian`), enabled with
  `useDefaultStopWords: true` when `stopWords` is omitted. Standalone
  `japaneseStopWords` and `chineseStopWords` sets can be passed as `.toList()` via
  `stopWords:`. Passing an empty `stopWords` list disables stop-word filtering.
- **Skip properties and duplicates.** `tokenizeSkipProperties` and
  `stemmerSkipProperties` are stored as unmodifiable copies. `allowDuplicates`
  controls whether `tokenize` keeps repeated terms.
- **`analyze` and `tokenize`.** `Tokenizer.analyze` returns `List<Token>` with
  UTF-16 `start` and `end` offsets, word `position` (counting dropped stop words
  so phrase spacing stays intact), `joined`, and `stopWord` (when
  `keepStopWords: true`). `Tokenizer.tokenize` returns deduplicated
  `List<String>` unless `allowDuplicates: true`.
- **Query re-parsing.** `Searchlight.search` and `DiskCollection.search`
  re-parse `query.input` with their own tokenizer so indexed terms and query
  terms always match.

```dart
import 'package:searchlight/searchlight.dart';

void main() {
  final tokenizer = Tokenizer(
    language: 'en',
    stemming: true,
    useDefaultStopWords: true,
  );
  for (final token in tokenizer.analyze('Grid-based spells')) {
    print(
      '${token.term} [${token.start}..${token.end}] '
      'pos=${token.position}${token.joined ? ' (joined)' : ''}',
    );
  }
}
```

## Record Database (`Searchlight`)

`Searchlight` indexes structured records in memory and supports full-text
search, filters, facets, sorting, grouping, pinning, and JSON/CBOR snapshots.

### Schema

`Schema` validates field definitions on construction and throws
`SchemaValidationException` for an empty schema or an empty `NestedField`. Only
schema-declared fields are indexed, filtered, sorted, grouped, or faceted.
Missing or `null` values are allowed; wrong types throw
`DocumentValidationException`. Undeclared keys (such as `id` or display-only
fields) stay on the `Document` without being indexed.

| `SchemaType` / field | Dart value | Supported operations |
| --- | --- | --- |
| `SchemaType.string` | `String` | Full-text `properties`, `sortBy`, `groupBy`, `facets` (with `sort`/`offset`/`limit`), `where` (`eq`, `inFilter` exact token match; unsupported in `pt15`) |
| `SchemaType.number` | `num` | `where` (`eq`, `gt`, `gte`, `lt`, `lte`, `between`), `sortBy`, `groupBy`, range `facets` (`ranges` required) |
| `SchemaType.boolean` | `bool` | `where` (`eq`), `sortBy`, `groupBy`, `facets` |
| `SchemaType.enumType` | `String` or `num` | `where` (`eq`, `inFilter`, `ninFilter`), `facets`, `SearchIndex` `group`/`kind` fields (`String` values) |
| `SchemaType.geopoint` | `GeoPoint` | `where` (`geoRadius`, `geoPolygon`) with inverse-distance scoring on geo-only searches |
| `SchemaType.stringArray` | `List<String>` | `where` (`eq`, `inFilter`; unsupported in `pt15`), `facets` (cannot be passed in `properties`) |
| `SchemaType.numberArray` | `List<num>` | `where` (`eq`, `gt`, `gte`, `lt`, `lte`, `between`), range `facets` (`ranges` required) |
| `SchemaType.booleanArray` | `List<bool>` | `where` (`eq`), `facets` |
| `SchemaType.enumArray` | `List<String>` or `List<num>` | `where` (`filterContainsAll`, `filterContainsAny`), `facets` |
| `NestedField` | `Map<String, Object?>` | Dot-path child fields (such as `'meta.rating'`) |

### Writing and Reading Records

Documents use `String` IDs. When `data['id']` is omitted, `Searchlight`
generates a string ID and returns it.

- **`insert(data)` and `insertMultiple(docs)`.** Throw
  `DocumentValidationException` on schema mismatch, non-string `id`, or
  duplicate ID. `insertMultiple` aborts on the first error without rolling back
  earlier inserts.
- **`update(id, newDoc)` and `updateMultiple(ids, newDocs)`.** `update` removes
  `id` (no-op if absent) and inserts `newDoc`. Include `'id': id` in `newDoc` to
  keep the same ID; if `newDoc` fails validation, the old document stays
  removed. `updateMultiple` validates all `newDocs` before removing any.
- **`upsert(data)` and `upsertMultiple(docs)`.** Update existing IDs and insert
  new ones. `upsertMultiple` validates all documents before modifying state.
- **`patch(id, fields)`.** Shallow-merges `fields` into the existing document,
  validates before modifying, and replaces it. Throws
  `DocumentNotFoundException` if `id` is missing.
- **Removal.** `remove(id)` returns `bool`, `removeMultiple(ids)` returns the
  removed `int` count, and `clear()` removes every document.
- **Reads.** `getById(id)` returns `Document?`; `count` and `isEmpty` report
  stored document count. `Document` provides throwing getters (`getString`,
  `getNumber`, `getBool`, `getStringList`, `getNumberList`, `getGeoPoint`,
  `getNested`), nullable getters (`tryGetString`, `tryGetNumber`, `tryGetBool`),
  and `toMap()` (shallowly unmodifiable).

### Searching, Filters, Facets, and Grouping

```dart
import 'package:searchlight/searchlight.dart';

void searchCatalog(Searchlight db) {
  final result = db.search(
    query: Query.parse('ember'),
    properties: const ['title', 'content'],
    boost: const {'title': 3.0},
    where: {
      'type': eq('spell'),
      'level': between(1, 5),
    },
    sortBy: const SortBy(field: 'title', order: SortOrder.asc),
    facets: {
      'type': const FacetConfig(),
      'level': const FacetConfig(
        ranges: [
          NumberFacetRange(from: 1, to: 3),
          NumberFacetRange(from: 4, to: 9),
        ],
      ),
    },
    groupBy: const GroupBy(field: 'level', limit: 5),
    limit: 20,
  );

  print('${result.count} hits in ${result.elapsed.formatted}');
}
```

#### Contracts and Failure Modes

- **`query: null` vs empty `Query`.** Omitting `query` (or passing `null`)
  returns every document passing `where`. Passing `Query.parse('')` returns zero
  hits.
- **`properties` and `boost`.** `properties` defaults to all `SchemaType.string`
  fields. Passing a non-string or `stringArray` field throws `QueryException`.
  Each `boost` multiplier must be `> 0` (`QueryException` otherwise).
- **`tokenizeSkipProperties`.** Listed string fields index each value as one
  normalized term without splitting or lowercasing. A query matches when its
  unquoted input equals the term, or begins it when the query ends with a prefix
  clause.
- **Pagination defaults.** `limit` defaults to `10` and `offset` defaults to
  `0`.
- **`hit.matches`.** `Map<String, List<({int start, int end})>>` of sorted,
  non-overlapping UTF-16 ranges into each matching field's text. Only fields
  that satisfy the whole query appear. Empty when `query == null`.
- **Filters (`where`).** Top-level entries are ANDed. Filter helpers are `eq`,
  `gt`, `gte`, `lt`, `lte`, `between`, `inFilter`, `ninFilter`,
  `filterContainsAll`, `filterContainsAny`, `geoRadius` (`DistanceUnit` values
  `cm`, `m` default, `km`, `mi`, `yd`, `ft`), `geoPolygon`, `and`, `or`, and
  `not`. A geo-only search (`query: null` with a single `geoRadius` or
  `geoPolygon` filter) scores hits by inverse distance. Unknown fields or
  incompatible operators throw `QueryException`.
- **Facets and grouping.** Both run on the full result set before pagination.
  For `SchemaType.string` facets, `FacetConfig.sort`, `offset`, and `limit`
  slice sorted entries as `sublist(offset, limit)` (`limit` is an exclusive end
  index, not a count). `number` and `numberArray` facets require `ranges`.
  `sortBy` and `groupBy` accept `string`, `number`, and `boolean` fields only
  (`QueryException` otherwise). Use `GroupBy.properties` for multi-field
  grouping and optional `GroupReduce`.
- **Pinning.** Manage query-triggered promotions with `insertPin`, `updatePin`,
  `deletePin`, `getPin`, and `getAllPins`.

### Ranking Algorithms

Pick an algorithm in `Searchlight.create` or rebuild into a new database with
`reindex`.

- `SearchAlgorithm.bm25` (default) provides general-purpose relevance ranking
  with full feature support.
- `SearchAlgorithm.qps` provides proximity-aware scoring.
- `SearchAlgorithm.pt15` provides position-aware scoring favoring early tokens.
  String-field `where` filters throw `QueryException`.

```dart
import 'package:searchlight/searchlight.dart';

Searchlight buildWithQps(Schema schema) {
  final db = Searchlight.create(schema: schema);
  return db.reindex(algorithm: SearchAlgorithm.qps);
}
```

`reindex` copies all documents and pinning rules into a new instance with the
same tokenizer, plugins, and components, leaving the original unchanged.

### Persistence

Persist a `Searchlight` database as CBOR (default) or JSON and restore it on
later launches.

```dart
import 'package:searchlight/searchlight.dart';

Future<void> saveAndRestore(Searchlight db, String path) async {
  final storage = FileStorage(path: path);
  await db.persist(storage: storage);

  final restored = await Searchlight.restore(storage: storage);
  final hits = restored.search(query: Query.parse('ember')).hits;
  print('Restored ${restored.count} docs, found ${hits.length}');
}
```

- Pass `format: PersistenceFormat.json` to both `persist` and `restore` for JSON
  instead of CBOR. `restore` throws `StorageException` when `storage.load()`
  returns `null`.
- For web or custom stores, implement `SearchlightStorage`, or call `toJson()`
  and `Searchlight.fromJson(...)`, or CBOR `serialize()` and
  `Searchlight.deserialize(...)`.
- Snapshots round-trip the tokenizer (`language`, `stemming`, `stopWords`,
  `allowDuplicates`, `tokenizeSkipProperties`, and `stemmerSkipProperties`). A
  tokenizer with a custom `stemmer` callback throws `SerializationException` on
  `toJson`, `serialize`, and `persist`.
- The snapshot format version is `currentFormatVersion` (`3`), so snapshots
  written by 0.3.x restore directly.

## On-Disk Search (`DiskCollection`)

`DiskCollection` stores page text and inverted indexes on disk as immutable
binary segment files (`segments/*.seg`) alongside `manifest.json`. Pages are
organized into groups (such as one group per book). Segment dictionaries load
lazily into memory on first read while postings and stored text stay on disk.

```dart
import 'package:searchlight/searchlight.dart';

void indexAndSearchPages(String directory) {
  final pages = DiskCollection.open(directory);
  if (pages.needsRebuild) {
    // Re-add every group missing or not complete in pages.groups.
  }

  pages
    // Replace a whole group at once (one group per book).
    ..replaceGroup('srd', [
      DiskPage(1, const {'text': 'Cast magic missile at the goblin.'}),
      DiskPage(2, const {'text': 'Fireball deals fire damage in a sphere.'}),
    ])
    // Or stream a large book in numbered batches that survive crashes.
    ..putBatch('fate', 0, [
      DiskPage(1, const {'text': 'Aspects can be compelled for a fate point.'}),
    ])
    ..putBatch('fate', 1, [
      DiskPage(2, const {'text': 'Overcome obstacles with four actions.'}),
    ])
    ..finishGroup('fate');

  final first = pages.search(
    Query.parse('"magic missile"'),
    groups: const {'srd'},
    limit: 20,
  );

  for (final hit in first.hits) {
    final fields = pages.pageText(hit.group, hit.page);
    print('${hit.group} p.${hit.page}: ${hit.matches}');
    print(fields?['text']);
  }

  if (first.next case final cursor?) {
    final second = pages.search(
      Query.parse('"magic missile"'),
      groups: const {'srd'},
      limit: 20,
      after: cursor,
    );
    print('Next page hits: ${second.hits.length}');
  }
}
```

### Writing and Concurrency

- **Whole or resumable batched writes.** `DiskCollection.open(directory)`
  creates `directory` if missing. `replaceGroup(group, pages)` writes a group as
  one complete segment; `removeGroup(group)` removes it (no-op if absent). For
  large inputs, call `putBatch(group, batch, pages)` (`batch >= 0`, replacing
  any existing batch with that number) followed by `finishGroup(group)`. Each
  committed batch is immediately searchable. Inspect `groups[id]` (`DiskGroup`
  with `complete`, `batches`, and `pages`) to resume interrupted work.
- **Write preconditions.** Negative `batch` or page numbers throw `RangeError`
  (`ArgumentError`). Duplicate page numbers within a group throw
  `ArgumentError`. `putBatch` throws `StateError` if the group is already
  complete. `finishGroup` throws `StateError` if the group does not exist, and
  does nothing if the group is complete or still lacks a dropped damaged batch.
- **Crash-safe atomic commits.** Writes create `.tmp` files, rename the new
  segment and `manifest.json` atomically (with directory `fsync` on POSIX), and
  sweep obsolete segment files. A crash at any step leaves the last committed
  state readable.
- **Multi-isolate and multi-process locking.** Writes hold an exclusive lock on
  `write.lock` (`flock` on POSIX, `LockFileEx` on Windows) and reread the
  manifest under the lock so concurrent writers preserve each other's groups.
  Readers do not lock. Call `refresh()` to see writes made by other instances.
  Windows refuses to replace a file that is open and to open one that is being
  replaced, so there a refused read or write is retried for about a quarter of
  a second before it throws.

### Searching and Pagination

- **Whole-collection BM25.** `search(query, {groups, limit = 50, after})` ranks
  by BM25 across the full collection (`groups:` filters hits without changing
  scores; negative `limit` throws `RangeError`). Hits sort by score descending,
  then `group`, then `page`.
- **Results and stored text.** `DiskSearchResult` returns unmodifiable `hits`
  (each with UTF-16 `matches`), `total`, `countsByGroup` (both across all result
  pages), `next`, and `cursorAfter(hit)` (throws `ArgumentError` if `hit` is not
  on that page). Call `pageText(group, page)` to read stored fields
  (`Map<String, String>?`, unmodifiable).
- **Cursor invalidation.** Passing `after` throws `StateError` if a write,
  `refresh()`, or a dropped damaged segment changed the collection state.
  Restart from the first page (`after: null`).

### Rebuilds and Damaged Files

- **Format, analyzer, or manifest mismatch.** When `manifest.json` has a
  different format version, different analyzer (`Tokenizer.analyzerVersion`,
  `language`, or `stemming`), or corrupt JSON, `open` and `refresh` open empty
  (`groups` is empty) with `needsRebuild == true`. Re-index all groups; the next
  write starts a fresh index and clears `needsRebuild`. Stop-word settings do
  not trigger a rebuild because pages are indexed with stop words kept.
- **Unsupported tokenizer options.** `open` throws `ArgumentError` for a
  tokenizer with a custom `stemmer` or skip properties
  (`tokenizeSkipProperties` or `stemmerSkipProperties`), which the manifest
  cannot record.
- **Missing or damaged segment files.** Segments validate lazily when `search`,
  `pageText`, `putBatch`, or `finishGroup` reads them (not on `open`). Instead
  of crashing or clearing the collection, `DiskCollection` drops only the
  failing segment file. Its group loses that batch (or all pages if it was
  complete) and becomes incomplete (`complete == false`), while every other
  group and batch stays searchable.
- **Persisted loss tracking.** `needsRebuild` becomes `true` and the drop is
  committed to `manifest.json` under `write.lock` right away (including on
  searches and on writes that later throw for another reason). If committing
  fails (for example, in a read-only directory), reads still complete without
  the dropped file while `needsRebuild` stays `true` in memory and the drop
  remains pending for the next read or write.
- **Repairing affected groups.** `needsRebuild` stays `true` across opens, and
  `finishGroup` leaves an affected group incomplete, until every affected group
  is replaced with `replaceGroup`, removed with `removeGroup`, or given its
  dropped batches again with `putBatch`. A complete group is stored as batch
  `0`. Calling `putBatch(group, 0, ...)` starts it over as a batched group
  (which still needs its other batches and `finishGroup`), while `replaceGroup`
  restores it in one call.
- **File system failures.** Unwritable directories, full disks, and lock
  failures throw `FileSystemException`.

### Operational Rules

- **Run off the UI isolate.** `open`, `refresh`, `search`, `pageText`, and every
  write perform synchronous blocking file I/O, and writes block on `write.lock`.
  Keep a long-lived worker isolate in Flutter apps so segment dictionaries stay
  loaded between searches.
- **Native platforms only.** `DiskCollection` requires `dart:io` and `dart:ffi`.
  On the web, `DiskCollection.open` throws `UnsupportedError`.

## Multi-Source Search (`SearchIndex`)

`SearchIndex` runs one `Query` across multiple retrievers (`Retriever.records`
and `Retriever.pages`). Each retriever keeps its own order and retrievers
interleave by rank (first hit of each, then second of each, in the order listed
in `SearchIndex`). Hits carry `group` (such as a book ID) and `kind`, and
`groups:` and `kinds:` keep only matching hits. `SearchIndexHit.score` is the
retriever's own score and is not comparable across retrievers. To rank one scope
(such as the open book) above the rest, run one search per scope.

```dart
import 'package:searchlight/searchlight.dart';

void searchLibrary(String pagesDir) {
  final notes = Searchlight.create(
    tokenizer: Tokenizer(stemming: true, useDefaultStopWords: true),
    schema: Schema({
      'kind': const TypedField(SchemaType.enumType),
      'bookId': const TypedField(SchemaType.enumType),
      'page': const TypedField(SchemaType.number),
      'title': const TypedField(SchemaType.string),
      'body': const TypedField(SchemaType.string),
    }),
  )..insert({
      'id': 'note:frightened',
      'kind': 'note',
      'bookId': 'srd',
      'page': 358,
      'title': 'Frightened',
      'body': 'Disadvantage while the source of fear is in sight.',
    });

  final pages = DiskCollection.open(pagesDir)
    ..replaceGroup('srd', [
      DiskPage(358, const {'text': 'A frightened creature fears its source.'}),
    ])
    ..replaceGroup('fate', [
      DiskPage(12, const {'text': "Compel a character's fear of the dark."}),
    ]);

  final index = SearchIndex([
    Retriever.records(notes, group: 'bookId', kind: 'kind', page: 'page'),
    Retriever.pages(pages),
  ]);

  final first = index.search(Query.parse('fear'), limit: 20);

  for (final hit in first.hits) {
    print('${hit.kind} | ${hit.group} p.${hit.page}');
  }
  print('Counts by book: ${first.countsByGroup}');

  // Filter all retrievers at once (for example, one book only).
  final thisBookOnly = index.search(
    Query.parse('fear'),
    groups: const {'srd'},
    kinds: const {'page', 'note'},
  );
  print('Counts by kind: ${thisBookOnly.countsByKind}');

  // Page across retrievers with one cursor.
  if (first.next case final cursor?) {
    final more = index.search(Query.parse('fear'), after: cursor);
    print('Next page hits: ${more.hits.length}');
  }
}
```

### Contracts and Failure Modes

- **`Retriever.records(db, {group, kind, page})` schema contract.** `group` and
  `kind` name top-level fields declared as `SchemaType.enumType` with `String`
  values (numeric enum values are treated as absent). An undeclared, nested, or
  other-typed field throws `ArgumentError`. Without `group`, `groups:` matches
  no record; without `kind`, `kinds:` matches none. Optional `page` names a
  numeric field converted to `SearchIndexHit.page` via `toInt()`.
- **No pinning rules.** `SearchIndex.search` throws `StateError` if any
  `Retriever.records` database has pinning rules.
- **`Retriever.pages(collection, {String kind = 'page'})`.** Uses the
  collection's group as `group`, sets `id == '$kind:$group:$page'` and
  `document == null`, and returns UTF-16 `matches` into
  `collection.pageText(hit.group!, hit.page!)`. Blocks on file I/O.
- **Pagination and counts.** `limit` defaults to `50` (`RangeError` if
  negative). `total`, `countsByGroup`, and `countsByKind` span every page
  (scoped to `groups` and `kinds` when given; hits without a group or kind are
  not counted in those maps). Pass `limit: 0` for counts only (`hits` is empty
  and `next` is `null`).
- **Cursor safety.** Pass a `SearchIndexCursor` with the same query and filters.
  A cursor from an index with a different retriever count throws
  `ArgumentError`. If a retriever whose hits were already returned changes,
  continuing throws `StateError`; a retriever with no hits returned yet starts
  from its new state.

### Searching with a Query Vector (`Retriever.vectors`, `HybridMerge`)

`Retriever.vectors(collection, {String kind = 'page'})` searches a
`VectorCollection` (one int8 vector per page, from an embedding model such as
multilingual-e5-small; `searchlight_semantic` produces them). Its hit ids are
`'$kind:$group:$page'`, so they meet `Retriever.pages` hits of the same kind.
It finds nothing unless `search` gets the query's embedding:

```dart
final index = SearchIndex([
  Retriever.pages(pages),
  Retriever.vectors(vectors),
]);
final result = index.search(Query.parse('how do I hide'), vector: queryVector);
for (final hit in result.hits) {
  print('${hit.id} ${hit.vectorOnly ? '(meaning only)' : ''}');
}
```

- **Merge.** The first window (text ranks 1 to 200, vector ranks 1 to
  `HybridMerge.vectorLimit`) is merged by reciprocal rank fusion:
  `1 / (k + text rank) + vectorWeight / (k + vector rank)`, a page both found
  counted once. When `Retriever.pages` finds at least 5 pages (records do not
  count), the top `protectTop` text hits keep their text ranks, so no page
  vectors found or raised can pass them. `minMargin` drops vector hits that do not beat the median of the
  query's top vector hits by that much, and the remaining vector hits are
  ranked again from 1. After the window, text continues in its own order,
  skipping pages already shown.
- **Hits.** `score` changes meaning where the window ends: hits in the window
  carry the merged score (a small number such as 0.03), hits after it their
  retriever's own score. Compare scores only on one side of that edge. A hit
  with `vectorOnly` has
  `matches` from `Query.ranges` on the page's stored text (from a
  `Retriever.pages` of the same kind), so query words it contains are marked.
- **Counts.** `countsByGroup` and `countsByKind` count text hits;
  `vectorOnlyByGroup` counts the rest; `total` adds both.
- **Cursors.** A cursor from a search with a vector needs one too, and the
  reverse (`ArgumentError`). It throws `StateError` once the
  `VectorCollection` changes, or a text store changes while the window is
  being paged.
- **Rebuilds.** A `VectorCollection` directory written with another
  `VectorSpec`, or with an unreadable manifest, opens empty with
  `needsRebuild` true. It stays true across writes and reopens until the
  indexer has written every group again and calls `finishRebuild()`.
- Without `vector`, `search` is text only and returns what it returned before.
  An index holds at most one `Retriever.vectors`.

## Platform Support and Scope

| Feature | Mobile, Desktop, Dart VM | Web (`dart2js` / `dart2wasm`) |
| --- | --- | --- |
| `Query` and `Tokenizer` | Supported | Supported |
| `Searchlight`, `toJson`/`fromJson`, CBOR `serialize`/`deserialize` | Supported | Supported |
| `SearchIndex` with `Retriever.records` | Supported | Supported |
| `FileStorage` | Supported | Compiles; `save` and `load` complete with `UnsupportedError` |
| `DiskCollection` and `Retriever.pages` | Supported (blocking I/O) | Compiles; `DiskCollection.open` throws `UnsupportedError` |
| `VectorCollection` and `Retriever.vectors` | Supported; `open` blocks on I/O | `VectorCollection.memory` supported; `open` throws `UnsupportedError` |

To share one `SearchIndex` across native and web for PDF pages, use
`searchlight_pdf`'s `PdfPageIndex`, with `PdfPageIndex.disk` on native platforms
and `PdfPageIndex.memory` on the web, chosen behind a conditional import
(`if (dart.library.js_interop)`). Both give the same hits through
`pages.retriever`. See
[`example/lib/src/book_pages.dart`](example/lib/src/book_pages.dart) for a
working implementation.

This package omits the following.

- No PDF, HTML, Markdown, CSV, or XML parsers (inserting raw markup indexes tags
  and syntax as plain text; strip or extract text first)
- No OCR or Flutter UI widgets
- No embedding model (`VectorCollection` stores vectors that
  `searchlight_semantic` or your own model produces)

## Examples and Companion Packages

### Flutter Example App (`example/`)

The [`example/`](example/README.md) Flutter app runs on macOS and the web. It
indexes two openly licensed PDF rulebooks (the 5.1 Systems Reference Document
and the Fate Core SRD, ~560 pages total) alongside sample notes through one
`SearchIndex`. Users can scope queries to a book, the Rulebooks Set, or the
library, page past 100 hits with `SearchIndexCursor`, and inspect match
rectangles on PDF pages (including words hyphenated across line breaks) drawn
with `searchlight_pdf` and `pdfrx`.

The bundled PDFs live in git and are excluded from the pub.dev archive. Run
`sh tool/build_books.sh` from `example/` to rebuild them from source.

### Companion Packages

- **[`searchlight_pdf`](https://github.com/Jason-Holt-Digital/searchlight_pdf).**
  Normalizes PDF text extraction quirks (line-break hyphens, letter-spaced
  headings, ligatures), provides `PdfPageIndex` for 32-page resumable
  indexing on disk (`DiskCollection`) or in memory, and maps `matches` ranges back to
  PDF page line rectangles (`matchBoxes`).
- **[`searchlight_highlight`](https://pub.dev/packages/searchlight_highlight).**
  Standalone excerpt trimming and HTML `<mark>` output (optional when
  `hit.matches` UTF-16 ranges are enough).
- **[`searchlight_parsedoc`](https://pub.dev/packages/searchlight_parsedoc).**
  HTML and Markdown text extraction helpers for turning documents into
  `Searchlight` records.

### How Tome Keeper Uses Searchlight

Tome Keeper, a Flutter tabletop RPG PDF reader, uses all four layers together.

- **Book text search.** `searchlight_pdf`'s `PdfPageIndex.disk` indexes PDFs in
  32-page resumable batches into a `DiskCollection`. A long-lived worker isolate
  runs `SearchIndex([pages.retriever])`, queries per-book match
  counts with `limit: 0`, reads excerpt text via `pageText`, and caches per-page
  `matches` ranges for the active book and query.
- **Reader records search.** An in-memory `Searchlight` database (built on a
  background isolate with `Tokenizer(stemming: true, useDefaultStopWords: true)`)
  indexes highlights, bookmarks, page tags, PDF table-of-contents entries,
  books, book sets, Boards, and clips. The schema declares only `kind`,
  `bookId` (`SchemaType.enumType`), `text`, and `detail` (`SchemaType.string`),
  leaving display and sort fields (`page`, `position`, `count`, `display`)
  unindexed on each `Document`. Table update streams apply incremental
  `insert`, `update`, and `remove` writes, and queries run through
  `SearchIndex([Retriever.records(records, group: 'bookId', kind: 'kind')])`
  with `kinds` and `groups` filters.
- **Help search.** An in-memory `Searchlight` database with stemming and
  built-in stop words indexes plain-text Help sections with field boosts
  (`title: 5`, `heading: 3`, `keywords: 2`) and slices highlighted snippets
  directly from `SearchHit.matches`.
- **In-memory list filtering.** `Query.parse(input).matches(...)` filters small
  UI lists (books, book sets, Boards, clips, tag icons, and import catalogs)
  without maintaining an index.

## Extensions

Pass `plugins` (`List<SearchlightPlugin<Object?>>`) or `components`
(`SearchlightComponents`) to `Searchlight.create`, `Searchlight.fromJson`,
`Searchlight.deserialize`, and `Searchlight.restore`.

- **Dispatched lifecycle hooks (`SearchlightPlugin`).** `afterCreate`,
  `beforeInsert`, `afterInsert`, `beforeRemove`, `afterRemove`, `beforeUpdate`,
  `afterUpdate`, `beforeUpsert`, `afterUpsert`, `afterInsertMultiple`,
  `beforeRemoveMultiple`, `afterRemoveMultiple`, `beforeUpdateMultiple`,
  `afterUpdateMultiple`, `beforeUpsertMultiple`, `afterUpsertMultiple`,
  `beforeSearch`, and `afterSearch`.
- **Component overrides (`SearchlightComponents` or `SearchlightPlugin.getComponents`).**
  `index` (creating an `IndexManager`), `sorter`, `documentsStore`, `pinning`,
  `validateSchema`, `getDocumentIndexId`, `getDocumentProperties`, and
  `formatElapsedTime`.

### Contracts and Failure Modes

- Hook typedefs return `void`. Registering an `async` hook throws
  `UnsupportedError` before mutations or search run.
- Duplicate plugin names or conflicting component registrations throw
  `ExtensionResolutionException`.
- Snapshots record plugin names (in order) and component IDs (`index`, `sorter`,
  `documentsStore`, `pinning`). Restoring with a different plugin or component
  graph throws `SerializationException`.
- `SearchHit.matches` omits ranges for any field whose value returned by
  `getDocumentProperties` differs from the value stored on the document.

See [searchlight-extension-status.md](https://github.com/Jason-Holt-Digital/searchlight/blob/main/docs/research/searchlight-extension-status.md)
for the compatibility matrix.

## Upgrading from 0.3.x to 0.4.0

| 0.3.x | 0.4.0 | Notes |
| --- | --- | --- |
| `Searchlight.create(language: 'german', stemming: true, ...)` | `Searchlight.create(tokenizer: Tokenizer(language: 'german', stemming: true, ...))` | `language`, `stemming`, `stemmer`, `stopWords`, `useDefaultStopWords`, `allowDuplicates`, `tokenizeSkipProperties`, and `stemmerSkipProperties` moved to `Tokenizer` with the same parameter names. |
| `Searchlight.create(schema: s, components: SearchlightComponents(tokenizer: t))` | `Searchlight.create(schema: s, tokenizer: t)` | `SearchlightComponents.tokenizer` removed. |
| `Retriever.records(db)` | `Retriever.records(db, group: 'bookId', kind: 'kind', page: 'page')` | Name top-level `SchemaType.enumType` fields for `group` and `kind` (`ArgumentError` otherwise) and optional numeric `page`. |
| `index.search(query, SearchContext.library, bookIds: ids)` | `index.search(query, groups: ids)` | `SearchContext` and `ContextTier` removed. Run one search per scope to rank the open book above the rest. |
| `hit.bookId` / `hit.tier` on `SearchIndexHit` | `hit.group` | `bookId` and `tier` removed. |
| `result.countsByBook` on `SearchIndexResult` | `result.countsByGroup` | `countsByBook` removed. |
| `result.countsByBook` / `result.countsByKind` on `SearchResult` | `SearchIndex([Retriever.records(...)]).search(query, limit: 0)` | Removed from `SearchResult`. Use `SearchIndex` with `limit: 0` for counts. |
| `collection.search(query, tiers: ...)` / `DiskHit.tier` | One `collection.search(query, groups: ...)` per scope | `tiers:` and `DiskHit.tier` removed. `groups:` filters, so search once per tier to keep ranking by tier. |
| `db.language == 'en'`, or `'en'` in a search hook's `language` | `db.language == 'english'` | `Searchlight.language` and the hook `language` are full names. |
| Hook typedefs returning `FutureOr<void>`; `beforeInsertMultiple`, `beforeLoad`, `afterLoad`, `SearchlightLoadHook` | Hook typedefs returning `void` | Unused hooks and `SearchlightLoadHook` removed. |
| `db.dispose()` | Remove call | `Searchlight.dispose` was a no-op and is removed. |
| `DiskCollection.open(dir, tokenizer: customStemmerOrSkips)` | Built-in stemmer with no skip properties | `DiskCollection.open` throws `ArgumentError` for a custom `stemmer` or skip properties. A 0.3.x collection written with a custom stemmer opens without `needsRebuild`, so delete its directory and index again. |

Snapshots written by 0.3.x and standard 0.3.x `DiskCollection` directories open
without rebuilding. Snapshots from 0.2.x still throw `SerializationException`
and must be rebuilt from source records.

## More Documentation

- [Architecture: layers, data flow and file formats](doc/architecture.md)
- [App integration guide](doc/app-integration.md)
- [Validation workflow and searchbench](doc/validation-workflow.md)
- [Flutter PDF example app](example/README.md)
- [Orama divergence ledger](https://github.com/Jason-Holt-Digital/searchlight/blob/main/docs/research/orama-divergence-ledger.md)

## Development

From a fresh clone, with Dart `^3.14.0`:

```bash
dart pub get --no-example && dart test
```

No environment variables or accounts are needed. The SQLite FTS5 oracle that
some tests use loads the system SQLite library (included in macOS;
`sudo apt-get install -y libsqlite3-dev` on Debian or Ubuntu). The web tests
need Node.js and Chrome. CI runs these checks:

```bash
dart analyze --fatal-infos
dart format --output=none --set-exit-if-changed lib test tool
dart test
dart test -p node test/web_test.dart
dart test -p chrome --compiler dart2wasm test/web_test.dart
dart run tool/searchbench/bin/searchbench.dart check --corpus tool/searchbench/corpus
dart doc
```

[AGENTS.md](AGENTS.md) has the repository layout and conventions,
[doc/architecture.md](doc/architecture.md) how the layers fit together, and
[doc/validation-workflow.md](doc/validation-workflow.md) the searchbench
commands.
## License

Apache License 2.0. See [LICENSE](LICENSE).

Searchlight is an independent pure Dart reimplementation of Orama. It is not
affiliated with or endorsed by the Orama project. See [NOTICE](NOTICE) for
attribution.
