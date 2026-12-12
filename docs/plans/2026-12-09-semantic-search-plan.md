# Searchlight semantic search plan

Status: draft 16, 2026-12-12: the iPhone `BGProcessingTask` check ran: a simulated launch read pages in the background, and a simulated expiration stopped reading and completed the task. Draft 15, 2026-12-12: iPhone checks run with the split model: memory, a full-indexing sweep (iOS pauses under 50 MB, searchlight_semantic 0.2.2; the iOS load floor stays 400 MB), search while indexing and scrolling; `BGProcessingTask` still not run. Draft 14, 2026-12-12: memory follow-up done (split model, low-memory pause on Android, full-indexing sweep; floors unchanged); A142 numbers for search while indexing after tome_keeper#911; v2 model hosting recorded. Draft 13, 2026-12-11: TK-S3 done ([tome_keeper#905](https://github.com/Jason-Holt-Digital/tome_keeper/pull/905)); the end-to-end pass of TK-S1 to TK-S3 ran on main; search while indexing misses the 100 ms target. Draft 12, 2026-12-11: TK-S2 done ([tome_keeper#901](https://github.com/Jason-Holt-Digital/tome_keeper/pull/901)); the search coverage note moves to TK-S3. Draft 11, 2026-12-11: the reader chooses what search by meaning indexes (Jason, decision `scope`); TK-S2 indexes only the chosen books, sets and bookshelves, with the whole library as an option; every scope choice shows a time and storage estimate; the scope design pages must be approved before TK-S2. Draft 10, 2026-12-11: the memory gate is dropped (Jason, decision `memory`); the available-memory floors rise to iOS 400 MB and Android 650 MB to cover full indexing; publishing is unblocked; cutting memory is a follow-up. Draft 9, 2026-12-10: SEM-PACE iPhone checks run and recorded; the iPhone passes every timed gate and fails the memory gate, which stays open. Draft 8, 2026-12-10: throttled indexing (SEM-PACE) replaces the continuous-run iPhone page gate; pacing rules and the "several hours" copy recorded; iPhone checks and the memory gate open. Draft 7, 2026-12-10: SEM-5, SEM-6 and SEM-EX results folded in, SEM-7 closed, publishing held on two iPhone gates. Draft 6, 2026-12-10: SEM-4 device results folded in (iOS memory threshold 300 MB, iOS idle release, Android gates). Draft 5, 2026-12-09: SEM-F results folded in (memory thresholds, ORT options, idle release, vector comparison, tokenizer format) and Intel Macs dropped. Draft 4 decided hosting (Cloudflare R2 with access rules). Draft 3 folded in Jason's decisions and the safety requirements. Draft 2 followed a Gemini 4 Neon critique. Plan only; no code yet. Builds on Searchlight 0.4.0 (the deep-modules refactor) and the [SL-5 trial](https://scratch.binaryloom.io/searchlight-sl5-semantic-spike/).

## Answer

Add meaning-based search to Searchlight with **multilingual-e5-small**, split over two packages:

- **searchlight** (pure Dart, no ONNX) gains a vector store and a merge step. `VectorCollection` keeps one int8 vector per page, on disk or in memory, with the same groups, batches and crash rules as `DiskCollection`. `Retriever.vectors` searches it, and `SearchIndex` merges text and vector hits. These are additions, so they ship as searchlight 0.4.2 and nothing that already uses 0.4.0 changes.
- **searchlight_semantic** (new package) holds everything that needs the model: a Dart port of the XLM-R tokenizer, the fonnx embedder on a worker isolate, model file checks, and a resumable background indexer. Apps that do not add it never load ONNX Runtime.

A feasibility PR (SEM-F) answered the three things that could still sink the plan: memory on Android, whether fonnx runs on a background isolate with the options we need, and how far a Dart tokenizer is from Hugging Face. It passed; see "What SEM-F settled".

Semantic search is **opt-in and safe by design**. Nothing downloads until the reader turns it on. Before the model is downloaded or loaded, a capability check covers the CPU architecture, memory and OS version; a device that fails sees the reason and the switch stays off. A crash while the model loads turns the feature off at the next launch instead of crashing again. Tome Keeper adds vectors in the background after page text and shows semantic results where an approved design sheet says. Merging keeps text search's top hits in place when text search is confident, which is the fix for the keyword regressions in the trial (question 12 among them). Nothing ships unless no question gets worse than text search alone.

Jason decided every open question on 2026-12-09 (see "Jason's decisions"). The model is hosted on Cloudflare R2 behind `tk-search.jasonholtdigital.com`. Cached downloads, one WAF rule, one rate limit and a budget alert keep bots off it. TK-S0's design sheet is approved. The scope design pages (decision `scope`) must be approved before TK-S2.

## What the trial settled

| Fact | Number | Source |
|----|----|----|
| English, as typed: better / same / worse than text | 12 / 8 / 0 | SL-5 second pass |
| English, rules keyword: better / same / worse | 8 / 8 / 4 (questions 6, 7, 12, 18) | SL-5 second pass |
| German / Spanish question finds a relevant page in the vector top 5 | 9 / 11 of 20 | SL-5 second pass |
| iPhone 14 Pro page embed p50 / p90 | 98 / 99 ms | release build, 300 pre-tokenized pages, on the charger |
| Whole 10,619-page library on that phone | about 17 min, estimated from the p50 | not run end to end |
| Question embed + scan of 10,619 vectors | 2.3 + 7.2 ms | p50 |
| App memory: before / model loaded / peak | 111 / 389 / 425 MB (+314 MB) | same run, tokenizer not loaded |
| Vectors | 4 MB per 10,000 pages | trial format |
| fonnx + ONNX Runtime in the app | +19.0 MB installed, +7.0 MB IPA | measured |
| Pages past 512 tokens | 6,119 of 10,619 (58%) | e5 tokenizer |
| Android | NOT_RUN in the trial | measured in SEM-F, below |

The memory number is the weakest link: 314 MB more on a phone, before the tokenizer, the app and PDFium.

## What SEM-F settled

