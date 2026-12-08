import 'dart:math' as math;

import 'package:meta/meta.dart';
import 'package:searchlight/src/core/database.dart';
import 'package:searchlight/src/core/document.dart';
import 'package:searchlight/src/core/schema.dart';
import 'package:searchlight/src/disk/disk_collection.dart';
import 'package:searchlight/src/search/filters.dart';
import 'package:searchlight/src/search/query.dart';

/// Where the reader is when they search. It changes the order of results,
/// not which results are found.
@immutable
final class SearchContext {
  /// Creates a context for the book on screen, [bookId], inside the open
  /// Set's books, [setBookIds].
  SearchContext({this.bookId, Set<String> setBookIds = const {}})
      : setBookIds = Set.unmodifiable(setBookIds);

  /// The library, with no book or Set open: every result ranks together.
  static final library = SearchContext();

  /// The book on screen, or null.
  final String? bookId;

  /// The books in the open Set, or empty outside a Set. Unmodifiable.
  final Set<String> setBookIds;

  @override
  bool operator ==(Object other) =>
      other is SearchContext &&
      other.bookId == bookId &&
      other.setBookIds.length == setBookIds.length &&
      other.setBookIds.containsAll(setBookIds);

  @override
  int get hashCode => Object.hash(bookId, Object.hashAllUnordered(setBookIds));
}

/// How close a hit is to the reader's [SearchContext].
enum ContextTier {
  /// In the book on screen.
  currentBook,

  /// In another book of the open Set.
  currentSet,

  /// Anywhere else, including results that belong to no book.
  library,
}

/// One source of hits for a [SearchIndex].
///
/// Each retriever ranks its own hits; [SearchIndex] puts them in context
/// tiers and merges the retrievers.
sealed class Retriever {
  const Retriever._();

  /// The records in [db].
  ///
  /// A record's book is its top-level `bookId` field and its kind is its
  /// top-level `kind` field. Declare both as [SchemaType.enumType] to rank
  /// records by context and filter them by book and kind: without the
  /// field, every record ranks in [ContextTier.library], a book filter
  /// finds no record, and a kind filter finds no record. Throws
  /// [ArgumentError] when [db] declares either field with another type. A
  /// record's page is its numeric top-level `page` field.
  ///
  /// A search throws [StateError] while [db] has pinning rules, which would
  /// place pinned records outside the filters and tiers.
  factory Retriever.records(Searchlight db) = _Records;

  /// The pages in [pages], one group per book: a group's id is its book's
  /// id. Every hit has kind [kind] and the id `<kind>:<bookId>:<page>`.
  const factory Retriever.pages(DiskCollection pages, {String kind}) = _Pages;

  _Fetched _fetch(Query query, _Scope scope, Object? position, int limit);
}

/// A result of [SearchIndex.search].
@immutable
final class SearchIndexHit {
  const SearchIndexHit._({
    required this.id,
    required this.kind,
    required this.bookId,
    required this.page,
    required this.tier,
    required this.score,
    required this.matches,
    required this.document,
  });

  /// The record's id, or `<kind>:<bookId>:<page>` for a page.
  final String id;

  /// The record's kind, or null when it has none.
  final String? kind;

  /// The book the hit belongs to, or null when it belongs to none.
  final String? bookId;

  /// The page number, or null when the hit has none.
  final int? page;

  /// How close the hit is to the search's context.
  final ContextTier tier;

  /// The relevance its retriever gave it. Scores from different retrievers
  /// are not comparable.
  final double score;

  /// The matched words by field, as UTF-16 ranges into that field's text.
  /// Sorted by start, without duplicates.
  final Map<String, List<({int start, int end})>> matches;

  /// The record, for a hit from [Retriever.records]; null for a page.
  final Document? document;

  @override
  String toString() => 'SearchIndexHit($id, ${tier.name}, $score)';
}

/// Where a [SearchIndexResult] page ended. Pass it to [SearchIndex.search]
/// as `after`, with the same query, context and filters, for the next page.
/// [SearchIndex.search] throws [ArgumentError] for a cursor from another
/// context.
@immutable
final class SearchIndexCursor {
  const SearchIndexCursor._(this._positions, this._context);

  final List<Object?> _positions;
  final SearchContext _context;
}

/// One page of [SearchIndex.search] results.
@immutable
final class SearchIndexResult {
  const SearchIndexResult._(
    this.hits,
    this.total,
    this.countsByBook,
    this.countsByKind,
    this.next,
  );

  /// The hits on this page, by [ContextTier] and then by rank. Unmodifiable.
  final List<SearchIndexHit> hits;

