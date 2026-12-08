import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:searchlight/src/disk/segment.dart';
import 'package:searchlight/src/persistence/format.dart';
import 'package:searchlight/src/search/query.dart';
import 'package:searchlight/src/text/tokenizer.dart';

/// One page to index: its page number and its text by field, such as
/// `text` and `alt`.
@immutable
final class DiskPage {
  /// Creates a page.
  const DiskPage(this.number, this.fields);

  /// The page number. Unique within its group.
  final int number;

  /// The page's text by field name.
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
  /// or [DiskCollection.finishGroup].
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
  const DiskHit._(this.group, this.page, this.score, this.matches);

  /// The group the page belongs to.
  final String group;

  /// The page number.
  final int page;

  /// BM25 relevance over the whole collection. Higher is better.
  final double score;

  /// The matched words by field name, as UTF-16 ranges into the text that
  /// was indexed for that field. Sorted by start, without duplicates. Only
  /// fields that satisfy the whole query appear.
  final Map<String, List<({int start, int end})>> matches;

  @override
  String toString() => 'DiskHit($group, $page, $score, $matches)';
}

/// Where a [DiskSearchResult] page ended. Pass it to
/// [DiskCollection.search] as `after` for the next page.
@immutable
final class DiskCursor {
  const DiskCursor._(this._score, this._group, this._page);

  final double _score;
  final String _group;
  final int _page;
}

/// One page of search results.
@immutable
final class DiskSearchResult {
  const DiskSearchResult._(
    this.hits,
    this.total,
    this.countsByGroup,
    this.next,
  );

  static const _empty = DiskSearchResult._([], 0, {}, null);

  /// The hits on this page, best first: by score, then group, then page.
  final List<DiskHit> hits;

  /// The number of matching pages over every result page.
  final int total;

  /// The number of matching pages in each group, over every result page.
  final Map<String, int> countsByGroup;

  /// The cursor for the next page, or null on the last page.
  final DiskCursor? next;
}

/// The file writes a [DiskCollection] makes. Tests substitute an
/// implementation that fails at a chosen step.
abstract interface class DiskFiles {
  /// Writes [bytes] to [path] and flushes them to disk.
  void write(String path, Uint8List bytes);

  /// Renames [from] to [to], replacing [to].
  void rename(String from, String to);

  /// Deletes [path].
  void delete(String path);
}

/// [DiskFiles] on the real file system.
const DiskFiles realDiskFiles = _RealFiles();

final class _RealFiles implements DiskFiles {
  const _RealFiles();

  @override
  void write(String path, Uint8List bytes) =>
      File(path).writeAsBytesSync(bytes, flush: true);

  @override
  void rename(String from, String to) => File(from).renameSync(to);

  @override
  void delete(String path) => File(path).deleteSync();
}

/// Opens a collection that writes through [files].
DiskCollection openDiskCollection(
  String directory, {
  Tokenizer? tokenizer,
  DiskFiles files = realDiskFiles,
}) =>
    DiskCollection._(
      directory,
      tokenizer ?? Tokenizer(stemming: true, useDefaultStopWords: true),
      files,
    )..refresh();

