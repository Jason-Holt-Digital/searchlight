# Architecture

Searchlight is one Dart library (`package:searchlight/searchlight.dart`)
with four entry points that share one query parser and one text analyzer.
Companion packages in their own repositories build on it. This page shows
how the pieces fit, how data flows through them, and what each store writes
to disk.

## Layers and packages

```mermaid
flowchart TD
  subgraph app["App (Tome Keeper, example/)"]
    ui["Search box and results"]
  end

  subgraph companions["Companion packages"]
    pdf["searchlight_pdf<br/>PdfPageIndex.disk / .memory<br/>normalizePdfPageText, matchBoxes"]
    sem["searchlight_semantic<br/>SemanticPageIndex, EmbedWorker"]
    hl["searchlight_highlight<br/>excerpts, HTML mark"]
    pd["searchlight_parsedoc<br/>HTML and Markdown to records"]
  end

  subgraph core["searchlight"]
    query["Query.parse<br/>Query.matches / Query.ranges"]
    tok["Tokenizer"]
    si["SearchIndex<br/>interleave by rank, HybridMerge"]
    recs["Searchlight<br/>records in memory"]
    disk["DiskCollection<br/>segment files"]
    vec["VectorCollection<br/>int8 vectors"]
  end

  ui --> query
  ui --> si
  query --> tok
  recs --> tok
  disk --> tok
  si -- "Retriever.records" --> recs
  si -- "Retriever.pages" --> disk
  si -- "Retriever.vectors" --> vec
  pdf -- "disk on native" --> disk
  pdf -- "memory on web" --> recs
  sem -- "putBatch" --> vec
  sem -- "readPages" --> pdf
  sem -- "query vector" --> si
  pd --> recs
  hl -. "uses hit.matches" .-> ui
```

- **`Query` and `Tokenizer`** (`lib/src/search/query.dart`,
  `lib/src/text/`). `Query.parse` turns input into clauses (required words,
  phrases, a last-word prefix). Every store re-analyzes `query.input` with
  its own `Tokenizer`, so indexed terms and query terms always match.
  `Query.matches` and `Query.ranges` work on plain strings with no index.
- **`Searchlight`** (`lib/src/core/`). Structured records in memory, indexed
  in radix, AVL, BKD and bool trees (`lib/src/trees/`) and scored with BM25,
  QPS or PT15 (`lib/src/scoring/`). Supports filters, facets, sorting,
  grouping, pinning and snapshots. Runs on every platform.
- **`DiskCollection`** (`lib/src/disk/`). Page text in groups (one group per
  book), stored as immutable segment files. Term dictionaries load on first
  read; postings and stored text stay on disk. Native only, blocking I/O.
- **`VectorCollection`** (`lib/src/vectors/`). One int8 vector per page
  window, held in memory and optionally stored in a directory. Search is a
  dot product per vector, best window per page.
- **`SearchIndex`** (`lib/src/search_index.dart`). One query across several
  `Retriever`s. Without a query vector, each retriever keeps its own order
  and the hits interleave by rank. With a vector, `HybridMerge` merges the
  first window of text hits and vector hits by reciprocal rank fusion and
  keeps the top text hits at their ranks.

Companion packages depend on `searchlight` from pub.dev:

