# Damaged or mismatched on-disk indexes

Use this when an app's `DiskCollection` or `VectorCollection` reports
`needsRebuild`, returns fewer pages than expected, or a snapshot fails to
restore. None of these stores throws for a damaged or outdated index; they
open empty or drop the bad file and set `needsRebuild`. The file layouts are
in `../architecture.md`.

## Find the cause

| What you see | Cause |
| --- | --- |
| `DiskCollection.open` returns empty `groups`, `needsRebuild == true` | `manifest.json` has another format version, another analyzer (`Tokenizer.analyzerVersion`, language or stemming), or is not valid JSON. Typical after upgrading searchlight or changing the tokenizer. |
| One group is `complete == false`, others are fine, `needsRebuild == true` | A segment file was missing or damaged. It was dropped when a search, `pageText`, `putBatch` or `finishGroup` read it, and the drop was recorded in `manifest.json`. |
| `VectorCollection.open` returns empty, `needsRebuild == true` | The directory was written with another `VectorSpec` (model, tokenizer, runtime, dims, windows) or file format, or its manifest is unreadable. |
| One vector group lost batches | A `.vec` file was missing or damaged and was dropped. |
| `Searchlight.restore` throws `SerializationException` | The snapshot has another format version, its plugins or components differ from the ones passed in, or it is not a snapshot. |
| `StateError` from `search(after: cursor)` | Not damage: the collection changed since the cursor was made. Search again from the first page. |
| `FileSystemException` | Not damage: the directory is unwritable, the disk is full, or the lock failed. Fix the file system first. |

## Repair a `DiskCollection`

- **Opened empty.** Index every group again. The first write starts a fresh
  index and clears `needsRebuild`. With `searchlight_pdf`, run
  `PdfPageIndex.index` for every book; the example app instead deletes the
  directory and reopens it when `needsRebuild` is true or its book
  fingerprint changed (`example/lib/src/book_pages_disk.dart`).
- **Lost batches.** For each group with `complete == false`, call
  `replaceGroup` with all its pages, or `removeGroup`, or `putBatch` for the
  missing batch numbers and then `finishGroup`. `needsRebuild` clears once
  every affected group is repaired. A complete group is stored as batch 0,
  so `putBatch(group, 0, ...)` restarts it as a batched group.
- Do not delete single files by hand. Readers trust `manifest.json`, and a
  write sweeps files the manifest does not name.

## Repair a `VectorCollection`

- **Opened empty.** Write every group again (`SemanticPageIndex` does this
  for each book), then call `finishRebuild()`. `needsRebuild` stays true
  across writes and reopens until that call, because only the caller knows
  which groups it holds.
- **Lost batches.** Replace, remove, or re-add the dropped batches of each
  affected group, as for `DiskCollection`. This clears without
  `finishRebuild()`.

## Repair a snapshot

Rebuild the database from its source records, then `persist` it again.
Snapshots from 0.3.x and later restore directly; older ones cannot be
converted.

## Reproduce locally

The tests build damaged directories on purpose. Run them to see each case:

```bash
dart test test/disk/disk_collection_test.dart test/vectors/vector_collection_test.dart
```
