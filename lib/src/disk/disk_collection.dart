import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:searchlight/src/disk/file_lock.dart'
    if (dart.library.js_interop) 'package:searchlight/src/disk/file_lock_web.dart';
import 'package:searchlight/src/disk/segment.dart';
import 'package:searchlight/src/search/match_ranges.dart';
import 'package:searchlight/src/search/query.dart';
import 'package:searchlight/src/text/tokenizer.dart';

/// One page to index: its page number and its text by field, such as
/// `text` and `alt`.
@immutable
final class DiskPage {
  /// Creates a page with a copy of [fields].
  DiskPage(this.number, Map<String, String> fields)
      : fields = Map.unmodifiable(fields);

  /// The page number. Unique within its group.
  final int number;

  /// The page's text by field name. Unmodifiable.
  final Map<String, String> fields;
}

/// What a [DiskCollection] holds for one group.
@immutable
final class DiskGroup {
  const DiskGroup._({
    required this.complete,
    required this.batches,
    required this.pages,
  });

  /// Whether the group was written whole, by [DiskCollection.replaceGroup]
  /// or [DiskCollection.finishGroup], and has lost no damaged file since.
  final bool complete;

  /// The committed batch numbers, ascending, while the group is being added
  /// in batches. Empty once [complete].
  final List<int> batches;

  /// The number of pages indexed.
  final int pages;
}

/// A page that matched a query.
@immutable
final class DiskHit {
  const DiskHit._(this.group, this.page, this.tier, this.score, this.matches);

  /// The group the page belongs to.
  final String group;

  /// The index of the first of the search's `tiers` that holds [group], or
  /// the number of tiers when none does.
  final int tier;

  /// The page number.
  final int page;

  /// BM25 relevance over the whole collection. Higher is better.
  final double score;

  /// The matched words by field name, as UTF-16 ranges into the text that
  /// was indexed for that field. Sorted by start, non-overlapping. Only
  /// fields that satisfy the whole query appear. Unmodifiable.
  final Map<String, List<({int start, int end})>> matches;

  @override
  String toString() => 'DiskHit($group, $page, $tier, $score, $matches)';
}

/// Where a [DiskSearchResult] page ended. Pass it to
/// [DiskCollection.search] as `after` for the next page.
///
/// A cursor holds for the collection state that produced it. Once a write,
/// [DiskCollection.refresh], or a dropped damaged file changes that state,
/// the collection throws [StateError] for it; search again from the first
/// page.
@immutable
final class DiskCursor {
  const DiskCursor._(
    this._tier,
    this._score,
    this._group,
    this._page,
    this._state,
  );

  final int _tier;
  final double _score;
  final String _group;
  final int _page;
  final String _state;
}

/// One page of search results.
@immutable
final class DiskSearchResult {
  const DiskSearchResult._(
    this.hits,
    this.total,
    this.countsByGroup,
    this.next,
    this._state,
  );

  static const _empty = DiskSearchResult._([], 0, {}, null, '');

  /// The hits on this page, best first: by tier, then score, then group,
  /// then page. Unmodifiable.
  final List<DiskHit> hits;

  /// The number of matching pages over every result page.
  final int total;

  /// The number of matching pages in each group, over every result page.
  /// Unmodifiable.
  final Map<String, int> countsByGroup;

  /// The cursor for the next page, or null on the last page.
  final DiskCursor? next;

  final String _state;

  /// A cursor that continues after [hit], which must be one of [hits], for
  /// a caller that uses only part of this page.
  DiskCursor cursorAfter(DiskHit hit) {
    if (!hits.any((h) => identical(h, hit))) {
      throw ArgumentError.value(hit, 'hit', 'is not on this page');
    }
    return DiskCursor._(hit.tier, hit.score, hit.group, hit.page, _state);
  }
}

/// The file writes a [DiskCollection] makes. Tests substitute an
/// implementation that fails at a chosen step.
abstract interface class DiskFiles {
  /// Writes [chunks] to [path], one after another, and flushes them to
  /// disk.
  void write(String path, List<Uint8List> chunks);

  /// Renames [from] to [to], replacing [to], and flushes the directory so
  /// the rename survives a power loss where the platform allows it.
  void rename(String from, String to);

  /// Deletes [path].
  void delete(String path);
}

/// [DiskFiles] on the real file system.
const DiskFiles realDiskFiles = _RealFiles();

final class _RealFiles implements DiskFiles {
  const _RealFiles();

  @override
  void write(String path, List<Uint8List> chunks) {
    final file = File(path).openSync(mode: FileMode.write);
    try {
      chunks.forEach(file.writeFromSync);
      file.flushSync();
    } finally {
      file.closeSync();
    }
  }

