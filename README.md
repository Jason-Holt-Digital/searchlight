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

Every layer shares one query parser (`Query`) and one text analyzer
(`Tokenizer`), so queries like `"magic missile"` or `grid-based` match the same
way across plain strings, in-memory structured records (`Searchlight`),
crash-safe on-disk segment storage (`DiskCollection`), and context-ranked
multi-source search (`SearchIndex`).

## Choosing an API

| Use case | API | Platforms |
| --- | --- | --- |
| Filter an in-memory list of strings (titles, tags, bookmarks) | `Query.parse` + `Query.matches` | All Dart platforms (including web) |
| Search structured records with filters, facets, sorting, grouping, or snapshots | `Searchlight` | All Dart platforms (including web) |
| Search large page corpora on disk (books, manuals, thousands of pages) | `DiskCollection` | Native only (`dart:io` + `dart:ffi`); blocking I/O |
| Search across multiple stores, ranked by active context (book, set, library) | `SearchIndex` | Records on all platforms; disk pages native only |

## Installation

Requires Dart `^3.3.0`.

```bash
dart pub add searchlight

# or in a Flutter project
flutter pub add searchlight
```

Import the single public entrypoint:

```dart
import 'package:searchlight/searchlight.dart';
```

## Quick Start

Create an in-memory `Searchlight` database, insert structured records, search
with `Query.parse`, and slice matched word ranges straight from `hit.matches`:

```dart
import 'package:searchlight/searchlight.dart';

Future<void> main() async {
  final db = Searchlight.create(
    stemming: true,
    useDefaultStopWords: true,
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

  await db.dispose();
}
```

### Tokenizer Defaults

Each entry point has its own default analyzer settings:

| Entry point | Default `language` | Default `stemming` | Default stop words |
| --- | --- | --- | --- |
| `Query.parse` | `'english'` | `true` | Built-in English |
| `DiskCollection.open` | `'english'` | `true` | Built-in English (indexed with stop words kept) |
| `Searchlight.create` | `'en'` (`'english'`) | `false` | None |
| `Tokenizer()` | `'english'` | `false` | None |

Pass `stemming: true, useDefaultStopWords: true` to `Searchlight.create` when
you want `Searchlight`, `Query.parse`, and `DiskCollection.open` to match
identically. If you pass a custom `tokenizer:` to `Searchlight.create`, do not
also pass `language` or any built-in tokenizer option (`stemming`, `stemmer`,
`stopWords`, `useDefaultStopWords`, `allowDuplicates`, `tokenizeSkipProperties`,
`stemmerSkipProperties`) — doing so throws `ArgumentError`.

## Queries and Text Analysis

### Query Rules (`Query.parse`)

`Query.parse(input, {Tokenizer? tokenizer})` parses user input into
`QueryClause` entries evaluated identically by `Query.matches`,
`Searchlight.search`, `DiskCollection.search`, and `SearchIndex.search`:

- **Every word is required.** A document or page matches when **at least one
  field** satisfies every clause.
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
- **Blank or punctuation-only input produces an empty query** (`query.isEmpty`
  is `true`), which matches nothing.

### Matching Strings Without an Index (`Query.matches`)

Use `Query.matches` directly on strings you already have in memory:

```dart
import 'package:searchlight/searchlight.dart';

void main() {
  final titles = [
    'Grid-Based Combat',
    'Magic Missile and Other Spells',
    'The Wandering Merchant',
  ];

  final query = Query.parse('"magic missile"');
  final found = [
    for (final title in titles)
      if (query.matches(title)) title,
  ];
  print(found); // [Magic Missile and Other Spells]
}
```

### Text Analysis (`Tokenizer`)

`Tokenizer` splits text into runs of Unicode letters, combining marks, and
digits across 30 supported languages (passing an unsupported language name
throws `ArgumentError`):

- **Diacritic folding runs before stemming**, stripping combining marks across
  Unicode and folding `ß` to `ss` (`Jérémie` matches `jeremie`; `Straße`
  matches `strasse`).
- **Hyphenated words** emit the joined form (`joined: true`) followed by each
  part (`grid-based` yields `gridbased`, `grid`, and `based`).
- **Built-in Snowball stemmers** cover 25 languages. For the 5 supported
  languages without a built-in stemmer (`bulgarian`, `czech`, `sanskrit`,
  `slovenian`, `ukrainian`), `stemming: true` leaves `stemmingEnabled == false`
  unless you pass a custom `stemmer` callback.