/// Page text indexed on disk, in groups (for example, one group per book)
/// that are each replaced or removed whole.
///
/// Each group is one immutable segment file, or one file per batch while it
/// is added in batches. `manifest.json` names the live files. Every write
/// creates a new file under a new name and then replaces the manifest by
/// renaming a temporary file over it, so a crash at any point leaves the
/// last committed state readable.
///
/// Any number of collections, in any isolates, may read one directory.
/// Only one may write at a time. A reader sees other writers' changes after
/// [refresh].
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
  static DiskCollection open(String directory, {Tokenizer? tokenizer}) =>
      openDiskCollection(directory, tokenizer: tokenizer);

  /// The folder that holds `manifest.json` and `segments/`.
  final String directory;

  final Tokenizer _tokenizer;
  final DiskFiles _files;

  _Manifest _manifest = _Manifest.empty;
  var _segments = <String, SegmentReader>{};
  var _bySegment = <(String, SegmentReader)>[];
  var _docCount = 0;
  var _tokenCount = 0;
  var _needsRebuild = false;
  int? _next;

  String get _manifestPath => '$directory/manifest.json';
  String get _segmentDir => '$directory/segments';
  String get _analyzer => '$currentFormatVersion/${_tokenizer.language}/'
      '${_tokenizer.stemmingEnabled ? 'stem' : 'nostem'}';

  /// Whether the stored index was written in another format or with another
  /// analyzer. The collection then reads as empty; add every group again.
  /// The first write replaces the old files.
  bool get needsRebuild => _needsRebuild;

  /// Every group, by id.
  Map<String, DiskGroup> get groups => {
        for (final MapEntry(key: id, value: group) in _manifest.groups.entries)
          id: DiskGroup._(
            complete: group.complete,
            batches:
                group.complete ? const [] : List.unmodifiable(group.files.keys),
            pages: group.files.values
                .fold(0, (n, name) => n + _segments[name]!.docCount),
          ),
      };

  /// Rereads the manifest to see writes made by other collections.
  void refresh() {
    Directory(_segmentDir).createSync(recursive: true);
    // A writer may delete a file between our reading the manifest that
    // names it and opening it; the next manifest no longer names it.
    for (var attempt = 1;; attempt++) {
      try {
        _load();
        return;
      } on PathNotFoundException {
        if (attempt == 5) rethrow;
      } on SegmentFormatException {
        _set(_Manifest.empty, {}, needsRebuild: true);
        return;
      }
    }
  }

  void _load() {
    final file = File(_manifestPath);
    if (!file.existsSync()) {
      _set(_Manifest.empty, {}, needsRebuild: false);
      return;
    }
    final manifest = _Manifest.parse(file.readAsStringSync(), _analyzer);
    if (manifest == null) {
      _set(_Manifest.empty, {}, needsRebuild: true);
      return;
    }
    _set(
      manifest,
      {
        for (final group in manifest.groups.values)
          for (final name in group.files.values)
            name: _segments[name] ?? SegmentReader.open('$_segmentDir/$name'),
      },
      needsRebuild: false,
    );
  }

  void _set(
    _Manifest manifest,
    Map<String, SegmentReader> segments, {
    required bool needsRebuild,
  }) {
    _manifest = manifest;
    _segments = segments;
    _needsRebuild = needsRebuild;
    _bySegment = [
      for (final MapEntry(key: id, value: group) in manifest.groups.entries)
        for (final name in group.files.values) (id, segments[name]!),
    ];
    _docCount = 0;
    _tokenCount = 0;
    for (final (_, segment) in _bySegment) {
      _docCount += segment.docCount;
      _tokenCount += segment.totalTokens;
    }
  }

  /// Adds batch number [batch] of [group]'s pages, replacing any batch
  /// committed under the same number. The pages are searchable at once.
  ///
  /// Throws [StateError] when the group is complete, and [ArgumentError]
  /// when a page number repeats within the group.
  void putBatch(String group, int batch, List<DiskPage> pages) {
    RangeError.checkNotNegative(batch, 'batch');
    final current = _manifest.groups[group];
    if (current != null && current.complete) {
      throw StateError('Group $group is complete; remove or replace it first');
    }
    final taken = <int>{
      for (final MapEntry(key: b, value: name)
          in current?.files.entries ?? const <MapEntry<int, String>>[])
        if (b != batch)
          for (var doc = 0; doc < _segments[name]!.docCount; doc++)
            _segments[name]!.page(doc),
    };
    final bytes = _build(pages, taken);
    final name = _newName();
    _commit(
      {
        ..._manifest.groups,
        group: _Group(
          complete: false,
          files: SplayTreeMap.of({...?current?.files, batch: name}),
        ),
      },
      (name: name, bytes: bytes),
    );
  }

  /// Merges [group]'s batches into one segment and marks it complete. Does
  /// nothing when it is already complete.
  ///
  /// Throws [StateError] when the collection has no such group.
  void finishGroup(String group) {
    final current =
        _manifest.groups[group] ?? (throw StateError('No group $group'));
    if (current.complete) return;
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
    final builder = SegmentBuilder(_tokenizer);
    for (final name in current.files.values) {
      final segment = _segments[name]!;
      final file = File(segment.path).openSync();
      try {
        builder.addSegment(
          segment,
          segment.readAllPostings(file),
          segment.readAllStored(file),
        );
      } finally {
        file.closeSync();
      }
    }
    final name = _newName();
    _commit(
      {
        ..._manifest.groups,
        group: _Group(complete: true, files: SplayTreeMap.of({0: name})),
      },
      (name: name, bytes: builder.build()),
    );
  }

  /// Replaces everything in [group] with [pages], as one complete segment.
  ///
  /// Throws [ArgumentError] when a page number repeats.
  void replaceGroup(String group, List<DiskPage> pages) {
    final bytes = _build(pages, const {});
    final name = _newName();
    _commit(
      {
        ..._manifest.groups,
        group: _Group(complete: true, files: SplayTreeMap.of({0: name})),
      },
      (name: name, bytes: bytes),
    );
  }

  /// Removes [group] and its pages. Does nothing when it is absent.
  void removeGroup(String group) {
    if (!_manifest.groups.containsKey(group)) return;
    _commit({..._manifest.groups}..remove(group));
  }

  Uint8List _build(List<DiskPage> pages, Set<int> taken) {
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
    return builder.build();
  }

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

  void _commit(
    Map<String, _Group> groups, [
    ({String name, Uint8List bytes})? added,
  ]) {
    if (added != null) {
      final path = '$_segmentDir/${added.name}';
      _files
        ..write('$path.tmp', added.bytes)
        ..rename('$path.tmp', path);
    }
    final manifest = _Manifest(_next ?? _manifest.next, groups);
    _files
      ..write(
        '$_manifestPath.tmp',
        utf8.encode(jsonEncode(manifest.toJson(_analyzer))),
      )
      ..rename('$_manifestPath.tmp', _manifestPath);
    _set(
      manifest,
      {
        for (final group in groups.values)
          for (final name in group.files.values)
            name: name == added?.name
                ? SegmentReader.fromBytes('$_segmentDir/$name', added!.bytes)
                : _segments[name]!,
      },
      needsRebuild: false,
    );
    _sweep();
  }

  // Deletes files the manifest no longer names, including leftovers of a
  // write that crashed before its manifest was replaced.
  void _sweep() {
    for (final entity in Directory(_segmentDir).listSync()) {
      if (_segments.containsKey(entity.uri.pathSegments.last)) continue;
      try {
        _files.delete(entity.path);
      } on FileSystemException {
        // Windows refuses to delete a file a reader has open; a later
        // write retries.
      }
    }
  }

  /// The stored text of [page] in [group] by field name, or null when the
  /// collection does not hold that page.
  Map<String, String>? pageText(String group, int page) =>
      _whileFilesMove(() => _pageText(group, page));

  Map<String, String>? _pageText(String group, int page) {
    final files = _manifest.groups[group]?.files.values ?? const <String>[];
    for (final name in files) {
      final segment = _segments[name]!;
      for (var doc = 0; doc < segment.docCount; doc++) {
        if (segment.page(doc) != page) continue;
        final file = File(segment.path).openSync();
        try {
          return segment.readStored(file, doc);
        } finally {
          file.closeSync();
        }
      }
    }
    return null;
  }

  /// The pages that match [query], ranked by BM25 over the whole
  /// collection.
  ///
  /// [groups] limits the hits to those groups without changing scores.
  /// [limit] caps the hits on this page; pass the previous result's
  /// [DiskSearchResult.next] as [after] for the following page.
  DiskSearchResult search(
    Query query, {
    Set<String>? groups,
    int limit = 50,
    DiskCursor? after,
  }) {
    RangeError.checkNotNegative(limit, 'limit');
    return _whileFilesMove(() => _search(query, groups, limit, after));
  }

  // A writer deletes the files its new manifest drops. A reader that still
  // holds the older manifest rereads it and tries again.
  T _whileFilesMove<T>(T Function() read) {
    for (var attempt = 1;; attempt++) {
      try {
        return read();
      } on PathNotFoundException {
        if (attempt == 10) rethrow;
        refresh();
      }
    }
  }

  DiskSearchResult _search(
    Query query,
    Set<String>? groups,
    int limit,
    DiskCursor? after,
  ) {
    if (query.isEmpty || _docCount == 0) return DiskSearchResult._empty;
    final plan = _Plan(query);
    // Document frequency over the whole collection, so a group filter does
    // not change scores.
    final df = <String, int>{};
    final candidates = <_Candidate>[];
    for (final (group, segment) in _bySegment) {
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
        candidates.add(_Candidate(group, segment, ranges, terms));
      }
    }
    final avgdl = _tokenCount / _docCount;
    final matches = <_Match>[];
    for (final candidate in candidates) {
      final postings = candidate.read();
      final segment = candidate.segment;
      final idf = {
        for (final t in candidate.terms) t: _idf(df[segment.term(t)]!),
      };
      for (final doc in candidate.docs(postings)) {
        if (plan.match(candidate, postings, doc, collect: false) == null) {
          continue;
        }
        final dl = segment.tokens(doc);
        var score = 0.0;
        for (final t in candidate.terms) {
          final occurrences = postings[t]![doc];
          if (occurrences == null) continue;
          final tf = occurrences.length ~/ 4;
          score += idf[t]! *
              tf *
              (_k1 + 1) /
              (tf + _k1 * (1 - _b + _b * dl / avgdl));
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
    final postingsFor = <_Candidate, Map<int, Map<int, List<int>>>>{};
    final hits = [
      for (final m in matches.sublist(start, end))
        DiskHit._(
          m.candidate.group,
          m.candidate.segment.page(m.doc),
          m.score,
          _ranges(
            m.candidate,
            plan.match(
              m.candidate,
              postingsFor[m.candidate] ??= m.candidate.read(),
              m.doc,
              collect: true,
            )!,
          ),
        ),
    ];
    final counts = <String, int>{};
    for (final m in matches) {
      counts.update(m.candidate.group, (n) => n + 1, ifAbsent: () => 1);
    }
    return DiskSearchResult._(
      hits,
      matches.length,
      counts,
      end < matches.length
          ? DiskCursor._(hits.last.score, hits.last.group, hits.last.page)
          : null,
    );
  }

  static const _k1 = 1.2;
  static const _b = 0.75;

  double _idf(int df) => math.log(1 + (_docCount - df + 0.5) / (df + 0.5));

  static int _order(_Match a, _Match b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    final byGroup = a.candidate.group.compareTo(b.candidate.group);
    if (byGroup != 0) return byGroup;
    return a.candidate.segment.page(a.doc) - b.candidate.segment.page(b.doc);
  }

  static int _afterCursor(_Match m, DiskCursor c) {
    final byScore = c._score.compareTo(m.score);
    if (byScore != 0) return byScore;
    final byGroup = m.candidate.group.compareTo(c._group);
    if (byGroup != 0) return byGroup;
    return m.candidate.segment.page(m.doc) - c._page;
  }

  static Map<String, List<({int start, int end})>> _ranges(
    _Candidate candidate,
    Map<int, List<int>> byField,
  ) =>
      {
        for (final MapEntry(key: field, value: pairs) in byField.entries)
          candidate.segment.fields[field]: _sortedRanges(pairs),
      };

  static List<({int start, int end})> _sortedRanges(List<int> pairs) {
    final starts = SplayTreeMap<int, int>();
    for (var i = 0; i < pairs.length; i += 2) {
      final end = pairs[i] + pairs[i + 1];
      starts.update(pairs[i], (e) => math.max(e, end), ifAbsent: () => end);
    }
    return [
      for (final MapEntry(key: start, value: end) in starts.entries)
        (start: start, end: end),
    ];
  }
}

final class _Group {
  _Group({required this.complete, required this.files});

  final bool complete;

  // Batch number to segment file name. A complete group has batch 0 only.
  final SplayTreeMap<int, String> files;
}

final class _Manifest {
  _Manifest(this.next, this.groups);

  static final empty = _Manifest(0, const {});

  // The next segment file number.
  final int next;
  final Map<String, _Group> groups;

  Map<String, Object?> toJson(String analyzer) => {
        'format': segmentFormatVersion,
        'analyzer': analyzer,
        'next': next,
        'groups': {
          for (final MapEntry(key: id, value: group) in groups.entries)
            id: {
              'complete': group.complete,
              'files': {
                for (final MapEntry(key: batch, value: name)
                    in group.files.entries)
                  '$batch': name,
              },
            },
        },
      };

  /// The manifest in [source], or null when it has another format or
  /// analyzer.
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
          'groups': final Map<String, Object?> groups,
        } when a == analyzer) {
      final parsed = <String, _Group>{};
      for (final MapEntry(key: id, value: group) in groups.entries) {
        if (group
            case {
              'complete': final bool complete,
              'files': final Map<String, Object?> files,
            }) {
          final byBatch = SplayTreeMap<int, String>();
          for (final MapEntry(key: batch, value: name) in files.entries) {
            final n = int.tryParse(batch);
            if (n == null || name is! String) return null;
            byBatch[n] = name;
          }
          parsed[id] = _Group(complete: complete, files: byBatch);
        } else {
          return null;
        }
      }
      return _Manifest(next, parsed);
    }
    return null;
  }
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

  /// Matched (start, length) pairs by field when [doc] matches, or null.
  /// Without [collect], returns an empty map at the first matching field.
  Map<int, List<int>>? match(
    _Candidate candidate,
    Map<int, Map<int, List<int>>> postings,
    int doc, {
    required bool collect,
  }) {
    // Per key: field -> word position -> (start, length) pairs.
    final positions = [
      for (final (lo, hi) in candidate.ranges)
        _positions(postings, doc, lo, hi),
    ];
    Map<int, List<int>>? matched;
    for (final field in positions.first.keys) {
      final pairs = <int>[];
      final ok = clauses.every((clause) {
        final first = positions[clause.keys.first][field];
        if (first == null) return false;
        var any = false;
        for (final p in first.keys) {
          var all = true;
          for (var i = 1; i < clause.keys.length && all; i++) {
            all = positions[clause.keys[i]][field]
                    ?.containsKey(p + clause.offsets[i]) ??
                false;
          }
          if (!all) continue;
          any = true;
          if (!collect) break;
          for (var i = 0; i < clause.keys.length; i++) {
            pairs.addAll(
              positions[clause.keys[i]][field]![p + clause.offsets[i]]!,
            );
          }
        }
        return any;
      });
      if (!ok) continue;
      if (!collect) return const {};
      (matched ??= {})[field] = pairs;
    }
    return matched;
  }

  static Map<int, Map<int, List<int>>> _positions(
    Map<int, Map<int, List<int>>> postings,
    int doc,
    int lo,
    int hi,
  ) {
    final byField = <int, Map<int, List<int>>>{};
    for (var t = lo; t < hi; t++) {
      final quads = postings[t]![doc];
      if (quads == null) continue;
      for (var i = 0; i < quads.length; i += 4) {
        ((byField[quads[i]] ??= {})[quads[i + 1]] ??= [])
            .addAll([quads[i + 2], quads[i + 3]]);
      }
    }
    return byField;
  }
}