  @override
  void rename(String from, String to) {
    File(from).renameSync(to);
    syncDirectory(File(to).parent.path);
  }

  @override
  void delete(String path) => File(path).deleteSync();
}

/// How many times readers in this isolate reread the manifest because a
/// segment file had gone, so tests can see the retry happen.
@visibleForTesting
int debugReaderRetries = 0;

/// Opens a collection that writes through [files].
DiskCollection openDiskCollection(
  String directory, {
  Tokenizer? tokenizer,
  DiskFiles files = realDiskFiles,
}) {
  checkFileSystem();
  return DiskCollection._(
    directory,
    tokenizer ?? Tokenizer(stemming: true, useDefaultStopWords: true),
    files,
  )..refresh();
}

/// Page text indexed on disk, in groups (for example, one group per book)
/// that are each replaced or removed whole.
///
/// Each group is one immutable segment file, or one file per batch while it
/// is added in batches. `manifest.json` names the live files. Every write
/// creates a new file under a new name and then replaces the manifest by
/// renaming a temporary file over it, so a crash at any point leaves the
/// last committed state readable.
///
/// Any number of collections, in any isolates or processes, may read and
/// write one directory. A write holds an exclusive lock on `write.lock` in
/// the directory from start to end, and blocks while another write holds
/// it. It rereads the manifest under the lock, so it extends the latest
/// state. A reader sees other collections' writes after [refresh].
///
/// Every method that touches files does so synchronously: opening,
/// [refresh], [search], [pageText], and the writes block the calling
/// isolate on file I/O, and writes also on the lock. Run them off the UI
/// isolate. They throw [FileSystemException] when the file system fails,
/// for example when the directory cannot be created or the disk is full.
/// A damaged index or one written by another format or analyzer does not
/// throw; [needsRebuild] turns true instead, so check it after a result
/// that lacks pages you expected.
///
/// Matching follows [Query.matches]: a page matches when one of its fields
/// satisfies the whole query. Index and query with the same analyzer: the
/// default here is the one `Query.parse` uses by default.
final class DiskCollection {
  DiskCollection._(this.directory, this._tokenizer, this._files);

  /// Opens the collection in [directory], creating it when missing. Text is
  /// analyzed with [tokenizer], by default English with stemming.
  ///
  /// When the files on disk have another format version or were analyzed
  /// differently, the collection opens empty and [needsRebuild] is true.
  /// Reads the manifest synchronously.
  static DiskCollection open(String directory, {Tokenizer? tokenizer}) =>
      openDiskCollection(directory, tokenizer: tokenizer);

  /// The folder that holds `manifest.json` and `segments/`.
  final String directory;

  final Tokenizer _tokenizer;
  final DiskFiles _files;

  _Manifest _manifest = _Manifest.empty;
  // Segment metadata, read when a search or merge first needs it, so a
  // collection that only writes never holds other groups' dictionaries.
  final _readers = <String, SegmentReader>{};
  var _docCount = 0;
  var _tokenCount = 0;
  var _needsRebuild = false;
  int? _next;
  // Segment files found damaged or missing that the manifest on disk may
  // still name. The collection reads as if they were dropped, and its next
  // write drops them on disk.
  final _damaged = <String>{};

  // The state a cursor holds for: the committed manifest and the files
  // dropped from it since.
  String get _state => '${_manifest.generation} ${_damaged.join(' ')}';

  String get _manifestPath => '$directory/manifest.json';
  String get _segmentDir => '$directory/segments';
  // What decides the terms a page is indexed under. Stop words are not part
  // of it: pages are indexed with stop words kept, so the stop-word setting
  // changes only queries. A custom stemmer function cannot be told apart
  // from the built-in one.
  String get _analyzer => '${Tokenizer.analyzerVersion}/${_tokenizer.language}/'
      '${_tokenizer.stemmingEnabled ? 'stem' : 'nostem'}';

  /// Whether the collection lacks pages it was given.
  ///
  /// When the stored index was written in another format or with another
  /// analyzer, the collection opens empty; add every group again. Any write
  /// starts a new index and turns this false.
  ///
  /// When a segment file turns out damaged or missing, only that file is
  /// dropped: its group loses that batch, or all its pages when it was
  /// complete, and is no longer complete. Every other file stays. The loss
  /// is recorded on disk at once, so later opens see it too; in a directory
  /// that cannot be written, the collection reads without the file and the
  /// loss is recorded by the first read or write that can. This stays
  /// true until each such group is replaced, removed, or given its dropped
  /// batches again with [putBatch]. Until then [finishGroup] leaves the
  /// group incomplete. A complete group is stored as batch 0, so putting
  /// batch 0 starts it over as a group added in batches, which still needs
  /// its other batches and [finishGroup].
  bool get needsRebuild => _needsRebuild;

