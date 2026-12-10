import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:searchlight/src/core/database.dart';
import 'package:searchlight/src/core/document.dart';
import 'package:searchlight/src/core/schema.dart';
import 'package:searchlight/src/disk/disk_collection.dart';
import 'package:searchlight/src/search/filters.dart';
import 'package:searchlight/src/search/query.dart';
import 'package:searchlight/src/vectors/vector_collection.dart';

/// One source of hits for a [SearchIndex].
///
/// Each retriever ranks its own hits; [SearchIndex] merges the retrievers.
sealed class Retriever {
  const Retriever._();

  /// The records in [db].
  ///
  /// [group], [kind] and [page] name the top-level fields that hold a
  /// record's group (for example its book), kind and page number. [group]
  /// and [kind] must be declared as top-level [SchemaType.enumType] fields
  /// so a search can filter on them; [ArgumentError] is thrown otherwise.
  /// Without a [group] a group filter finds no record, and likewise for
  /// [kind].
  ///
  /// A search throws [StateError] while [db] has pinning rules, which would
  /// place pinned records outside the filters.
  factory Retriever.records(
    Searchlight db, {
    String? group,
    String? kind,
    String? page,
  }) = _Records;

  /// The pages in [pages]: a hit's group is its [DiskCollection] group.
  /// Every hit has kind [kind] and the id `<kind>:<group>:<page>`.
  const factory Retriever.pages(DiskCollection pages, {String kind}) = _Pages;

  /// The pages in [vectors], ranked by closeness to the query vector passed
  /// to [SearchIndex.search]; it finds nothing without one. A hit's group is
  /// its [VectorCollection] group, its kind [kind], and its id
  /// `<kind>:<group>:<page>`, so it meets the same page from
  /// [Retriever.pages] with the same kind.
  const factory Retriever.vectors(VectorCollection vectors, {String kind}) =
      _Vectors;

  _Fetched _fetch(Query query, _Scope scope, Object? position, int limit);
}

/// A result of [SearchIndex.search].
@immutable
final class SearchIndexHit {
  const SearchIndexHit._({
    required this.id,
    required this.kind,
    required this.group,
    required this.page,
    required this.score,
    required this.matches,
    required this.document,
    this.vectorOnly = false,
  });

  /// The record's id, or `<kind>:<group>:<page>` for a page.
  final String id;

  /// The record's kind, or null when it has none.
  final String? kind;

  /// The group the hit belongs to, or null when it belongs to none.
  final String? group;

  /// The page number, or null when the hit has none.
  final int? page;

  /// The relevance of the hit. What it measures depends on where the hit
  /// came from, so compare scores only within one of these:
  ///
  /// - In a search without a vector, and on the hits after the merged
  ///   window in a search with one, the score its retriever gave it. Scores
  ///   from different retrievers are not comparable.
  /// - In a search with a vector, on hits from the merged first window, the
  ///   merged reciprocal rank score from [HybridMerge], a small number such
  ///   as 0.03 whatever the retriever.
  ///
  /// So in a search with a vector, the score jumps in scale where the window
  /// ends, and need not fall from one hit to the next there.
  final double score;

  /// The matched words by field, as UTF-16 ranges into that field's text.
  /// Sorted by start, non-overlapping.
  final Map<String, List<({int start, int end})>> matches;

  /// The record, for a hit from [Retriever.records]; null for a page.
  final Document? document;

  /// Whether only [Retriever.vectors] found the hit: text search did not
  /// rank it in the merged window. Its [matches] then mark the query's
  /// words wherever they occur in the page's stored text, if any.
  final bool vectorOnly;

  @override
  String toString() => 'SearchIndexHit($id, $score)';
}

/// Where a [SearchIndexResult] page ended. Pass it to [SearchIndex.search]
/// as `after`, with the same query and filters, for the next page.
@immutable
final class SearchIndexCursor {
  const SearchIndexCursor._(this._positions, [this._hybrid]);

  final List<Object?> _positions;

  // Where a search with a vector stopped; null for a text-only search.
  final _HybridPosition? _hybrid;
}

/// One page of [SearchIndex.search] results.
@immutable
final class SearchIndexResult {
  const SearchIndexResult._(
    this.hits,
    this.total,
    this.countsByGroup,
    this.countsByKind,
    this.next, [
    this.vectorOnlyByGroup = const {},
  ]);