  /// The number of hits over every page.
  final int total;

  /// The number of hits in each book over every page and every tier.
  /// Unmodifiable.
  final Map<String, int> countsByBook;

  /// The number of hits of each kind over every page and every tier. Hits
  /// without a kind are not counted. Unmodifiable.
  final Map<String, int> countsByKind;

  /// The cursor for the next page, or null on the last page.
  final SearchIndexCursor? next;
}

/// One search over several retrievers, ranked by the reader's context.
///
/// Hits in the context's book rank above hits in the rest of its Set,
/// which rank above every other hit. Within a tier, each retriever's hits
/// keep its own order, and the retrievers interleave by rank: the first
/// hit of each, then the second of each, in the order of [retrievers].
final class SearchIndex {
  /// Searches [retrievers].
  SearchIndex(List<Retriever> retrievers)
      : retrievers = List.unmodifiable(retrievers);

  /// The sources searched, in the order their equal-rank hits appear.
  final List<Retriever> retrievers;

  /// The hits for [query], ranked by [context].
  ///
  /// [kinds] and [bookIds], when given, keep only hits of those kinds and
  /// in those books; counts cover only the hits they keep. [limit] caps
  /// the hits on this page; pass the previous result's
  /// [SearchIndexResult.next] as [after] for the following page.
  ///
  /// Blocks on file I/O when a retriever reads from disk. Throws
  /// [StateError] when [after] holds a position in a records database or
  /// [DiskCollection] whose documents have since changed; a retriever none
  /// of whose hits were shown yet starts again from the new state.
  SearchIndexResult search(
    Query query,
    SearchContext context, {
    Set<String>? kinds,
    Set<String>? bookIds,
    int limit = 50,
    SearchIndexCursor? after,
  }) {
    RangeError.checkNotNegative(limit, 'limit');
    final positions = after?._positions;
    if (positions != null && positions.length != retrievers.length) {
      throw ArgumentError.value(after, 'after', 'came from another index');
    }
    if (after != null && after._context != context) {
      throw ArgumentError.value(after, 'after', 'came from another context');
    }
    final book = context.bookId;
    final set = context.setBookIds.difference({if (book != null) book});
    final scope = (
      kinds: kinds,
      bookIds: bookIds,
      tiers: [
        if (book != null) (tier: ContextTier.currentBook, books: {book}),
        if (set.isNotEmpty) (tier: ContextTier.currentSet, books: set),
      ],
    );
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
        final head = fetched[i].hits[taken[i]];
        if (best == null || _before(head, fetched[best].hits[taken[best]])) {
          best = i;
        }
      }
      if (best == null) break;
      hits.add(fetched[best].hits[taken[best]].hit);
      taken[best]++;
    }
    final countsByBook = <String, int>{};
    final countsByKind = <String, int>{};
    var total = 0;
    var more = false;
    for (final (i, f) in fetched.indexed) {
      total += f.total;
      more = more || f.more || taken[i] < f.hits.length;
      _addCounts(countsByBook, f.countsByBook);
      _addCounts(countsByKind, f.countsByKind);
    }
    return SearchIndexResult._(
      List.unmodifiable(hits),
      total,
      Map.unmodifiable(countsByBook),
      Map.unmodifiable(countsByKind),
      more && limit > 0
          ? SearchIndexCursor._(
              List.unmodifiable([
                for (final (i, f) in fetched.indexed) f.positionAfter(taken[i]),
              ]),
              context,
            )
          : null,
    );
  }

  // Lower tier first, then lower rank within the tier. Ties go to the
  // earlier retriever, which the merge loop already prefers.
  static bool _before(_Ranked a, _Ranked b) {
    final byTier = a.hit.tier.index - b.hit.tier.index;
    return byTier != 0 ? byTier < 0 : a.rank < b.rank;
  }
}

void _addCounts(Map<String, int> into, Map<String, int> counts) =>
    counts.forEach((k, n) => into.update(k, (m) => m + n, ifAbsent: () => n));

typedef _Tier = ({ContextTier tier, Set<String> books});

typedef _Scope = ({
  Set<String>? kinds,
  Set<String>? bookIds,
  List<_Tier> tiers,
});

// A hit with its rank among its retriever's hits in the same tier.
typedef _Ranked = ({SearchIndexHit hit, int rank});

// One retriever's hits from a position on, in tier order, with counts
// over all its hits.
final class _Fetched {
  _Fetched({
    required this.hits,
    required this.total,
    required this.countsByBook,
    required this.countsByKind,
    required this.more,
    required this.positionAfter,
  });