  /// Every group, by id. Unmodifiable.
  Map<String, DiskGroup> get groups => Map.unmodifiable({
        for (final MapEntry(key: id, value: group) in _manifest.groups.entries)
          id: DiskGroup._(
            complete: group.complete,
            batches:
                group.complete ? const [] : List.unmodifiable(group.files.keys),
            pages: group.files.values.fold(0, (n, file) => n + file.pages),
          ),
      });

  /// Rereads the manifest to see writes made by other collections. Blocks
  /// on file I/O.
  void refresh() {
    Directory(_segmentDir).createSync(recursive: true);
    final file = File(_manifestPath);
    final manifest = file.existsSync()
        ? _Manifest.parse(file.readAsStringSync(), _analyzer)
        : _Manifest.empty;
    if (manifest == null) return _set(_Manifest.empty, needsRebuild: true);
    final live = {for (final file in manifest.files) file.name};
    _damaged.retainWhere(live.contains);
    _set(manifest.without(_damaged), needsRebuild: false);
  }

  // Drops the live segment file that [e] reports damaged or missing.
  // Returns false when [e] is about no live segment file.
  bool _drop(Exception e) {
    final path = switch (e) {
      SegmentFormatException(:final path) => path,
      PathNotFoundException(:final path) => path,
      _ => null,
    };
    for (final file in _manifest.files) {
      if ('$_segmentDir/${file.name}' != path) continue;
      _damaged.add(file.name);
      _set(_manifest.without(_damaged), needsRebuild: true);
      return true;
    }
    return false;
  }

  void _set(_Manifest manifest, {required bool needsRebuild}) {
    _manifest = manifest;
    _needsRebuild =
        needsRebuild || manifest.groups.values.any((g) => g.lost.isNotEmpty);
    final live = {for (final file in manifest.files) file.name};
    _readers.removeWhere((name, _) => !live.contains(name));
    _docCount = 0;
    _tokenCount = 0;
    for (final file in manifest.files) {
      _docCount += file.pages;
      _tokenCount += file.tokens;
    }
  }

  SegmentReader _reader(_File file) =>
      _readers[file.name] ??= SegmentReader.open('$_segmentDir/${file.name}');

  /// Adds batch number [batch] of [group]'s pages, replacing any batch
  /// committed under the same number. The pages are searchable at once.
  ///
  /// When another batch of [group] turns out damaged or missing, that batch
  /// is dropped and [needsRebuild] turns true; see there.
  ///
  /// Throws [StateError] when the group is complete, and [ArgumentError]
  /// when a page number repeats within the group.
  void putBatch(String group, int batch, List<DiskPage> pages) {
    RangeError.checkNotNegative(batch, 'batch');
    _write(() => _putBatch(group, batch, pages));
  }

  void _putBatch(String group, int batch, List<DiskPage> pages) {
    final current = _manifest.groups[group];
    if (current != null && current.complete) {
      throw StateError('Group $group is complete; remove or replace it first');
    }
    final taken = <int>{
      for (final MapEntry(key: b, value: file)
          in current?.files.entries ?? const <MapEntry<int, _File>>[])
        if (b != batch)
          for (var doc = 0; doc < file.pages; doc++) _reader(file).page(doc),
    };
    final added = _build(pages, taken);
    _commit(
      {
        ..._manifest.groups,
        group: _Group(
          complete: false,
          files: SplayTreeMap.of({...?current?.files, batch: added.file}),
          lost: {...?current?.lost}..remove(batch),
        ),
      },
      added,
    );
  }

  /// Merges [group]'s batches into one segment and marks it complete. Does
  /// nothing when it is already complete, or while it lacks a batch dropped
  /// as damaged (see [needsRebuild]); a batch found damaged here is dropped.
  ///
  /// Throws [StateError] when the collection has no such group.
  void finishGroup(String group) => _write(() => _finishGroup(group));

