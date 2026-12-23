# Changelog

All notable changes to this project will be documented in this file.

## [0.4.3] - 2026-12-24

### Fixed

- On Windows, `DiskCollection` and `VectorCollection` no longer throw
  `PathAccessException` when one isolate or process writes while another
  reads. Windows refuses to replace a file that is open and to open one that
  is being replaced, so both now retry for about a quarter of a second. A
  refusal that lasts longer still throws. Other systems are unchanged.

## [0.4.2] - 2026-12-11

### Added

- `VectorCollection`: one int8 vector per page window, in groups added in
  batches like `DiskCollection`, with `search` by dot product and the best
  window per page. `VectorCollection.open` stores it in a directory (one
  file per batch, a manifest replaced by rename, a write lock, `refresh`,
  damaged files dropped with `needsRebuild`); `VectorCollection.memory`
  works on every platform. `VectorSpec` records the model, tokenizer,
  runtime and settings, and a directory written with another spec opens
  empty, with `needsRebuild` true until `finishRebuild`.
- `Retriever.vectors`, and `SearchIndex.search(vector:, merge:)`: with a
  query vector, text hits and vector hits are merged by reciprocal rank
  fusion over a first window, with `HybridMerge`'s guard that keeps text's
  top hits at their text ranks. `SearchIndexHit.vectorOnly` and
  `SearchIndexResult.vectorOnlyByGroup` mark and count those pages. Without
  a vector, `search` returns exactly what it did before.
- `DiskCollection.pageNumbers(group)` and `DiskCollection.readPages(group,
  pages)`: list a group's stored pages and read many pages' stored text,
  opening each segment file once. Both have bodies in `DiskCollection`, so a
  subclass written for 0.4.0 still compiles.

## [0.4.1] - 2026-12-09

### Changed

- Requires Dart `^3.14.0` (was `^3.3.0`).
- The library doc comment describes the four entry points (`Query`,
  `Searchlight`, `DiskCollection` and `SearchIndex`), and the last
  undocumented public API elements (`DocId.id` and the constructors of
  `SearchlightStorage`, `InMemorySearchlightDocumentsStore` and
  `InMemorySearchlightPinningStore`) have doc comments.

## [0.4.0] - 2026-12-09

0.4.0 has breaking changes. See "Migrating from 0.3.x" below.

### Added

- `Query.ranges(text)`: the UTF-16 ranges of the words a query matches in a
  string, by the same word rules as `SearchHit.matches`, so a renderer can
  mark stemmed and diacritic-folded words. Unlike `SearchHit.matches`, each
  clause is marked wherever it occurs, even when another clause does not.
- `Tokenizer(language:)` accepts the 11 two-letter codes `en`, `de`, `es`,
  `fi`, `fr`, `it`, `nl`, `no`, `pt`, `ru` and `sv`.
- `SearchIndexResult.countsByGroup` and `SearchIndexHit.group`.

### Changed

- **Breaking:** `Searchlight.create` takes text analysis only through
  `tokenizer:`. The `language`, `stemming`, `stemmer`, `stopWords`,
  `useDefaultStopWords`, `allowDuplicates`, `tokenizeSkipProperties` and
  `stemmerSkipProperties` parameters and `SearchlightComponents.tokenizer`
  are removed.
- **Breaking:** `Searchlight.language`, and the `language` passed to search
  hooks, is the full language name (`'english'`, `'german'`), where 0.3.x
  gave the code passed to `create` (`'en'` by default).
- `reindex` works with any tokenizer, including one with a custom `stemmer`.
  Snapshots (`toJson`, `serialize`, `persist`) work with any tokenizer
  except one with a custom `stemmer` callback, which throws
  `SerializationException`, since a function cannot be saved.
  Snapshots written by 0.3.0 restore with the same hits.
- **Breaking:** `SearchIndex.search(query, {groups, kinds, limit, after})`
  filters by group and kind and no longer ranks by reader context.
  `Retriever.records(db, {group, kind, page})` takes the names of the fields
  that hold each record's group, kind and page; it throws `ArgumentError`
  unless `group` and `kind` name top-level `SchemaType.enumType` fields.