- **Built-in stop-word lists** cover 28 languages via `stopWordsForLanguage`
  (all supported languages except `czech` and `slovenian`), plus standalone
  `japaneseStopWords` and `chineseStopWords` constants for explicit
  `stopWords:`.
- **`Tokenizer.analyze`** returns `List<Token>` with UTF-16 `start` and `end`
  offsets, word `position` (counting dropped stop words so phrase spacing
  stays intact), `joined`, and `stopWord` (when `keepStopWords: true`).
  `Tokenizer.tokenize` returns deduplicated `List<String>` unless
  `allowDuplicates: true`.

```dart
import 'package:searchlight/searchlight.dart';

void main() {
  final tokenizer = Tokenizer(stemming: true, useDefaultStopWords: true);
  for (final token in tokenizer.analyze('Grid-based spells')) {
    print(
      '${token.term} [${token.start}..${token.end}] '
      'pos=${token.position}${token.joined ? ' (joined)' : ''}',
    );
  }
}
```

Watch for three subtleties when passing custom tokenizers or languages:

- `Searchlight.search` re-parses `query.input` using the database's tokenizer,
  so indexed terms and query terms always match.
- `DiskCollection.search` evaluates `query.clauses` as parsed. If you open a
  `DiskCollection` with a custom `Tokenizer`, pass that same `Tokenizer` to
  `Query.parse`.
- `Tokenizer(language: ...)` requires full names (`'english'`, `'german'`).
  `Searchlight.create(language: ...)` accepts full names or 11 two-letter codes
  (`en`, `de`, `es`, `fi`, `fr`, `it`, `nl`, `no`, `pt`, `ru`, `sv`).

## In-Memory Database (`Searchlight`)

`Searchlight` indexes structured records in memory and supports full-text
search, filters, facets, sorting, grouping, pinning, and JSON/CBOR snapshots.

### Schema

`Schema` validates field definitions on construction and throws
`SchemaValidationException` for an empty schema or an empty `NestedField`. Only
schema-declared fields are indexed, filtered, sorted, grouped, or faceted.
Missing or `null` field values are allowed; wrong types throw
`DocumentValidationException`. Undeclared keys (such as `id` or display-only
fields) are stored on the `Document` and not indexed.

| `SchemaType` / field | Dart value | Supported operations |
| --- | --- | --- |
| `SchemaType.string` | `String` | Full-text `properties`, `sortBy`, `groupBy`, `facets` (with `sort`/`offset`/`limit`), `where` (`eq`, `inFilter` exact token match; unsupported in `pt15`) |
| `SchemaType.number` | `num` | `where` (`eq`, `gt`, `gte`, `lt`, `lte`, `between`), `sortBy`, `groupBy`, range `facets` (`ranges` required) |
| `SchemaType.boolean` | `bool` | `where` (`eq`), `sortBy`, `groupBy`, `facets` |
| `SchemaType.enumType` | `String` or `num` | `where` (`eq`, `inFilter`, `ninFilter`), `facets`, `SearchIndex` `bookId`/`kind` (`String` values) |
| `SchemaType.geopoint` | `GeoPoint` | `where` (`geoRadius`, `geoPolygon`) with inverse-distance scoring on geo-only searches |
| `SchemaType.stringArray` | `List<String>` | `where` (`eq`, `inFilter`), `facets` (cannot be passed in `properties`) |
| `SchemaType.numberArray` | `List<num>` | `where` (`eq`, `gt`, `gte`, `lt`, `lte`, `between`), range `facets` (`ranges` required) |
| `SchemaType.booleanArray` | `List<bool>` | `where` (`eq`), `facets` |
| `SchemaType.enumArray` | `List<String>` or `List<num>` | `where` (`filterContainsAll`, `filterContainsAny`), `facets` |
| `NestedField` | `Map<String, Object?>` | Dot-path child fields (for example `'meta.rating'`) |

### Writing and Reading Records

Documents use `String` IDs. When `data['id']` is omitted, `Searchlight`
generates a string ID and returns it:

- `insert(data)` / `insertMultiple(docs)`: throws `DocumentValidationException`
  on schema mismatch, non-string `id`, or duplicate ID. `insertMultiple` aborts
  on the first error without rolling back earlier inserts.