  void _finishGroup(String group) {
    final current =
        _manifest.groups[group] ?? (throw StateError('No group $group'));
    if (current.complete || current.lost.isNotEmpty) return;
    if (current.files.length == 1) {
      _commit({
        ..._manifest.groups,
        group: _Group(
          complete: true,
          files: SplayTreeMap.of({0: current.files.values.single}),
        ),
      });
      return;
    }
    final inputs = <MergeInput>[];
    for (final file in current.files.values) {
      final segment = _reader(file);
      final handle = File(segment.path).openSync();
      try {
        inputs.add(
          (
            segment: segment,
            postings: segment.readAllPostings(handle),
            stored: segment.readAllStored(handle),
          ),
        );
      } finally {
        handle.closeSync();
      }
    }
    final batches = current.files.values;
    final added = (
      file: _File(
        _newName(),
        batches.fold(0, (n, file) => n + file.pages),
        batches.fold(0, (n, file) => n + file.tokens),
      ),
      chunks: mergeSegments(inputs),
    );
    _commit(
      {
        ..._manifest.groups,
        group: _Group(complete: true, files: SplayTreeMap.of({0: added.file})),
      },
      added,
    );
  }

  /// Replaces everything in [group] with [pages], as one complete segment.
  ///
  /// Throws [ArgumentError] when a page number repeats.
  void replaceGroup(String group, List<DiskPage> pages) => _write(() {
        final added = _build(pages, const {});
        _commit(
          {
            ..._manifest.groups,
            group:
                _Group(complete: true, files: SplayTreeMap.of({0: added.file})),
          },
          added,
        );
      });

  /// Removes [group] and its pages. Does nothing when it is absent.
  void removeGroup(String group) => _write(() {
        if (!_manifest.groups.containsKey(group)) return;
        _commit({..._manifest.groups}..remove(group));
      });

  // Runs a write under the lock, starting from the manifest on disk. When
  // a segment the write reads turns out damaged or missing, that file is
  // dropped and the write runs again. A drop the write did not commit,
  // because it changed nothing or threw, is committed on its own.
  void _write(void Function() change) =>
      withFileLock('$directory/write.lock', () {
        refresh();
        _next = null;
        try {
          for (;;) {
            try {
              change();
              break;
            } on Exception catch (e) {
              if (!_drop(e)) rethrow;
            }
          }
        } on Object {
          try {
            if (_damaged.isNotEmpty) _commit({..._manifest.groups});
          } on Exception {
            // The write's own error is the one to report. The drop stays
            // pending for the next read or write to commit.
          }
          rethrow;
        }
        if (_damaged.isNotEmpty) _commit({..._manifest.groups});
      });

  // Commits pending drops. When that fails, for example in a read-only
  // directory, reading goes on from the latest manifest without the
  // dropped files, and the drops stay pending.
  void _commitDrops() {
    try {
      _write(() {});
    } on Exception {
      refresh();
    }
  }

  _Added _build(List<DiskPage> pages, Set<int> taken) {
    final seen = {...taken};
    final builder = SegmentBuilder(_tokenizer);
    for (final page in pages) {
      RangeError.checkNotNegative(page.number, 'page number');
      if (!seen.add(page.number)) {
        throw ArgumentError.value(
          page.number,
          'pages',
          'page number appears twice in the group',
        );
      }
      builder.addPage(page.number, page.fields);
    }
    return _added(builder);
  }

  _Added _added(SegmentBuilder builder) => (
        file: _File(_newName(), builder.docCount, builder.tokenCount),
        chunks: builder.build(),
      );

  // Names are never reused, so a reader holding an older manifest never
  // opens a different file under a name it knows.
  String _newName() {
    final next = _next ??= math.max(_manifest.next, _largestFileNumber() + 1);
    _next = next + 1;
    return '$next.seg';
  }

  int _largestFileNumber() {
    var largest = -1;
    for (final entity in Directory(_segmentDir).listSync()) {
      final name = entity.uri.pathSegments.last;
      final n = int.tryParse(name.split('.').first);
      if (n != null && n > largest) largest = n;
    }
    return largest;
  }

  void _commit(Map<String, _Group> groups, [_Added? added]) {
    if (added != null) {
      final path = '$_segmentDir/${added.file.name}';
      _files
        ..write('$path.tmp', added.chunks)
        ..rename('$path.tmp', path);
    }
    final manifest =
        _Manifest(_next ?? _manifest.next, _manifest.generation + 1, groups);
    _files
      ..write(
        '$_manifestPath.tmp',
        [utf8.encode(jsonEncode(manifest.toJson(_analyzer)))],
      )
      ..rename('$_manifestPath.tmp', _manifestPath);
    _damaged.clear();
    _set(manifest, needsRebuild: false);
    _sweep();
  }

  // Deletes files the manifest no longer names, including leftovers of a
  // write that crashed before its manifest was replaced.
  void _sweep() {
    final live = {for (final file in _manifest.files) file.name};
    for (final entity in Directory(_segmentDir).listSync()) {
      if (live.contains(entity.uri.pathSegments.last)) continue;
      try {
        _files.delete(entity.path);
      } on FileSystemException {
        // Windows refuses to delete a file a reader has open; a later
        // write retries.
      }
    }
  }

