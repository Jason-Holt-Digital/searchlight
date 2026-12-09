import 'package:meta/meta.dart';
import 'package:searchlight/src/core/database.dart';
import 'package:searchlight/src/core/document.dart';
import 'package:searchlight/src/core/schema.dart';
import 'package:searchlight/src/disk/disk_collection.dart';
import 'package:searchlight/src/search/filters.dart';
import 'package:searchlight/src/search/query.dart';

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
  });

  /// The record's id, or `<kind>:<group>:<page>` for a page.
  final String id;

  /// The record's kind, or null when it has none.
  final String? kind;

  /// The group the hit belongs to, or null when it belongs to none.
  final String? group;

  /// The page number, or null when the hit has none.
  final int? page;

  /// The relevance its retriever gave it. Scores from different retrievers
  /// are not comparable.
  final double score;

  /// The matched words by field, as UTF-16 ranges into that field's text.
  /// Sorted by start, non-overlapping.
  final Map<String, List<({int start, int end})>> matches;

  /// The record, for a hit from [Retriever.records]; null for a page.
  final Document? document;

  @override
  String toString() => 'SearchIndexHit($id, $score)';
}

/// Where a [SearchIndexResult] page ended. Pass it to [SearchIndex.search]
/// as `after`, with the same query and filters, for the next page.
@immutable
final class SearchIndexCursor {
  const SearchIndexCursor._(this._positions);

  final List<Object?> _positions;
}

/// One page of [SearchIndex.search] results.
@immutable
final class SearchIndexResult {
  const SearchIndexResult._(
    this.hits,
    this.total,
    this.countsByGroup,
    this.countsByKind,
    this.next,
  );

  /// The hits on this page, by rank. Unmodifiable.
  final List<SearchIndexHit> hits;

  /// The number of hits over every page.
  final int total;

  /// The number of hits in each group over every page. Hits without a
  /// group are not counted. Unmodifiable.
  final Map<String, int> countsByGroup;

  /// The number of hits of each kind over every page. Hits without a kind
  /// are not counted. Unmodifiable.
  final Map<String, int> countsByKind;

  /// The cursor for the next page, or null on the last page.
  final SearchIndexCursor? next;
}

/// One search over several retrievers.
///
/// Each retriever's hits keep its own order, and the retrievers interleave
/// by rank: the first hit of each, then the second of each, in the order of
/// [retrievers].
final class SearchIndex {
  /// Searches [retrievers].
  SearchIndex(List<Retriever> retrievers)
    : retrievers = List.unmodifiable(retrievers);

  /// The sources searched, in the order their equal-rank hits appear.
  final List<Retriever> retrievers;

  /// The hits for [query].
  ///
  /// [groups] and [kinds], when given, keep only hits in those groups and
  /// of those kinds; counts cover only the hits they keep. [limit] caps the
  /// hits on this page; pass the previous result's [SearchIndexResult.next]
  /// as [after] for the following page.
  ///
  /// Blocks on file I/O when a retriever reads from disk. Throws
  /// [StateError] when [after] holds a position in a records database or
  /// [DiskCollection] whose documents have since changed; a retriever none
  /// of whose hits were shown yet starts again from the new state.
  SearchIndexResult search(
    Query query, {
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
    final scope = (groups: groups, kinds: kinds);
    final fetched = [
      for (final (i, retriever) in retrievers.indexed)
        retriever._fetch(query, scope, positions?[i], limit),
    ];
    final taken = List.filled(fetched.length, 0);
    final hits = <SearchIndexHit>[];
    while (hits.length < limit) {
      int? best;
      for (var i = 0; i < fetched.length; i++) {
        if (taken[i] == fetched[i].hits.length) continue;
        final rank = fetched[i].firstRank + taken[i];
        if (best == null || rank < fetched[best].firstRank + taken[best]) {
          best = i;
        }
      }
      if (best == null) break;
      hits.add(fetched[best].hits[taken[best]]);
      taken[best]++;
    }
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