- `update(id, newDoc)` / `updateMultiple(ids, newDocs)`: `update` removes `id`
  (no-op if absent) then inserts `newDoc` (include `'id': id` in `newDoc` to
  keep the same ID; if `newDoc` fails validation, the old document stays
  removed). `updateMultiple` validates all `newDocs` before removing any.
- `upsert(data)` / `upsertMultiple(docs)`: updates existing IDs and inserts new
  ones. `upsertMultiple` validates all documents before modifying state.
- `patch(id, fields)`: shallow-merges `fields` into the existing document,
  validates before modifying, and replaces it. Throws
  `DocumentNotFoundException` if `id` is missing.
- `remove(id)` (returns `bool`) / `removeMultiple(ids)` (returns removed `int`
  count) / `clear()`.
- `getById(id)` (returns `Document?`), `count`, and `isEmpty`. `Document`
  exposes throwing typed getters (`getString`, `getNumber`, `getBool`,
  `getStringList`, `getNumberList`, `getGeoPoint`, `getNested`), nullable
  getters (`tryGetString`, `tryGetNumber`, `tryGetBool`), and `toMap()`
  (shallowly unmodifiable).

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

Contracts and defaults for `Searchlight.search`:

- **`query: null` vs empty `Query`**: Omitting `query` (or passing `null`)
  returns every document passing `where`. Passing `Query.parse('')` returns
  zero hits.
- **`properties` and `boost`**: `properties` defaults to all
  `SchemaType.string` fields in the schema; passing a non-string or
  `stringArray` field throws `QueryException`. Each `boost` multiplier must be
  `> 0` (`QueryException` otherwise).
- **`tokenizeSkipProperties`**: String fields listed in
  `tokenizeSkipProperties` index each value as a single normalized term without
  splitting or lowercasing. A query matches when its unquoted input equals the
  term, or begins it when the query ends with a prefix clause.
- **Pagination defaults**: `limit` defaults to `10` and `offset` defaults to
  `0`.
- **`hit.matches`**: `Map<String, List<({int start, int end})>>` of sorted,
  non-overlapping UTF-16 ranges into each matching field's text. Only fields
  that satisfy the whole query appear; empty when `query == null`.
- **`countsByBook` and `countsByKind`**: `SearchResult` counts every matching
  document (over the full result set, before pagination) by its top-level
  `bookId` and `kind` string fields.
- **Filters (`where`)**: Top-level entries are ANDed. Filter helpers: `eq`,
  `gt`, `gte`, `lt`, `lte`, `between`, `inFilter`, `ninFilter`,
  `filterContainsAll`, `filterContainsAny`, `geoRadius` (with `DistanceUnit`:
  `cm`, `m` default, `km`, `mi`, `yd`, `ft`), `geoPolygon`, `and`, `or`, and
  `not`. A geo-only search (`query: null` with a single `geoRadius` or
  `geoPolygon` filter) scores hits by inverse distance. Unknown fields or
  incompatible operators throw `QueryException`.
- **Facets and grouping**: Both run on the full result set before pagination.
  For `SchemaType.string` facets, `FacetConfig.sort`, `offset`, and `limit`
  slice sorted entries as `sublist(offset, limit)` (`limit` is an exclusive end
  index, not a count). `number` and `numberArray` facets require `ranges`.
  `sortBy` and `groupBy` accept `string`, `number`, and `boolean` fields only
  (`QueryException` otherwise); use `GroupBy.properties` for multi-field
  grouping and optional `GroupReduce`.
- **Pinning**: Manage query-triggered promotions with `insertPin`, `updatePin`,
  `deletePin`, `getPin`, and `getAllPins`.

### Ranking Algorithms

Choose an algorithm in `Searchlight.create` or rebuild into a new database with
`reindex`:

- `SearchAlgorithm.bm25` (default): general-purpose relevance ranking with full
  feature support.
- `SearchAlgorithm.qps`: proximity-aware scoring.
- `SearchAlgorithm.pt15`: position-aware scoring favoring early tokens.
  String-field `where` filters throw `QueryException`.

```dart
import 'package:searchlight/searchlight.dart';

Searchlight buildWithQps(Schema schema) {
  final db = Searchlight.create(schema: schema);
  return db.reindex(algorithm: SearchAlgorithm.qps);
}
```