SEM-F ran on 2026-12-09 in two passes: the iPhone 14 Pro, a 2 GB Android emulator and the M4 Mac mini first, then a Nothing A142 phone (Android 16, 7.4 GB RAM) after Jason withdrew the iPhone. Results, run counts and device state: [`spike/sem-f/README.md`](https://github.com/Jason-Holt-Digital/searchlight_semantic/blob/main/spike/sem-f/README.md) in searchlight_semantic. The gate passed.

| Fact | Number | How it was measured |
|----|----|----|
| Nothing A142 page embed p50 / p90 | 260 / 320 ms | Median of 6 runs of 300 pages, arena on / pattern off; range 221 to 261 ms p50; thermal none on the first run, light on the rest; on the charger |
| Whole library on that phone | about 46 min, estimated from the p50 | not run end to end |
| Added peak memory, arena on / pattern off | iPhone 294 MB (`phys_footprint`); emulator 242 MB, A142 236 MB (`VmHWM`) | 5, 3 and 6 runs. `phys_footprint` counts compressed memory, `VmHWM` leaves out swap, so the columns are not comparable |
| Memory after the session is released | A142 +33 to +43 MB at 0 s, unchanged at 30 s; iPhone +159 to +210 MB at 2 s; Mac back to baseline by 10 s | A142 6 runs, iPhone 21 runs (2 s sample only), Mac 1 run |
| Android kill boundary | No death at `availMem` 578 to 806 MB (6 of 6); 8 deaths in 10 runs between 73 and 491 MB | A142, ballast in the app's own process, load plus 300 pages. The one death caught in the kernel log was the kernel's out-of-memory killer, with the 4 GB swap full |
| iOS kill boundary | Survived at about 300 MB available (2 of 2), killed at about 140 MB (2 of 2) | iPhone, ORT default memory setting, 1 page; SEM-4 measured the levels in between (below) |
| Compact tokenizer file | 6,678,544 bytes; iPhone 1 ms and +6 MB to load, against 159 ms and +161 MB for the JSON | 3 runs per format |
| Prototype tokenizer, exact ids | 284 of 300 pages; all 16 misses are NFKC (U+2026 ellipsis on 15, a combining accent on 1) | `tool/tokenizer_diff.dart` |
| ONNX Runtime | 1.31.1, commit 41d4d61, on the A142 and the Mac (read at runtime); iOS ships fonnx's own 1.31.1 build | `GetVersionString`, `GetBuildInfoString` |
| Phone against Mac, same token ids | minimum cosine 0.9914 | Caused by KleidiAI kernels on the M4 (SME). Python 1.31.1 with `mlas.disable_kleidiai=1` equals the phone |

Decisions from these numbers:

1. **Available-memory thresholds.** Now iOS 400 MB and Android 650 MB (draft 10, see "Jason's decision on memory (2026-12-10)"). Before that: iOS `os_proc_available_memory` of at least 300 MB, set by SEM-4's sweep (see "What SEM-4 settled"); SEM-F's 450 MB was a judgement from two levels. Android: `ActivityManager.MemoryInfo.availMem` of at least 600 MB and `lowMemory` false, the lowest level with no kill on the A142. It sits far above the 236 MB peak because a full swap makes `availMem` overstate free memory. One phone; SEM-4 adds a second Android device if one is reachable.
2. **ORT memory options: arena on, memory pattern off.** Lowest peak on the iPhone; no difference on Android; no speed difference beyond run-to-run spread.
3. **Idle release after 2 minutes, on Android and iOS.** On Android, released memory comes back at once and stays back. On iOS it comes back between 2 and 30 s (SEM-4).
4. **Vectors are compared only within one ONNX Runtime build and kernel path.** `VectorSpec` records the ORT version and build commit (from `GetVersionString` and `GetBuildInfoString`), and a change in either rebuilds vectors. The kernel path follows the device's CPU, which does not change under a given install. SEM-4's Python reference on the M4 Mac sets `mlas.disable_kleidiai=1` when it checks phone vectors. Vectors are built on the device that searches them, so a phone and a Mac never mix vectors.
5. **The tokenizer ships as the flat typed-array file** (scores, offsets, one UTF-8 blob, an open-addressing table). SEM-3 adds the `Precompiled` normalizer.

## What SEM-4 settled

SEM-4 ran on 2026-12-10 on the iPhone 14 Pro and the Nothing A142, release builds of the package's `EmbedWorker`, 300 pages, 5 runs per phone, both on the charger at 100%. Results, run counts and phone state: [`spike/sem-4/README.md`](https://github.com/Jason-Holt-Digital/searchlight_semantic/blob/main/spike/sem-4/README.md) in searchlight_semantic.

| Fact | iPhone 14 Pro | Nothing A142 |
|----|----|----|
| Page p50 / p90 | 90.8 / 97.0 ms (thermal nominal) | 225.5 / 241.0 ms (thermal light) |
| Query sent during indexing, worst per run | 80 ms (median of 5) | 237 ms (median of 5) |
| Added peak memory | 311 MB (`phys_footprint`) | 244 MB (`VmHWM`) |
| Memory after the worker closes, 0 / 10 / 30 s | +183 / +44 / +29 MB (medians; 30 s range +26 to +83) | +56 / +53 / +53 MB |
| Cosine against Python with KleidiAI off | 1.000000 minimum over 1,500 vectors | 1.000000 minimum over 1,500 vectors |
| ONNX Runtime read at runtime | 1.31.1, commit 6af1a93 (fonnx's iOS build) | 1.31.1, commit 41d4d61 |
| Compact tokenizer file load | 14.5 ms, +10 MB (3 runs) | 22.2 ms, +11 MB (3 runs) |
| Available memory at load: survived / killed | 230 to 426 MB survived (10 of 10); 170 and 196 MB killed during the load (2 of 2) | not run (SEM-F's 600 MB stands) |

Decisions from these numbers:

1. **iOS available memory: at least 300 MB, raised to 400 MB in draft 10.** The boundary lies between 196 MB (killed) and 230 MB (survived, with 58 MB left at the lowest sample and 15 MB at the lifetime peak); 300 MB kept about 70 MB over the lowest survivor. The load guard reported both kills at the next launch. This sweep ran model load and 300 pages only; see "Jason's decision on memory (2026-12-10)" for the raise.
2. **iOS idle release: 2 minutes, as on Android.**
3. **Android gates for SEM-EX and TK-S2 (Nothing A142):** page p50 at most 250 ms and p90 at most 270 ms, each the measurement plus about 10%. The added-peak-memory gate (270 MB `VmHWM`) was dropped in draft 10; added peak memory is recorded, not gated.

## Jason's decisions (2026-12-09)

1. **Delivery: C.** The model downloads only when the reader turns semantic search on. (The plan had recommended B.)
2. **Hosting: Cloudflare R2, with access restricted because of bots.** See "Hosting the model" for the comparison and "Restricting access to the model host" for the rules.
3. **iPhone: yes.** Agents may use Holtnet for SEM-F, SEM-4, SEM-EX, TK-S1 and TK-S2 under the trial's rules: one named test app, removed afterwards, battery and heat recorded.
4. **Indexing:** any time the app is open, under the pause rules; in the background only on power.
5. **Fallback accepted, with a hard requirement:** semantic search is optional and must not crash people's devices. See "Optional and safe on every device".
6. **Publish** searchlight 0.4.1, searchlight_pdf 0.2.1 and searchlight_semantic 0.1.0 after SEM-EX proves them. (0.4.1 and 0.2.1 went out on 2026-12-09 as a documentation release before any semantic code, so these ship as searchlight 0.4.2 and searchlight_pdf 0.2.2; the decision, additive and after SEM-EX, is unchanged.)
7. **Intel Macs: dropped.** Tome Keeper's Mac app becomes arm64-only, because fonnx 1.4.0 has no x86_64 macOS library and its build hook stops a universal build. The change lands in TK-S1, the Tome Keeper PR that adds fonnx, not before. That release's notes tell Intel Mac users that the release no longer runs on their Mac.

## Jason's decision on memory (2026-12-10)

"Drop the tripwire and lets ship this version and then we come back to cut memory and optimize." (decision `memory`)

The added-peak-memory gates (iPhone 323 MB, SEM-F's model-only 294 MB plus 10%; A142 270 MB `VmHWM`) were regression tripwires, not device limits. They are dropped; the SEM-EX and SEM-PACE measurements stay as recorded data. The rule that semantic search must never crash a device stays. The capability check runs before the download and before every load; the load guard catches a kill during the load, up to the first embedded page; pacing limits heat and idle release frees the worker after 2 minutes. Since searchlight_semantic 0.2.1 ([#17](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/17)) and [tome_keeper#915](https://github.com/Jason-Holt-Digital/tome_keeper/pull/915), indexing pauses when memory runs low: on Android under 400 MB `availMem` or when `lowMemory` is set, and on iOS under 50 MB `os_proc_available_memory` since searchlight_semantic 0.2.2 ([#18](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/18), [tome_keeper#916](https://github.com/Jason-Holt-Digital/tome_keeper/pull/916)); the app closes the worker, so loading again needs the load floor. Desktop does not pause for memory; it has no measurement. A kill after the first page is still not caught by the load guard.

The available-memory floors came from out-of-memory sweeps that ran model load and 300 pages, not full indexing. Full indexing (page index read, 32-page batches, vectors) adds more, so the floors rise to cover it ([searchlight_semantic#14](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/14)):

- **iOS: 400 MB** (was 300). SEM-4's lowest survivor had 230 MB at load. The sweep's workload added 311 MB of peak over the app just before the load (SEM-4 bench, PDF open). Full indexing added 379 MB over the app with the page index open, and 403 MB over app start, counting the 24 MB the open index takes (SEM-EX run 2, 19 to 43 to 422 MB). Taking the larger, full indexing needs up to 92 MB more. 230 + 92 + about 70 MB of margin, rounded, is 400 MB.
- **Android: 650 MB** (was 600). 600 MB was the lowest no-kill level on the A142 with SEM-F's workload (236 MB `VmHWM`). Full indexing measured up to 275 MB (SEM-PACE 6-minute run), 39 MB more.
- **Desktop: 450 MB, unchanged.** No desktop sweep; the Mac mini's RSS while indexing was 134 to 268 MB (SEM-5).

On 2026-12-12 a full-indexing sweep ran on the A142 with the split model (searchlight_semantic 0.2.0, which memory-maps the weights and cuts anonymous memory over 300 pages from +187 to +88 MB): 20 runs of 1,000 library pages with ballast in the app's own process ([results](https://github.com/Jason-Holt-Digital/searchlight_semantic/tree/main/spike/memory/results/a142/oom-index)). Without a reaction, 9 runs survived from 379 to 637 MB `availMem` at load, and 6 were killed: 216, 274 and 417 MB during the load, and 477, 492 and 505 MB while indexing. With the 400 MB pause, 2 of 3 runs at the level that killed 3 of 4 without it stayed alive; the third was killed while paused, after loading at 565 MB. Kills at 477 to 565 MB keep the Android floor at 650 MB. The same sweep ran on the iPhone 14 Pro (18 runs, [results](https://github.com/Jason-Holt-Digital/searchlight_semantic/tree/main/spike/memory/results/iphone/oom-index)): without a reaction, 8 runs survived from 110 to 399 MB available before the load, and 6 were killed: 13, 40 and 49 MB during the load, and 73, 78 and 80 MB while indexing, each once available memory reached 1 to 10 MB. With a pause at 50 MB that closes the worker, 4 of 4 runs at 73 to 110 MB stayed alive. iOS therefore pauses under 50 MB. The iOS load floor stays at 400 MB: the boundary is about 80 to 110 MB before the load, and the rest covers the reader's own pages and rendering while indexing runs; lowering it would admit almost no more phones, since phones that pass the 3 GB check read 2,700 MB or more. The desktop floors stay, because no sweep ran there.

## Jason's decision on what to index (2026-12-11)

"Reader picks and library is optional in settings but they can even have a book picker or set picker or bookshelf picker." (decision `scope`)

- **The reader chooses.** Search by meaning indexes only the books, sets and bookshelves the reader picks. The whole library is an option in Settings, one choice among them. The design pages recommend that choosing a set or bookshelf also covers books added to it later.
- **Every choice shows an estimate first.** Wherever the reader chooses a scope (the picker, the whole-library option, a book, set or bookshelf), the app shows, before they confirm: the page count, the approximate time on this device, and the approximate storage. Time is pages divided by the measured pages per hour (SEM-PACE paced runs: iPhone 9,680 from warm, Android 13,734; Mac 57,240 from SEM-5, unpaced, so an estimate). Storage is 396 bytes per page (one vector row in searchlight's batch file format) on top of the 126 MB model. Estimates over an hour on a phone or tablet add that background indexing runs only on power and may take several hours.
- **Consent copy.** TK-S1's consent says the reader is downloading a local embedding model and links Wikipedia's explanation of embedding models. The scope picker and estimates use the same words.
- **Pacing is unchanged.** Heat, Low Power Mode, battery and background-only-on-power rules stay as in "Background indexing on the device".
- **Design first.** Two design pages put the choices to Jason: [where the reader chooses](https://scratch.binaryloom.io/tk-semantic-scope-q1/) and [how status shows in the picker and in search](https://scratch.binaryloom.io/tk-semantic-scope-q2/). TK-S2 starts only after he approves them.

## Decisions this plan makes

1.  **Two packages.** The vector store and merging are plain Dart and go in searchlight. The model, tokenizer and indexer go in `searchlight_semantic`, which depends on fonnx. searchlight never depends on fonnx.
2.  **Vectors in their own files, not a segment section.** The unified search plan left room for a vector section in text segments. Embedding takes about 30 times longer than text indexing and is redone whenever the model changes; text segments must not be rewritten for either. So `VectorCollection` mirrors `DiskCollection` instead: one immutable file per 32-page batch, merged when the book is done, a manifest swapped by rename, a write lock, `refresh()`, and damaged files dropped with `needsRebuild`.
3.  **Additive release.** searchlight 0.4.2 and searchlight_pdf 0.2.2, not 0.5.0, so searchlight_pdf's `^0.4.0` constraint and Tome Keeper keep resolving. If an addition turns out to need a breaking change, the plan stops and asks.
4.  **One vector per page, from the first 512 tokens.** The file format stores a window number, so a second window can come later without a format change. SEM-7 measures it first.
5.  **Text keeps its confident hits.** Merging is reciprocal rank fusion with one rule on top: when text search finds at least 5 pages, its top `p` pages keep their text ranks: no page, whether only vectors found it or vectors raised a lower text hit, can pass them (SEM-6 found that guarding against vector-only pages alone left 4 keyword questions worse). `p` is tuned, with `p = 5` as the pre-agreed safe fallback.
6.  **One model at a time.** Vectors from one model can only be searched with that model's query vectors, so two models never run side by side. After a model change, each book uses text search alone until its new vectors are complete. The open book is re-indexed first.
7.  **Page-at-a-time embedding with queries first.** The worker embeds one page per ONNX call and answers a waiting query before the next page, so a search during indexing waits at most one page (about 100 ms on the iPhone).
8.  **The package holds the pause rules; the app reads the device and schedules.** searchlight_semantic's `IndexingPacer` turns thermal state, power saving and battery into run or pause, and `IndexingQueue` orders the books. Tome Keeper reads those facts natively, drives `SemanticPageIndex.pause` and `resume`, and owns background tasks.
9.  **Opt-in, checked and guarded.** The model never downloads or loads without the reader turning it on, a passing capability check, and the load marker (see "Optional and safe on every device").

## Package placement

| Option | ONNX in text-only apps | Web build | Verdict |
|----|----|----|----|
| Everything in searchlight | Yes, through native assets | Breaks or needs stubs | Rejected: forces a 20 MB runtime on every user |
| searchlight + new `searchlight_semantic` | No | searchlight unchanged | **Chosen** |
| Everything in `searchlight_semantic` | No | Yes | Rejected: `Retriever` is sealed, and the refactor kept it sealed on purpose |

```text
searchlight 0.4.2 (pure Dart, web-safe)      searchlight_semantic 0.1.0 (fonnx)
  VectorCollection.disk / .memory              E5Tokenizer (XLM-R unigram, Dart)
  Retriever.vectors(store)                     E5Model (file names, sizes, SHA-256)
  SearchIndex.search(query, vector:,           EmbedWorker (isolate, one ORT session)
      merge: HybridMerge(...))                 SemanticPageIndex (batches, resume)
searchlight_pdf 0.2.2
  PdfPageIndex.pages(bookId) / readPages(...)  batch reads of stored page text
```

`SemanticPageIndex` reads page text through a batch callback, so it does not depend on searchlight_pdf. Tome Keeper feeds it from the new `PdfPageIndex.readPages`, which reads the stored normalized `text` field (not `alt`) and opens each segment file once per batch. Today's `pageText` opens and closes the file on every call and scans the group's documents linearly (disk_collection_io.dart:394-409), which is fine for one snippet and too slow for 10,000 pages.

## Data shape

```dart
// searchlight 0.4.2
abstract base class VectorCollection {        // base, like DiskCollection
  static VectorCollection open(String directory, {required VectorSpec spec});
  factory VectorCollection.memory({required VectorSpec spec});
  VectorSpec get spec;
  bool get needsRebuild;                      // other spec, other format, or a damaged file
  void finishRebuild();                       // after another spec or format: clears needsRebuild once every group is written again
  Map<String, VectorGroup> get groups;        // complete flag, committed batches
  int get generation;                         // changes on every commit; cursors check it
  void refresh();
  void putBatch(String group, int batch, List<PageVector> vectors); // may be empty
  void finishGroup(String group);
  void replaceGroup(String group, List<PageVector> vectors);
  void removeGroup(String group);
}

final class VectorSpec {                      // in the manifest; any change means rebuild
  final String model;                         // 'multilingual-e5-small'
  final String modelSha256;                   // ONNX file
  final String tokenizerSha256;               // compact tokenizer file
  final String runtime;                       // ONNX Runtime version and build commit, '1.31.1+41d4d61'
  final int dims;                             // 384
  final String windows;                       // 'first512'
  final int quantization;                     // 1 = int8, one f32 scale per vector
}

final class PageVector { final int page; final int window; final Float32List vector; }

const factory Retriever.vectors(VectorCollection vectors, {String kind}) = _Vectors;

SearchIndexResult search(Query query, {Float32List? vector, HybridMerge merge = const HybridMerge(),
    Set<String>? groups, Set<String>? kinds, int limit = 50, SearchIndexCursor? after});

final class HybridMerge {
  final int k;              // RRF constant, 60
  final double vectorWeight;
  final int protectTop;     // text hits that keep their text ranks
  final int vectorLimit;    // 50
  final double minMargin;   // floor, relative to the query's own scores
}

// searchlight_semantic 0.1.0
final class EmbedWorker {
  static Future<EmbedWorker> start(E5Model model, {int threads = 2});
  Future<Float32List> query(String text);     // jumps the queue
  Future<Float32List> passage(String text);   // one page per ONNX call
  Future<void> close();
}

final class SemanticPageIndex {
  Stream<SemanticProgress> index(String bookId, PageBatchReader read);
  void pause(); void resume();                // stop after the current page
}
```

Vector file rows are 396 bytes: page (u32), scale (f32), window (u8), 3 pad bytes, 384 int8 values, so rows stay 4-byte aligned and can be read as typed views. Loading checks magic, version, dims, exact length and finite scales; anything else drops the batch and sets `needsRebuild`. The whole collection is kept in memory once open (4 MB per 10,000 pages) and `refresh()` loads only changed files.

## Merging text and vector results

**Rule.** Score per page = `1 / (k + text rank) + vectorWeight / (k + vector rank)`, counting a page found by both once. Then one guard: when text search found at least 5 pages, its top `protectTop` pages keep their text ranks, above every other page. When text finds fewer than 5 (long questions, other languages), vectors lead.

**Why the guard.** The trial's losses were all keyword queries where text search already had the right pages. Question 12 (`stuck`) had five good Mythic pages; fusion swapped in pages close in meaning that did not answer it. Plain weighting cannot prevent that: with `k = 60` and a vector weight as low as 0.25, a page at text rank 20 and vector rank 1 still outscores text rank 1. The guard states the intent directly. The first version only kept vector-only pages below the protected hits; SEM-6 measured that a lower text hit that vectors also found still passed them, and questions 6, 7, 12 and 18 stayed worse by keyword at every setting, so the protected hits now keep their ranks.

**Floor.** e5 scores sit in a narrow band and cross-language queries score lower than English ones, so a fixed cosine cut would trade German recall for English precision. The floor is relative instead: a vector hit counts only if its score beats the median of the query's top 50 by `minMargin`.

**Paging and counts.** Merging applies to the first window: text ranks 1 to 200 and vector ranks 1 to 50. After that, text continues in its own order and skips pages already shown; the cursor carries the shown vector-only page ids (at most 50) and the `VectorCollection.generation`. Match ranges for a page vectors found come from the text retriever when text also matched it, and otherwise from `Query.ranges` on its stored text, so any query words present are still marked. `countsByGroup` and `countsByKind` count text hits only, and a new `vectorOnlyByGroup` counts the rest; the design sheet decides which the reader sees.

**Tuning (SEM-6).** Few parameters, so 20 questions are not memorized: `k = 60` fixed; `vectorWeight` in {0.5, 1.0}; `protectTop` in {0, 1, 3, 5}; `minMargin` in 5 steps. That is 40 settings. Every page any setting puts in a top 5 is judged blind once, before scoring, from one shuffled pool. Selection: no worse row on the 40 English rows, then the highest mean reciprocal rank, with German and Spanish at or above the trial. The winner then runs once on 20 held-out questions written before tuning starts (15 English, 5 in French, Italian or Portuguese) and 10 questions with no answer in the library. If a held-out question gets worse, the pre-agreed fallback `protectTop = 5` ships instead, with no further tuning.

## Long pages

| Option | iPhone estimate, 10.6k pages | Vectors per 10k pages | Fixes |
|----|----|----|----|
| First 512 tokens (chosen) | about 17 min | 4 MB | Nothing; 58% of pages lose their tail |
| Second window for pages with at least 64 more tokens, 64-token overlap | under 27 min (tails are shorter, so less) | under 6.3 MB | Tails of long pages |
| Two windows for every page | about 34 min | 8 MB | Same, at higher cost |

The trial had 0 worse as-typed rows with the first 512 tokens only. SEM-7 runs the second option on the Mac, judged on a separate set of questions whose answers sit past token 512, and adopts it only if it improves that set and changes nothing in SEM-6's results. The 512 includes `<s>`, `</s>` and the `passage: ` prefix.

## Background indexing on the device

- **Order.** Text first. A book gets vectors only when its page text is complete. Only books the reader chose are queued (decision `scope`): the chosen books, the books in chosen sets and bookshelves, or every book when the reader chose the whole library. `IndexingQueue` orders that list: the open book, then its Set, then books by last opened, then the rest. When the reader searches a scope whose vectors are not complete, `bump` moves the chosen books in that scope to the front.
- **Unit of work.** Batches of 32 pages, committed one file each. A kill loses at most the current batch. Vector search uses committed batches as soon as the search isolate calls `refresh()`, so results improve while indexing runs. A book that is replaced or removed has its vectors removed in the same step as its text.
- **Isolates.** One `EmbedWorker` per app process owns the ORT session with 2 threads, ORT spin-waiting off, and the CPU execution provider pinned (SEM-PACE: 1 thread used the same CPU time per page and took 1.9 times as long on the A142; on the iPhone it used about 15% less CPU time per page and took 1.65 times as long, and energy per page could not be measured on either; spinning made no measurable difference). It embeds one page per call and serves queued queries first. ORT runs with its memory arena on and memory pattern off. The session loads on first use. On Android it is released after 2 minutes idle (SEM-F: memory returns at once; a reload costs about 370 ms plus 270 ms for the first page). iOS releases it the same way: SEM-4 measured memory coming back within 10 to 30 s, and a reload costs about 160 ms plus 80 ms for the first page.
- **One process at a time.** Android's WorkManager runs Dart in a second engine. A lock file (the same `file_lock` searchlight uses) ensures only one process holds the model; the foreground app asks the background worker to stop and waits for the lock.
- **When.** Any time the app is open, under the pause rules below; in the background only on external power (Jason, decision 4).
- **Pacing (`IndexingPacer`).** Pause at thermal state fair on iOS and macOS, or `THERMAL_STATUS_MODERATE` on Android. After heat, resume only once every reading for at least 2 minutes was nominal (Android none or light). Pause in Low Power Mode or battery saver, and when the battery is under 20% and not charging. A pause holds after the page being embedded. Tome Keeper calls the pacer on every platform change and at least every 30 seconds, in the foreground and in background tasks.
- **Copy (TK-S1, TK-S2).** Indexing is slow by design (decision `indexing-time`). The progress copy and the scope estimate tell readers that a large choice, such as the whole library, may take several hours (decision `scope`). TK-S1's consent says the reader is downloading a local embedding model, links Wikipedia's explanation, and says books are read while the app is open.
- **Platform work (Tome Keeper).** Tome Keeper has no thermal or Low Power bridge today, so TK-S2 adds a small platform channel (the trial app's `AppDelegate` already had one). iOS: a `BGProcessingTask` that requires external power, checking its expiration after every page. Android: WorkManager jobs of about 8 minutes that re-enqueue themselves, under the 10-minute limit, with charging and idle constraints. Desktop: while the app is open.
- **Memory.** SEM-F measured the added peak at 294 MB on the iPhone (`phys_footprint`) and 236 to 242 MB on Android (`VmHWM`, A142 and the 2 GB emulator) with the model, tokenizer and a PDF open. The emulator's margin under 250 MB was 7 MB and `VmHWM` can understate, so the capability check keeps semantic search off on devices under 3 GB of RAM (accepted by Jason, decision 5).

## Delivering the model (decided: opt-in)

Jason chose option C: the model downloads only when the reader turns semantic search on. Options A (bundle, about +88 MB for every download) and B (automatic download on Wi-Fi) are not built.

The download is three files: the int8 ONNX model (118,308,185 bytes), a compact binary tokenizer built from `tokenizer.json` (6,678,544 bytes in SEM-F; the JSON itself is 17,082,730 bytes), and the MIT license. They travel as one compressed archive of about 88 MB (gzip of the model measured 81 MB).

When the reader turns the switch on:

1. The capability check runs (see "Optional and safe on every device"). If it fails, the reader sees why and the switch stays off.
2. The app shows the download size and asks again on an expensive or constrained network (cellular, iOS Personal Hotspot, Low Data Mode), which a plain Wi-Fi check misses. It needs 300 MB free.
3. The archive downloads from the R2 host with the `X-JHD-Client` header and range requests, so it resumes after a cut. A 429 waits and retries; after three 429s, a 403 or a network failure, the app uses the Hugging Face fallback. The archive is checked against its SHA-256 once on completion, and is unpacked into Application Support, excluded from iCloud and Android backups.
4. The model loads under the crash guard, then indexing starts under the pause rules.

Without the model, search works exactly as in 0.4.0. The model file is pinned by hash to the one the trial measured: the Xenova/multilingual-e5-small int8 export of intfloat/multilingual-e5-small, Hugging Face revision `761b726dd34fb83930e26aab4e9ac3899aa1fa78`. A committed export script reproduces it. The hashes live in `E5Model`, because they describe the model, not the host; the download URLs (R2 first; second, the same archive in a Jason Holt Digital Hugging Face repo at a pinned commit, because the compact tokenizer exists only in our archive) live in a small versioned manifest compiled into Tome Keeper, so the host can change without changing the hashes.

## Hosting the model (decided: Cloudflare R2)

Volumes assume the 88 MB archive, so 1,000 downloads a month is 88 GB, 10,000 is 880 GB and 100,000 is 8.8 TB. Hugging Face direct serves the raw 118 MB file instead (118 GB, 1.18 TB, 11.8 TB). Storage is about 0.25 GB (two model versions) everywhere, which is inside every free tier listed. Prices are list prices read on 2026-12-09 from the pages linked under the table, in US dollars, before tax.

| Host | 1k downloads/month | 10k | 100k | Egress | Range resume | Limits and terms | Speed | Lock-in | Already used |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **Cloudflare R2** (custom domain) | $0 | $0 | $0 | Free; 10M reads/month free, then $0.36 per million | Yes (S3 API) | R2 is a Developer Platform service, which Cloudflare's CDN terms require for large files. `r2.dev` URLs are for non-production use only | Cloudflare edge, cacheable on a custom domain | Low: S3-compatible | Yes: JHD Cloudflare account with 22 zones, including jasonholtdigital.com and holtdigital.app |
| Serverpod Cloud (file storage) | about $13 | about $132 | about $1,320 | $0.150 per GB | Not documented | Starter plan $5/month with $5 usage credit | No CDN listed | Medium: tied to a Serverpod project | Yes: mythic_server runs on Serverpod Cloud; Tome Keeper itself does not use Serverpod (it syncs through CloudKit) |
| Hugging Face, direct, pinned revision | $0 | $0 | $0 | No charge listed for public repos | Yes (checked: 206 from the CDN) | Rate limits per IP or account per 5 minutes (free: 5,000 file resolves); public storage is "best effort"; the Xenova repo is a third party's and could be deleted | Global CDN | Low | No |
| Hugging Face, own mirror repo | $0 | $0 | $0 | Same | Yes | Same, but the repo is ours; PRO ($9/month) raises limits | Global CDN | Low | No |
| GitHub Releases (searchlight_semantic repo) | $0 | $0 | $0 | "No limit on the total size of a release, nor bandwidth usage"; files under 2 GiB | Yes (checked: 206) | Acceptable use bars "excessive automated bulk activity" | Global CDN | Low | Yes: Jason-Holt-Digital org |
| Bunny Storage + CDN (Standard) | about $1.30 ($1 minimum) | about $13 | about $130 | $0.01/GB Europe and North America, up to $0.06/GB elsewhere; Volume tier $0.005/GB | Yes | None relevant | 100+ locations | Low | No |
| AWS S3 + CloudFront | $0 | $0 (inside the 1 TB free) | $15 flat-rate Pro, or about $660 pay-as-you-go | 1 TB/month free, then $0.085/GB; flat-rate Pro includes 50 TB | Yes | None relevant | Global CDN | Low | No AWS account found |
| Firebase Storage (Blaze) | $0 | about $94 | about $970 | 100 GB/month free, then Google Cloud egress about $0.12/GiB | Yes | Needs a Firebase project and billing | Google network, no CDN cache | Medium | No |
| Supabase Storage (Pro) | $25 | about $44 | about $282 | 250 GB cached egress included, then $0.03/GB; free projects pause after a week idle | Yes | Needs the $25 Pro plan to stay up | Smart CDN | Medium | No |
| Backblaze B2 | about $1 | about $9 | about $88 | Free up to 3x stored, then $0.01/GB; free through partner CDNs | Yes | None relevant | Single region unless behind a CDN | Low: S3-compatible | No |
| CloudKit public database | Not costed | | | Apple quotas grow with users | Not for this | Apple devices only; Android and Windows readers could not download | | High | Yes, for sync |

Pricing sources: [Cloudflare R2](https://developers.cloudflare.com/r2/pricing/), [R2 public buckets](https://developers.cloudflare.com/r2/buckets/public-buckets/), [Cloudflare CDN terms](https://www.cloudflare.com/service-specific-terms-application-services/), [Serverpod Cloud](https://serverpod.dev/cloud), [Hugging Face pricing](https://huggingface.co/pricing), [Hugging Face rate limits](https://huggingface.co/docs/hub/rate-limits), [Hugging Face storage limits](https://huggingface.co/docs/hub/storage-limits), [GitHub releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases), [GitHub acceptable use](https://docs.github.com/en/site-policy/acceptable-use-policies/github-acceptable-use-policies), [Bunny storage](https://bunny.net/pricing/storage/), [Bunny CDN](https://bunny.net/pricing/cdn/), [CloudFront flat-rate](https://aws.amazon.com/cloudfront/pricing/), [CloudFront pay-as-you-go](https://aws.amazon.com/cloudfront/pricing/pay-as-you-go/), [Firebase](https://firebase.google.com/pricing), [Google Cloud network pricing](https://cloud.google.com/vpc/network-pricing), [Supabase](https://supabase.com/pricing), [Backblaze B2](https://www.backblaze.com/cloud-storage/pricing).

How the estimates were made:

- **Serverpod Cloud:** egress at $0.150 per GB, with the Starter plan's $5 credit covering the $5 fee. Serverpod's page does not say whether Starter's "capped price" caps egress.
- **Bunny:** a blend of mostly European and North American traffic at about $0.015 per GB.
- **CloudFront pay-as-you-go at 100k:** (8.8 TB − 1 TB free) × $0.085.
- **Firebase:** Google Cloud's Premium Tier rates after the free 100 GB.
- **Supabase:** cached egress after the 250 GB included.
- **Cloudflare R2 price change:** standard storage rises to $0.0185 per GB-month on 2027-01-01. That makes no difference here, because 0.25 GB stays inside the 10 GB free tier.

**Recommendation: Cloudflare R2 behind a custom subdomain on an existing JHD zone (`tk-search.jasonholtdigital.com`).** It costs $0 at all three volumes because R2 has no egress fees. It runs in the Cloudflare account Jason already has, it is the route Cloudflare's own terms require for large files, and it is S3-compatible, so moving away costs one manifest change. Serverpod Cloud was the comparison Jason asked about. It is already in use for mythic_server, but its $0.15 per GB egress makes it the most expensive option here (about $1,320 a month at 100,000 downloads), and it lists no CDN. The manifest also names a pinned Hugging Face copy of the archive as a second URL, so a Cloudflare outage still leaves a working download. Jason chose R2 on 2026-12-09.

The hostname names the product instead of using `models.*`, a common subdomain for bots to probe. The name hides nothing, though. The cache, the WAF rule and the rate limit below are what protect the host.

## Restricting access to the model host (decided: R2 with access rules)

Jason chose Cloudflare R2 and asked for access to the subdomain to be restricted because of bots. The goal is to protect the bill and the zone, not to keep the file secret. The model is MIT-licensed and the Hugging Face fallback URL is public, so anyone who wants the file can take it from there. The rules below stop casual scraping of our host and put a ceiling on what an abuser can cost.

Every Jason Holt Digital zone is on the Cloudflare **Free** plan, including jasonholtdigital.com (checked with the Cloudflare API, 2026-12-09). The options are weighed on that plan.

| Option | What it stops | Weakness | Build cost | Run cost | Verdict |
| --- | --- | --- | --- | --- | --- |
| Serve from the cache, with fixed paths only | Repeated hits reaching R2. A cache hit is not an R2 operation; only misses read R2 (Class B, $0.36 per million after 10 million free a month) | None for cost; it does not stop downloads | One cache rule and one upload header | $0 | **Use** |
| WAF custom rule: only GET or HEAD, only the known paths, no query string, app header present | Crawlers, hotlinks, cache-busting query strings, path probing | The header is visible to anyone who reads the app's traffic or binary, so it stops casual bots only | One rule (Free allows 5) and one header in the app | $0 | **Use**, knowing it is weak |
| WAF rate limiting per IP | One machine hammering the file | Free plan: 1 rule, path field only, 10 s counting period, 10 s block. A slow or spread-out bot gets through. Pro ($20 a month billed annually) allows 2 rules, periods up to 1 minute and blocks up to 1 hour | One rule | $0 | **Use** |
| Bot Fight Mode | Some bot traffic | It "may challenge API or mobile app traffic", runs zone-wide, and cannot be skipped by WAF rules. It could block the app's own downloads | None | $0 | **Keep off** on this zone |
| Super Bot Fight Mode | Bot categories, with Skip rules for our traffic | Needs Pro; the same warning about app traffic | Plan change | $20 a month or more | Not now |
| Cloudflare Access service token | Anyone without the token | The client secret ships inside the app and can be extracted. Rotating it breaks installed apps. In practice this is no stronger than the header | Access application and a token | $0 | No |
| Signed, expiring URLs from a Worker (private bucket, Worker reads R2) | Links shared or replayed after they expire | Without attestation, the Worker issues a URL to anyone who asks, so it only adds a step. If the Worker serves every byte, every request is a Worker invocation: on the Free Workers plan, 100,000 requests a day are shared with every Worker and Pages Function in the account (including this scratch site), then Error 1027; on Paid, $0.30 per million | A Worker with an R2 binding and range support, plus key handling | $0 to $5 a month, more under attack | Only together with attestation |
| Device attestation in that Worker: App Attest, Play Integrity | Requests that do not come from a genuine app install | App Attest covers iOS 14+ and macOS 11+, but `isSupported` can be false and the server must then let the request through. Play Integrity's default quota is 10,000 token requests a day and needs Play distribution. Windows and Linux have no equivalent, so desktop keeps a weaker path, which is the path a scraper would use | Most work of all: attestation checks in the Worker, native code in Tome Keeper | Low, plus quota limits | Escalation only |
| HMAC token check in a WAF rule (`is_timed_hmac_valid_v0`) | Requests without a valid, unexpired token, checked at the edge without a Worker in the download path | Needs something trustworthy to issue tokens, which is the attestation Worker above. The docs found do not state which plans include it, so HOST-1 must check | A rule plus the issuer | $0 | Escalation, paired with attestation |

### What an abuser can cost

Egress from R2 is free, so the only cost an abuser can create is R2 read operations, and only on cache misses.

- **With the recommended setup:** allowed requests can only ask for one or two fixed files. The cache serves them, and Smart Tiered Cache sends misses to one upper-tier data center next to the bucket. As a pessimistic case, 330 data centers each missing once an hour would make about 240,000 reads a month, which is inside the 10 million free. **Cost: $0.**
- **If the cache were defeated** (a broken cache rule, for example), every allowed request would be one R2 read. The rate rule allows at most about 12 requests per 20 seconds per IP: 12 in the 10-second window, then a 10-second block. That is about 1.56 million reads per IP per month, or about $0.56 per attacking IP per month after the free 10 million. Spread over 100 IPs, that is about $52 a month; over 1,000 IPs, about $560.
- **R2 has no spending cap.** Cloudflare's spending limits cover Workers and Durable Objects only. An R2 usage alert at 1 million Class B reads a month emails Jason before the bill grows. An account budget alert would not help, because other products already spend about $10 a month. This is why the files must stay cached and the Worker stays out of the download path.

### Recommended setup

1. **Private bucket, served through the cache.** The R2 bucket `searchlight-models` has r2.dev turned off and is connected to `tk-search.jasonholtdigital.com`. The archive is stored under a versioned, never-reused key, for example `/searchlight/e5-small/v1/e5-small-v1.tar.gz`, with `Cache-Control: public, max-age=31536000, immutable`. A cache rule makes that hostname eligible for cache, and Smart Tiered Cache is on.
2. **One WAF custom rule and one rate limiting rule.** The custom rule blocks with 403 anything on that hostname that:
   - is not GET or HEAD, or
   - asks for an unlisted path, or
   - carries a query string, or
   - lacks the `X-JHD-Client: tome-keeper` header.

   The rate limiting rule counts per IP on paths starting with `/searchlight/`: more than 12 requests in 10 seconds gets a 10-second block, answered with 429. Bot Fight Mode stays off.
3. **An R2 usage alert at 1 million Class B reads a month.** Escalation: if the alert fires, first move the zone to Pro for 1-minute counting and 1-hour blocks. If abuse continues, add the attestation Worker. It issues short-lived HMAC tokens after App Attest or Play Integrity succeeds, a WAF rule checks them, and the cache still serves the bytes. Desktop keeps the header path with a tighter limit.

```text
(http.host eq "tk-search.jasonholtdigital.com") and (
  not http.request.method in {"GET" "HEAD"}
  or not http.request.uri.path in {"/searchlight/e5-small/v1/e5-small-v1.tar.gz"}
  or http.request.uri.query ne ""
  or not any(http.request.headers["x-jhd-client"][*] eq "tome-keeper")
)
```

Sources: [WAF rate limiting rules and plan limits](https://developers.cloudflare.com/waf/rate-limiting-rules/), [WAF custom rules and plan limits](https://developers.cloudflare.com/waf/custom-rules/), [Bot Fight Mode](https://developers.cloudflare.com/bots/get-started/bot-fight-mode/), [Super Bot Fight Mode](https://developers.cloudflare.com/bots/get-started/super-bot-fight-mode/), [Access service tokens](https://developers.cloudflare.com/cloudflare-one/identity/service-tokens/), [R2 public buckets and custom domains](https://developers.cloudflare.com/r2/buckets/public-buckets/), [R2 pricing](https://developers.cloudflare.com/r2/pricing/), [R2 Workers API ranged reads](https://developers.cloudflare.com/r2/api/workers/workers-api-reference/), [Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/), [Workers limits](https://developers.cloudflare.com/workers/platform/limits/), [spending limits](https://developers.cloudflare.com/billing/manage/spend-management/), [budget alerts](https://developers.cloudflare.com/billing/manage/budget-alerts/), [default cache behavior](https://developers.cloudflare.com/cache/concepts/default-cache-behavior/), [range requests from cache](https://developers.cloudflare.com/cache/reference/range-requests/), [token authentication](https://developers.cloudflare.com/waf/custom-rules/use-cases/configure-token-authentication/), [App Attest availability](https://developer.apple.com/documentation/devicecheck/dcappattestservice/issupported), [Play Integrity quotas](https://developer.android.com/google/play/integrity/setup), [Cloudflare plans](https://www.cloudflare.com/plans/).

## Optional and safe on every device (hard requirement)

Jason: "we need to make this somehow optional so this doesn't crash peoples computers." Every rule below is a requirement with an acceptance test in a named PR.

1. **Opt-in.** Semantic search is off by default on every device. Turning it on is the only thing that downloads or loads the model. (TK-S1)
2. **Capability check before download and before every load.** `SemanticCapability.check(DeviceFacts)` in searchlight_semantic is a pure function with thresholds set from SEM-F's measurements. Tome Keeper gathers the facts natively:
   - **CPU architecture:** iOS arm64; Android arm64 or x64 (armv7 excluded); macOS arm64; Windows x64 or arm64; Linux x64 or aarch64.
   - **Total memory:** at least 3 GB. SEM-F ran no 2 or 3 GB phone, so no lower figure is proven safe. The check compares the OS-reported figure with 2,560 MiB, because a nominal 3 GB phone reports about 2.7 to 2.9 GiB after the kernel's share and a nominal 2 GB one about 1.8 to 2.0 GiB.
   - **Available memory:** iOS `os_proc_available_memory` at least 400 MB. Android `ActivityManager.MemoryInfo.availMem` at least 650 MB with `lowMemory` false. Both are the measured kill boundaries (iPhone 14 Pro, Nothing A142) plus what full indexing adds; see "Jason's decision on memory (2026-12-10)". Desktop: the system calls, at least the measured peak plus the 150 MB margin.
   - **OS version:** iOS 17, Android 8 (API 26), macOS 14 and Windows 10 or later.

   A device that fails sees a plain reason, for example "This iPad has 2 GB of memory; semantic search needs 3 GB", and the switch stays off. The check repeats before each load, because available memory changes. (SEM-4 unit, TK-S1 app live)
3. **Loading never crashes the app on purpose.** The model loads on the worker isolate. A missing or corrupt file, an ONNX Runtime error status, an allocation failure that ORT reports, or the worker isolate dying all come back as an error. The feature then turns off with a reason. Nothing is left as an uncaught exception. The OS killing the whole process (iOS Jetsam, Android's low-memory killer) cannot be caught in-process, so rule 4 covers it. (SEM-4)
4. **A crash during load disables the feature at the next launch.** Before loading, the app writes a "load in progress" marker file. It removes the marker only after the first page or query embeds successfully, because memory peaks there and not at session creation. If the marker is still there at launch, the last load died. Semantic search stays off, the reader is told what happened, and turning it on again needs an explicit retry. Two failed loads in a row hide the retry and show "not supported on this device". The same marker covers each indexing session's first batch. (`SemanticLoadGuard` in SEM-4; TK-S1 app live)
5. **Turning it off frees memory and can delete data.** Turning the switch off closes the worker and releases the ORT session. On Android SEM-F measured memory falling back to within about 40 MB of the level before loading; on iOS SEM-4 measured +26 to +83 MB 30 s after the worker closes (5 runs), down from about +180 MB. The reader chooses whether to also delete the model and vectors, and the app shows their size. (TK-S1)
6. **If kills still happen in the field on Android**, the fallback is to run the embedder in a separate Android process, so the system kills that process and not the app. This is not planned work. It is triggered only if SEM-F or TK-S1 shows the marker firing on supported devices.

## Platforms

| Platform | fonnx 1.4.0 native support | Plan |
|----|----|----|
| iOS | arm64 device and simulator | Supported. Measured in the trial |
| Android | armv7, arm64, x64 | Supported on arm64 and x64. Measured in SEM-F on a Nothing A142 and a 2 GB emulator |
| macOS | arm64 only (Intel dropped July 2026) | Apple silicon only. A universal build fails in fonnx's build hook (SEM-F), so Tome Keeper becomes arm64-only in TK-S1 (decision 7) |
| Windows, Linux | Windows x64/arm64, Linux x64/aarch64 | Unverified until SEM-EX runs them; listed as unverified until then |
| Web | ORT in Web Workers | No semantic search in this plan. The vector store works in memory on the web, so a WASM path stays possible; download size and WASM speed are untested. Tome Keeper has no web build |

## Tome Keeper

TK-5's approved design has a Sort and filter menu with "Search includes" in the order Tags, Bookmarks, Contents, Highlights (off), Page text. Semantic results apply to page text. Where they show is a question for a `design-options` sheet before any Tome Keeper code, for example a separate "Similar meaning" kind in that list, or merged into Page text with a label on pages found by meaning only. The sheet must also cover:

- Results that arrive after typing pauses: text hits show first, so vector hits must not reorder what the reader is already looking at.
- Book counts in the library: text-only counts against counts with vector-only pages.
- Books whose vectors are not ready yet, and the download and indexing progress.
- What to index (decision `scope`): where the reader picks books, sets, bookshelves or the whole library, the estimate shown before they confirm, how each item's status shows, and how search says that some books are not indexed for meaning. These are the scope design pages linked in "Jason's decision on what to index".
- How a page found only by meaning looks in the Viewer when no words are marked.
- The Settings switch and devices without the model.

This plan does not design any of it.

## How verification works

The levels and levers from the unified search plan stay: unit, engine live, app live and perf, a results table in every PR, and `NOT_RUN` with a reason. This plan adds:

1.  **Semantic eval data** (SEM-0): the 20 questions in both English forms, the German and Spanish sets, the held-out set, and judgments as page ids. Book text never enters a repository; reports name books by slug, as the decision log allows.
2.  **`searchbench semantic`** (SEM-6): runs hybrid search through the real `SearchIndex` against a vector directory and fails on any worse row or any unjudged page in a top 5.
3.  **Tokenizer parity fixtures** (SEM-3), generated by a committed script with a pinned Hugging Face `tokenizers` version.
4.  **Device runs.** One clearly named test app per run, removed afterwards, with battery, charging and thermal state recorded at start and end. Perf runs on the Mac follow searchbench's rule: a run with load above the core count is `INCONCLUSIVE`.

## PRs in landing order

| Id | Repo | Change | Depends on | Gate |
|----|----|----|----|----|
| SEM-F | searchlight_semantic (new) | Feasibility: fonnx on an isolate, memory, tokenizer prototype, macOS universal link | 0.4.0 released | Stop and report if a check fails |
| SEM-0 | searchlight | Eval data: questions, held-out set, judgments | none | none |
| SEM-1 | searchlight | `VectorCollection`, disk and memory | 0.4.0 | none |
| SEM-2 | searchlight | `Retriever.vectors`, hybrid merge, paging, counts | SEM-1 | none |
| SEM-P | searchlight_pdf | `pages` and `readPages` batch reads | 0.2.0 released | none |
| SEM-3 | searchlight_semantic | `E5Tokenizer` and its compact file, with parity | SEM-F | none |
| SEM-4 | searchlight_semantic | `EmbedWorker` and `E5Model`, device numbers | SEM-3 | Android numbers set later gates |
| SEM-5 | searchlight_semantic | `SemanticPageIndex` | SEM-1, SEM-4 | none |
| SEM-6 | searchlight_semantic (tool) | `searchbench semantic`, tuning, acceptance | SEM-0, SEM-2, SEM-5, SEM-P | No worse row |
| SEM-7 | searchlight_semantic (tool) | Second window experiment | SEM-6 | Adopt only if it wins |
| SEM-EX | searchlight | Example app, devices, publish 0.4.2, searchlight_pdf 0.2.2, searchlight_semantic 0.1.0 | SEM-6, SEM-7 decided, SEM-PACE iPhone checks | Publish when its checks pass (decision 6) |
| SEM-PACE | searchlight_semantic | `IndexingPacer`, `IndexingQueue`, ORT spinning off, throttled-indexing gates | SEM-5 | A142 and iPhone timed gates pass; memory recorded (decision `memory`) |
| HOST-1 | infra | R2 bucket, cache and access rules, budget alert | SEM-4 | Acceptance checks pass |
| TK-S0 | tome_keeper | Design-options sheet | SEM-6 | Jason approves the design |
| TK-S1 | tome_keeper | Opt-in switch, capability check, load guard, download | SEM-EX, HOST-1, TK-S0 | jhd review |
| TK-S2 | tome_keeper | Reader-chosen indexing scope, background vector indexing, power and heat limits | TK-S1, scope design pages | Jason approves the scope pages; jhd review |
| TK-S3 | tome_keeper | Semantic results in search, as designed | TK-S2 | jhd review |

SEM-F, SEM-0, SEM-1 and SEM-P can start at once. The tuning and benchmark tools live in searchlight_semantic, because they need the model and searchlight must not depend on fonnx.

## SEM-F: feasibility

Done: [searchlight_semantic#1](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/1) and the follow-up [searchlight_semantic#2](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/2). Results in "What SEM-F settled".

- [x] Depends on: searchlight 0.4.0 released.
- [x] Files: new repo `Jason-Holt-Digital/searchlight_semantic` with CI; `example/` bench app (like the trial's); `spike/` notes; nothing in `lib/` that later PRs must keep.
- [ ] Change: answer five questions with numbers.
  1.  Does a fonnx session run inside `Isolate.spawn` on iOS and Android, with the CPU execution provider pinned and 2 threads?
  2.  Peak added memory (`phys_footprint`, `VmHWM`) with the model loaded, during 300 pages, after release, on the iPhone 14 Pro, the Wacom tablet and the 2 GB emulator, with ORT's memory arena and memory pattern on and off.
  3.  A prototype tokenizer stored as flat typed arrays: load time and memory against parsing the 17 MB `tokenizer.json`.
  4.  Does a universal macOS Tome Keeper-style build link with fonnx's arm64-only library?
  5.  Cosine agreement of the same pages on Mac, iPhone and Android.
  6.  Safety: on the 2 GB emulator and the iPhone, what happens when memory runs out during load (process killed, or an error ORT reports), whether the load marker survives a `kill -9` during load, and whether resident memory falls after the session closes. These numbers set the thresholds in `SemanticCapability`.- [ ] Gate: stop and report to Jason if Android page p50 is over 400 ms (over 70 minutes for the library), if the 2 GB emulator is killed, or if fonnx cannot run off the UI isolate. Also stop if a load on the 2 GB emulator kills the process before the capability thresholds can exclude it.

## SEM-0: semantic evaluation data

- [x] Depends on: nothing.
- [x] Files: `tool/searchbench/semantic/` in searchlight: questions in English (both forms), German and Spanish; 20 held-out questions and 10 no-answer questions written now, before any tuning; judgments as page ids; the grading rule and its unit tests.
- [x] Change: data and a grader only. Better: first relevant page moves up or two more relevant pages appear. Worse: the opposite. Same: both or neither.
- [x] Unit: the grader on hand-made rankings, including a tie that is same.
- [x] Engine live: the grader reproduces the trial's 12/8/0 and 8/8/4 from the trial's ranked lists. The trial kept those lists outside git, so they were regenerated with its scripts (ONNX Runtime 1.31.1); the regenerated lists reproduce every number in the trial report and are committed as page ids in `trial.json`, so the check runs in CI. Judgments hold relevant pages only; SEM-6 judges held-out and newly returned pages blind.

## SEM-1: VectorCollection

- [x] Depends on: 0.4.0.
- [x] Files: `lib/src/vectors/` (io and web behind the same conditional import as DiskCollection), `lib/searchlight.dart`, `test/vectors/`.
- [x] Change: the store in "Data shape": batch files, merge on finish, manifest by rename, write lock, `refresh`, `generation`, empty batches, damaged files dropped. A scan with a group filter, a limit, and best window per page. The batch file has a 16-byte header (magic, version, dims, count) before the 396-byte rows.
- [x] Unit: quantized cosine within 0.004 of float cosine on random unit vectors; a writer killed between temp write and rename leaves the old manifest readable; truncated files and NaN scales are dropped with `needsRebuild`; disk and memory return identical hits; a second isolate sees a commit after `refresh`.
- [x] Engine live: load the trial's vectors and match the trial's int8 vector top 5 for the 40 English queries in at least 195 of 200 places. Result: 198 of 200; the 2 misses are one exact tie between two editions of the same page, ordered by group name here and by row order in the trial.
- [x] Perf (Mac mini, load under the core count): open 229 group files under 50 ms; scan p50 under 5 ms at 10,619 vectors; under 50 ms at 100,000. Result (AOT, median of 5 runs, load 3.2 to 3.5 on 10 cores, at c079aa4, whose `lib/src/vectors` equals #49's): open 3.2 ms, range 3.1 to 4.0 (211 groups: the 229 corpus files hold 211 books with text); scan p50 2.67 ms, range 2.66 to 2.70; 24.97 ms at 100,000, range 24.88 to 25.40. The limiter is the int8 dot-product loop on one core: 9.4 times the vectors take 9.4 times as long, and every scan returned 50 hits. The first version of this result came from one run; the rerun records all five (`tool/searchbench/results/sem1-macmini-vectors-perf-2026-12-10.json`, `tool/searchbench/bin/vectors_perf.dart`).

## SEM-2: vector retriever and hybrid merge

- [x] Depends on: SEM-1.
- [x] Files: `lib/src/search_index.dart`, `test/search_index_test.dart`, `README.md`, `CHANGELOG.md`.
- [x] Change: `Retriever.vectors` with ids `<kind>:<group>:<page>` so they meet text page ids; the merge, guard, floor, paging and counts in "Merging". Without a `vector`, `search` behaves exactly as 0.4.0. Also `SearchIndexHit.vectorOnly`, so the design sheet can label pages found by meaning only. An index holds at most one `Retriever.vectors`. `HybridMerge` defaults: `k = 60`, `vectorWeight = 1`, `protectTop = 5` (the safe fallback), `vectorLimit = 50`, no floor; SEM-6 sets the tuned values.
- [x] Unit: with no vector, results equal 0.4.0's on random retriever lists; a page found by both appears once; no page appears twice across cursor pages, including a page at text rank 80 that vectors promoted to page 1; a cursor throws `StateError` after a vector commit; with `protectTop = 3`, text ranks 1 to 3 stay above every vector-only page whenever text has 5 or more hits (the guard orders protected pages only against vector-only pages, not against other text pages that vectors also found).
- [x] Engine live: the golden file passes unchanged (public and private `searchbench check`, exit 0).
- [x] Perf: text-only query p50 within 1 ms of 0.4.0. Result: p50 of per-query medians 2.11 ms at 1119096 (#50) against 2.08 ms at 7649e92 (main before #50), private corpus, 5 interleaved rounds, load 2.6 to 3.4 on 10 cores. Per-round p50 ranges overlap (2.07 to 2.16 ms against 2.07 to 2.28 ms), so the 0.03 ms gap is no measurable difference; the text path differs by one null check on `vector`. The report labels each engine with its role and commit (`tool/searchbench/results/sem2-private-perf-2026-12-10.json`).

## SEM-P: batch page reads in searchlight_pdf

- [x] Depends on: searchlight_pdf 0.2.0 released.
- [x] Files: `lib/src/page_index.dart`, `lib/src/disk_page_index_io.dart`, searchlight `lib/src/disk/` (an additive `pageNumbers` and `readPages` on DiskCollection), tests in both. Two PRs: searchlight first, then searchlight_pdf, which resolves searchlight from git `main` through a `dependency_overrides` entry until SEM-EX publishes searchlight 0.4.2 and removes it.
- [x] Change: `PdfPageIndex.pages(bookId)` lists stored page numbers; `readPages(bookId, pages)` returns each page's `text`, opening each segment file once.
- [x] Unit: equals `pageText` for every page of a fixture book; blank pages are absent.
- [x] Perf: reading the 663-page TBE rulebook in 32-page batches under 1 s on the Mac mini. Result: 3.5 ms for its 659 stored pages (median of 5 AOT runs, range 3.45 to 3.70 ms), against 11.1 ms through `pageText`, with the read order alternated (searchlight_pdf#9, `tool/read_pages_perf.dart`).

## SEM-3: E5Tokenizer

Done: [searchlight_semantic#3](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/3).

- [x] Depends on: SEM-F.
- [x] Files: `lib/src/e5_tokenizer.dart`, `tool/tokenizer/` (converts `tokenizer.json` to the compact file), `tool/parity/` (Python with a pinned `tokenizers`), `test/parity/`. The compact file is version 2: f64 scores, so ties break as in Hugging Face, and the normalizer map appended (7,916,095 bytes). CI downloads `tokenizer.json` at a pinned revision with a SHA-256 check.
- [x] Change: the full Hugging Face pipeline for this model: added tokens matched first, the `Precompiled` normalizer decoded from its SentencePiece double-array map, any following `Replace` steps, Metaspace splitting into words, unigram Viterbi over UTF-8 bytes with Hugging Face's unknown-token score and tie-breaking, consecutive unknowns fused, the `<s>`/`</s>` template with XLM-R ids, and truncation to 512 including the prefix. Named `E5Tokenizer` so it is not confused with Searchlight's `Tokenizer`.
- [x] Unit: exact id equality on at least 10,000 texts, each with `query: ` and `passage: ` prefixes: every page of the public fixture corpus; the Universal Declaration of Human Rights in at least 30 languages across Latin, Cyrillic, Greek, Arabic, Hebrew, Devanagari, Thai, Chinese, Japanese and Korean (license checked before commit); and edge cases (empty and whitespace-only text, literal `<s>`, emoji, combining marks, zero-width characters, ligatures, long numbers, a 7,264-token page). Result: 14,651 texts (29,302 encodings) all equal, with `tokenizers` 0.22.1: 9,532 public corpus pages and paragraphs, 4,962 UDHR paragraphs in 54 languages, 100 question forms, 57 edge cases. The 7,264-token page is private, so a public stand-in of 40 SRD pages cut to 7,265 tokens is used. UDHR license: OHCHR allows reproduction with a link; the UDHR in XML files carry the Unicode license.
- [x] Engine live: equal ids on all 10,619 private pages; only the count is committed. Result: 10,619 of 10,619 in each of 5 runs.
- [x] Perf: compact file load under 100 ms and under 30 MB on the iPhone; page p50 under 2 ms and p99 under 20 ms on the Mac mini. Mac mini: p50 0.28 ms, p99 0.80 ms, load 3.1 ms (median of 5 AOT runs). iPhone (in SEM-4): 14.5 ms, range 13.5 to 22.5, and +10 MB, range 6 to 10 (3 runs, 5 s after launch).
- [x] Fallback if parity cannot reach 100%: not needed.

## SEM-4: EmbedWorker and E5Model

Done: [searchlight_semantic#5](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/5). Results in "What SEM-4 settled".

- [x] Depends on: SEM-3.
- [x] Files: `lib/src/embed_worker.dart`, `lib/src/e5_model.dart`, `test/`, `example/`; also `lib/src/semantic_capability.dart`, `lib/src/semantic_load_guard.dart` and `tool/embed/`.
- [x] Change: the worker in "Background indexing": one page per call, queries first, mean pooling, L2 normalization, ORT memory arena on and memory pattern off. `E5Model` holds file names, sizes, hashes, and the pinned input and output tensor names and types. Hashes are checked once after download, not on every load; a load checks sizes.
- [x] Unit: minimum cosine 0.999 against Python running the same int8 file with the same ONNX Runtime version and the same kernel path, over 500 pages in English, German and Spanish, with prefixes and truncated pages. On an Apple silicon Mac with SME (the M4 Mac mini), set `mlas.disable_kleidiai=1` in the Python reference when the Dart side runs on a phone, or compare Mac against Mac; see "What SEM-F settled"; a wrong size refuses to load; a query sent during a passage batch returns before the next page. Result: minimum cosine 0.99999999 over 500 public texts (236 English pages, 60 of them cut at 512 tokens; German and Spanish UDHR paragraphs and questions; English questions as queries), Mac against Mac and in CI on Linux x64 against Python on the same runner; both phones against Python with KleidiAI off: 1.000000 over 300 pages in each of 5 runs.
- [x] Safety unit tests: `SemanticCapability.check` on a table of devices (2 GB phone, armv7, iOS 16, low available memory, Android `lowMemory` set) returns the expected reason each time; `EmbedWorker.start` on a missing file, a truncated file and an ORT error returns a failure and never throws past the caller; a worker isolate killed mid-load reports an error; `SemanticLoadGuard` reports an interrupted load when its marker is present at start, clears it after the first successful embed, and blocks retries after two failures. Result: all pass (13 capability cases, 7 guard cases, 4 start failures, a worker killed after start).
- [x] App live and perf, release builds, 300 pages:
  - iPhone 14 Pro (approved by Jason): page p50 at most 110 ms; query during indexing returns within 250 ms. Result: 90.8 ms (range 89.9 to 93.6, 5 runs); worst query during indexing 64 to 88 ms per run.
  - iPhone 14 Pro: memory 2, 10 and 30 s after release, and an available-memory sweep at 200, 250, 300, 350, 400 and 450 MB with arena on / pattern off and 300 pages. These replace the 450 MB judgement and settle the iOS idle release. Result: 300 MB threshold and idle release on iOS (see "What SEM-4 settled").
  - Android (the Nothing A142, plus the Wacom tablet if reachable) and the 2 GB emulator: page p50/p90 and peak memory. These numbers become the Android gates in SEM-EX and TK-S2. Result (A142): p50 225.5 ms, p90 241.0 ms, added peak 244 MB. The Wacom tablet and the 2 GB emulator are NOT_RUN: this run was limited to Holtnet and the A142.

## SEM-5: SemanticPageIndex

- [x] Depends on: SEM-1, SEM-4.
- [x] Files: `lib/src/semantic_page_index.dart`, `test/`. Merged in searchlight_semantic [#6](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/6).
- [x] Change: indexes one book in 32-page batches from a `PageBatchReader`, commits each batch (empty batches too), resumes, pauses after the current page. On a `VectorSpec` change, opens empty and starts over; Tome Keeper searches that book with text alone until it completes. `needsRebuild` stays true until the indexer calls `VectorCollection.finishRebuild` after the last book. `index(bookId, pages, read)` takes the page list and the batch reader separately, so `PdfPageIndex.pages` and `readPages` fit without an adapter.
- [x] Unit: interrupted and uninterrupted runs give equal vectors; pause stops within one page; a spec change clears old vectors.
- [x] Engine live: a Dart CLI in `tool/` indexes the private corpus from a `PdfPageIndex.disk` directory. Top 5 against a one-page-per-call Python reference: 200 of 200. Against the trial's vectors 124 of 200, all near-tie swaps: those vectors came from padded Python batches (min cosine 0.999 to one-page-per-call vectors).
- [x] Perf (Mac mini, 2 threads): 15.9 pages/s over 10,619 pages (11 min 8 s, one run, load 8.6 to 10.0 on 10 cores, so close to `INCONCLUSIVE`); per-book median 17.3 pages/s. RSS 134 to 268 MB after the third book with no upward trend.

## SEM-6: tune and accept

- [x] Depends on: SEM-0, SEM-2, SEM-5, SEM-P.
- [x] Files: `tool/searchbench_semantic/` in searchlight_semantic ([#7](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/7), [#8](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/8)); the guard change in searchlight [#56](https://github.com/Jason-Holt-Digital/searchlight/pull/56). `HybridMerge` defaults unchanged.
- [x] Change: the 40-setting search, one blind judging pass over the pooled pages (446 pages), selection and the held-out run from "Merging". With the first guard every setting had worse keyword rows (questions 6, 7, 12, 18); after #56 none does.
- [x] Engine live (acceptance), text MRR 0.583:
  - English, both forms: no worse row at any setting. Best setting (w 1, p 3, no floor): 10 / 10 / 0 as typed, 4 / 16 / 0 by keyword, MRR 0.740. Shipped default (w 1, p 5, no floor): 9 / 11 / 0 and 0 / 20 / 0, MRR 0.715. No setting reaches 12 better as typed.
  - German and Spanish: 8 and 14 of 20 at every setting (text finds 0 and 0). German misses the trial's 9 by one near-tie at rank 5 on question 10.
  - No setting is eligible, so the fallback `protectTop = 5` ships. Held-out with it: 11 better, 9 same, 0 worse (15 English, 5 French, Italian or Portuguese). No-answer: 9 of 10 show a vector-only page in the top 5 (bar 2); a score floor is the open option and was not tuned after the held-out run.
- [x] Perf: hybrid query including the query embedding, p50 9.0 ms on the Mac mini (5 runs, 8.7 to 9.3 ms, load 6.4 to 6.8 on 10 cores).

## SEM-7: second window

- [x] Closed without running. The shipped first-512 setting already has no worse row in SEM-6. On the iPhone a full first-512 run takes 19 to 21 minutes and reaches thermal state serious after about 11 (SEM-EX); a second window adds up to 60% more embedding to that run. The vector format keeps its window number, so a second window can be added later without a format change.

## SEM-EX: example app, devices, publish

- [x] Depends on: SEM-6, and SEM-7 adopted or closed.
- [x] Change: the searchlight example app adds vectors on macOS for the two public books and shows hybrid results; the web build stays text only and says so ([#57](https://github.com/Jason-Holt-Digital/searchlight/pull/57)). The ONNX file downloads from Hugging Face and the tokenizer file from the searchlight_semantic release `tokenizer-e5-small-v1`, both checked by SHA-256. macOS release builds are arm64 only.
- [x] App live: macOS (download, 560 pages indexed, hybrid search, second launch reuses both) and the web build in Helium. Windows and Linux `NOT_RUN`: the example has no runner for them and no machine was used.
- [ ] Perf, release builds ([`spike/sem-ex`](https://github.com/Jason-Holt-Digital/searchlight_semantic/blob/main/spike/sem-ex/README.md)):
  - Replaced by SEM-PACE's gates for the iPhone (decision `indexing-time`); kept here as measured. iPhone 14 Pro, on battery: page p50 at most 110 ms and p90 at most 130 ms; query plus scan p50 at most 15 ms at 10,619 vectors; added peak memory at most the SEM-F figure plus 10% (dropped, decision `memory`); a full 10,619-page run with thermal state and minutes recorded. Result, on the charger (on battery `NOT_RUN`): two full runs, 19.3 and 20.9 min, reaching serious. Page p50 / p90 132.2 / 145.1 and 143.7 / 152.9 ms: fail; by thermal state nominal 93.8 / 97.2, fair 105.3 / 110.1, serious 143.9 / 153.1 ms. Query plus scan p50 9.9 and 10.9 ms: pass. Added peak memory 361 and 379 MB (recorded; the 323 MB gate was dropped); that peak also holds the page index being read and the vectors.
  - Android: the SEM-4 gates. Result (A142, 600 pages): p50 236.8 ms, p90 243.3 ms, added peak 269 MB `VmHWM` (recorded).
- [x] Publish searchlight 0.4.2 first. Then in searchlight_pdf remove the `dependency_overrides` entry, set `searchlight: ^0.4.2` from pub.dev, run `dart run tool/release_check.dart` and `dart pub publish --dry-run`, and only then publish searchlight_pdf 0.2.2. CI's release check fails while the override exists or the required searchlight version is missing from pub.dev. Unblocked by decision `memory`. Done 2026-12-11: [searchlight 0.4.2](https://pub.dev/packages/searchlight/versions/0.4.2) ([#62](https://github.com/Jason-Holt-Digital/searchlight/pull/62), tag `v0.4.2`) and [searchlight_pdf 0.2.2](https://pub.dev/packages/searchlight_pdf/versions/0.2.2) ([searchlight_pdf#11](https://github.com/Jason-Holt-Digital/searchlight_pdf/pull/11), tag `v0.2.2`), each 160/160 on pub.dev.
- [x] Publish searchlight_semantic 0.1.0 once the checks above pass (Jason, decision 6). Unblocked by decision `memory`. Done 2026-12-11: [searchlight_semantic 0.1.0](https://pub.dev/packages/searchlight_semantic/versions/0.1.0) ([searchlight_semantic#15](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/15), tag `v0.1.0`), 160/160 on pub.dev.

## SEM-PACE: throttled indexing gates

Jason decided on 2026-12-10 that indexing may be slow (`indexing-time`): it is paced for heat and battery instead of racing, and the reader is told so. These gates replace SEM-EX's continuous-run iPhone page gate, which measured one 10,619-page run with the screen held on, a case readers do not hit. Results: [`spike/throttled/README.md`](https://github.com/Jason-Holt-Digital/searchlight_semantic/blob/main/spike/throttled/README.md) in searchlight_semantic ([#11](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/11)). Research behind the rules: [on-device indexing practices](https://scratch.binaryloom.io/on-device-indexing-practices/).

- [x] Change: `IndexingPacer`, `IndexingQueue` and ORT spin-waiting off in searchlight_semantic, with the bench modes `threads`, `openbook` and `paced`.
- [x] Unit: the pacer pauses at fair, in power saving and on a low battery that is not charging, and resumes after heat only after 2 minutes of nominal readings; the queue orders open book, Set, recent, rest and bumps a group to the front; thread count and spinning leave vectors unchanged.
- [x] Nothing A142, release build, on the charger, each run starting at status light or below:
  - **Time to index one opened book** (`mythic-magazine-066`, 46 pages, the library mean): at most 20 s. Result: 9.3 s, median of 5, range 8.9 to 9.6 s, including 0.33 s to load the worker. Pass.
  - **Throttled run from cool, 40 minutes:** never past moderate. Result: pass; peak status light on its own; 9,159 pages, 13,734 pages per hour (14,780 while running), steady at 229 to 255 pages per running minute.
  - **Pause and resume:** pass in a 6-minute run with moderate injected for 60 s (`cmd thermalservice override-status 2`): paused at the first moderate reading with 1 page finished after the pause call, and resumed 130 s after the first light reading (2 minutes plus one 10 s reading interval). The 40-minute run used a first pacer that counted from the last warm reading and resumed after 110 s; review caught it and the pacer was fixed before merge.
  - **Smoothness:** query embed plus scan while indexing p50 151 ms, p90 264 ms, max 315 ms (148 queries; a query waits for the page being embedded); longest UI isolate gap 52 ms.
  - **Threads and spinning** (300 pages, 5 rounds, rotating order): 2 threads with spinning on 240 ms page p50, off 244 ms, 1 thread 459 ms; CPU time per page 445 to 453 ms for all three, with overlapping ranges. Energy per page could not be measured, so the choice is by time per page at the same heat: 2 threads, spinning off.
  - **Battery cost per 1,000 pages:** `NOT_RUN`. The phone could not be unplugged from here; the charge counter read 4,998,000 µAh at 100% before and after.
  - **Added peak memory:** 257 MB and 275 MB `VmHWM` over the reading when the mode started, in the 40- and 6-minute runs (recorded; the 270 MB gate was dropped). The peak itself was 475 and 477 MB; the start readings differed (218 and 202 MB).
- [x] **iPhone 14 Pro** (Holtnet, iOS 27.2.1), release build, on the charger, one session, each mode waiting for nominal before each timed run ([results](https://github.com/Jason-Holt-Digital/searchlight_semantic/blob/main/spike/throttled/README.md#results-iphone-14-pro)):
  - **Time to index one opened book** (`mythic-magazine-066`, 46 pages): at most 10 s. Result: 4.0 s, median of 5, range 3.8 to 4.1 s, including 88 ms to load the worker. Pass.
  - **Throttled run, 40 minutes:** never past fair. Result: pass in both runs. From cold (20 minutes idle): 9,157 pages, 13,734 pages per hour (41,190 while running), 9 heat pauses of 2.8 to 3.2 minutes (26.7 minutes paused), first pause after 4.2 minutes, peak fair. From warm (right after the runs below): 6,454 pages, 9,680 pages per hour, 10 pauses of 2.8 to 3.3 minutes, first pause after 20 s. Every resume came 120 to 130 s after the first nominal reading, with at most 1 page after each pause call.
  - **Query embed plus scan while indexing:** p50 61.3 ms, p90 106.4 ms, max 112.1 ms (52 queries, cold run); a query waits for the page being embedded (about 100 ms here). Longest UI isolate gap 62.7 ms.
  - **Threads and spinning** (300 pages, 5 rounds, rotating order): 2 threads with spinning on 103.7 ms page p50, off 101.7 ms, 1 thread 168.1 ms; CPU time per page 202.0, 184.1 and 156.3 ms. Spinning made no measurable difference. 1 thread used about 15% less CPU time per page, with ranges that do not overlap, unlike the A142; energy per page could not be measured, so 2 threads stay the default.
  - **Battery cost per 1,000 pages:** `NOT_RUN`. The phone stayed on the charger. It read 85% at the start and 80% at the end while reporting charging, the drop coming in the warm paced run.
  - **Added peak memory:** 350 MB (cold) and 354 MB (warm) `phys_footprint` over the reading when the mode started (recorded; the 323 MB gate was dropped). The peak was 412 MB in both runs.
- [ ] **Battery cost per 1,000 pages, unplugged** (iPhone and A142): battery level (`UIDevice.batteryLevel`, `BATTERY_PROPERTY_CHARGE_COUNTER`) across at least 2,000 pages against an idle baseline. Not run on either phone; it needs a phone off its charger.
- [x] **Closed: the iPhone memory gate.** Jason dropped it on 2026-12-10 (decision `memory`, see "Jason's decision on memory (2026-12-10)"); the available-memory floors were raised instead. Record of the question: the gate was 323 MB (SEM-F's 294 MB plus 10%). The full feature measured 361 MB (SEM-EX run 1, over the reading when indexing started) and 379 MB (run 2, over the opened page index) on the iPhone, and 350 and 354 MB in the two SEM-PACE paced runs (peak 412 MB both times); that peak also holds the page index being read, the batch in progress and the vectors. The A142 measured 257 and 275 MB `VmHWM` against its 270 MB gate in the two paced runs (peaks 475 and 477 MB), so its gate is borderline too. Options were: raise the iPhone gate to about 410 MB, or keep 323 MB and cut memory.
- [x] **Follow-up: cut memory and optimize** ([searchlight_semantic#13](https://github.com/Jason-Holt-Digital/searchlight_semantic/issues/13)). ONNX Runtime held about 93% of the peak; page reads 15 to 16 MB, the rest of the pipeline 26 MB, the tokenizer 11 MB; ORT options (arena off, memory pattern on, prepacking off) were no better. The split model (searchlight_semantic 0.2.0, [#16](https://github.com/Jason-Holt-Digital/searchlight_semantic/pull/16)) memory-maps the weights: Mac added peak 386–406 to 162–177 MB; A142 `RssAnon` peak +187 to +88 MB and `VmHWM` after load +247 to +65 MB, with bit-identical vectors. Tome Keeper downloads it since [tome_keeper#913](https://github.com/Jason-Holt-Digital/tome_keeper/pull/913); indexing 20 pages after a restart added 24 MB of footprint on the Mac against 279 MB with v1, and 73 MB `RssAnon` on the A142 against 166 MB. The low-memory pause and the full-indexing sweep are in "Jason's decision on memory (2026-12-10)"; the floors stay. iPhone 14 Pro, the bench indexing 1,000 library pages (`phys_footprint` lifetime peak over the opened page index): v1 +356 and +377 MB, v2 +139 and +153 MB (peak 418–420 against 195–196 MB), so the split model cuts iOS like the Mac ([results](https://github.com/Jason-Holt-Digital/searchlight_semantic/tree/main/spike/memory/results/iphone/index)).

## HOST-1: model on the host

Done on 2026-12-11. The bucket, the archive, the custom domain, both WAF rules, Smart Tiered Cache and an R2 usage alert are live and pass their checks. The Hugging Face fallback is live at a pinned commit.

- [x] Depends on: SEM-4, which fixes the archive contents and hashes.
- [x] Change, in the Cloudflare account (all Free plan):
  1. [x] Bucket and archive, made with wrangler 4.173.1 in account `bb9c6e1c45f208657aed12579feb6e3b`:
     - Bucket `searchlight-models`, default location. r2.dev is off ("Public access via the r2.dev URL is disabled").
     - Key `searchlight/e5-small/v1/e5-small-v1.tar.gz`, `Content-Type: application/gzip`, `Cache-Control: public, max-age=31536000, immutable`, ETag `9f5616e9793be29c31728200cf2e8158`.
     - Custom domain `tk-search.jasonholtdigital.com` on zone `0cf75188ee798db6275eb32bb2d1d176`, minimum TLS 1.2, ownership and SSL active. No DNS record existed for the name before.
     - Archive: 84,440,881 bytes, SHA-256 `1254c0a020932d92281ec9f8dda826cea2e5feb06f921366feec455bddbd4579`. A gzip tar (USTAR, gzip level 9, every time 0, owner 0, mode 0644) of `LICENSE`, `model_quantized.onnx` and `tokenizer.e5tk` at its root. The model and tokenizer match `E5Model`'s sizes and hashes; the ONNX file is from Xenova/multilingual-e5-small at `761b726dd34fb83930e26aab4e9ac3899aa1fa78`, the tokenizer from the searchlight_semantic release `tokenizer-e5-small-v1`. `LICENSE` is the MIT license of microsoft/unilm (1,104 bytes, SHA-256 `904dc4d8749877f1dba1cda48200d2462dccbeb7c134d5e4ef6fa75e0198c8fe`), the license intfloat/multilingual-e5-small declares. The script below gave the same bytes three times, under Python 3.12.16 and 3.15.3 with zlib 1.2.12.
  2. On jasonholtdigital.com:
     - [x] Cache rule: skipped on purpose. The edge already caches the archive without it: `.gz` is a default cached extension and the edge TTL follows the object's `max-age`. GET and range requests show `HIT`; HEAD requests show `DYNAMIC` and go to R2.
     - [x] Smart Tiered Cache: on (Caching > Tiered Cache, topology switch on, Smart Tiered Cache selected; still on after a reload).
     - [x] WAF custom rule: ruleset `3574ee751c0a4514a4c84a717a528c24` (phase `http_request_firewall_custom`, the zone's first custom rule), rule `8135e231dafe4fe78f0c7950bf1437fc` (since 2026-12-12, when it also allowed the v2 archive path; it replaced `c8ac2d03903b444b90744901faa58cb4`), action block, with the expression from "Restricting access to the model host".
     - [x] Rate limiting rule: rule `f62cef182f274ab78469b7392679b29f`, "tk-search model host: 12 requests per 10 s per IP", expression `(http.host eq "tk-search.jasonholtdigital.com" and starts_with(http.request.uri.path, "/searchlight/"))`, characteristics IP (the Free plan adds the data center), 12 requests per 10 s, block for 10 s. Free offers no other period, duration or response setting; the block answers 429. It replaced the one rule the Free plan allows, "Leaked credential check" (`feb08c7f91c044a989a83227d6cd2e39`, `cf.waf.credential_check.password_leaked`, 5 requests per 10 s per IP, block 10 s, created 2025-07-21), which Jason chose to delete. Security Events held no event for that rule over "Last 30 days" (the same filter on the custom rule returned events, so the filter worked).
     - [x] Bot Fight Mode: off (Security > Settings), left off.
  3. [x] Spend alert: the $5 account budget alert was not created, because budget alerts cover the whole account's usage-based spend, not R2. That spend was already $10.98 for December by 2026-12-11 (PlanetScale $9.31, Containers $1.66, R2 $0.00), so a $5 alert would fire every month without saying anything about the model host. The account already has the auto-created $10 budget alert, now over budget. Instead, a Usage based billing notification `62882aaf1c994c11871dfe96cb5d4e3f`, "R2 Class B reads over 1 million (tk-search model host)", emails jason@jasonholtdigital.com when the account's R2 Class B operations pass 1,000,000. That is the escalation point in "Restricting access to the model host", and still inside the 10 million free reads.
  4. [x] Hugging Face fallback, in Jason's personal account (his choice on 2026-12-11): public model repo [`jasonholtdigital/searchlight-e5-small`](https://huggingface.co/jasonholtdigital/searchlight-e5-small), commit `0611b35584cc7619e9b172f0ec2bd2f26e0828d1`, the same archive at the same relative path. Pinned URL for the manifest: `https://huggingface.co/jasonholtdigital/searchlight-e5-small/resolve/0611b35584cc7619e9b172f0ec2bd2f26e0828d1/searchlight/e5-small/v1/e5-small-v1.tar.gz`. Checked from the Mac mini: the resolve URL answers 302 with `x-linked-size: 84440881` and `x-linked-etag` equal to the archive's SHA-256; `curl -L` downloads 84,440,881 bytes with SHA-256 `1254c0a0…4579`; `Range: bytes=0-99` returns 206 with `content-range: bytes 0-99/84440881`. The repo has no model card yet (MIT, credits to intfloat/multilingual-e5-small and Xenova's int8 export at `761b726dd34fb83930e26aab4e9ac3899aa1fa78`): the agents' Hugging Face token is read-only. Adding it makes a new commit but leaves the pinned URL valid.
  5. [x] The split model (searchlight_semantic 0.2.0), 2026-12-12: `searchlight/e5-small/v2/e5-small-v2.tar.gz` in the same bucket with the same headers, 84,434,332 bytes, SHA-256 `3d383ae6e72d387cbc7a69bbebc198c5487e5bd9df303138d10654428f778c2e` (`LICENSE`, `model.onnx`, `model.onnx.data`, `tokenizer.e5tk`, matching `E5Model.files`). Hugging Face commit `76ac69575a933f22f1afb1c856f7493814a9e5e9` adds it at the same relative path, with a model card. The WAF rule allows the v1 and v2 paths. Checked from the Mac mini: no header 403, query string 403, unknown path 403, v1 still 200, v2 GET `MISS` then `HIT` with the right SHA-256, `Range` 206; the Hugging Face pinned URL answers 302 with matching `x-linked-size` and `x-linked-etag`. Tome Keeper downloads v2 since [tome_keeper#913](https://github.com/Jason-Holt-Digital/tome_keeper/pull/913) (`0aff277f`); v1 stays up for older builds.
- [x] Acceptance, from the Mac mini (outside Cloudflare), 2026-12-11, through the edge address 1.1.1.1 returned (188.114.96.3) because the Mac's resolver still held the name's earlier negative answer:
  - [x] **Rejected requests:** no header 403; with the header, `?x=1` 403, POST 403, `/searchlight/e5-small/v1/other.tar.gz` 403. The bucket has no r2.dev URL.
  - [x] **Allowed request:** HEAD with the header 200 (`content-length: 84440881`, `accept-ranges: bytes`). Two full GETs `HIT`, both with the archive's SHA-256. `Range: bytes=0-99` 206 with `content-range: bytes 0-99/84440881`, `MISS` and then `HIT`. A download cut at 41,943,040 bytes resumed with `curl -C -` (206, `content-range: bytes 41943040-84440880/84440881`, `HIT`) to 84,440,881 bytes with the right SHA-256.
  - [x] **Rate limit:** 30 HEADs with the header, one every 0.15 s from 06:24:59 to 06:25:07 UTC: requests 1 to 13 returned 200 and 14 to 30 returned 429. One more a second later returned 429; one 11 s after that returned 200. Afterwards, no header 403, and with the header a range GET 206 `HIT` and a full GET 200 `HIT` with the archive's SHA-256.
  - [x] **R2 reads:** the bucket's metrics showed 49 Class B and 2 Class A operations for the last 24 hours (50 and 3 over 7 days), with every earlier check included. The 30-minute to 6-hour windows showed the same 49, so the dashboard cannot narrow it to one test. The rate limit test sent at most 14 reads to R2 (the 200 HEADs); the 429s, the 403s and the cached GETs read nothing.
  - [x] **App:** TK-S1 downloaded through the host on macOS and fell back to Hugging Face when the host refused a wrong header ([tome_keeper#898](https://github.com/Jason-Holt-Digital/tome_keeper/pull/898)).

```python
"""Builds e5-small-v1.tar.gz byte for byte: python3 build_archive.py <dir> <out>."""
import gzip, sys, tarfile
from pathlib import Path

src, out = Path(sys.argv[1]), Path(sys.argv[2])
with open(out, "wb") as raw, gzip.GzipFile(filename="", mode="wb", compresslevel=9, fileobj=raw, mtime=0) as gz:
    with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for name in ["LICENSE", "model_quantized.onnx", "tokenizer.e5tk"]:
            info = tarfile.TarInfo(name)
            info.size = (src / name).stat().st_size
            info.mode, info.mtime, info.uid, info.gid, info.uname, info.gname = 0o644, 0, 0, 0, "", ""
            with open(src / name, "rb") as f:
                tar.addfile(info, f)
```
## TK-S0: design-options sheet

- [ ] Depends on: SEM-6, so the sheet shows real hits.
- [ ] Covers: the list in "Tome Keeper", plus where the opt-in switch lives, what the download asks, and how a capability failure or a disabled-after-crash state reads.
- [ ] Gate: Jason approves the design before TK-S1.

## TK-S1: opt-in switch, capability check, download

Done on 2026-12-11 in [tome_keeper#898](https://github.com/Jason-Holt-Digital/tome_keeper/pull/898) (merged as `ddbaa19c`), except the Wacom checks below. Results table, number derivations and screenshots: [the PR's results comment](https://github.com/Jason-Holt-Digital/tome_keeper/pull/898#issuecomment-7614316313). iPhone 14 Pro checks, run later that day on a "TK S1 Test" profile build of main at `0a4b8e55`: [results and screenshots](https://scratch.binaryloom.io/tk-s1-s2-iphone-checks/).

- [x] Depends on: SEM-EX, HOST-1, TK-S0.
- [x] Copy: the consent says the reader downloads a local embedding model (about 84 MB, about 126 MB on disk, from the manifest and the measured files) that runs on the device and sends nothing, and links [Sentence embedding](https://en.wikipedia.org/wiki/Sentence_embedding) as "What is an embedding model?". That article fits better than Word embedding: the model embeds whole pages, and the article covers sentence and document embeddings. It says the reader chooses which books, sets or bookshelves are read, while TomeKeeper is open, and that on a phone 10,000 pages take about an hour (SEM-PACE: 10,000 / 13,734 = 44 min, 10,000 / 9,680 = 62 min) and about 4 MB (396 bytes per page). All copy is in Tome Keeper's new `lib/l10n/arb/app_en.arb`.
- [x] Change: fonnx added; the macOS build is arm64-only (`ARCHS = arm64`) and the PR carries the release note for Intel Mac users. Off by default; turning it on checks the device, asks, downloads from the restricted host with the Hugging Face fallback, unpacks only the three known files, checks them and loads under the marker. Native bridges on iOS, macOS and Android give memory, OS, architecture, free disk and network cost; iOS and macOS exclude the folder from backup natively, Android in its backup rules. Turning off closes the worker; Delete removes the files.
- [x] Unit: a damaged archive, a cut connection and a full disk each leave the download retryable; a launch with the marker present starts off with the explanation queued; two interrupted loads lock the switch; the switch is saved as on before each load (a test that fails when that write is removed). From review: turning off while the finished download is checked or the model loads leaves it off, Pause during unpacking keeps the archive, a rate-limit wait ends on cancel, and a fit test covers the settings and the download question at the largest text size; each test fails with its fix removed.
- [x] App live:
  - [x] **Fresh install:** macOS, the Nothing A142 and the iPhone 14 Pro load and download nothing until the switch is on. On the iPhone the semantic folder held no files and no model host was contacted before Download; the consent showed the embedding-model note, and "What is an embedding model?" opened Wikipedia in Safari. Wacom tablet: not run.
  - [x] **Capability failure:** the Pixel 8 emulator (2,472 MiB) shows "Not enough memory. This phone has 2 GB of memory. Search by meaning needs 3 GB." and the switch stays off. The iPhone passes: 2,777 to 2,988 MB available before any load (floor 400 MB), 5,663 MB total.
  - [x] **Crash during load:** `kill -9` on macOS, `am kill` on the A142 and `devicectl process terminate --kill` on the iPhone during a load hold left the switch off at the next launch, with a toast and a Settings notice with Try again. On the iPhone, Try again then loaded the model.
  - [x] **Turning off:** A142, same screens: PSS 453 MB before, 608 MB loaded, 499 MB 15 s after off (+46 MB); native heap 44 → 182 → 58 MB. macOS RSS fell below the level before loading (161 → 329 → 106 MB), but `phys_footprint` stayed at +276 MB because the allocator keeps 249 MB of freed "Malloc Large (empty)" regions. iPhone, same process (`os_proc_available_memory`, which falls as `phys_footprint` rises): 2,810 MB available before the load, 2,666 MB loaded (+144 MB), 2,761 MB 2 s after off (+49 MB) and 2,778 MB 30 s after off (+32 MB). Delete removed the files on macOS and on the iPhone, where the folder held 0 files afterwards.
  - [x] **Network:** with the A142's Wi-Fi marked metered, the consent warns about the plan and says "Download on cellular"; airplane mode leaves text search working.
  - [x] **Restricted host:** macOS downloaded through `tk-search.jasonholtdigital.com` (Cloudflare 188.114.97.3); a build sending the wrong `X-JHD-Client` got 403 and fell back to Hugging Face. The A142 downloaded and loaded the model (host not observable on a release-signed build). The iPhone downloaded from `tk-search.jasonholtdigital.com` alone (every connection logged); a fresh install sending the wrong header went to tk-search, then Hugging Face and its `cdn.hf.co` redirect, and reached On. The 2 GB emulator fails the capability check before any download.

## TK-S2: reader-chosen scope and background vector indexing

Done on 2026-12-11 in [tome_keeper#901](https://github.com/Jason-Holt-Digital/tome_keeper/pull/901) (merged as `3ef6aef1`), except the iPhone and tablet checks below. Screenshots and runs: [the PR's evidence comment](https://github.com/Jason-Holt-Digital/tome_keeper/pull/901#issuecomment-7618602298). Review rounds then fixed races in the Android model handoff and the indexing loop, each with a unit test ([summary](https://github.com/Jason-Holt-Digital/tome_keeper/pull/901#issuecomment-7623109586)); the device runs below predate those fixes.

- [x] Depends on: TK-S1, and Jason's approval of the scope design pages (decision `scope`): proposal 2 on both pages.
- [x] Change: Settings has a "What to index" row that opens "Choose what to index" (whole library, books, Sets, bookshelves); book and bookshelf menus have "Index for search by meaning…"; select mode has Add to… > Search by meaning. Every choice shows pages, time on this device and storage before the reader confirms, with the charging note above an hour on a phone or tablet. Turning the switch on indexes nothing until the reader chooses. Library pills show Indexed, the live percentage, or Waiting. The queue is the open book, its Set, then by last opened; `IndexingPacer` pauses on heat, Low Power or battery saver, and low battery. Android reads in the background in 8-minute WorkManager jobs that need charging and an idle device, behind a file lock (`flock`) that the switch and the app's indexer share and take back when the app is shown; the background engine keeps its own load marker; iOS uses a `BGProcessingTask` that needs external power; macOS reads only while the window shows. The search coverage note ("Choose…" in results) moves to TK-S3, where results are shown.
- [x] Unit: the queue holds exactly the chosen books, in order; the estimate matches the formula per platform; unticking removes vectors, also after a relaunch with nothing left to read; restored vectors are checked against the current text; a hidden window stops reading.
- [x] Unit: the native bridge maps each reading to `DeviceConditions` and pauses on each limit; background reading runs only on external power, stops when unplugged and on expiration, and completes the iOS task even when reading throws; the foreground app and the switch take the lock from a background job and keep the vectors it wrote; the background model is unloaded before the lock is released; turning on gives up after 30 s and Delete removes nothing without the lock.
- [ ] App live:
  - [x] **Kill mid-book, macOS:** `kill -9` after batches 13 to 15; the relaunch wrote batch 16 onward and finished the book in one group.
  - [x] **Kill mid-book, Nothing A142:** force stop at about 45%; 71% shortly after relaunch.
  - [x] **Kill mid-book, iPhone 14 Pro:** one 600-page book chosen in "Choose what to index"; the pill went Waiting, 5%, 21%, 26%; killed at 26% with 5 vector batches written. After relaunch it showed Waiting while the model loaded, then 32% and on to Indexed ([screenshots](https://scratch.binaryloom.io/tk-s1-s2-iphone-checks/)). Run on main at `0a4b8e55`, after the review fixes.
  - [x] **WorkManager, A142:** the job is registered with CHARGING and IDLE; a forced run indexed in the background engine, gave the model back when the app came to the front, and queued the next job.
  - [x] **iPhone:** `BGProcessingTask` launch and expiration, run on Holtnet on 2026-12-12 with a test build of main at `66c7341a` ("TK BG Test", its own bundle ID, logging added, removed afterwards), one chosen 3,245-page book (3,180 pages with text), and Xcode's debugger attached. Hiding the app submitted the request with `requiresExternalPower = true`. `_simulateLaunchForTaskWithIdentifier:`, run while the app was in the background, started the task; reading went from 1,920 to 2,016 pages in the background. `_simulateExpirationForTaskWithIdentifier:` during a background run at 2,080 pages: the expiration handler sent `expire`, reading stopped 0.3 s later with the committed pages kept, `finished` scheduled the next run (work left) and completed the task (`setTaskCompleted(success: true)`); reopening went on at 2,112, the next batch. A second expiration, at 1,824 pages, did the same ([log](https://github.com/Jason-Holt-Digital/searchlight/pull/75#issuecomment-7659316427)). Limits: the simulated launch gave the app no background time of its own, so the test build held a 30-second background task to keep it running; a suspended app hangs the debugger's expressions. While hidden, the first batch came 3 to 13 s after the task started, against 2.5 s per batch in the foreground; the cause was not measured. A launch by the system itself, on a charger overnight, was not observed.
  - [ ] **Tablet:** not run.
- [ ] Perf: A142 profile build, 30 s scrolling search results: indexing build p99 3.85 ms and raster p99 11.6 ms, idle 3.04 ms and 9.53 ms, no frame over 16.7 ms. iPhone 14 Pro, profile build of main at `685fd4c5`, 20 s scrolling results while pages were embedded (98 frames, nominal): build p99 1.08 ms, raster p99 1.35 ms; with indexing paused for heat (92 frames): 2.92 and 3.22 ms; no frame over budget at 120 Hz ([evidence](https://github.com/Jason-Holt-Digital/tome_keeper/pull/916#issuecomment-7657683896)). Tablet not run.

## TK-S3: semantic results in search

Done on 2026-12-11 in [tome_keeper#905](https://github.com/Jason-Holt-Digital/tome_keeper/pull/905) (merged as `7910f4aa`), except the iPhone and tablet checks and the 100 ms target while indexing runs. Screenshots and timings: [the PR's evidence comment](https://github.com/Jason-Holt-Digital/tome_keeper/pull/905#issuecomment-7626307484); the end-to-end pass of TK-S1 to TK-S3 on main: [second comment](https://github.com/Jason-Holt-Digital/tome_keeper/pull/905#issuecomment-7628297620).

- [x] Depends on: TK-S2 and the approved sheet (TK-S0 Q4 proposal 1; Q2 proposal 2 for the coverage note).
- [x] Change: search loads the model on the first keystroke and embeds the query 300 ms after typing stops, within the scope chips. "Similar meaning" follows Page text, on by default in Sort and filter, with its own heading and count; it lists, per tier and nearest first, only the pages text search did not find (`HybridMerge` defaults, no score floor). Left out, it shows "N pages similar in meaning · not included · Include". Opening one goes to the page with no words marked. The coverage note after the results counts the searched books not yet indexed, with "Choose…" opening "Choose what to index" with those books ticked. Off, not downloaded, or when the model, vectors or lock fail, search shows text results alone. Review rounds added: no model load once the app is hidden or the lock is gone, meaning rows hidden once off, and the open query searched again when it is turned on, each with a unit test.
- [x] App live (macOS and the Nothing A142): question 13 from the library lists One Ring Shadow pages 139, 140, 137, 141 in English and 155, 154, 228, 199 in German; from a book, Everywhere lists 10 pages and This Book 5; from a Set, This Set lists the book's pages, then Strider Mode's; `stuck` keeps the Mythic pages first, with Similar meaning after them.
- [x] End-to-end on main at `7910f4aa`, macOS and A142, fresh installs: opt in, download, choose a book and a Set, pills show progress, killed mid-index and relaunched, indexing resumes and finishes, Similar meaning results, turned off and Delete removes the model.
- [ ] Perf, `tk-search-timing` total after the 300 ms pause: warm macOS 30 to 82 ms, A142 47 to 127 ms; first search after the idle release, with the model loading while typing, macOS 33 and 51 ms, A142 65, 82 and 96 ms. While indexing runs, the query waited for the page the model was embedding: macOS 77 to 200 ms, A142 93 to 338 ms. Since [tome_keeper#911](https://github.com/Jason-Holt-Digital/tome_keeper/pull/911) (`79ec6675`), pages wait from the first keystroke until the query is embedded: macOS p50 45, p90 55, max 80 ms over 160 searches while the whole library (1,515 pages) indexed, against p50 80, p90 126, max 182 ms over 95 before ([evidence](https://github.com/Jason-Holt-Digital/tome_keeper/pull/911#issuecomment-7651672051)). Indexing loses the time spent typing: 107 s instead of 63 s for the library with typing throughout, unchanged without it. A142, profile builds of main before and after the change, 7 PDFs (983 pages) indexed again while queries were typed at about two keys a second: total p50 34, p90 114, max 588 ms over 455 searches (53 over 100 ms), against p50 169, p90 297, max 803 ms over 290 (210 over 100 ms) before. Query embed fell from p50 131, p90 250, max 338 ms to p50 10, p90 17, max 75 ms; the remaining tail is the vector scan (p90 105, max 565 ms, the same before). Idle after indexing: p50 40, p90 72 ms after, 36 and 75 ms before. Indexing with typing throughout took 273 s after and 179 s before. iPhone 14 Pro, profile build of main at `685fd4c5`, 7 PDFs, two keys a second: while pages were embedded, total p50 30, p90 57, max 107 ms over 97 searches (2 over 100 ms), embed p50 5, p90 10, max 16 ms; with indexing paused for heat, p50 33, p90 70, max 131 ms over 421. Indexing ran only while the phone was nominal: it reached fair 22 s in and the pacer paused it until 2 minutes of nominal ([evidence](https://github.com/Jason-Holt-Digital/tome_keeper/pull/916#issuecomment-7657683896)). Tablet not run.
- [x] **iPhone:** search while indexing and scrolling measured (above), on a test build; the coverage note and the results screens were not rechecked.
- [ ] **Tablet:** not run.
## Unproven

- Android on a phone with 2 to 4 GB of RAM: only a 7.4 GB phone and a 2 GB emulator have run.
- Exact tokenizer parity on the `Precompiled` normalizer.
- That the relative floor separates no-answer questions in other languages.
- Web: no semantic search in this plan.

## Follow-ups from the SEM-0 to SEM-3 reviews

Two read-only reviews of the merged PRs found these and left them for later; none changes a result today.

- `VectorBlock` rows keep 3 pad bytes that `decode` does not check are zero.
- A reader's retry after a missing file (`refresh` in both collections) rereads the manifest with no pause between attempts.
- `readPages` on the memory page index is not optimized for large batches.
- The duplicate-page rule the reviews questioned is unchanged.
- A vector-only hit in the merged window reads its stored text with one `pageText` call per page; a page of 50 such hits opens up to 50 files.
- `DiskCollection` still clears `needsRebuild` on the first write after opening empty under another format or analyzer (the behaviour `VectorCollection` had before `finishRebuild`). The example app's indexer deletes the directory when it sees the flag, so it does not depend on this; changing it would change a published API's behaviour.

## Gemini 4 Neon critique

Neon checked draft 1 against searchlight 0.4.0, searchlight_pdf's `PdfPageIndex` branch and the trial's results. Most findings held and changed the plan.

### Accepted and folded in

- Weights keyed by kind could not tell text pages from vector pages, and `Fusion` lacked the tuned values. Replaced by `HybridMerge` with explicit fields.
- RRF with `SearchIndex`'s per-retriever cursors would show a page twice and lose its match ranges. Merging now covers a fixed first window, the cursor carries shown ids and the vector generation, and ranges come from `Query.ranges` when text did not match the page.
- `VectorCollection` lacked DiskCollection's batch files, lock, `refresh`, damaged-file handling and generation, and rows were unaligned. All added; rows are now 396 bytes.
- `PdfPageIndex` cannot list pages, and `pageText` opens a file per call. New SEM-P adds batch reads of `text` only.
- The trial's +314 MB already fails a 300 MB gate. Memory moved into SEM-F first, measured as `phys_footprint` and `VmHWM`, with the tokenizer stored as typed arrays.
- The tokenizer description missed added tokens, the double-array normalizer, Metaspace splitting, byte-level Viterbi, fused unknowns and XLM-R ids. SEM-3 now lists them, tests prefixed inputs, and has a fallback.
- Weighted RRF cannot protect text rank 1 for keyword queries, a global cosine floor fights cross-language recall, and 2,000 settings overfit 20 questions. Now a guard, a relative floor, 40 settings, pooled blind judging up front, and a pre-agreed fallback.
- A 32-page ONNX batch and a single queue would block searches for seconds. Now one page per call, queries first.
- searchlight 0.5.0 would conflict with searchlight_pdf's `^0.4.0`. Now an additive 0.4.1 and 0.2.1. Tuning tools move to searchlight_semantic to avoid a circular dependency. SEM-EX waits for SEM-7.
- Searching old-model vectors with new-model queries returns nonsense. Now one model at a time with text-only fallback per book, and `VectorSpec` records the tokenizer hash and quantization.
- WorkManager's 10-minute limit, two engines each loading the model, expiration handling, and the missing thermal bridge. All in TK-S2, with iPhone checks added to TK-S1 and TK-S2.
- The tokenizer's size, compressed range resume, hash cost on every load, backup exclusion, hotspot detection and model provenance. All in the delivery section.
- Vague gates: tightened conditions for SEM-1, SEM-4, SEM-5, SEM-EX, TK-S2 and TK-S3. SEM-7's tail and overlap rules and a separate question set.
- Results jumping after typing, book counts, partial coverage and macOS universal builds go to the design sheet and SEM-F.
- Corrupt vector files: validated on load and dropped.

### Rejected or changed

- "fonnx is a Flutter plugin, so a Dart CLI cannot use it." Rejected: the trial's build and timing tools ran fonnx 1.4.0 from `dart run`. The CLIs still move to searchlight_semantic, for the dependency reason.
- "fonnx may route through platform channels." Rejected: fonnx 1.4.0's changelog says every native target uses one Dart FFI worker through native assets. SEM-F still confirms it runs inside `Isolate.spawn`.
- "Publishing searchlight_semantic needs HOST-1 first, because the hashes are written by HOST-1." Rejected: hashes describe the model file and live in `E5Model`; the URL lives in Tome Keeper. Publishing does not wait on hosting.
- "Keep old vectors searchable during a model change by loading both models." Neon offered this as one option; rejected for memory. Text-only fallback per book was chosen.
- Neon cited an App Store guideline number for backup exclusion. The point is kept (Apple's data storage rules), the number is not.
