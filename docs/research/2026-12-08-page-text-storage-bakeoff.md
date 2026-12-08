# Page text storage bakeoff, 2026-12-08

This note records the measurements behind the storage decision in
[the unified search plan](../plans/2026-12-08-unified-search-plan.md).
The prototype was throwaway code in `/tmp/sl-proto/bench`. It is not kept.

## Question

Which storage can hold book page text for a Tome Keeper library inside the
120 MB memory budget that Tome Keeper PR #727 set for low-RAM Android phones?

## Setup

- Corpus: 229 PDFs from Jason's TTRPG library, extracted with `pdftotext`.
  11,608 pages, 10,619 with text, 27 MB of text. Each page went through
  `normalizePdfPageText` from `searchlight_pdf` 0.1.0.
- Machine: Mac mini, Apple silicon, 10 cores, Dart 3.14.2, AOT executable.
  Another session's `flutter_tester` runs kept the load average between 26 and
  34 for the whole run. Rounds were interleaved so both sides saw the same load.
- Variants:
  - `searchlight`: Searchlight 0.2.3 in memory, saved as one CBOR snapshot.
    The query copies Tome Keeper's Help search (exact pass plus a last-word
    prefix pass).
  - `fts5`: Tome Keeper's SQLite FTS5 table, tokenizer, query builder, and
    queries, copied from Tome Keeper at `c9b9ebdb`.
  - `segments`: one immutable file per book. The term dictionary loads into
    memory on open. Postings with character offsets are read on demand through
    `RandomAccessFile`. A manifest lists the live files. Searchlight's tokenizer
    analyzes the text.
- Queries: 20 fixed queries, each run 5 times per process. The table reports
  the median of each query's 5 runs, then the median and the maximum across
  the 20 queries.

## Results

| Measure | searchlight | fts5 | segments |
| --- | --- | --- | --- |
| Full build | 211 s | 3.0 s | 6.5 s |
| Peak memory during full build | 897 MB | 118 MB | 148 MB |
| Size on disk | 82 MB | 59 MB | 15 MB |
| Open from disk | 7.3 s | 2 to 21 ms | 7 to 50 ms |
| Memory after open | 885 MB | 19 MB | 27 MB |
| Peak memory after 20 queries | 1,102 MB | 54 to 59 MB | 38 MB |
| All books, query p50 (range over rounds) | 6.7 ms (1 round) | 5.0 to 6.7 ms | 3.5 to 5.4 ms |
| All books, slowest query | 74 ms | 44 to 82 ms | 15 to 25 ms |
| One 663-page book, query p50 | 1.9 ms | 2.1 to 2.5 ms | 0.1 ms |
| Ten largest books, query p50 | 3.6 ms | 4.2 to 4.4 ms | 0.9 to 1.4 ms |
| Remove a 298-page book | 4.8 s with save | 57 ms | under 1 ms |
| Add a 298-page book | 15.9 s with save | 103 ms | 435 ms |
| Peak memory while adding that book | 1,168 MB | 46 MB | 70 MB |

`fts5` and `segments` ran 5 interleaved rounds. `searchlight` ran 1 round,
because its memory, not its speed, rules it out. The add and remove rows use
the 298-page Fate Core SRD against the full-corpus data, one run each. Add and
remove times include the save. Every number comes from the JSON records in
[2026-12-08-bakeoff-logs](2026-12-08-bakeoff-logs/).

## What the numbers mean

- In-memory Searchlight cannot hold a library. Opening the snapshot needs
  885 MB, more than 7 times the budget. Saving converts the whole index to
  JSON and then CBOR, so a one-book change costs 12 s and a second full copy
  in memory.
- `segments` and `fts5` both fit the budget and answer in single-digit
  milliseconds. The speed difference is small next to the machine load. Do
  not read it as a ranking.
- `segments` disk size excludes page text. `fts5` stores page text in
  `search_pages` for snippets. A fair comparison adds the text that snippets
  need to `segments`.
- The full `segments` build peaked at 148 MB because it built every book in
  one process. Tome Keeper indexes one book in 32-page batches. One 298-page
  book peaked at 70 MB.

## Matching differences

Counts are pages that match across all books.

| Query | searchlight | fts5 | segments | Cause |
| --- | --- | --- | --- | --- |
| `hit points` | 3,132 | 856 | 848 | The Help pattern ORs the prefix pass with the exact pass |
| `"magic missile"` | 92 | 4 | 20 | `segments` treats a phrase as all words; Searchlight keeps the quote character |
| `stres` | 673 | 2,081 | 673 | FTS5 stems the prefix, inferred, not confirmed |
| `grid-based` | 0 | 8 | 0 | Searchlight's English tokenizer keeps `grid-based` as one token |
| `the` | 0 | 9,493 | 0 | Stop word. A query of only stop words returns nothing |

Single-word queries match within 1 percent across `fts5` and `segments`.
In the 5-book smoke comparison, `segments` and `searchlight` returned identical
page sets for single words, because they share the tokenizer. The full corpus
has no page-set comparison; its counts agree for every single-word query.

## Not measured

- Android memory and speed. These numbers come from macOS.
- Extraction cost. `pdfrx` page text extraction dominates indexing in Tome
  Keeper and is the same for every variant.
- Phrase queries in `segments`. The prototype treated them as all words.