`reindex` copies all documents and pinning rules into a new instance (leaving
the original unchanged) and throws `StateError` if the database was created
with an injected `tokenizer` or custom `stemmer`.

### Persistence

Persist a `Searchlight` database as CBOR (default) or JSON and restore it on
later launches:

```dart
import 'package:searchlight/searchlight.dart';

Future<void> saveAndRestore(Searchlight db, String path) async {
  final storage = FileStorage(path: path);
  await db.persist(storage: storage);

  final restored = await Searchlight.restore(storage: storage);
  final hits = restored.search(query: Query.parse('ember')).hits;
  print('Restored ${restored.count} docs, found ${hits.length}');
  await restored.dispose();
}
```

- Pass `format: PersistenceFormat.json` to both `persist` and `restore` for
  JSON instead of CBOR. `restore` throws `StorageException` when
  `storage.load()` returns `null`.
- For web or custom stores, implement `SearchlightStorage`, or call `toJson()` /
  `Searchlight.fromJson(...)` or CBOR `serialize()` /
  `Searchlight.deserialize(...)` directly.
- Tokenizer options passed to `Searchlight.create` (`stemming`, `stopWords`,
  `useDefaultStopWords`, `allowDuplicates`, `tokenizeSkipProperties`,
  `stemmerSkipProperties`) round-trip through snapshots. Databases created with
  an injected `tokenizer` instance or custom `stemmer` callback throw
  `SerializationException` on `toJson`, `serialize`, and `persist`.
- Snapshot format version is `currentFormatVersion` (`3`). Older snapshots from
  0.2.x throw `SerializationException` and must be rebuilt from source records.

## On-Disk Search (`DiskCollection`)

`DiskCollection` stores page text and inverted indexes on disk as immutable
binary segment files (`segments/*.seg`) alongside a `manifest.json`. Pages are
organized into groups (for example, one group per book). Segment dictionaries
load lazily into memory on first read; postings and stored text stay on disk.

```dart
import 'package:searchlight/searchlight.dart';

void indexAndSearchPages(String directory) {
  final pages = DiskCollection.open(directory);
  if (pages.needsRebuild) {
    // Re-add every group missing or not complete in pages.groups.
  }

  pages
    // Replace a whole group at once (one group per book):
    ..replaceGroup('srd', [
      DiskPage(1, const {'text': 'Cast magic missile at the goblin.'}),
      DiskPage(2, const {'text': 'Fireball deals fire damage in a sphere.'}),
    ])
    // Or stream a large book in numbered batches that survive crashes:
    ..putBatch('fate', 0, [
      DiskPage(1, const {'text': 'Aspects can be compelled for a fate point.'}),
    ])
    ..putBatch('fate', 1, [
      DiskPage(2, const {'text': 'Overcome obstacles with four actions.'}),
    ])
    ..finishGroup('fate');

  final first = pages.search(
    Query.parse('"magic missile"'),
    tiers: const [{'srd'}],
    limit: 20,
  );

  for (final hit in first.hits) {
    final fields = pages.pageText(hit.group, hit.page);
    print('${hit.group} p.${hit.page} (tier ${hit.tier}): ${hit.matches}');
    print(fields?['text']);
  }

  if (first.next case final cursor?) {
    final second = pages.search(
      Query.parse('"magic missile"'),
      tiers: const [{'srd'}],
      limit: 20,
      after: cursor,
    );
    print('Next page hits: ${second.hits.length}');
  }
}
```

### Writing and Concurrency

- **Whole or resumable batched writes**: `DiskCollection.open(directory)`
  creates `directory` if missing. `replaceGroup(group, pages)` writes a group
  as one complete segment; `removeGroup(group)` removes it (no-op if absent).
  For large inputs, call `putBatch(group, batch, pages)` (`batch >= 0`,
  replacing any existing batch with that number) followed by
  `finishGroup(group)`. Each committed batch is immediately searchable; inspect
  `groups[id]` (`DiskGroup`: `complete`, `batches`, `pages`) to resume
  interrupted work.
- **Write preconditions**: Negative or duplicate page numbers within a group
  throw `ArgumentError` (`RangeError` for negative numbers). `putBatch` throws
  `StateError` if the group is already complete. `finishGroup` throws
  `StateError` if the group does not exist, and is a no-op if the group is
  already complete or still lacks a dropped damaged batch.