final class _Candidate {
  _Candidate(this.group, this.segment, this.ranges, this.terms);

  final String group;
  final SegmentReader segment;
  final List<(int, int)> ranges;
  final Set<int> terms;

  /// Term -> document -> flat (field, position, start, length) quads.
  Map<int, Map<int, List<int>>> read() {
    final file = File(segment.path).openSync();
    try {
      return {
        for (final t in terms) t: _decode(segment.readPostings(file, t)),
      };
    } finally {
      file.closeSync();
    }
  }

  static Map<int, List<int>> _decode(Uint8List bytes) {
    final byDoc = <int, List<int>>{};
    forEachPosting(bytes, (doc, field, occurrences) {
      final quads = byDoc[doc] ??= [];
      for (var i = 0; i < occurrences.length; i += 3) {
        quads.addAll(
          [field, occurrences[i], occurrences[i + 1], occurrences[i + 2]],
        );
      }
    });
    return byDoc;
  }

  /// The documents that hold every key.
  Iterable<int> docs(Map<int, Map<int, List<int>>> postings) {
    Set<int>? docs;
    for (final (lo, hi) in ranges) {
      final withKey = <int>{
        for (var t = lo; t < hi; t++) ...postings[t]!.keys,
      };
      docs = docs == null ? withKey : docs.intersection(withKey);
    }
    return docs!;
  }
}

final class _Match {
  _Match(this.candidate, this.doc, this.score);

  final _Candidate candidate;
  final int doc;
  final double score;
}
