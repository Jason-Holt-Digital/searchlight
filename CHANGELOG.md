# Changelog

All notable changes to this project will be documented in this file.

## [0.3.0] - Unreleased

### Added

- The package compiles for the web. `Searchlight`, `Query`, and
  `SearchIndex` with `Retriever.records` work there. `DiskCollection`
  and `FileStorage` stay native only: on the web, `DiskCollection.open`
  and `FileStorage` calls throw `UnsupportedError`. Keep page text as
  records with `bookId` and `kind` enum fields there instead.
- The example app searches two openly licensed PDF rulebooks (SRD 5.1 and
  the Fate Core SRD) and a few notes through `SearchIndex`, from a book, a
  Set or the library, and marks matches on the page with
  `searchlight_pdf`. It replaces the Markdown validation app and its
  `build_validation_assets.dart` tool.
- `SearchIndex`: one search over a list of retrievers, ranked by where the
  reader is. `Retriever.records(db)` searches a `Searchlight` database and
  `Retriever.pages(collection)` a `DiskCollection` with one group per book.
  `search(query, SearchContext(bookId:, setBookIds:))` ranks hits in the
  context's book first, then the rest of its Set, then everything else, and
  reports each hit's `ContextTier`. Within a tier each retriever keeps its
  own order and the retrievers interleave by rank. `kinds` and `bookIds`
  filter both collections; `countsByBook` and `countsByKind` cover every
  tier; one `SearchIndexCursor` pages across tiers and retrievers. Records
  are tiered and filtered by their `bookId` and `kind` enum fields, and
  either field with another type is refused with `ArgumentError`; pages
  have kind `page` and the id `page:<bookId>:<page>`. A cursor throws
  `StateError` once the records or pages it paged through have changed. A
  records database with pinning rules is refused with `StateError`.
- `DiskCollection.search(tiers:)` ranks hits in the groups of each tier
  above later tiers, in one pass, without changing scores or counts. Each
  `DiskHit` reports its `tier`, and `DiskSearchResult.cursorAfter(hit)`
  continues after any hit on the page.
- `Query.parse` and `Query.matches`: one matching rule for every search
  surface. Every word is required, quoted text is a phrase, the last word also
  matches as a prefix unless quoted, punctuation is ignored (`d12+` searches
  `d12`), and a query of only stop words searches them as plain words.
- `Tokenizer.analyze`, which returns each word as a `Token` with its start
  and end offsets and its word position.
- `DiskCollection`: page text indexed in segment files on disk, for
  libraries too large to hold in memory. Pages belong to groups (one per
  book) that are replaced or removed whole, or added in numbered batches
  (`putBatch`, `finishGroup`) so indexing can resume after a crash. Every
  write swaps a manifest by rename, so a crash leaves the last committed
  state. `search(Query)` matches the way `Query.matches` does, ranks by BM25
  over the whole collection, filters by group, returns sorted,
  non-overlapping match ranges per field and counts per group, and pages
  with a cursor that throws `StateError` once the collection changes.
  Writes from any isolate or process take a lock on `write.lock` and wait
  for each other; readers call `refresh` to see new writes. Every call
  blocks on file I/O, so run it off the UI isolate. A format or analyzer
  mismatch, or a damaged or missing segment, reads as empty with
  `needsRebuild` set.

- `Searchlight.search(query:)` takes a `Query` and matches by its rules,
  using word positions the index now stores for every string field. Each
  `SearchHit` carries `matches`, the matched words as sorted,
  non-overlapping UTF-16 ranges by field, and `SearchResult` carries
  `countsByBook` and `countsByKind`, counted by `bookId` and `kind` over
  the same results as `count`.
- `Token.stopWord`, set on stop words that `Tokenizer.analyze` keeps.

### Changed

- **Breaking:** the per-field index class that index components build is
  renamed from `SearchIndex` to `IndexManager`, and `SearchIndex` now names
  the context-ranked search. To migrate, replace `SearchIndex` with
  `IndexManager` in `SearchlightComponents(index: ...)` factories and other
  `SearchlightIndexFactory` code; its API is unchanged.
- **Breaking:** `Searchlight.search` requires every query word, in one
  string field, and matches only the last unquoted word as a prefix. It used
  to match any word as a prefix. The query is read with the database's
  tokenizer. A `tokenizeSkipProperties` field holds its value as one term,
  so it matches when the whole query equals the value, or begins it when
  the last word is a prefix.
- Indexing reads stems from the tokenizer's cache, and BM25 indexing
  analyzes each string once: building 5,000 reader records with BM25 takes
  about 0.2 s instead of 3 s. QPS and PT15 still analyze each string again
  for scoring.
- English stemming uses code generated from Snowball's Dart backend instead
  of `snowball_stemmer`, which threw exceptions for control flow. Stems are
  unchanged, so stored indexes stay valid. Stemming the words of 5,000
  reader records takes under 10 ms instead of about 250 ms.
- **Breaking:** the tokenizer splits words the same way for every language:
  runs of Unicode letters, combining marks, and digits. Apostrophes and
  underscores now split words (`don't` is `don` and `t`).
- **Breaking:** a hyphenated word is indexed as its parts and the joined word,
  so `grid-based` yields `grid`, `based`, and `gridbased`.
- **Breaking:** diacritics are removed before stemming, and letters outside
  Latin-1 and Latin Extended-A also lose combining accents. `Jérémie` and
  `jeremie` now produce the same term. `ß` folds to `ss` (Orama's table
  folds it to `s`), so `Straße` and `strasse` match.
- **Breaking:** `currentFormatVersion` is now 3. Restoring an older
  snapshot (any index persisted by 0.2.x, whose terms come from the old
  tokenizer and which has no word positions) throws
  `SerializationException`. Rebuild the index from the source records after
  upgrading.

### Fixed

- The built-in English stop-word list now includes `a`. With
  `useDefaultStopWords: true`, a query containing `a` no longer prefix-matches
  almost every record.

### Removed

- **Breaking:** `search`'s `term`, `exact`, `tolerance` and `threshold`
  parameters, fuzzy matching, and `SearchMode`. Use `query: Query.parse(text)`;
  quote a word to match it whole.
- `tool/memory_benchmark.dart`. `tool/searchbench` measures build, save,
  open and peak memory on a page-text corpus, and checks results against
  golden queries.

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