  /// The stored text of [page] in [group] by field name, unmodifiable, or
  /// null when the collection does not hold that page. Blocks on file I/O.
  Map<String, String>? pageText(String group, int page) =>
      _whileFilesMove(() => _pageText(group, page));

  Map<String, String>? _pageText(String group, int page) {
    final files = _manifest.groups[group]?.files.values ?? const <_File>[];
    for (final file in files) {
      final segment = _reader(file);
      for (var doc = 0; doc < segment.docCount; doc++) {
        if (segment.page(doc) != page) continue;
        final handle = File(segment.path).openSync();
        try {
          return Map.unmodifiable(segment.readStored(handle, doc));
        } finally {
          handle.closeSync();
        }
      }
    }
    return null;
  }

  /// The pages that match [query], ranked by BM25 over the whole
  /// collection.
  ///
  /// [groups] limits the hits to those groups without changing scores.
  /// [tiers] ranks hits in a group of `tiers[0]` above hits in a group of
  /// `tiers[1]`, and so on, above hits in groups no tier holds; BM25
  /// orders hits within a tier. [limit] caps the hits on this page; pass
  /// the previous result's [DiskSearchResult.next] as [after], with the
  /// same query, [groups] and [tiers], for the following page.
  ///
  /// Blocks on file I/O. Throws [StateError] when [after] came from another
  /// state of the collection. A segment file found damaged or missing is
  /// dropped and [needsRebuild] set; the result holds the other files'
  /// pages. Recording the drop takes the write lock; when the directory
  /// cannot be written, the search goes on without recording it.
  DiskSearchResult search(
    Query query, {
    Set<String>? groups,
    List<Set<String>> tiers = const [],
    int limit = 50,
    DiskCursor? after,
  }) {
    RangeError.checkNotNegative(limit, 'limit');
    return _whileFilesMove(() => _search(query, groups, tiers, limit, after));
  }

  // A writer deletes the files its new manifest drops; a reader that still
  // holds the older manifest rereads it and tries again. A file still
  // missing after many rereads, or a damaged one, is dropped, and the drop
  // committed under the write lock. Writers never delete a file the latest
  // manifest names, so one that is still named there is truly lost.
  T _whileFilesMove<T>(T Function() read) {
    if (_damaged.isNotEmpty) _commitDrops();
    for (var attempt = 1;; attempt++) {
      try {
        return read();
      } on PathNotFoundException catch (e) {
        if (attempt < 10) {
          debugReaderRetries++;
          refresh();
        } else if (_drop(e)) {
          _commitDrops();
        } else {
          rethrow;
        }
      } on SegmentFormatException catch (e) {
        if (!_drop(e)) rethrow;
        _commitDrops();
      }
    }
  }