- **Crash-safe atomic commits**: Writes write `.tmp` files, rename the new
  segment and `manifest.json` atomically (with directory `fsync` on POSIX), and
  sweep obsolete segment files. A crash at any step leaves the last committed
  state readable.
- **Multi-isolate and multi-process locking**: Writes hold an exclusive lock on
  `write.lock` (`flock` on POSIX, `LockFileEx` on Windows) and reread the
  manifest under the lock so concurrent writers preserve each other's groups.
  Readers do not take the lock; call `refresh()` to see writes made by other
  instances.

### Searching and Pagination

- **Whole-collection BM25 and tiers**: `search(query, {groups, tiers, limit = 50, after})`
  ranks by BM25 across the full collection (`groups:` filters hits without
  changing scores). `tiers:` ranks groups in `tiers[0]` above `tiers[1]`, and
  so on, above untiered groups (`DiskHit.tier` holds the tier index or
  `tiers.length`). Within a tier, hits sort by score descending, then `group`,
  then `page`.
- **Results and stored text**: `DiskSearchResult` returns unmodifiable `hits`
  (each with UTF-16 `matches`), `total`, `countsByGroup` (both across all
  result pages), `next`, and `cursorAfter(hit)` (throws `ArgumentError` if
  `hit` is not on that page). Call `pageText(group, page)` to read stored
  fields (`Map<String, String>?`, unmodifiable).
- **Cursor invalidation**: Passing `after` after a write, `refresh()`, or a
  dropped damaged segment changes collection state throws `StateError`; restart
  from the first page (`after: null`).

### Rebuilds and Damaged Files

- **Format, analyzer, or manifest mismatch**: When `manifest.json` has a
  different format version, different analyzer (`Tokenizer.analyzerVersion`,
  `language`, or `stemming`), or corrupt JSON, `open` and `refresh` open empty
  (`groups` is empty) with `needsRebuild == true`. Re-index all groups; the
  next write starts a fresh index and clears `needsRebuild`. Stop-word settings
  do not trigger a rebuild because pages are indexed with stop words kept;
  custom `stemmer` callbacks cannot be distinguished from built-in stemmers.
- **Missing or damaged segment files**: Segments are validated lazily when
  `search`, `pageText`, `putBatch`, or `finishGroup` reads them (not on
  `open`). Instead of crashing or clearing the collection, `DiskCollection`
  drops only the failing segment file: its group loses that batch (or all its
  pages if it was complete) and becomes incomplete (`complete == false`), while
  every other group and batch stays searchable.
- **Persisted loss tracking**: `needsRebuild` becomes `true` and the drop is
  committed to `manifest.json` under `write.lock` right away (including on
  searches and on writes that later throw for another reason). If committing
  fails (for example, in a read-only directory), reads still complete without
  the dropped file while `needsRebuild` stays `true` in memory and the drop
  remains pending for the next read or write.
- **Repairing affected groups**: `needsRebuild` stays `true` across subsequent
  opens, and `finishGroup` leaves an affected group incomplete, until every
  affected group is replaced with `replaceGroup`, removed with `removeGroup`,
  or given its dropped batches again with `putBatch`. A complete group is
  stored as batch `0`: calling `putBatch(group, 0, ...)` starts it over as a
  batched group (which still needs its other batches and `finishGroup`), while
  `replaceGroup` restores it in one call.
- **File system failures**: Unwritable directories, full disks, and lock
  failures throw `FileSystemException`.

### Operational Rules

- **Run off the UI isolate.** `open`, `refresh`, `search`, `pageText`, and
  every write perform synchronous blocking file I/O (and writes block on
  `write.lock`). Keep a long-lived worker isolate in Flutter apps so segment
  dictionaries stay loaded between searches.
- **Native platforms only.** `DiskCollection` requires `dart:io` and
  `dart:ffi`. On the web, `DiskCollection.open` throws `UnsupportedError`.

## Context-Ranked Search (`SearchIndex`)

`SearchIndex` runs one `Query` across multiple retrievers (`Retriever.records`,
`Retriever.pages`) and ranks hits by `SearchContext`:

1. `ContextTier.currentBook`: hits in `context.bookId`
2. `ContextTier.currentSet`: hits in `context.setBookIds` excluding `bookId`
3. `ContextTier.library`: every other hit, including records without a `bookId`

