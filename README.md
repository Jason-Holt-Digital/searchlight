# Searchlight

[![Pub Version](https://img.shields.io/pub/v/searchlight)](https://pub.dev/packages/searchlight)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](LICENSE)
[![style: very good analysis](https://img.shields.io/badge/style-very_good_analysis-B22C89.svg)](https://pub.dev/packages/very_good_analysis)
[![Repository](https://img.shields.io/badge/repository-Jason--Holt--Digital%2Fsearchlight-24292f)](https://github.com/Jason-Holt-Digital/searchlight)
[![Publisher](https://img.shields.io/badge/publisher-jasonholtdigital.com-2b7cff)](https://pub.dev/publishers/jasonholtdigital.com)

Searchlight is a pure Dart full-text search package for Dart and Flutter apps.
It runs locally without a server or platform channels, and scales from
filtering an in-memory list to searching thousands of pages stored on disk.

Every layer shares one query parser (`Query`) and one text analyzer
(`Tokenizer`), so typing `"magic missile"` or `grid-based` matches the same
way whether you are filtering titles in memory, querying structured records, or
searching books on disk.

Searchlight started as an independent pure Dart reimplementation of Orama's
in-memory search engine and now adds positional queries, UTF-16 match ranges,
crash-safe on-disk segment storage, and context-ranked multi-source search.

## Pick the Right Piece

| Need | Use | Platforms |
| --- | --- | --- |
| Filter a small list in memory (titles, tags, bookmarks) | `Query.parse` + `Query.matches` | All Dart platforms (including web) |
| Search structured records with filters, facets, sorting, grouping, or snapshots | `Searchlight` | All Dart platforms (including web) |
| Search large text libraries that do not fit in RAM (books, manuals, thousands of pages) | `DiskCollection` | Native only (`dart:io` + `dart:ffi`); run off the UI isolate |
| Run one search across records and disk pages, ranked by what the user has open | `SearchIndex` | Records everywhere; disk pages native only |

## Installation

Requires Dart `^3.3.0`.

```bash
dart pub add searchlight

# or in a Flutter project
flutter pub add searchlight
```

## Quick Start

Create an in-memory `Searchlight` database, insert structured records, search
with `Query.parse`, and read the matched word ranges straight off each hit:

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
  );

  db.insert({
    'id': 'ember-lance',
    'title': 'Ember Lance',
    'content': 'A focused lance of heat that ignites dry brush.',
    'type': 'spell',
  });

  db.insert({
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

> **Check your tokenizer defaults:** `Query.parse` and `DiskCollection.open`
> default to English with stemming and built-in stop words enabled.
> `Searchlight.create` defaults to `stemming: false` and no stop words (to
> preserve Orama's default). Pass `stemming: true, useDefaultStopWords: true`
> to `Searchlight.create` when you want all three to match identically.

## Queries and Text Analysis

### One Query Rule Everywhere

`Query.parse(input)` turns user input into clauses that work the same way in
`Query.matches`, `Searchlight.search`, `DiskCollection.search`, and
`SearchIndex.search`:

- **Every word is required.** A document or page matches when **one field**
  satisfies every clause of the query.
- **Quoted text is a phrase.** Straight (`"..."`) or curly (`“...”`) quotes
  require words to appear in order at the same spacing. An unclosed quote runs
  to the end of the input.
- **Hyphenated words act as phrases.** `grid-based` requires `grid` followed by
  `based` (and matches both `grid-based` and `grid based`).
- **Only the last unquoted word matches as a prefix.** Typing `fire bal`
  matches `ball` and `ballista`, while `fir ball` requires whole-word `fir`.
  Trailing punctuation and stop words keep the prefix on the last real word, so
  `fireb ?` and `bag of` still prefix-match `fireb` and `bag`. Quote a word
  (`"fire"`) to disable prefix matching.
- **Punctuation splits words and is otherwise ignored.** `d12+` searches for
  `d12`; `str/dex` searches for both `str` and `dex`; `owlbear's` splits into
  `owlbear` and `s`.
- **Stop words drop out unless they are the whole query.** A query like `the`
  or `a` searches for that exact word with no prefix.
- **Blank or punctuation-only input produces an empty query** (`query.isEmpty`
  is `true`), which matches nothing.

### Filtering Lists Without an Index

For small in-memory lists (book titles, tags, saved bookmarks), call
`Query.matches` directly instead of maintaining a database:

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
digits across all 30 supported languages:

- **Diacritics fold before stemming**, including combining accents and `ß` to
  `ss`, so `Jérémie` matches `jeremie` and `Straße` matches `strasse`.
- **Hyphenated words** emit the joined form and each part: `grid-based` yields
  `gridbased` (`joined: true`), `grid`, and `based`.
- **Built-in Snowball stemmers** cover 25 languages, with a fast generated
  English stemmer. Built-in stop-word lists cover 28 languages via
  `stopWordsForLanguage` (plus standalone `japaneseStopWords` and
  `chineseStopWords` constants).
- **`Tokenizer.analyze`** returns `List<Token>` with UTF-16 `start` and `end`
  offsets, word `position` (counting dropped stop words so phrase distances stay
  accurate), `joined`, and `stopWord` (when `keepStopWords: true`).

```dart
import 'package:searchlight/searchlight.dart';

void main() {
  final tokenizer = Tokenizer(stemming: true, useDefaultStopWords: true);
  for (final token in tokenizer.analyze('Grid-based spells')) {
    print(token);
  }
}
```

Keep one subtlety in mind when mixing `Query.parse` with custom tokenizers:

- `Searchlight.search` re-parses `query.input` using the database's own
  tokenizer, so indexed terms and query terms always agree.
- `DiskCollection.search` uses `query.clauses` as parsed. If you open a
  `DiskCollection` with a custom `Tokenizer`, pass that same `Tokenizer` to
  `Query.parse`.
- `Tokenizer(language: ...)` expects full language names (`'english'`,
  `'german'`), whereas `Searchlight.create(language: ...)` accepts either full
  names or two-letter codes (`'en'`, `'de'`, and 9 other common codes).

## In-Memory Database (`Searchlight`)

Use `Searchlight` for structured records that fit comfortably in memory:
notes, bookmarks, help articles, catalogs, or small document sets.

### Defining a Schema

Every `Searchlight` database starts from a `Schema`. Only schema-declared
fields are indexed, filtered, sorted, grouped, or faceted. Extra document keys
(such as `id`) are stored on the `Document` and otherwise ignored.

| `SchemaType` / field | Dart value | Primary use |
| --- | --- | --- |
| `SchemaType.string` | `String` | Full-text search, sorting, grouping, exact-token `where` filters |
| `SchemaType.number` | `num` | Range filters (`gt`, `between`, ...), sorting, grouping, range facets |
| `SchemaType.boolean` | `bool` | Boolean `eq` filters, sorting, grouping, facets |
| `SchemaType.enumType` | `String` or `num` | Exact/set filters (`eq`, `inFilter`, `ninFilter`), facets, `SearchIndex` tiers |
| `SchemaType.geopoint` | `GeoPoint` | `geoRadius` and `geoPolygon` filters |
| `SchemaType.stringArray` | `List<String>` | Facets and string-array indexing |
| `SchemaType.numberArray` | `List<num>` | Numeric `where` filters |
| `SchemaType.booleanArray` | `List<bool>` | Boolean `where` filters |
| `SchemaType.enumArray` | `List<String>` or `List<num>` | `filterContainsAll`, `filterContainsAny`, facets |
| `NestedField` | `Map<String, Object?>` | Dot-path fields such as `meta.rating` |

### Writing Records

Documents use string IDs. If `data['id']` is omitted, Searchlight generates one
and returns it:

- `insert(data)` / `insertMultiple(docs)`
- `update(id, newDoc)` / `updateMultiple(ids, newDocs)`
- `upsert(data)` / `upsertMultiple(docs)`
- `patch(id, fields)` (shallow merge; throws `DocumentNotFoundException` if
  missing)
- `remove(id)` / `removeMultiple(ids)` / `clear()`
- `getById(id)`

### Searching, Match Ranges, Filters, Facets, and Grouping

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
    offset: 0,
  );

  print('${result.count} hits in ${result.elapsed.formatted}');
}
```

Key behaviors of `Searchlight.search`:

- **`query: null` vs empty `Query`**: Omit `query` (or pass `null`) to return
  every document that passes `where`. Passing `Query.parse('')` returns zero
  hits.
- **`properties`**: Defaults to all `SchemaType.string` fields in the schema.
  A document matches when at least one searched field satisfies the whole query.
- **`hit.matches`**: `Map<String, List<({int start, int end})>>` holding
  sorted, non-overlapping UTF-16 ranges for every matched word in each matching
  field. Slice the field text directly to highlight snippets without running a
  second matcher.
- **`countsByBook` and `countsByKind`**: `SearchResult` counts every matching
  document (over the full result set, before pagination) by its top-level
  `bookId` and `kind` string fields.
- **Filters**: `eq`, `gt`, `gte`, `lt`, `lte`, `between`, `inFilter`,
  `ninFilter`, `filterContainsAll`, `filterContainsAny`, `geoRadius`,
  `geoPolygon`, `and`, `or`, and `not`.
- **Facets and grouping**: For string and boolean facets, `FacetConfig.limit`
  is an end index (`offset`..`limit`), not a count, matching Orama's
  `slice(offset, limit)`. `sortBy` and `groupBy` accept `string`, `number`, and
  `boolean` fields (not `enumType`, arrays, or `geopoint`).
- **Pinning**: Manage query-triggered promotions with `insertPin`, `updatePin`,
  `deletePin`, `getPin`, and `getAllPins`.

### Ranking Algorithms

Pick an algorithm at creation time or rebuild an existing database with
`reindex`:

- `SearchAlgorithm.bm25` (default): general-purpose relevance ranking and the
  broadest feature support.
- `SearchAlgorithm.qps`: proximity-aware scoring.
- `SearchAlgorithm.pt15`: position-aware scoring that favors early tokens.
  **Limitation:** string-field `where` filters throw `QueryException`.

```dart
import 'package:searchlight/searchlight.dart';

Searchlight buildWithQps(Schema schema) {
  final db = Searchlight.create(schema: schema, algorithm: SearchAlgorithm.bm25);
  return db.reindex(algorithm: SearchAlgorithm.qps);
}
```

### Persistence

Build an in-memory database once, persist it as CBOR (default) or JSON, and
restore it on later launches:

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
  JSON instead of CBOR.
- On the web or with a custom store, implement `SearchlightStorage`, or call
  `toJson()` / `Searchlight.fromJson(...)` or `serialize()` /
  `Searchlight.deserialize(...)` directly.
- Reconstructible tokenizer options passed to `Searchlight.create`
  (`stemming`, `stopWords`, `useDefaultStopWords`, `allowDuplicates`,
  `tokenizeSkipProperties`, `stemmerSkipProperties`) round-trip through
  persistence. Databases created with an injected `tokenizer` instance or custom
  `stemmer` callback cannot serialize or `reindex` (they throw
  `SerializationException` / `StateError`).
- Snapshot format version is `currentFormatVersion` (`3`). Older snapshots from
  0.2.x throw `SerializationException` and must be rebuilt from source records.

## On-Disk Search for Large Libraries (`DiskCollection`)

When you are indexing hundreds of books or tens of thousands of pages, keeping
the whole inverted index in RAM is too expensive. `DiskCollection` stores each
group (typically one group per book) in immutable binary segment files under a
directory alongside a `manifest.json`.

- **Crash-safe writes**: Every write creates any new segment file under a fresh
  name and replaces `manifest.json` by rename (with directory `fsync` on POSIX).
  A crash at any step leaves the last committed state readable.
- **Whole or resumable batched indexing**: Call `replaceGroup` to write a book
  in one shot, or stream it with `putBatch(group, batchNumber, pages)` followed
  by `finishGroup(group)`. Each committed batch is searchable right away, and
  an interrupted job can resume from `collection.groups[bookId]?.batches`.
- **Multi-isolate and multi-process safe**: Writes hold an exclusive lock on
  `write.lock` (`flock` on POSIX, `LockFileEx` on Windows) and reread the
  manifest under the lock. Readers call `refresh()` to see writes made by other
  instances.
- **Whole-collection BM25, tiers, cursors, and stored text**: `search` computes
  BM25 over the entire collection (so `groups:` filtering does not shift
  scores), supports `tiers:` to rank priority groups first in one pass, returns
  UTF-16 `matches` and `countsByGroup`, pages with `DiskCursor` (`result.next`
  or `result.cursorAfter(hit)`), and reads stored page text with `pageText`.
- **Self-identifying rebuilds**: If the format version or analyzer changes,
  `DiskCollection` opens empty with `needsRebuild == true`. If a search or
  write finds a segment file missing or damaged, it drops only that file
  instead of crashing: the group loses that batch (or all its pages, if it was
  complete) and is no longer complete, and every other group and batch stays.
  The loss is recorded on disk at once, and `needsRebuild` stays true, in later
  opens too, until each affected group is replaced, removed, or given its
  dropped batches again with `putBatch`; until then `finishGroup` leaves the
  group incomplete. A complete group is stored as batch 0, so putting batch 0
  starts it over as a batched group that still needs its other batches and
  `finishGroup`. Replace it with `replaceGroup` to restore it in one step.

```dart
import 'package:searchlight/searchlight.dart';

void indexAndSearchPages(String directory) {
  final pages = DiskCollection.open(directory);
  if (pages.needsRebuild) {
    // Add again every group that is missing or not complete in pages.groups.
  }

  // Replace a whole group at once (one group per book):
  pages.replaceGroup('srd', [
    DiskPage(1, const {'text': 'Cast magic missile at the goblin.'}),
    DiskPage(2, const {'text': 'Fireball deals fire damage in a sphere.'}),
  ]);

  // Or add a large book in numbered batches that survive crashes:
  pages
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

**Important operational rules for `DiskCollection`:**

- **Run it off the UI isolate.** Opening, `refresh`, `search`, `pageText`, and
  every write perform synchronous blocking file I/O (and writes block on
  `write.lock`). Keep a long-lived worker isolate in Flutter apps so segment
  dictionaries stay warm between searches.
- **Native platforms only.** `DiskCollection` requires `dart:io` and `dart:ffi`.
  On the web, `DiskCollection.open` throws `UnsupportedError`.
- **Cursors invalidate on change.** Passing a `DiskCursor` after a write or
  `refresh()` changes the collection state throws `StateError`; restart from
  the first page.

## Context-Ranked Search Across Sources (`SearchIndex`)

`SearchIndex` runs one `Query` across multiple retrievers (such as in-memory
notes in a `Searchlight` database and book pages in a `DiskCollection`) and
orders results by where the reader currently is:

1. `ContextTier.currentBook`: hits in `context.bookId`
2. `ContextTier.currentSet`: hits in other books of `context.setBookIds`
3. `ContextTier.library`: every other hit, including records without a book

Context changes the order of results, never what matches. Within each tier,
each retriever keeps its own relevance order and retrievers interleave by rank
(first hit of each, then second of each, in the order listed in `SearchIndex`),
because scores from different retrievers are not comparable.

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
    limit: 50,
  );

  for (final hit in first.hits) {
    print('${hit.tier.name} · ${hit.kind} · ${hit.bookId} p.${hit.page}');
  }

  // Filter both collections at once, e.g. "This book only":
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

Details to know when wiring `SearchIndex`:

- **Use `SearchContext.library`** when no book or Set is open.
- **Schema contract for `Retriever.records(db)`**: Declare `bookId` and `kind`
  as `SchemaType.enumType` with `String` values (numeric values are treated as
  no book or kind). Declaring either with another type throws
  `ArgumentError`; omitting them ranks every record in `ContextTier.library`
  and matches nothing when `bookIds` or `kinds` is supplied. An optional
  numeric `page` field populates `SearchIndexHit.page`.
- **Page hit IDs**: `Retriever.pages(collection)` (default `kind: 'page'`)
  gives each hit `id == '<kind>:<bookId>:<page>'`, `document == null`, and
  `matches` ranges into `collection.pageText(hit.bookId!, hit.page!)`.
- **Counts across every tier**: `total`, `countsByBook`, and `countsByKind`
  count every matching hit across all pages and tiers (pass `limit: 0` if you
  only need counts).
- **No pinning rules**: `SearchIndex.search` throws `StateError` while a
  `Retriever.records` database has pinning rules, because pins would bypass
  tiers and filters.
- **Cursor safety**: Passing a `SearchIndexCursor` with a different
  `SearchContext` throws `ArgumentError`. If a retriever whose hits were
  already returned changes, continuing throws `StateError`.

## Platform Support and Limits

| Feature | Mobile, Desktop, Dart VM | Web (`dart2js` / `dart2wasm`) |
| --- | --- | --- |
| `Query` and `Tokenizer` | Supported | Supported |
| `Searchlight` + `toJson`/`fromJson` + CBOR `serialize`/`deserialize` | Supported | Supported |
| `SearchIndex` with `Retriever.records` | Supported | Supported |
| `FileStorage` | Supported | Compiles; calls throw `UnsupportedError` |
| `DiskCollection` and `Retriever.pages` | Supported (blocks calling isolate) | Compiles; `DiskCollection.open` throws `UnsupportedError` |

**Supporting the web alongside native disk search:** Because `SearchIndex`
treats `Retriever.records` and `Retriever.pages` identically, you can swap page
storage behind a conditional import (`if (dart.library.js_interop)`). On native
platforms, index pages into a `DiskCollection` and pass `Retriever.pages`. On
the web, insert page records with `kind: 'page'`, `bookId`, and `page` fields
into a `Searchlight` database and pass `Retriever.records`. See
[`example/lib/src/book_pages.dart`](example/lib/src/book_pages.dart) for a
working template.

**What `searchlight` intentionally does not include:**

- No built-in PDF, HTML, Markdown, CSV, or XML parsers (inserting raw markup
  indexes raw tags unless you strip or extract text first)
- No OCR or Flutter UI widgets
- No vector or semantic search

## Real-World Usage and Companion Packages

### Flutter Example App (`example/`)

The [`example/`](example/README.md) Flutter app runs on macOS and the web. It
indexes two openly licensed PDF rulebooks (the 5.1 Systems Reference Document
and the Fate Core SRD, ~560 pages total) alongside sample notes, searches them
through one `SearchIndex` with a context switcher (current book, Rulebooks Set,
or library), pages past 100 hits with `SearchIndexCursor`, and paints matched
words onto the PDF page (including words hyphenated across line breaks) using
`searchlight_pdf` and `pdfrx`.

*(The bundled PDFs live in git and are excluded from the pub.dev archive to
keep the package small; run `sh tool/build_books.sh` from `example/` to rebuild
them from source.)*

### Tome Keeper

Tome Keeper, a Flutter tabletop RPG PDF reader built with Searchlight, uses all
four layers with the same query rules:

- **Book text search**: `searchlight_pdf`'s `PdfBookIndexer` indexes imported
  PDFs in 32-page resumable batches into a `DiskCollection`, while a long-lived
  worker isolate runs `SearchIndex([Retriever.pages(collection)])` and caches
  per-page match ranges so scrolling highlights stay instant.
- **Help search**: An in-memory `Searchlight` database (`stemming: true`,
  `useDefaultStopWords: true`) indexes Markdown Help sections with field boosts
  (`title: 5`, `heading: 3`, `keywords: 2`) and slices snippets straight from
  `SearchHit.matches`.
- **Instant library filtering**: `Query.parse(input).matches(...)` filters book
  titles, book sets, Board clips, and import lists in memory without maintaining
  extra indexes.

### Companion Packages

- **[`searchlight_pdf`](https://github.com/Jason-Holt-Digital/searchlight_pdf)**
  : Normalizes PDF text extraction quirks
  (line-break hyphens, letter-spaced headings, ligatures), provides
  `PdfBookIndexer` for 32-page resumable background indexing into
  `DiskCollection`, and maps `matches` ranges back to PDF page line rectangles
  (`matchBoxes`).
- **[`searchlight_highlight`](https://pub.dev/packages/searchlight_highlight)**:
  Standalone excerpt trimming and HTML `<mark>` output. Optional in 0.3.0 when
  `hit.matches` UTF-16 ranges already give you what your UI needs.
- **[`searchlight_parsedoc`](https://pub.dev/packages/searchlight_parsedoc)**:
  HTML and Markdown extraction helpers for turning documents into Searchlight
  records.

## Extensions

For advanced customization of `Searchlight` databases, pass `plugins`
(`List<SearchlightPlugin<Object?>>`) or `components` (`SearchlightComponents`)
to `Searchlight.create` and `Searchlight.fromJson` / `Searchlight.restore`:

- **Lifecycle hooks** register via top-level `SearchlightPlugin` fields
  (`afterCreate`, `beforeInsert`, `afterInsert`, `beforeRemove`, `afterRemove`,
  `beforeUpdate`, `afterUpdate`, `beforeUpsert`, `afterUpsert`,
  `afterInsertMultiple`, `beforeRemoveMultiple`, `afterRemoveMultiple`,
  `beforeUpdateMultiple`, `afterUpdateMultiple`, `beforeUpsertMultiple`,
  `afterUpsertMultiple`, `beforeSearch`, `afterSearch`).
- **Component overrides** (`SearchlightComponents`, or returned per schema by
  `SearchlightPlugin.getComponents`) can replace `tokenizer`, `index`,
  `sorter`, `documentsStore`, `pinning`, `validateSchema`,
  `getDocumentIndexId`, `getDocumentProperties`, and `formatElapsedTime`.

Current extension constraints:

- Hooks are synchronous only; passing an `async` hook throws
  `UnsupportedError` before mutations or search run.
- `beforeInsertMultiple`, `beforeLoad`, and `afterLoad` exist on
  `SearchlightPlugin` but are not dispatched.
- Conflicting component registrations fail fast with
  `ExtensionResolutionException`.
- Snapshots record plugin order and component IDs; restoring with a different
  plugin/component graph throws `SerializationException`.

See [searchlight-extension-status.md](https://github.com/Jason-Holt-Digital/searchlight/blob/main/docs/research/searchlight-extension-status.md)
for the full compatibility matrix.

## Upgrading from 0.2.x to 0.3.0

0.3.0 introduces a few breaking changes to unify matching rules and add word
positions and context-ranked search:

| 0.2.x | 0.3.0 | Notes |
| --- | --- | --- |
| `db.search(term: 'ember')` | `db.search(query: Query.parse('ember'))` | `term`, `exact`, `tolerance`, `threshold`, and `SearchMode` are removed. |
| `db.search(term: 'ember', exact: true)` | `db.search(query: Query.parse('"ember"'))` | Quote words to disable trailing prefix matching. |
| `db.search(term: '')` | `db.search()` (or `query: null`) | `Query.parse('')` is empty and matches nothing; `query: null` returns all/filtered docs. |
| Fuzzy matching (`tolerance: 1`) | Removed | Use stemming (`stemming: true`) and last-word prefix matching instead. |
| Persisted 0.2.x snapshots (format `1`) | Rebuild from source records (`currentFormatVersion == 3`) | Old snapshots lack word positions and old analyzer terms; `fromJson`/`restore` throws `SerializationException`. |
| `SearchIndex` (internal per-field index in `SearchlightIndexFactory`) | `IndexManager` | `SearchIndex` now names the multi-retriever context-ranked search. |

### Behavior Changes to Watch For

1. **Stricter multi-word matching**: `Searchlight.search` now requires every
   query word in a single string field, and only the last unquoted word matches
   as a prefix (0.2.x prefix-matched every word).
2. **Tokenizer updates**: Word splitting uses one Unicode rule for every
   language (apostrophes and underscores now split words); hyphenated words
   index their parts plus the joined form; diacritics fold before stemming and
   `ß` folds to `ss`; built-in English stop words now include `a`.
3. **Custom index components**: If you implemented a `SearchlightIndexComponent`,
   rename `SearchIndex` to `IndexManager`:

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