  DiskSearchResult _search(
    Query query,
    Set<String>? groups,
    List<Set<String>> tiers,
    int limit,
    DiskCursor? after,
  ) {
    if (after != null && after._state != _state) {
      throw StateError(
        'The collection changed since this cursor was made; '
        'search again from the first page',
      );
    }
    if (query.isEmpty || _docCount == 0) return DiskSearchResult._empty;
    final plan = _Plan(query);
    // Document frequency over the whole collection, so a group filter does
    // not change scores.
    final df = <String, int>{};
    final candidates = <_Candidate>[];
    for (final (group, file) in _manifest.entries) {
      final segment = _reader(file);
      final ranges = [
        for (final key in plan.keys)
          segment.lookup(key.bytes, prefix: key.prefix),
      ];
      final terms = <int>{
        for (final (lo, hi) in ranges)
          for (var t = lo; t < hi; t++) t,
      };
      for (final t in terms) {
        df.update(
          segment.term(t),
          (n) => n + segment.df(t),
          ifAbsent: () => segment.df(t),
        );
      }
      if ((groups == null || groups.contains(group)) &&
          ranges.every((r) => r.$2 > r.$1)) {
        var tier = 0;
        while (tier < tiers.length && !tiers[tier].contains(group)) {
          tier++;
        }
        candidates.add(_Candidate(group, tier, segment, ranges, terms));
      }
    }
    final avgdl = _tokenCount / _docCount;
    final matches = <_Match>[];
    for (final candidate in candidates) {
      final segment = candidate.segment;
      final reader = candidate.open(plan);
      final idf = [
        for (final cursor in reader.cursors)
          _idf(df[segment.term(cursor.term)]!),
      ];
      for (final doc in reader.docs()) {
        if (reader.match(doc, collect: false) == null) continue;
        final dl = segment.tokens(doc);
        var score = 0.0;
        for (final (i, cursor) in reader.cursors.indexed) {
          final tf = cursor.occurrences;
          if (tf == 0) continue;
          score +=
              idf[i] * tf * (_k1 + 1) / (tf + _k1 * (1 - _b + _b * dl / avgdl));
        }
        matches.add(_Match(candidate, doc, score));
      }
    }
    matches.sort(_order);
    var start = 0;
    if (after != null) {
      while (
          start < matches.length && _afterCursor(matches[start], after) <= 0) {
        start++;
      }
    }
    final end = math.min(start + limit, matches.length);
    final shown = matches.sublist(start, end);
    // Match ranges only for the hits on this page, reading each segment's
    // postings again in document order.
    final ranges = <_Match, Map<int, List<int>>>{};
    final bySegment = <_Candidate, List<_Match>>{};
    for (final m in shown) {
      (bySegment[m.candidate] ??= []).add(m);
    }
    bySegment.forEach((candidate, inSegment) {
      final reader = candidate.open(plan);
      for (final m in inSegment..sort((a, b) => a.doc - b.doc)) {
        ranges[m] = reader.match(m.doc, collect: true)!;
      }
    });
    final hits = [
      for (final m in shown)
        DiskHit._(
          m.candidate.group,
          m.candidate.segment.page(m.doc),
          m.candidate.tier,
          m.score,
          Map.unmodifiable({
            for (final MapEntry(key: field, value: pairs) in ranges[m]!.entries)
              m.candidate.segment.fields[field]: sortedRanges([
                for (var i = 0; i < pairs.length; i += 2)
                  (pairs[i], pairs[i] + pairs[i + 1]),
              ]),
          }),
        ),
    ];
    final counts = <String, int>{};
    for (final m in matches) {
      counts.update(m.candidate.group, (n) => n + 1, ifAbsent: () => 1);
    }
    return DiskSearchResult._(
      List.unmodifiable(hits),
      matches.length,
      Map.unmodifiable(counts),
      end < matches.length && hits.isNotEmpty
          ? DiskCursor._(
              hits.last.tier,
              hits.last.score,
              hits.last.group,
              hits.last.page,
              _state,
            )
          : null,
      _state,
    );
  }

  static const _k1 = 1.2;
  static const _b = 0.75;

  double _idf(int df) => math.log(1 + (_docCount - df + 0.5) / (df + 0.5));

  static int _order(_Match a, _Match b) {
    final byTier = a.candidate.tier - b.candidate.tier;
    if (byTier != 0) return byTier;
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    final byGroup = a.candidate.group.compareTo(b.candidate.group);
    if (byGroup != 0) return byGroup;
    return a.candidate.segment.page(a.doc) - b.candidate.segment.page(b.doc);
  }

  static int _afterCursor(_Match m, DiskCursor c) {
    final byTier = m.candidate.tier - c._tier;
    if (byTier != 0) return byTier;
    final byScore = c._score.compareTo(m.score);
    if (byScore != 0) return byScore;
    final byGroup = m.candidate.group.compareTo(c._group);
    if (byGroup != 0) return byGroup;
    return m.candidate.segment.page(m.doc) - c._page;
  }
}

// A segment file with the counts the collection's statistics need, so
// they are known without reading the file.
final class _File {
  _File(this.name, this.pages, this.tokens);

  final String name;
  final int pages;
  final int tokens;
}

typedef _Added = ({_File file, List<Uint8List> chunks});

final class _Group {
  _Group({required this.complete, required this.files, this.lost = const {}});

  final bool complete;

  // Batch number to segment file. A complete group has batch 0 only.
  final SplayTreeMap<int, _File> files;

  // Batches dropped as damaged and not put again.
  final Set<int> lost;
}

final class _Manifest {
  _Manifest(this.next, this.generation, this.groups);

  static final empty = _Manifest(0, 0, const {});

  // The next segment file number.
  final int next;

  // Counts commits, so a cursor can tell the state it was made in.
  final int generation;
  final Map<String, _Group> groups;

  // This manifest with the files named in [damaged] dropped, each recorded
  // as a lost batch of its group.
  _Manifest without(Set<String> damaged) {
    bool hit(_File file) => damaged.contains(file.name);
    if (!files.any(hit)) return this;
    return _Manifest(next, generation, {
      for (final MapEntry(key: id, value: group) in groups.entries)
        id: !group.files.values.any(hit)
            ? group
            : _Group(
                complete: false,
                files: SplayTreeMap.of({
                  for (final MapEntry(key: batch, value: file)
                      in group.files.entries)
                    if (!hit(file)) batch: file,
                }),
                lost: {
                  ...group.lost,
                  for (final MapEntry(key: batch, value: file)
                      in group.files.entries)
                    if (hit(file)) batch,
                },
              ),
    });
  }