  /// The hits on this page, by rank. Unmodifiable.
  final List<SearchIndexHit> hits;

  /// The number of hits over every page: the text hits plus the
  /// vector-only hits.
  ///
  /// When text search finds more than the merged window holds, a page only
  /// vectors put in the window can also be a text hit further down. It is
  /// shown once but counted in both, so [total] can exceed the hits shown
  /// by up to [HybridMerge.vectorLimit].
  final int total;

  /// The number of text hits in each group over every page. Hits without a
  /// group are not counted. Unmodifiable.
  final Map<String, int> countsByGroup;

  /// The number of text hits of each kind over every page. Hits without a
  /// kind are not counted. Unmodifiable.
  final Map<String, int> countsByKind;

  /// The number of vector-only hits in each group; empty without a vector.
  /// Unmodifiable.
  final Map<String, int> vectorOnlyByGroup;

  /// The cursor for the next page, or null on the last page.
  final SearchIndexCursor? next;
}

/// How [SearchIndex.search] merges text hits with [Retriever.vectors] hits
/// when it is given a query vector.
///
/// The merge covers a first window: the top 200 text hits and the top
/// [vectorLimit] vector hits. Vector hits under the floor ([minMargin]) are
/// dropped first, and the rest are ranked 1, 2, 3 and so on among
/// themselves, so a dropped hit does not leave a gap in the ranks. Each
/// page in the window scores
/// `1 / (k + text rank) + vectorWeight / (k + vector rank)`, counting a
/// page both found once. When [Retriever.pages] found at least 5 pages, the
/// top [protectTop] text hits stay above every page only vectors found;
/// records do not count toward the 5. After the window, text hits continue
/// in their own order with their retrievers' scores, skipping pages already
/// shown; see [SearchIndexHit.score].
@immutable
final class HybridMerge {
  /// Creates merge settings.
  const HybridMerge({
    this.k = 60,
    this.vectorWeight = 1.0,
    this.protectTop = 5,
    this.vectorLimit = 50,
    this.minMargin = double.negativeInfinity,
  });

  /// The reciprocal rank fusion constant. Positive.
  final int k;

  /// The weight of a vector rank against a text rank.
  final double vectorWeight;

  /// The number of top text hits that pages only vectors found cannot pass,
  /// when [Retriever.pages] found at least 5 pages.
  final int protectTop;

  /// The number of vector hits merged.
  final int vectorLimit;

  /// The floor: how far a vector hit's score must beat the median score of
  /// the query's top [vectorLimit] vector hits to be merged. The median is
  /// taken before the floor drops anything, and the hits that remain are
  /// ranked again from 1. The default keeps them all.
  final double minMargin;
}

/// One search over several retrievers.
///
/// Each retriever's hits keep its own order, and the retrievers interleave
/// by rank: the first hit of each, then the second of each, in the order of
/// [retrievers]. A search with a query vector merges in the hits of a
/// [Retriever.vectors]; see [HybridMerge].
final class SearchIndex {
  /// Searches [retrievers], which may hold at most one [Retriever.vectors].
  SearchIndex(List<Retriever> retrievers)
    : retrievers = List.unmodifiable(retrievers) {
    if (retrievers.whereType<_Vectors>().length > 1) {
      throw ArgumentError.value(
        retrievers,
        'retrievers',
        'holds more than one Retriever.vectors',
      );
    }
  }

  /// The sources searched, in the order their equal-rank hits appear.
  final List<Retriever> retrievers;

  /// The number of text hits a search with a vector merges.
  static const _textWindow = 200;