- `DiskCollection.search` reads `query.input` with the collection's own
  tokenizer, so a query parsed with another tokenizer still finds what the
  collection indexed.
- **Breaking:** `DiskCollection.open` throws `ArgumentError` for a tokenizer with a custom
  `stemmer` or skip properties, which its manifest cannot record. Collections
  written by 0.3.0 open without a rebuild.
- **Breaking:** hook typedefs return `void` instead of `FutureOr<void>`.
- `Tokenizer` keeps its own unmodifiable copies of the skip-property sets.

### Removed

- **Breaking:** `SearchContext`, `ContextTier`, `SearchIndexHit.bookId`,
  `SearchIndexHit.tier` and `SearchIndexResult.countsByBook`.
- **Breaking:** the `tiers:` parameter of `DiskCollection.search`,
  `DiskHit.tier`, and `SearchResult.countsByBook` and `countsByKind`.
- **Breaking:** the `beforeInsertMultiple`, `beforeLoad` and `afterLoad`
  hooks, `SearchlightLoadHook`, and `Searchlight.dispose`, none of which
  were ever called or did anything.

### Fixed

- The `package:searchlight/searchlight.dart` barrel compiles on the web
  ([#29](https://github.com/Jason-Holt-Digital/searchlight/issues/29)).
  `DiskCollection.open` throws `UnsupportedError` there, and `FileStorage`
  `save` and `load` complete with `UnsupportedError`.
- PT15 scores each matched word only where it appears as a whole word, so a
  quoted or non-final word such as `"fire"` no longer also scores longer
  indexed words that start with it, such as `fireball`
  ([#22](https://github.com/Jason-Holt-Digital/searchlight/issues/22)).
- QPS gives a tokenize-skip field its exact-match score when the field's
  whole value equals the query
  ([#23](https://github.com/Jason-Holt-Digital/searchlight/issues/23)).
- `Tokenizer.tokenize(language:)` accepts a two-letter code.

### Migrating from 0.3.x

- `Searchlight.create(language: 'german', stemming: true, ...)` becomes
  `Searchlight.create(tokenizer: Tokenizer(language: 'german', stemming: true, ...))`.
  The `Tokenizer` constructor takes the same option names.
- `components: SearchlightComponents(tokenizer: t)` becomes `tokenizer: t`.
- `Retriever.records(db)` becomes
  `Retriever.records(db, group: 'bookId', kind: 'kind', page: 'page')`.
- `index.search(query, SearchContext.library, bookIds: ids)` becomes
  `index.search(query, groups: ids)`, and `hit.bookId` becomes `hit.group`.
  To rank the open book above the rest, run one search per scope.
- `result.countsByBook` on a `SearchIndexResult` becomes `countsByGroup`.
  For counts from `Searchlight.search` alone, search through a
  `SearchIndex` with `limit: 0`.
- Compare `Searchlight.language`, and the `language` a search hook gets,
  with full names (`'english'`), not codes.
- `collection.search(query, tiers: [...])` on a `DiskCollection` becomes one
  `collection.search(query, groups: ...)` per scope, and `DiskHit.tier` is
  gone.
- Hooks return `void`; remove `beforeInsertMultiple`, `beforeLoad`,
  `afterLoad` and `SearchlightLoadHook`.
- `DiskCollection.open` with a custom `stemmer` or skip properties throws;
  use a built-in stemmer and no skip properties.
- Remove calls to `Searchlight.dispose`.
- A `DiskCollection` written by 0.3.x with a custom stemmer opens without
  `needsRebuild`; delete its directory and index again.
## [0.3.0] - 2026-12-09

### Added

- `Query.parse`, `Query.matches`, and `QueryClause`: one matching rule across
  plain strings, `Searchlight`, `DiskCollection`, and `SearchIndex`. Every word
  is required, quoted text (straight or curly quotes) and hyphenated words act
  as phrases, only the last unquoted word matches as a prefix (even before
  trailing punctuation or stop words), punctuation splits words and is
  otherwise ignored (`d12+` searches `d12`), and a stop-word-only query searches
  those words as plain exact words.
- `Tokenizer.analyze`, `Token` (UTF-16 `start`/`end` offsets, word `position`,
  `joined`, and `stopWord`), and `Tokenizer.analyzerVersion`.
- `Searchlight.search(query:)`: matches by `Query` rules using word positions
  stored for every string field. Each `SearchHit` includes `matches` (sorted,
  non-overlapping UTF-16 ranges per matching field), and `SearchResult`
  includes `countsByBook` and `countsByKind` over the full result set (same
  scope as `count`).
- `DiskCollection`, `DiskPage`, `DiskGroup`, `DiskHit`, `DiskCursor`, and
  `DiskSearchResult`: on-disk binary segment storage for libraries too large to
  hold in memory. Pages belong to groups (one per book) that are replaced or
  removed whole (`replaceGroup`, `removeGroup`), or streamed in numbered
  batches (`putBatch`, `finishGroup`) that are immediately searchable and
  resumable after a crash. Writes swap `manifest.json` by atomic rename under
  an exclusive `write.lock` (`flock` on POSIX, `LockFileEx` on Windows);
  readers call `refresh()` to see new writes. `search` ranks by whole-collection
  BM25, supports `groups:` filtering and single-pass `tiers:` ranking
  (`DiskHit.tier`), returns sorted, non-overlapping match ranges and
  `countsByGroup`, reads stored text with `pageText`, and pages with
  `DiskCursor` (`next` and `cursorAfter`, throwing `StateError` if the
  collection changes). Format or analyzer mismatches open empty with
  `needsRebuild` set. A missing or damaged segment, once read, is dropped
  alone: its group loses that batch and is no longer complete, other groups
  and batches stay, and `needsRebuild` stays set across opens until the group
  is replaced, removed, or given the dropped batches again. All file
  operations block synchronously and should run off the UI isolate.
- `SearchIndex`, `Retriever` (`Retriever.records` and `Retriever.pages`),
  `SearchContext` (including `SearchContext.library`), `ContextTier`,
  `SearchIndexHit`, `SearchIndexResult`, and `SearchIndexCursor`: one query
  across multiple collections ranked by reader context (`currentBook`, then
  `currentSet`, then `library`). Within each tier, each retriever keeps its own
  order and retrievers interleave by rank. `kinds` and `bookIds` filter all
  retrievers; `countsByBook` and `countsByKind` span every tier; a single
  `SearchIndexCursor` pages across tiers and retrievers (throwing
  `ArgumentError` for another context and `StateError` once a retriever whose
  hits were already returned changes). `Retriever.records` requires `bookId`
  and `kind` to be `SchemaType.enumType` if declared (`ArgumentError`
  otherwise) and throws `StateError` at search time while the database has
  pinning rules. Pages use
  kind `'page'` by default and ID `'<kind>:<bookId>:<page>'`.
- Web compilation (`dart2js` and `dart2wasm`): `Query`, `Tokenizer`,
  `Searchlight`, and `SearchIndex` with `Retriever.records` work on the web.
  `DiskCollection` and `FileStorage` stay native only and throw
  `UnsupportedError` when called on the web.
- Flutter example app (`example/`) for macOS and the web searching two openly
  licensed PDF rulebooks (SRD 5.1 and Fate Core SRD) and sample notes through
  `SearchIndex` with context switching and on-page match boxes via
  `searchlight_pdf`, replacing the Markdown validation app and
  `build_validation_assets.dart`.

### Changed

- **Breaking:** Renamed the per-field index class built by index components
  from `SearchIndex` to `IndexManager`; `SearchIndex` now names the
  context-ranked search. Migrate by replacing `SearchIndex` with `IndexManager`
  in `SearchlightComponents(index: ...)` factories and `SearchlightIndexFactory`
  code (its API is unchanged).
- **Breaking:** `Searchlight.search` now takes `query: Query?`, requires every
  query word in one string field, and matches only the last unquoted word as a
  prefix (previously every word prefix-matched). Omitting `query` returns every
  document that passes `where`, while an empty `Query` matches nothing. Queries
  are read with the database's tokenizer. `tokenizeSkipProperties` fields hold
  each value as one term and match when the whole query equals it, or begins it
  when the last word is a prefix.
- **Breaking:** `Tokenizer` splits words with one Unicode rule across every
  language (runs of letters, combining marks, and digits). Apostrophes and
  underscores now split words (`don't` becomes `don` and `t`).
- **Breaking:** Hyphenated words are indexed as both their joined form and
  their parts (`grid-based` yields `gridbased`, `grid`, and `based`).
- **Breaking:** Diacritics fold before stemming, letters outside Latin-1 and
  Latin Extended-A also lose combining accents, and `ß` folds to `ss`
  (`Jérémie` matches `jeremie`; `Straße` matches `strasse`).
- **Breaking:** `currentFormatVersion` is now `3`. Restoring a 0.2.x snapshot
  (or any snapshot without word positions) throws `SerializationException`.
  Rebuild the index from source records after upgrading.
- English stemming now uses code generated from Snowball's Dart backend instead
  of `snowball_stemmer` (identical stems, without exception-based control
  flow), cutting stemming of 5,000 reader records from ~250 ms to under 10 ms.
- Indexing reads stems from the tokenizer cache, and BM25 indexing analyzes
  each string once: building 5,000 reader records with BM25 drops from ~3 s to
  ~0.2 s (QPS and PT15 still analyze again for scoring).

### Fixed

- `DistanceUnit` is exported from `package:searchlight/searchlight.dart`, so
  `geoRadius(unit: ...)` can use units other than meters.
- Added `a` to the built-in English stop-word list so queries containing `a`
  with `useDefaultStopWords: true` no longer prefix-match nearly every record.

### Removed

- **Breaking:** Removed `Searchlight.search`'s `term`, `exact`, `tolerance`,
  and `threshold` parameters, fuzzy matching, and `SearchMode`. Use
  `query: Query.parse(text)` and quote words to match them whole.
- Removed `tool/memory_benchmark.dart` in favor of `tool/searchbench`, which
  measures build, save, open, query, and peak memory on page-text corpora and
  checks results against golden queries.
- Removed the unused `geobase` and `r_tree` dependencies, which also drops
  five packages they pulled in (`proj4dart` among them).

## [0.2.3] - 2026-04-04

### Added

- Added a repository benchmark helper, `tool/memory_benchmark.dart`, for
  measuring whole-process RSS, serialize/restore peak memory, and JSON/CBOR
  snapshot sizes against an explicit corpus path.

### Changed

- Documented the benchmark helper and its caveats in the repository docs,
  including explicit corpus-path input, supported text extensions, and the
  distinction between whole-process RSS and isolated index memory.

## [0.2.2] - 2026-03-30

### Changed

- Removed a final round of extraneous README wording for the package-family
  documentation refresh.

## [0.2.1] - 2026-03-30

### Changed

- Simplified the README package-role guidance and removed extraneous companion
  package wording.

## [0.2.0] - 2026-03-30

### Changed

- Moved highlighting and excerpt generation guidance to the companion package
  `searchlight_highlight`.
- Expanded companion-package documentation for highlight and parsedoc package
  discovery.

### Removed

- Built-in highlighting helpers from the core `searchlight` package API.

## [0.1.0] - 2026-03-30

### Added

- Initial public release of the Searchlight core package.
- Schema-based full-text indexing, filtering, sorting, grouping, and facets.
- JSON and CBOR persistence APIs plus file-backed storage helpers.
- `SearchlightPlugin` extension hooks and component replacement support.
- Standalone text highlighting helpers and a Flutter validation example app.

### Changed

- Tightened persisted-index restore and locale-aware sorting behavior to better
  match Orama core semantics.
- Removed the internal `DocumentAdapter` abstraction from the public API
  surface.
- Polished package docs for publish readiness, including clearer pure Dart
  positioning and app-integration guidance.
