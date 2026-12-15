# Searchlight example

A Flutter app that searches two PDF rulebooks and a few notes with one
`SearchIndex`, scoped to the books the reader picks, and marks the matched words on
the page.

- The books are the System Reference Document 5.1 and the Fate Core SRD,
  both openly licensed; see [assets/books/ATTRIBUTION.md](assets/books/ATTRIBUTION.md).
  The PDFs are in git but not in the published `searchlight` package. To
  rebuild them from their sources, run `sh tool/build_books.sh` from
  `example/`; it needs curl, unzip, shasum, pandoc and uv.
- On macOS (and other `dart:io` platforms) the app indexes each book once
  with `PdfPageIndex.disk` from
  [searchlight_pdf](https://github.com/Jason-Holt-Digital/searchlight_pdf)
  in the app support folder. Later launches reuse the index until a bundled
  PDF's sha256 changes.
- On the web, where there is no file system, it reads every page at launch
  into `PdfPageIndex.memory`. Both search through `pages.retriever`.
- The notes are records in a second in-memory database.
- "Searching from" sets the `groups` the search keeps: one of the books,
  the Rulebooks Set (both books), or the library (every page and note).
  The status line counts the hits in each book.
- Opening a page result shows the page with each match marked by
  `matchBoxes`, from the hit's ranges and pdfrx's character boxes. A word
  hyphenated across a line is marked on both lines.
- The status line also shows how long each search took.
- On macOS, "Search by meaning too" adds
  [searchlight_semantic](https://github.com/Jason-Holt-Digital/searchlight_semantic):
  it checks the Mac with `SemanticCapability` (Apple silicon, macOS 14,
  450 MB free), downloads the 126 MB multilingual-e5-small model once into
  the app support folder (the ONNX file from Hugging Face and the tokenizer
  file from a searchlight_semantic release, both pinned by SHA-256), adds a
  vector for each page with `SemanticPageIndex`, and then passes each
  query's vector to the same `SearchIndex`. Pages only meaning found are
  labelled "found by meaning". Nothing is bundled, and text search works
  while it runs and if it fails.
- The web build searches text only and says so: there is no ONNX Runtime
  or file system there.

## Run

```bash
flutter pub get
flutter run -d macos
flutter run -d web-server   # then open the printed URL
```

The first macOS launch indexes about 560 pages. The web build reads them on
every launch. Release builds for macOS are arm64 only, because fonnx 1.4.0
ships no Intel macOS library.

## Try a search

This needs no account, key or network after `flutter pub get`.

1. From `example/`, run `flutter pub get`, then `flutter run -d macos`.
2. Wait for the line under "Search by meaning too" to read
   `Pages and notes ready`. On the first launch it counts up through
   `Indexing <book>: <pages read>/<pages>` for each book first.
3. With "Library" selected, type `fireball` in the search box.
4. The status line reads `21 hits in <time> · 21 SRD 5.1`, and the first
   result is `Page · SRD 5.1, p. 110` with "Fireball" highlighted in its
   excerpt.
5. Click that result. The page opens on the right with the word marked.
6. Press `q` in the terminal running `flutter run` to quit.

The same query through the command-line check returns the same 21 pages:
`dart run tool/searchbench/bin/searchbench.dart check --corpus tool/searchbench/corpus`
from the repository root reports `"returned": 21` for the `fireball` case.
## Test

```bash
flutter analyze
flutter test
```

`test/library_test.dart` runs the search over fake page text through both
page indexes, in memory and on disk in a temporary folder. It covers book
scopes and their counts, a hyphenated word split across lines, a note found by a word from its middle,
a stop word in the query, and empty pages left out; that the disk index
is rebuilt when the books change; and, with a fake embedder, that vector
hits merge with text hits and are marked as found by meaning.