  /// The hits for [query].
  ///
  /// [groups] and [kinds], when given, keep only hits in those groups and
  /// of those kinds; counts cover only the hits they keep. [limit] caps the
  /// hits on this page; pass the previous result's [SearchIndexResult.next]
  /// as [after] for the following page.
  ///
  /// With [vector], the query's embedding, hits of a [Retriever.vectors]
  /// are merged with the text hits as [merge] says. Without it the search
  /// is text only, and a [Retriever.vectors] finds nothing.
  ///
  /// Blocks on file I/O when a retriever reads from disk. Throws
  /// [StateError] when [after] holds a position in a records database or
  /// [DiskCollection] whose documents have since changed; a retriever none
  /// of whose hits were shown yet starts again from the new state. With a
  /// vector, it throws [StateError] when any store has changed since [after]
  /// was made, while the merged window is being paged, and when the
  /// [VectorCollection] has changed at all.
  SearchIndexResult search(
    Query query, {
    Float32List? vector,
    HybridMerge merge = const HybridMerge(),
    Set<String>? groups,
    Set<String>? kinds,
    int limit = 50,
    SearchIndexCursor? after,
  }) {
    RangeError.checkNotNegative(limit, 'limit');
    final positions = after?._positions;
    if (positions != null && positions.length != retrievers.length) {
      throw ArgumentError.value(after, 'after', 'came from another index');
    }
    if (after != null && (after._hybrid == null) != (vector == null)) {
      throw ArgumentError.value(
        after,
        'after',
        vector == null
            ? 'came from a search with a vector'
            : 'came from a search without a vector',
      );
    }
    final scope = (groups: groups, kinds: kinds);
    if (vector != null) {
      return _hybrid(query, vector, merge, scope, limit, after?._hybrid);
    }
    final fetched = [
      for (final (i, retriever) in retrievers.indexed)
        retriever._fetch(query, scope, positions?[i], limit),
    ];
    final (:hits, :taken) = _interleave(fetched, limit);
    final countsByGroup = <String, int>{};
    final countsByKind = <String, int>{};
    var total = 0;
    var more = false;
    for (final (i, f) in fetched.indexed) {
      total += f.total;
      more = more || f.more || taken[i] < f.hits.length;
      _addCounts(countsByGroup, f.countsByGroup);
      _addCounts(countsByKind, f.countsByKind);
    }
    return SearchIndexResult._(
      List.unmodifiable(hits),
      total,
      Map.unmodifiable(countsByGroup),
      Map.unmodifiable(countsByKind),
      more && limit > 0
          ? SearchIndexCursor._(
              List.unmodifiable([
                for (final (i, f) in fetched.indexed) f.positionAfter(taken[i]),
              ]),
            )
          : null,
    );
  }

  SearchIndexResult _hybrid(
    Query query,
    Float32List vector,
    HybridMerge merge,
    _Scope scope,
    int limit,
    _HybridPosition? at,
  ) {
    if (merge.k <= 0) throw ArgumentError.value(merge.k, 'merge.k');
    RangeError.checkNotNegative(merge.vectorLimit, 'merge.vectorLimit');
    RangeError.checkNotNegative(merge.protectTop, 'merge.protectTop');
    final vectors = retrievers.whereType<_Vectors>().firstOrNull;
    final generation = vectors?.vectors.generation ?? 0;
    if (at != null && at.generation != generation) {
      throw StateError(
        'The vectors changed since this cursor was made; '
        'search again from the first page',
      );
    }

    // The window is merged again on every page that shows part of it, after
    // checking that no text store changed since the cursor was made.
    _Window? window;
    if (at == null || at.shown < at.window) {
      if (at != null) {
        for (final (i, retriever) in retrievers.indexed) {
          retriever._fetch(query, scope, at.afterWindow[i], 0);
        }
      }
      window = _window(query, vector, merge, scope, vectors);
    }
    final windowLength = window?.ids.length ?? at!.window;
    final afterWindow = window?.afterWindow ?? at!.afterWindow;
    final skip = window?.skip ?? at!.skip;
    final counts = window?.counts ?? at!.counts;

    final start = at?.shown ?? 0;
    final end = math.min(start + limit, windowLength);
    final hits = <SearchIndexHit>[
      if (window != null)
        for (final id in window.ids.sublist(start, end)) window.hit(query, id),
    ];

    // After the window, text continues in its own order.
    var afterText = at?.afterText ?? afterWindow;
    final bool more;
    if (limit == 0) {
      more = false;
    } else if (end < windowLength) {
      more = true;
    } else {
      // One hit past the page is read, so text whose remaining hits are all
      // in [skip] ends the results on this page instead of an empty one.
      // Each retriever holds an id at most once, so a retriever with hits
      // past its fetch returned at least want + 1 that are not skipped.
      final want = limit - hits.length;
      final fetched = [
        for (final (i, retriever) in retrievers.indexed)
          retriever._fetch(query, scope, afterText[i], want + 1 + skip.length),
      ];
      final (hits: rest, :taken) = _interleave(fetched, want, skip: skip);
      hits.addAll(rest);
      afterText = [
        for (final (i, f) in fetched.indexed) f.positionAfter(taken[i]),
      ];
      more = _interleave(fetched, want + 1, skip: skip).hits.length > want;
    }

    return SearchIndexResult._(
      List.unmodifiable(hits),
      counts.total,
      counts.byGroup,
      counts.byKind,
      more
          ? SearchIndexCursor._(List.filled(retrievers.length, null), (
              generation: generation,
              shown: end,
              window: windowLength,
              afterWindow: afterWindow,
              afterText: List.unmodifiable(afterText),
              skip: skip,
              counts: counts,
            ))
          : null,
      counts.vectorOnlyByGroup,
    );
  }