Context changes result order, never which items match. Within each tier, each
retriever keeps its own order and retrievers interleave by rank (first hit of
each, then second of each, in the order listed in `SearchIndex`).
`SearchIndexHit.score` is the retriever's own score and is not comparable
across retrievers.

```dart
import 'package:searchlight/searchlight.dart';

void searchLibrary(String pagesDir) {
  final notes = Searchlight.create(
    stemming: true,
    useDefaultStopWords: true,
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
      DiskPage(12, const {'text': 'Compel a character’s fear of the dark.'}),
    ]);

  final index = SearchIndex([
    Retriever.records(notes),
    Retriever.pages(pages),
  ]);

  final context = SearchContext(
    bookId: 'srd',
    setBookIds: const {'srd', 'fate'},
  );

  final first = index.search(
    Query.parse('fear'),
    context,
    limit: 20,
  );

  for (final hit in first.hits) {
    print('${hit.tier.name} · ${hit.kind} · ${hit.bookId} p.${hit.page}');
  }

  // Filter all retrievers at once (for example, "This book only"):
  final thisBookOnly = index.search(
    Query.parse('fear'),
    context,
    bookIds: const {'srd'},
    kinds: const {'page', 'note'},
  );
  print('Counts by kind: ${thisBookOnly.countsByKind}');

  // Page across tiers and retrievers with one cursor:
  if (first.next case final cursor?) {
    final more = index.search(Query.parse('fear'), context, after: cursor);
    print('Next page hits: ${more.hits.length}');
  }
}
```

Contracts and failure modes for `SearchIndex`:

- **`SearchContext.library`**: Use when no book or Set is open.
- **`Retriever.records(db)` schema contract**: Declare `bookId` and `kind` as
  `SchemaType.enumType` with `String` values (numeric enum values are treated
  as absent). Declaring either field with another `SchemaType` throws
  `ArgumentError`. Omitting `bookId` ranks every record in
  `ContextTier.library` and makes `bookIds:` match nothing; omitting `kind`
  makes `kinds:` match nothing. An optional numeric top-level `page` field
  populates `SearchIndexHit.page` (via `toInt()`), whether or not `page` is
  declared in the schema.
- **No pinning rules**: `SearchIndex.search` throws `StateError` if any
  `Retriever.records` database has pinning rules.
- **`Retriever.pages(collection, {String kind = 'page'})`**: Maps group IDs to
  `bookId`, sets `id == '$kind:$bookId:$page'`, `document == null`, and
  `matches` UTF-16 ranges into `collection.pageText(hit.bookId!, hit.page!)`.
  Blocks on file I/O.
- **Pagination and counts**: `limit` defaults to `50` (`RangeError` if
  negative). `total`, `countsByBook`, and `countsByKind` span every page and
  tier (scoped to `bookIds`/`kinds` when given). Pass `limit: 0` to retrieve
  counts only (`hits` is empty and `next` is `null`).
- **Cursor safety**: Passing `SearchIndexCursor` with a different
  `SearchContext` or an index with a different retriever count throws
  `ArgumentError`. If a retriever whose hits were already returned changes,
  continuing throws `StateError`; a retriever with no hits returned yet starts
  from its new state.

## Platform Support and Scope

| Feature | Mobile, Desktop, Dart VM | Web (`dart2js` / `dart2wasm`) |
| --- | --- | --- |
| `Query` and `Tokenizer` | Supported | Supported |
| `Searchlight` + `toJson`/`fromJson` + CBOR `serialize`/`deserialize` | Supported | Supported |
| `SearchIndex` with `Retriever.records` | Supported | Supported |
| `FileStorage` | Supported | Compiles; `save`/`load` throw `UnsupportedError` |
| `DiskCollection` and `Retriever.pages` | Supported (blocking I/O) | Compiles; `DiskCollection.open` throws `UnsupportedError` |

**Sharing `SearchIndex` across native and web:** Swap page storage behind a
conditional import (`if (dart.library.js_interop)`). On native platforms, index
pages into a `DiskCollection` and pass `Retriever.pages`. On the web, insert
page records (`kind: 'page'`, `bookId`, `page`, `text`) into a `Searchlight`
database and pass `Retriever.records`. See
[`example/lib/src/book_pages.dart`](example/lib/src/book_pages.dart) for a
working implementation.