| Package | Depends on | Role |
| --- | --- | --- |
| [`searchlight_pdf`](https://github.com/Jason-Holt-Digital/searchlight_pdf) | `searchlight` | Cleans PDF page text, indexes books in 32-page batches into a `DiskCollection` (`PdfPageIndex.disk`) or a `Searchlight` database (`PdfPageIndex.memory`, for the web), and maps hit ranges to page rectangles (`matchBoxes`). |
| [`searchlight_semantic`](https://github.com/Jason-Holt-Digital/searchlight_semantic) | `searchlight`, `searchlight_pdf` | Runs multilingual-e5-small through ONNX Runtime on a worker isolate, writes page vectors into a `VectorCollection` (`SemanticPageIndex`), and embeds queries for `SearchIndex.search(vector:)`. Native only. |
| [`searchlight_highlight`](https://github.com/Jason-Holt-Digital/searchlight_highlight) | `searchlight` | Trims excerpts around matches and renders HTML `<mark>`. |
| [`searchlight_parsedoc`](https://github.com/Jason-Holt-Digital/searchlight_parsedoc) | `searchlight` | Extracts text from HTML and Markdown into `Searchlight` records. |

Tome Keeper, a Flutter PDF reader, uses all of them: a `PdfPageIndex.disk`
for book text, a `Searchlight` database for reader records (highlights,
bookmarks, tags, contents entries), and a `SearchIndex` over both on a
long-lived worker isolate, with `searchlight_semantic` vectors when search by
meaning is on. `README.md` ("How Tome Keeper Uses Searchlight") has the
details. `example/` is a smaller app built the same way.

## Indexing flow

```mermaid
sequenceDiagram
  participant App
  participant Pdf as PdfPageIndex (searchlight_pdf)
  participant Disk as DiskCollection
  participant Sem as SemanticPageIndex (searchlight_semantic)
  participant Vec as VectorCollection

  App->>Pdf: index(source, bookId)
  loop every 32 pages
    Pdf->>Pdf: normalizePdfPageText
    Pdf->>Disk: putBatch(book, n, pages)
  end
  Pdf->>Disk: finishGroup(book)
  App->>Sem: index the book (optional)
  loop every 32 pages
    Sem->>Pdf: readPages(book, pages)
    Sem->>Sem: embed on the worker isolate
    Sem->>Vec: putBatch(book, n, vectors)
  end
  Sem->>Vec: finishGroup(book)
```

Each committed batch is searchable at once, and `groups[book]` records which
batches exist, so an interrupted run resumes where it stopped.
`finishGroup` merges the batches into one file. Records go into
`Searchlight` with `insert`, `update` and `remove` as the app's data
changes.

## Search flow

1. The app calls `Query.parse(input)`, and on the semantic path embeds the
   input into a query vector.
2. `SearchIndex.search(query, groups:, kinds:, vector:, limit:, after:)`
   asks each retriever for hits: `Searchlight.search` for records,
   `DiskCollection.search` (BM25 across the whole collection) for pages,
   `VectorCollection.search` for vectors.
3. Hits are interleaved by rank, or merged by `HybridMerge` when a vector is
   given. `total`, `countsByGroup` and `countsByKind` cover every result
   page; `next` is a `SearchIndexCursor` for the following page.
4. Each hit carries UTF-16 `matches` into its text. The app reads page text
   with `DiskCollection.pageText` and passes the ranges to
   `searchlight_pdf`'s `matchBoxes` to mark the page.

## Files on disk

### `DiskCollection` directory

```text
<directory>/
  manifest.json     format, analyzer, groups and their files
  segments/<n>.seg  one immutable segment per complete group or per batch
  write.lock        exclusive lock held by every write
```

- `manifest.json` holds `format` (`segmentFormatVersion`, now 1),
  `analyzer` (`Tokenizer.analyzerVersion`, language and whether it stems),
  `next` (the next file number), `generation`, and per group `complete` and
  its files by batch number. A different `format` or `analyzer`, or
  unreadable JSON, opens the collection empty with `needsRebuild` true.
- A segment file starts with a 16-byte header (magic `SLSG`, format
  version, section count), then a section table, then sections for field
  names, documents, the term dictionary, term bytes, postings (document,
  field, word positions and UTF-16 offsets) and stored text. The full layout
  is documented on `SegmentBuilder` in `lib/src/disk/segment.dart`.
- A write creates a new file under a new number, writes `manifest.json.tmp`,
  renames it over `manifest.json`, then deletes files the manifest no longer
  names. A crash at any step leaves the last committed state readable.

### `VectorCollection` directory

```text
<directory>/
  manifest.json      format, VectorSpec, groups and their files
  vectors/<n>.vec    one immutable file per batch or complete group
  write.lock
```

- `manifest.json` records the `VectorSpec` (model, model and tokenizer
  SHA-256, runtime, dims, windows, quantization). A different spec or format
  opens empty with `needsRebuild` true, and a persisted `rebuild` flag keeps
  it true until the caller calls `finishRebuild()`.
- A `.vec` file is a 16-byte header (magic, format version, dims, row
  count), then one `12 + dims` byte row per vector: page (u32), scale (f32),
  window (u8), 3 zero bytes and the int8 values. See `VectorBlock` in
  `lib/src/vectors/vector_collection.dart`.

### `Searchlight` snapshots

`persist` writes the whole database as one CBOR (default) or JSON document
through a `SearchlightStorage`, such as `FileStorage`. The snapshot records
`currentFormatVersion` (now 3), the tokenizer settings, plugin names and
component IDs; `restore` throws `SerializationException` when they do not
match.

### Changing a format

Each reader checks the format version before it reads anything else. A
change to any of these layouts needs a new version number: a
`DiskCollection` or `VectorCollection` with an older version then opens
empty with `needsRebuild` true instead of being misread, and a snapshot
with any other version throws `SerializationException`.
`doc/runbooks/damaged-index.md` covers what apps do when that happens.
