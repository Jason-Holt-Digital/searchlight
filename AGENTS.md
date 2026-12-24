# Searchlight

Pure Dart full-text search package, published on pub.dev as `searchlight`.
`lib/searchlight.dart` is the only public library; everything else is in
`lib/src/`.

## Setup

- Install Dart `^3.14.0` (see `pubspec.yaml`). No environment variables are
  needed.
- The SQLite FTS5 oracle in `tool/searchbench/` (used by `dart test` and
  `searchbench check`) loads the system SQLite library. macOS has it; on
  Debian or Ubuntu run `sudo apt-get install -y libsqlite3-dev`.
- `dart test -p node` needs Node.js, and `dart test -p chrome` needs Chrome.
- Run `dart pub get --no-example`. `example/` is a Flutter app with its own
  `pubspec.yaml`; `--no-example` keeps the Dart-only setup from resolving it.

## Checks

CI (`.github/workflows/ci.yml`) runs these on Ubuntu with stable Dart, except
`dart test test/disk/file_in_use_test.dart`, which it runs on Windows. Run them
all before you push:

```bash
dart pub get --no-example
dart analyze --fatal-infos
dart format --output=none --set-exit-if-changed lib test tool
dart test
dart test test/disk/file_in_use_test.dart
dart test -p node test/web_test.dart
dart test -p chrome --compiler dart2wasm test/web_test.dart
dart run tool/searchbench/bin/searchbench.dart check --corpus tool/searchbench/corpus
dart doc
```

- `searchbench check` prints a JSON report and exits 0 when
  `"failures": 0` and `"indexFailures": 0`. `doc/validation-workflow.md`
  explains its cases and the other searchbench commands.
- `dart doc` writes `doc/api/` (gitignored) and fails on the warnings listed
  in `dartdoc_options.yaml`. CI uploads `doc/api/` as the `api-docs`
  artifact.
- `test/tool/agents_md_test.dart` fails when this command list and the CI
  steps differ, or when a path named in this file does not exist. Update
  both together.

## Example app

`example/` is a Flutter app for macOS and the web that searches two bundled
PDF rulebooks. The root `dart analyze` excludes it. From `example/`, run
`flutter pub get`, `flutter analyze` and `flutter test`. To check a change by
hand, follow the steps in `example/README.md`.

## Layout

- `lib/src/core/`: `Searchlight`, the in-memory record database, with its
  schema and documents.
- `lib/src/text/`: `Tokenizer`, Snowball stemmers, stop words, diacritic
  folding.
- `lib/src/search/`: `Query` parsing, filters, facets, grouping, match
  ranges.
- `lib/src/trees/` and `lib/src/indexing/`: the index trees behind
  `Searchlight`. `lib/src/scoring/`: BM25, QPS and PT15.
- `lib/src/disk/`: `DiskCollection` and the segment file format.
- `lib/src/vectors/`: `VectorCollection`.
- `lib/src/search_index.dart`: `SearchIndex`, `Retriever`, `HybridMerge`.
- `lib/src/persistence/`: JSON and CBOR snapshots. `lib/src/extensions/`:
  plugins and component overrides.
- `test/` mirrors `lib/src/`; `test/web_test.dart` is the suite run on node
  and Chrome.
- `tool/searchbench/`: search checks against a book corpus and the FTS5
  oracle.
- `doc/`: user-facing docs, including `doc/architecture.md` (layers, data
  flow, file formats) and `doc/runbooks/`.
- `docs/plans/`: implementation plans. `docs/plans/*` is gitignored; add a
  `!docs/plans/<file>` line to `.gitignore` to commit a new plan.

## Conventions

- Lints come from `very_good_analysis` plus strict casts, inference and raw
  types (`analysis_options.yaml`). Every public member needs a doc comment.
- Commit messages and PR titles use Conventional Commits:
  `type(scope): subject`, for example `fix(search-index): ...`.
- Add user-visible changes under a `## Unreleased` heading at the top of
  `CHANGELOG.md`, creating it if needed. A release renames it to the
  version and date.
- `README.md` documents the public API contract. Update it in the same PR as
  a behavior change.
- Do not change on-disk formats (`DiskCollection`, `VectorCollection`,
  snapshots) without a format version bump; see `doc/architecture.md`.

## Runbooks

- Releasing and pub.dev publishing: `doc/runbooks/releasing.md`.
- A bad release (retract or fix forward): `doc/runbooks/bad-release.md`.
- Damaged or mismatched on-disk indexes: `doc/runbooks/damaged-index.md`.