  /// Every live file with its group.
  Iterable<(String, _File)> get entries => [
        for (final MapEntry(key: id, value: group) in groups.entries)
          for (final file in group.files.values) (id, file),
      ];

  Iterable<_File> get files => [for (final (_, file) in entries) file];

  Map<String, Object?> toJson(String analyzer) => {
        'format': segmentFormatVersion,
        'analyzer': analyzer,
        'next': next,
        'generation': generation,
        'groups': {
          for (final MapEntry(key: id, value: group) in groups.entries)
            id: {
              'complete': group.complete,
              'files': {
                for (final MapEntry(key: batch, value: file)
                    in group.files.entries)
                  '$batch': {
                    'name': file.name,
                    'pages': file.pages,
                    'tokens': file.tokens,
                  },
              },
              if (group.lost.isNotEmpty) 'lost': group.lost.toList()..sort(),
            },
        },
      };

  /// The manifest in [source], or null when it has another format or
  /// analyzer or holds a value a writer would not write.
  static _Manifest? parse(String source, String analyzer) {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      return null;
    }
    if (json
        case {
          'format': segmentFormatVersion,
          'analyzer': final String a,
          'next': final int next,
          'generation': final int generation,
          'groups': final Map<String, Object?> groups,
        } when a == analyzer && next >= 0 && generation >= 0) {
      final parsed = <String, _Group>{};
      for (final MapEntry(key: id, value: group) in groups.entries) {
        if (group
            case {
              'complete': final bool complete,
              'files': final Map<String, Object?> files,
            }) {
          final byBatch = SplayTreeMap<int, _File>();
          for (final MapEntry(key: batch, value: file) in files.entries) {
            final n = int.tryParse(batch);
            if (n == null || n < 0) return null;
            if (file
                case {
                  'name': final String name,
                  'pages': final int pages,
                  'tokens': final int tokens,
                }
                when _segmentName.hasMatch(name) && pages >= 0 && tokens >= 0) {
              byBatch[n] = _File(name, pages, tokens);
            } else {
              return null;
            }
          }
          final lost = switch ((group as Map<String, Object?>)['lost']) {
            null => const <int>{},
            final List<Object?> batches
                when batches.every((b) => b is int && b >= 0) =>
              batches.cast<int>().toSet(),
            _ => null,
          };
          if (lost == null) return null;
          parsed[id] = _Group(complete: complete, files: byBatch, lost: lost);
        } else {
          return null;
        }
      }
      return _Manifest(next, generation, parsed);
    }
    return null;
  }

  static final _segmentName = RegExp(r'^\d+\.seg$');
}

final class _Key {
  _Key(String term, {required this.prefix})
      : bytes = Uint8List.fromList(utf8.encode(term));

  final Uint8List bytes;
  final bool prefix;
}

// The query as lookups (one key per clause word) and clauses that point at
// them with each word's distance from the clause's first word.
final class _Plan {
  _Plan(Query query) {
    for (final clause in query.clauses) {
      final first = clause.tokens.first.position;
      final last = clause.tokens.length - 1;
      final keys = <int>[];
      final offsets = <int>[];
      for (final (i, token) in clause.tokens.indexed) {
        keys.add(this.keys.length);
        offsets.add(token.position - first);
        this.keys.add(_Key(token.term, prefix: clause.prefix && i == last));
      }
      clauses.add((keys: keys, offsets: offsets));
    }
  }

  final keys = <_Key>[];
  final clauses = <({List<int> keys, List<int> offsets})>[];
}

final class _Candidate {
  _Candidate(this.group, this.tier, this.segment, this.ranges, this.terms);

  final String group;
  final int tier;
  final SegmentReader segment;

  // Per plan key, the term indexes it matches in this segment.
  final List<(int, int)> ranges;
  final Set<int> terms;

  _SegmentMatcher open(_Plan plan) {
    final file = File(segment.path).openSync();
    try {
      final cursors = {
        for (final t in terms) t: _TermCursor(t, segment.postings(file, t)),
      };
      return _SegmentMatcher(plan, [
        for (final (lo, hi) in ranges)
          [for (var t = lo; t < hi; t++) cursors[t]!],
      ]);
    } finally {
      file.closeSync();
    }
  }
}

// One term's postings with the entries of the current document.
final class _TermCursor {
  _TermCursor(this.term, this.postings);