  _Window _window(
    Query query,
    Float32List vector,
    HybridMerge merge,
    _Scope scope,
    _Vectors? vectors,
  ) {
    final fetched = [
      for (final retriever in retrievers)
        retriever._fetch(query, scope, null, _textWindow),
    ];
    final (hits: text, :taken) = _interleave(fetched, _textWindow);
    final byGroup = <String, int>{};
    final byKind = <String, int>{};
    var textTotal = 0;
    var pageTotal = 0;
    for (final (i, f) in fetched.indexed) {
      textTotal += f.total;
      if (retrievers[i] is _Pages) pageTotal += f.total;
      _addCounts(byGroup, f.countsByGroup);
      _addCounts(byKind, f.countsByKind);
    }

    final near = vectors?._near(vector, scope, merge.vectorLimit) ?? const [];
    final median = _median([for (final h in near) h.score]);
    final textRank = {for (final (r, h) in text.indexed) h.id: r};
    final vectorRank = <String, int>{};
    final vectorOnly = <String, VectorHit>{};
    for (final h in near) {
      if (h.score - median < merge.minMargin) continue;
      final id = '${vectors!.kind}:${h.group}:${h.page}';
      vectorRank[id] = vectorRank.length;
      if (!textRank.containsKey(id)) vectorOnly[id] = h;
    }
    double part(int? rank, double weight) =>
        rank == null ? 0 : weight / (merge.k + rank + 1);
    final scores = {
      for (final id in [...textRank.keys, ...vectorOnly.keys])
        id: part(textRank[id], 1) + part(vectorRank[id], merge.vectorWeight),
    };
    const unranked = 1 << 30;
    var ids = scores.keys.toList()
      ..sort((a, b) {
        final byScore = scores[b]!.compareTo(scores[a]!);
        if (byScore != 0) return byScore;
        final byText = (textRank[a] ?? unranked) - (textRank[b] ?? unranked);
        if (byText != 0) return byText;
        return (vectorRank[a] ?? unranked) - (vectorRank[b] ?? unranked);
      });

    // The guard: no vector-only page above the protected text hits.
    if (pageTotal >= 5 && merge.protectTop > 0 && text.isNotEmpty) {
      final protect = {for (final h in text.take(merge.protectTop)) h.id};
      final head = ids.take(ids.lastIndexWhere(protect.contains) + 1);
      ids = [
        ...head.where((id) => !vectorOnly.containsKey(id)),
        ...head.where(vectorOnly.containsKey),
        ...ids.skip(head.length),
      ];
    }

    final vectorOnlyByGroup = <String, int>{};
    for (final h in vectorOnly.values) {
      vectorOnlyByGroup.update(h.group, (n) => n + 1, ifAbsent: () => 1);
    }
    return _Window(
      ids: ids,
      text: {for (final h in text) h.id: h},
      vectorOnly: vectorOnly,
      scores: scores,
      pages: [
        for (final r in retrievers)
          if (r is _Pages && r.kind == vectors?.kind) r.pages,
      ].firstOrNull,
      afterWindow: List.unmodifiable([
        for (final (i, f) in fetched.indexed) f.positionAfter(taken[i]),
      ]),
      skip: Set.unmodifiable(vectorOnly.keys),
      counts: (
        total: textTotal + vectorOnly.length,
        byGroup: Map.unmodifiable(byGroup),
        byKind: Map.unmodifiable(byKind),
        vectorOnlyByGroup: Map.unmodifiable(vectorOnlyByGroup),
      ),
    );
  }
}