**Not included:**

- No PDF, HTML, Markdown, CSV, or XML parsers (inserting raw markup indexes
  tags and syntax as plain text; strip or extract text first)
- No OCR or Flutter UI widgets
- No vector or semantic search

## Examples and Companion Packages

### Flutter Example App (`example/`)

The [`example/`](example/README.md) Flutter app runs on macOS and the web. It
indexes two openly licensed PDF rulebooks (the 5.1 Systems Reference Document
and the Fate Core SRD, ~560 pages total) alongside sample notes through one
`SearchIndex`, switches `SearchContext` between a book, the Rulebooks Set, and
the library, pages past 100 hits with `SearchIndexCursor`, and draws match
rectangles onto PDF pages (including words hyphenated across line breaks) using
`searchlight_pdf` and `pdfrx`.

The bundled PDFs live in git and are excluded from the pub.dev archive; run
`sh tool/build_books.sh` from `example/` to rebuild them from source.

### How Tome Keeper Uses Searchlight

Tome Keeper, a Flutter tabletop RPG PDF reader, uses all four layers together:

- **Book text search**: `searchlight_pdf`'s `PdfBookIndexer` indexes PDFs in
  32-page resumable batches into a `DiskCollection`. A long-lived worker
  isolate runs `SearchIndex([Retriever.pages(collection)])`, queries per-book
  match counts with `limit: 0`, reads excerpt text via `pageText`, and caches
  per-page `matches` ranges for the active book and query.
- **Reader records search**: An in-memory `Searchlight` database (built on a
  background isolate with `Tokenizer(stemming: true, useDefaultStopWords: true)`)
  indexes highlights, bookmarks, page tags, PDF table-of-contents entries,
  books, book sets, Boards, and clips. Only `kind`, `bookId`
  (`SchemaType.enumType`), `text`, and `detail` (`SchemaType.string`) are
  declared in the schema, while display and sort fields (`page`, `position`,
  `count`, `display`) stay unindexed on each `Document`. Table update streams
  apply incremental `insert`, `update`, and `remove` writes, and queries run
  through `SearchIndex([Retriever.records(records)])` with `kinds` and
  `bookIds` filters.
- **Help search**: An in-memory `Searchlight` database with stemming and
  built-in stop words indexes plain-text Help sections with field boosts
  (`title: 5`, `heading: 3`, `keywords: 2`) and slices highlighted snippets
  directly from `SearchHit.matches`.
- **In-memory list filtering**: `Query.parse(input).matches(...)` filters small
  UI lists (books, book sets, Boards, clips, tag icons, and import catalogs)
  without maintaining an index.

### Companion Packages

