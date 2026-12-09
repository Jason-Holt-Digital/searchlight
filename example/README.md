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
  with `PdfBookIndexer` from
  [searchlight_pdf](https://github.com/Jason-Holt-Digital/searchlight_pdf)
  into a `DiskCollection` in the app support folder, and searches it with
  `Retriever.pages`. Later launches reuse the index until a bundled PDF's
  sha256 changes.
- On the web, where `DiskCollection` has no file system, it reads every page
  at launch into an in-memory `Searchlight` database with `bookId` and
  `kind` enum fields and searches it with `Retriever.records`.
- The notes are records in a second in-memory database.
- "Searching from" sets the `groups` the search keeps: one of the books,
  the Rulebooks Set (both books), or the library (every page and note).
  The status line counts the hits in each book.
- Opening a page result shows the page with each match marked by
  `matchBoxes`, from the hit's ranges and pdfrx's character boxes. A word
  hyphenated across a line is marked on both lines.
- The status line also shows how long each search took.

## Run

```bash
flutter pub get
flutter run -d macos
flutter run -d web-server   # then open the printed URL
```

The first macOS launch indexes about 560 pages. The web build reads them on
every launch.

## Test

```bash
flutter analyze
flutter test
```

`test/library_test.dart` runs the search over fake page text through both
page indexes, in memory and on disk in a temporary folder: book scopes and
their counts, a
hyphenated word split across lines, a note found by a word from its middle,
a stop word in the query, and empty pages left out; and that the disk index
is rebuilt when the books change.