double _median(List<double> values) {
  if (values.isEmpty) return 0;
  final sorted = [...values]..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

typedef _Counts = ({
  int total,
  Map<String, int> byGroup,
  Map<String, int> byKind,
  Map<String, int> vectorOnlyByGroup,
});

// Where a search with a vector stopped: [shown] of the [window] merged
// hits, the text positions after the window and after the last text hit
// shown past it, and the vector-only ids that text paging skips.
typedef _HybridPosition = ({
  int generation,
  int shown,
  int window,
  List<Object?> afterWindow,
  List<Object?> afterText,
  Set<String> skip,
  _Counts counts,
});

// The merged first window of a search with a vector.
final class _Window {
  _Window({
    required this.ids,
    required this.text,
    required this.vectorOnly,
    required this.scores,
    required this.pages,
    required this.afterWindow,
    required this.skip,
    required this.counts,
  });

  // Merged order.
  final List<String> ids;
  final Map<String, SearchIndexHit> text;
  final Map<String, VectorHit> vectorOnly;
  final Map<String, double> scores;

  // Stored page text for vector-only hits, when a pages retriever has the
  // vectors' kind.
  final DiskCollection? pages;
  final List<Object?> afterWindow;
  final Set<String> skip;
  final _Counts counts;

  SearchIndexHit hit(Query query, String id) {
    final score = scores[id]!;
    if (text[id] case final h?) {
      return SearchIndexHit._(
        id: h.id,
        kind: h.kind,
        group: h.group,
        page: h.page,
        score: score,
        matches: h.matches,
        document: h.document,
      );
    }
    final v = vectorOnly[id]!;
    final stored = pages?.pageText(v.group, v.page) ?? const {};
    return SearchIndexHit._(
      id: id,
      kind: id.substring(0, id.length - '${v.group}:${v.page}'.length - 1),
      group: v.group,
      page: v.page,
      score: score,
      matches: Map.unmodifiable({
        for (final MapEntry(key: field, :value) in stored.entries)
          if (query.ranges(value) case final ranges when ranges.isNotEmpty)
            field: ranges,
      }),
      document: null,
      vectorOnly: true,
    );
  }
}

// Takes up to [want] hits from [fetched] by rank, the first of each, then
// the second of each, in retriever order. A hit whose id is in [skip] is
// consumed but not returned.
({List<SearchIndexHit> hits, List<int> taken}) _interleave(
  List<_Fetched> fetched,
  int want, {
  Set<String> skip = const {},
}) {
  final taken = List.filled(fetched.length, 0);
  final hits = <SearchIndexHit>[];
  while (hits.length < want) {
    int? best;
    for (var i = 0; i < fetched.length; i++) {
      if (taken[i] == fetched[i].hits.length) continue;
      final rank = fetched[i].firstRank + taken[i];
      if (best == null || rank < fetched[best].firstRank + taken[best]) {
        best = i;
      }
    }
    if (best == null) break;
    final hit = fetched[best].hits[taken[best]];
    taken[best]++;
    if (!skip.contains(hit.id)) hits.add(hit);
  }
  return (hits: hits, taken: taken);
}

void _addCounts(Map<String, int> into, Map<String, int> counts) =>
    counts.forEach((k, n) => into.update(k, (m) => m + n, ifAbsent: () => n));

typedef _Scope = ({Set<String>? groups, Set<String>? kinds});

// One retriever's hits from a position on, the rank of the first of them,
// and counts over all its hits.
final class _Fetched {
  _Fetched({
    required this.hits,
    required this.firstRank,
    required this.total,
    required this.countsByGroup,
    required this.countsByKind,
    required this.more,
    required this.positionAfter,
  });

  _Fetched.empty(Object? position)
    : hits = const [],
      firstRank = 0,
      total = 0,
      countsByGroup = const {},
      countsByKind = const {},
      more = false,
      positionAfter = ((_) => position);

  final List<SearchIndexHit> hits;
  final int firstRank;
  final int total;
  final Map<String, int> countsByGroup;
  final Map<String, int> countsByKind;

  // Whether the retriever has hits after [hits].
  final bool more;

  // The position after the first n of [hits].
  final Object? Function(int n) positionAfter;
}

// Where a records retriever stopped: [offset] hits into the results, after
// [mutations] changes to the database.
typedef _RecordPosition = ({int offset, int mutations});

final class _Records extends Retriever {
  _Records(this.db, {this.group, this.kind, this.page}) : super._() {
    for (final field in [group, kind]) {
      if (field == null) continue;
      if (db.schema.fields[field] case TypedField(type: SchemaType.enumType)) {
        continue;
      }
      throw ArgumentError.value(
        db,
        'db',
        "does not declare '$field' as a top-level SchemaType.enumType field",
      );
    }
  }

  final Searchlight db;
  final String? group;
  final String? kind;
  final String? page;

  @override
  _Fetched _fetch(Query query, _Scope scope, Object? position, int limit) {
    final mutations = db.mutationCount;
    final start = (position as _RecordPosition?)?.offset ?? 0;
    if (start > 0 && position!.mutations != mutations) {
      throw StateError(
        'The records changed since this cursor was made; '
        'search again from the first page',
      );
    }
    if (db.getAllPins().isNotEmpty) {
      throw StateError('SearchIndex does not support pinning rules');
    }
    if ((scope.kinds != null && kind == null) ||
        (scope.groups != null && group == null)) {
      return _Fetched.empty((offset: start, mutations: mutations));
    }
    final filters = <Map<String, Filter>>[
      if (scope.kinds case final kinds?) {kind!: InFilter(kinds.toList())},
      if (scope.groups case final groups?) {group!: InFilter(groups.toList())},
    ];
    final (result, counts) = db.searchCounting(
      query: query,
      where: filters.isEmpty ? null : {'and': AndFilter(filters)},
      offset: start,
      limit: limit,
      countFields: [
        ?group,
        ?kind,
      ],
    );
    String? text(Map<String, Object?> data, String? field) =>
        switch (data[field]) {
          final String s => s,
          _ => null,
        };
    return _Fetched(
      hits: [
        for (final hit in result.hits)
          if (hit.document.toMap() case final data)
            SearchIndexHit._(
              id: hit.id,
              kind: text(data, kind),
              group: text(data, group),
              page: switch (data[page]) {
                final num n => n.toInt(),
                _ => null,
              },
              score: hit.score,
              matches: hit.matches,
              document: hit.document,
            ),
      ],
      firstRank: start,
      total: result.count,
      countsByGroup: counts[group] ?? const {},
      countsByKind: counts[kind] ?? const {},
      more: start + result.hits.length < result.count,
      positionAfter: (n) => (offset: start + n, mutations: mutations),
    );
  }
}

// Where a pages retriever stopped: after the hit [after] marks, which is
// [offset] hits into the results.
typedef _PagePosition = ({DiskCursor? after, int offset});

final class _Pages extends Retriever {
  const _Pages(this.pages, {this.kind = 'page'}) : super._();

  final DiskCollection pages;
  final String kind;

  @override
  _Fetched _fetch(Query query, _Scope scope, Object? position, int limit) {
    final at = position as _PagePosition? ?? (after: null, offset: 0);
    if (scope.kinds case final kinds? when !kinds.contains(kind)) {
      return _Fetched.empty(at);
    }
    final result = pages.search(
      query,
      groups: scope.groups,
      limit: limit,
      after: at.after,
    );
    return _Fetched(
      hits: [
        for (final hit in result.hits)
          SearchIndexHit._(
            id: '$kind:${hit.group}:${hit.page}',
            kind: kind,
            group: hit.group,
            page: hit.page,
            score: hit.score,
            matches: hit.matches,
            document: null,
          ),
      ],
      firstRank: at.offset,
      total: result.total,
      countsByGroup: result.countsByGroup,
      countsByKind: result.total == 0 ? const {} : {kind: result.total},
      more: result.next != null,
      positionAfter: (n) => n == 0
          ? at
          : (
              after: result.cursorAfter(result.hits[n - 1]),
              offset: at.offset + n,
            ),
    );
  }
}

final class _Vectors extends Retriever {
  const _Vectors(this.vectors, {this.kind = 'page'}) : super._();

  final VectorCollection vectors;
  final String kind;

  // Vectors have no text hits; [SearchIndex] asks [_near] for a vector.
  @override
  _Fetched _fetch(Query query, _Scope scope, Object? position, int limit) =>
      _Fetched.empty(position);

  List<VectorHit> _near(Float32List vector, _Scope scope, int limit) {
    if (scope.kinds case final kinds? when !kinds.contains(kind)) {
      return const [];
    }
    return vectors.search(vector, groups: scope.groups, limit: limit);
  }
}