  final int term;
  final Postings postings;

  // The current document's entries are [at, end).
  int at = 0;
  int end = 0;

  void seek(int doc) {
    final docs = postings.docs;
    while (at < docs.length && docs[at] < doc) {
      at++;
    }
    end = at;
    while (end < docs.length && docs[end] == doc) {
      end++;
    }
  }

  // Occurrences in the current document, over all fields.
  int get occurrences =>
      postings.occurrenceStart[end] - postings.occurrenceStart[at];
}

// Matches the plan against one segment's documents in ascending order.
final class _SegmentMatcher {
  _SegmentMatcher(this.plan, this.keys)
      : cursors = {for (final key in keys) ...key}.toList();

  final _Plan plan;

  // Per plan key, the cursors of its terms.
  final List<List<_TermCursor>> keys;
  final List<_TermCursor> cursors;

  /// The documents that hold every key, ascending.
  List<int> docs() {
    List<int>? docs;
    for (final key in keys) {
      final withKey = <int>{
        for (final cursor in key) ...cursor.postings.docs,
      }.toList()
        ..sort();
      docs = docs == null ? withKey : _intersect(docs, withKey);
    }
    return docs!;
  }

  static List<int> _intersect(List<int> a, List<int> b) {
    final out = <int>[];
    var i = 0;
    var j = 0;
    while (i < a.length && j < b.length) {
      if (a[i] < b[j]) {
        i++;
      } else if (a[i] > b[j]) {
        j++;
      } else {
        out.add(a[i]);
        i++;
        j++;
      }
    }
    return out;
  }

  /// Moves to [doc], which must not be below the last document asked for.
  /// Returns the matched (start, length) pairs by field, or null when no
  /// field satisfies every clause. Without [collect], returns an empty map
  /// at the first field that does.
  Map<int, List<int>>? match(int doc, {required bool collect}) {
    for (final cursor in cursors) {
      cursor.seek(doc);
    }
    Map<int, List<int>>? matched;
    final fields = <int>{
      for (final cursor in keys.first)
        for (var e = cursor.at; e < cursor.end; e++) cursor.postings.fields[e],
    };
    for (final field in fields) {
      final pairs = collect ? <int>[] : null;
      final ok = plan.clauses.every((c) => _clause(c, field, pairs));
      if (!ok) continue;
      if (pairs == null) return const {};
      (matched ??= {})[field] = pairs;
    }
    return matched;
  }

  // Whether [clause] matches in [field], adding the matched pairs to
  // [pairs] when given.
  bool _clause(
    ({List<int> keys, List<int> offsets}) clause,
    int field,
    List<int>? pairs,
  ) {
    var any = false;
    for (final cursor in keys[clause.keys.first]) {
      final p = cursor.postings;
      for (var e = cursor.at; e < cursor.end; e++) {
        if (p.fields[e] != field) continue;
        for (var o = p.occurrenceStart[e]; o < p.occurrenceStart[e + 1]; o++) {
          final start = p.positions[o];
          var all = true;
          for (var i = 1; i < clause.keys.length && all; i++) {
            all = _at(keys[clause.keys[i]], field, start + clause.offsets[i]);
          }
          if (!all) continue;
          if (pairs == null) return true;
          any = true;
          for (var i = 0; i < clause.keys.length; i++) {
            _at(
              keys[clause.keys[i]],
              field,
              start + clause.offsets[i],
              pairs,
            );
          }
        }
      }
    }
    return any;
  }

  // Whether a term of [key] sits at word [position] of [field] in the
  // current document, adding each such occurrence to [pairs] when given.
  static bool _at(
    List<_TermCursor> key,
    int field,
    int position, [
    List<int>? pairs,
  ]) {
    var found = false;
    for (final cursor in key) {
      final p = cursor.postings;
      for (var e = cursor.at; e < cursor.end; e++) {
        if (p.fields[e] != field) continue;
        final o = _find(
          p.positions,
          p.occurrenceStart[e],
          p.occurrenceStart[e + 1],
          position,
        );
        if (o < 0) continue;
        if (pairs == null) return true;
        found = true;
        pairs.addAll([p.starts[o], p.lengths[o]]);
      }
    }
    return found;
  }

  // Index of [value] in the ascending [list] range [lo, hi), or -1.
  static int _find(Int32List list, int lo, int hi, int value) {
    var low = lo;
    var high = hi;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (list[mid] < value) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low < hi && list[low] == value ? low : -1;
  }
}

final class _Match {
  _Match(this.candidate, this.doc, this.score);

  final _Candidate candidate;
  final int doc;
  final double score;
}