  _Fetched.empty(Object? position)
      : hits = const [],
        total = 0,
        countsByBook = const {},
        countsByKind = const {},
        more = false,
        positionAfter = ((_) => position);

  final List<_Ranked> hits;
  final int total;
  final Map<String, int> countsByBook;
  final Map<String, int> countsByKind;

  // Whether the retriever has hits after [hits].
  final bool more;

  // The position after the first n of [hits].
  final Object? Function(int n) positionAfter;
}

// Where a records retriever stopped: [offset] hits into the results,
// counted in tier order, after [mutations] changes to the database.
typedef _RecordPosition = ({int offset, int mutations});

final class _Records extends Retriever {
  _Records(this.db)
      : hasBook = _isEnum(db, 'bookId'),
        hasKind = _isEnum(db, 'kind'),
        super._();

  final Searchlight db;
  final bool hasBook;
  final bool hasKind;

  // Any type but enum would make every book or kind filter find nothing.
  static bool _isEnum(Searchlight db, String field) =>
      switch (db.schema.fields[field]) {
        null => false,
        TypedField(type: SchemaType.enumType) => true,
        _ => throw ArgumentError.value(
            db,
            'db',
            "declares '$field' with a type other than SchemaType.enumType",
          ),
      };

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
    if ((scope.kinds != null && !hasKind) ||
        (scope.bookIds != null && !hasBook)) {
      return _Fetched.empty((offset: start, mutations: mutations));
    }
    final filters = <Map<String, Filter>>[
      if (scope.kinds case final kinds?) {'kind': InFilter(kinds.toList())},
      if (scope.bookIds case final books?) {'bookId': InFilter(books.toList())},
    ];
    final tiers = hasBook ? scope.tiers : const <_Tier>[];
    final inTiers = {for (final t in tiers) ...t.books};
    final hits = <_Ranked>[];
    final countsByBook = <String, int>{};
    final countsByKind = <String, int>{};
    var before = 0;
    for (final (contextTier, tierFilter) in [
      ...tiers.map((t) => (t.tier, {'bookId': InFilter(t.books.toList())})),
      (
        ContextTier.library,
        inTiers.isEmpty
            ? null
            : {
                'bookId': NotFilter({'bookId': InFilter(inTiers.toList())}),
              },
      ),
    ]) {
      final all = [...filters, if (tierFilter != null) tierFilter];
      final skip = math.max(0, start - before);
      final result = db.search(
        query: query,
        where: all.isEmpty ? null : {'and': AndFilter(all)},
        offset: skip,
        limit: limit - hits.length,
      );
      for (final (j, hit) in result.hits.indexed) {
        final data = hit.document.toMap();
        hits.add(
          (
            hit: SearchIndexHit._(
              id: hit.id,
              kind: switch (data['kind']) { final String k => k, _ => null },
              bookId: switch (data['bookId']) {
                final String b => b,
                _ => null,
              },
              page: switch (data['page']) {
                final num n => n.toInt(),
                _ => null
              },
              tier: contextTier,
              score: hit.score,
              matches: hit.matches,
              document: hit.document,
            ),
            rank: skip + j,
          ),
        );
      }
      _addCounts(countsByBook, result.countsByBook);
      _addCounts(countsByKind, result.countsByKind);
      before += result.count;
    }
    return _Fetched(
      hits: hits,
      total: before,
      countsByBook: countsByBook,
      countsByKind: countsByKind,
      more: start + hits.length < before,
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
      groups: scope.bookIds,
      tiers: [for (final t in scope.tiers) t.books],
      limit: limit,
      after: at.after,
    );
    // Where each tier starts in the results, to rank hits within a tier.
    final tierStart = List.filled(scope.tiers.length + 1, 0);
    result.countsByGroup.forEach((group, n) {
      var t = 0;
      while (t < scope.tiers.length && !scope.tiers[t].books.contains(group)) {
        t++;
      }
      for (var later = t + 1; later < tierStart.length; later++) {
        tierStart[later] += n;
      }
    });
    final hits = [
      for (final (j, hit) in result.hits.indexed)
        (
          hit: SearchIndexHit._(
            id: '$kind:${hit.group}:${hit.page}',
            kind: kind,
            bookId: hit.group,
            page: hit.page,
            tier: hit.tier < scope.tiers.length
                ? scope.tiers[hit.tier].tier
                : ContextTier.library,
            score: hit.score,
            matches: hit.matches,
            document: null,
          ),
          rank: at.offset + j - tierStart[hit.tier],
        ),
    ];
    return _Fetched(
      hits: hits,
      total: result.total,
      countsByBook: result.countsByGroup,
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
