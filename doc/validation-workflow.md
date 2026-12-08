# Searchlight Validation Workflow

Searchlight includes a lightweight validation workflow for checking search
behavior against realistic corpora without committing private source material.

## Canonical Validation Sequence

From the repository root:

```bash
dart analyze
dart format --set-exit-if-changed .
dart test
dart run tool/searchbench/bin/searchbench.dart check --corpus tool/searchbench/corpus
dart pub publish --dry-run
```

From `example/`:

```bash
flutter pub get
flutter analyze
flutter test
flutter build web
flutter build macos
```

Use that sequence as the canonical validation pass before major refactors,
publish work, or companion-package extraction.

## Search Verification (searchbench)

`tool/searchbench/` checks search results against a corpus of book page
text. Each book is one `<book>.txt` file with a form feed after each page.
Every command runs the real Searchlight API and an SQLite FTS5 oracle that
copies Tome Keeper's page search, and prints a JSON report. Add
`--label NAME` to also write it to
`tool/searchbench/results/NAME-<yyyy-mm-dd>.json`.

The FTS5 oracle needs the system SQLite library (`libsqlite3-dev` on Debian
and Ubuntu; macOS has it).

### Build a corpus

```bash
tool/searchbench/corpus.sh DIR_OF_PDFS OUT_DIR
```

Runs `pdftotext` on each PDF. On macOS it skips files the file provider has
evicted (`stat -f %Sf` shows `dataless`), so it never downloads a book from
iCloud Drive. The public corpus is committed in `tool/searchbench/corpus/`;
see its `ATTRIBUTION.md`. Private corpora stay outside the repository.

### check

```bash
dart run tool/searchbench/bin/searchbench.dart check --corpus tool/searchbench/corpus
dart run tool/searchbench/bin/searchbench.dart check --corpus /path/to/private --corpus-name private
```

Runs the cases in `tool/searchbench/golden.yaml` for that corpus name.
Each case's expected pages come from a reader scan that uses neither engine
(whole words, case-insensitive, diacritics removed). A case passes when the
engine returns every expected page and each page it returns holds the query
words. `status` records Searchlight's result today: the command exits 1
when a `pass` case fails or a `known-fail` case passes. A fix flips the
status in the same change. Print a new case's expectation with
`searchbench expect --corpus DIR --query QUERY`.

For engines that mark matched words (Searchlight and the disk collection),
every range of every hit must cover exactly one analyzed word that the query
matched, so a range shifted by one character fails. Each case's report shows
the first hit's text with the marked words in brackets (`excerpt`). Reports
saved with `--label` for a corpus other than `public` leave excerpts out,
since they quote the books.

```bash
dart run tool/searchbench/bin/searchbench.dart check --corpus tool/searchbench/corpus --records 5000
```

`--records N` runs the golden queries over N reader records instead of
pages: highlights, bookmarks, page tags, contents entries and clips, each a
run of 3 to 40 words cut from a random page (every third with a `note` from
another page), the same for every run. A record is expected when one of its
fields passes the reader scan. A `pass` case fails when Searchlight misses
an expected record, returns one without the query words, marks a word the
query did not match, or reports `countsByBook` or `countsByKind` that
differ from its hits. `known-fail` cases are reported, not judged.

The `contexts` cases in `golden.yaml` search a query from a book, a Set
or the library through `SearchIndex`, over the disk collection and 5,000
generated reader records, and page through every result 50 hits at a time.
A context case fails when a hit sits in the wrong tier for its book, a tier
comes after a lower one, a hit repeats, the counts differ from the hits, or
either collection's hits leave the order that collection gives on its own
from the library once split by tier. With a book, the first hit must be in
that book. The report's `contexts` list gives each case's tier counts and
first hit ids.

### diff

```bash
dart run tool/searchbench/bin/searchbench.dart diff --corpus tool/searchbench/corpus
```

For each golden query, the pages Searchlight and FTS5 return, their overlap,
and samples of pages only one engine returns. `diskQueries` compares
Searchlight with the disk collection (`DiskCollection`) the same way; the
command exits 1 when the two return different pages for any query.

Both commands name the Searchlight engine `searchlight`: its in-memory index
searched with `search(query: Query.parse(text))`. Reports from before
SL-2 call it `searchlight+query`, a stand-in that filtered per-word prefix
searches with `Query.matches`.

### perf

```bash
dart compile exe tool/searchbench/bin/searchbench.dart -o /tmp/searchbench
/tmp/searchbench perf --corpus /path/to/corpus --rounds 5 [--baseline OLD.json]
/tmp/searchbench perf --corpus /path/to/private --corpus-name private \
  --engines disk,fts5 --add-book TBE-RPG-Core-Rulebook-PDF-09-04-2026
```

`--engines` picks the engines (default `searchlight,fts5,disk`). `index`
times `SearchIndex` over the disk collection from the library, and
`index-book=ID` the same with book ID in context. An engine written
`name@EXE` runs in EXE, a searchbench executable compiled from another
checkout, so one run interleaves the trunk and a branch:

```bash
mkdir /tmp/main && git archive origin/main | tar -x -C /tmp/main
(cd /tmp/main && dart pub get &&
  dart compile exe tool/searchbench/bin/searchbench.dart -o /tmp/sb-main)
/tmp/searchbench perf --corpus /path/to/private --corpus-name private \
  --engines disk@/tmp/sb-main,disk,index,index-book=ID
```

`p50VsFirstEngineMs` gives each engine's all-books query p50 minus the
first engine's. Each round
builds and saves each engine's index, opens each in a fresh process and
times every golden query (first run and median of 5), then removes and adds
back the book with the median file size. Peak RSS is whole-process; the
build step includes the loaded corpus text. Rounds alternate which engine goes first. The
report has per-round numbers, medians with min and max, peak RSS, and the
1-minute load before each run. It says `INCONCLUSIVE` when any load is above
the core count. `--add-book ID` adds a step to each round that opens the
index, removes that book, and adds it back one 32-page batch at a time, each
batch read and normalized when it is reached (the disk collection merges the
batches at the end); its `maxRssMb` is the peak of the whole step. When the
run includes `disk` and `fts5`, `gates` judges issue #10's limits: open
plus the first query at most 100 ms (the disk collection reads its metadata
on the first search), all-books query p50 at most FTS5's in the same run,
memory after queries at most 60 MB, and peak memory while adding the book at
most 80 MB. Times use the median round and memory the worst round. `--baseline` adds the ratio of each median to the same
median in an earlier report. Run it from a compiled executable: that is
what apps ship, and `dart run` adds JIT warm-up to every step.

### records_perf

```bash
dart compile exe tool/searchbench/bin/records_perf.dart -o /tmp/rp-branch
/tmp/rp-branch tool/searchbench/corpus 5000
```

Builds the in-memory index of 5,000 reader records (generated as for
`check --records`) and prints `buildMs`, resident memory before and after
the build (`addedMb`), and `analyzeColdMs` and `analyzeWarmMs`: analyzing
the same text twice with a new tokenizer, so the difference is the stemmer's
share. It uses only the insert API, so a copy compiled in a checkout of an
older commit gives a baseline; run the two executables in alternation.

### tokenize_perf

```bash
git worktree add /tmp/sl1-base af8bd5f
cp tool/searchbench/bin/tokenize_perf.dart /tmp/sl1-base/tool/searchbench/bin/
(cd /tmp/sl1-base && dart pub get &&
  dart compile exe tool/searchbench/bin/tokenize_perf.dart -o /tmp/tp-base)
dart compile exe tool/searchbench/bin/tokenize_perf.dart -o /tmp/tp-branch
/tmp/tp-base /path/to/corpus; /tmp/tp-branch /path/to/corpus
```

Times `Tokenizer.tokenize` the way indexing calls it (property name, cache
off), configured like the searchbench Searchlight engine (stemming, stop
words indexed), over the text and `alt` of every page: three runs after one
warm-up. The report gives `pages`, `strings` (two per page) and `ms`. The
base checkout lacks the file, so copy it in as above, then run the two
executables in alternation and compare medians.

## Public and Private Validation Data

Committed public-safe data:

- `test/fixtures/search_corpus.json`
- `test/fixtures/search_expectations.json`

Local private data:

- `.local/source/`
- `.local/generated_search_corpus.json`
- `.local/generated_search_snapshot.json`

Only public-safe fixture data should be committed.

## What Each Validation Path Proves

- public fixture corpus:
  committed safe records that prove the default in-memory indexing path
- local generated corpus:
  generated extracted records that prove your extraction output before
  persistence
- local generated snapshot:
  generated persisted index data that proves the restore path you will usually
  prefer in production

The example app is designed to make those three paths easy to compare.

## Generate Local Validation Assets

From the repository root:

```bash
dart run example/tool/build_validation_assets.dart
```

The tool:

1. reads markdown files from `.local/source/`
2. converts them into records with `url`, `title`, `content`, `type`, and
   `group`
3. builds a Searchlight index from those records
4. writes both a raw corpus JSON file and a persisted snapshot JSON file

The generator always writes those files to the package-root `.local/`
directory, even when you run it from `example/`.

Then copy the generated files into `example/assets/local/` if you want to run
the Flutter validation app with those local assets.

## Validate in Tests

Run the core package checks:

```bash
dart analyze
dart test
```

The root `dart analyze` intentionally excludes the nested Flutter `example/`
package. Analyze the example separately with Flutter tooling.

Integration coverage includes:

- fixture loading and schema validation
- search behavior against the public corpus
- local asset generation and snapshot round-tripping

## Validate in the Example App

From `example/`:

```bash
flutter pub get
flutter analyze
flutter run -d chrome
```

The example app can validate:

- raw fixture corpus loading
- desktop folder indexing from live `.md` files on macOS, Windows, and Linux
- local generated corpus loading
- local generated snapshot restore
- excerpt match computation over search hits through `searchlight_highlight`

See [example/README.md](../example/README.md) for the manual verification
checklist inside the app.

For desktop folder validation on macOS:

```bash
cd example
flutter run -d macos
```