- **[`searchlight_pdf`](https://github.com/Jason-Holt-Digital/searchlight_pdf)**:
  Normalizes PDF text extraction quirks (line-break hyphens, letter-spaced
  headings, ligatures), provides `PdfBookIndexer` for 32-page resumable
  background indexing into `DiskCollection`, and maps `matches` ranges back to
  PDF page line rectangles (`matchBoxes`).
- **[`searchlight_highlight`](https://pub.dev/packages/searchlight_highlight)**:
  Standalone excerpt trimming and HTML `<mark>` output (optional when
  `hit.matches` UTF-16 ranges are enough).
- **[`searchlight_parsedoc`](https://pub.dev/packages/searchlight_parsedoc)**:
  HTML and Markdown text extraction helpers for turning documents into
  `Searchlight` records.

## Extensions

Pass `plugins` (`List<SearchlightPlugin<Object?>>`) or `components`
(`SearchlightComponents`) to `Searchlight.create`, `Searchlight.fromJson`,
`Searchlight.deserialize`, and `Searchlight.restore`:

- **Dispatched lifecycle hooks** (`SearchlightPlugin`): `afterCreate`,
  `beforeInsert`, `afterInsert`, `beforeRemove`, `afterRemove`, `beforeUpdate`,
  `afterUpdate`, `beforeUpsert`, `afterUpsert`, `afterInsertMultiple`,
  `beforeRemoveMultiple`, `afterRemoveMultiple`, `beforeUpdateMultiple`,
  `afterUpdateMultiple`, `beforeUpsertMultiple`, `afterUpsertMultiple`,
  `beforeSearch`, `afterSearch`.
- **Component overrides** (`SearchlightComponents` or
  `SearchlightPlugin.getComponents`): `tokenizer`, `index`, `sorter`,
  `documentsStore`, `pinning`, `validateSchema`, `getDocumentIndexId`,
  `getDocumentProperties`, `formatElapsedTime`.

Constraints:

- Hooks are synchronous only; registering an `async` hook throws
  `UnsupportedError` before mutations or search run.
- `beforeInsertMultiple`, `beforeLoad`, and `afterLoad` exist on
  `SearchlightPlugin` but are not dispatched.
- Conflicting component registrations throw `ExtensionResolutionException`.
- Providing both a direct `tokenizer` and `components.tokenizer`, or combining
  either with `language` or built-in tokenizer options on `Searchlight.create`,
  throws `ArgumentError`.
- Restoring a snapshot with a custom `tokenizer` component throws
  `SerializationException`.
- Snapshots record plugin names (in order) and component IDs (`index`,
  `sorter`, `documentsStore`, `pinning`); restoring with a different
  plugin/component graph throws `SerializationException`.
- `SearchHit.matches` omits ranges for any field whose value returned by
  `getDocumentProperties` differs from the value stored on the document.

See [searchlight-extension-status.md](https://github.com/Jason-Holt-Digital/searchlight/blob/main/docs/research/searchlight-extension-status.md)
for the full compatibility matrix.

## Upgrading from 0.2.x to 0.3.0

Breaking changes when migrating from `0.2.x`:

| 0.2.x | 0.3.0 | Notes |
| --- | --- | --- |
| `db.search(term: 'ember')` | `db.search(query: Query.parse('ember'))` | `term`, `exact`, `tolerance`, `threshold`, and `SearchMode` are removed. |
| `db.search(term: 'ember', exact: true)` | `db.search(query: Query.parse('"ember"'))` | Quote words to disable trailing prefix matching. |
| `db.search(term: '')` | `db.search()` (or `query: null`) | `Query.parse('')` is empty and matches nothing; `query: null` returns all/filtered docs. |
| Fuzzy matching (`tolerance: 1`) | Removed | Use stemming (`stemming: true`) and last-word prefix matching instead. |
| Persisted 0.2.x snapshots (format `1`) | Rebuild from source records (`currentFormatVersion == 3`) | Old snapshots use an older analyzer and lack word positions; `fromJson`/`deserialize`/`restore` throw `SerializationException`. |
| `SearchIndex` (internal per-field index in `SearchlightIndexFactory`) | `IndexManager` | `SearchIndex` now names the multi-retriever context-ranked search. |

### Behavior Changes to Watch For

1. **Stricter multi-word matching**: `Searchlight.search` requires every query
   word in one `SchemaType.string` field, and only the last unquoted clause
   matches as a prefix (0.2.x prefix-matched every word). `tokenizeSkipProperties`
   fields hold each value as one term and match when the unquoted query equals
   it, or begins it when the last word is a prefix.
2. **Tokenizer updates**: Word splitting uses one Unicode rule across all
   languages (apostrophes and underscores split words); hyphenated words index
   their parts plus the joined form; diacritics fold before stemming, combining
   accents strip across Unicode, and `ß` folds to `ss`; built-in English stop
   words now include `a`.
3. **Custom index components**: Replace `SearchIndex` with `IndexManager` in
   `SearchlightIndexComponent` / `SearchlightIndexFactory` code:

```dart
import 'package:searchlight/searchlight.dart';

Searchlight createWithCustomIndex(Schema schema) {
  return Searchlight.create(
    schema: schema,
    components: SearchlightComponents(
      index: SearchlightIndexComponent(
        id: 'app.custom_index',
        create: ({required schema, required algorithm}) =>
            IndexManager.create(schema: schema, algorithm: algorithm),
      ),
    ),
  );
}
```

## More Documentation

- [App integration guide](doc/app-integration.md)
- [Validation workflow & searchbench](doc/validation-workflow.md)
- [Flutter PDF example app](example/README.md)
- [Orama divergence ledger](https://github.com/Jason-Holt-Digital/searchlight/blob/main/docs/research/orama-divergence-ledger.md)

## License

Apache License 2.0. See [LICENSE](LICENSE).

Searchlight is an independent pure Dart reimplementation of Orama. It is not
affiliated with or endorsed by the Orama project. See [NOTICE](NOTICE) for
attribution.
