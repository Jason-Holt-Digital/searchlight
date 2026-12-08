import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:yaml/yaml.dart';

/// A golden query searched from a book, a Set, or the library.
final class ContextCase {
  ContextCase({
    required this.id,
    required this.query,
    required this.corpus,
    this.book,
    this.set = const {},
  });

  factory ContextCase.fromYaml(YamlMap y) => ContextCase(
        id: y['id'] as String,
        query: y['query'] as String,
        corpus: y['corpus'] as String,
        book: y['book'] as String?,
        set: {...?(y['set'] as YamlList?)?.cast<String>()},
      );

  final String id;
  final String query;
  final String corpus;
  final String? book;
  final Set<String> set;

  SearchContext get context => SearchContext(bookId: book, setBookIds: set);

  /// The tier a hit in [bookId] belongs in, by the rule the plan states.
  ContextTier tierOf(String? bookId) => bookId != null && bookId == book
      ? ContextTier.currentBook
      : set.contains(bookId)
          ? ContextTier.currentSet
          : ContextTier.library;
}

/// The `contexts` cases in the golden file at [path].
List<ContextCase> loadContextCases(String path) {
  final doc = loadYaml(File(path).readAsStringSync()) as YamlMap;
  return [
    for (final c in doc['contexts'] as YamlList? ?? YamlList())
      ContextCase.fromYaml(c as YamlMap),
  ];
}

/// A hit as the context check judges it.
typedef JudgedHit = ({String id, String? bookId, ContextTier tier});

/// Pages through [c] with a `SearchIndex` over [records] and [pages] and
/// judges the result with [contextFailures] against each collection
/// searched on its own.
Map<String, Object?> checkContext(
  ContextCase c, {
  required Searchlight records,
  required DiskCollection pages,
  int pageSize = 50,
}) {
  final query = Query.parse(c.query);
  final index = SearchIndex([
    Retriever.records(records),
    Retriever.pages(pages),
  ]);
  final hits = <JudgedHit>[];
  SearchIndexResult? first;
  SearchIndexCursor? after;
  do {
    final result =
        index.search(query, c.context, limit: pageSize, after: after);
    first ??= result;
    hits.addAll([
      for (final h in result.hits) (id: h.id, bookId: h.bookId, tier: h.tier),
    ]);
    after = result.next;
  } while (after != null);

  final bookOf = <String, String?>{};
  final plainPages = <String>[];
  for (final h in pages.search(query, limit: 1 << 30).hits) {
    final id = 'page:${h.group}:${h.page}';
    bookOf[id] = h.group;
    plainPages.add(id);
  }
  final plainRecords = <String>[];
  for (final h in records.search(query: query, limit: records.count).hits) {
    bookOf[h.id] = h.document.toMap()['bookId'] as String?;
    plainRecords.add(h.id);
  }
  final failures = contextFailures(
    c,
    hits: hits,
    total: first.total,
    countsByBook: first.countsByBook,
    plainPages: plainPages,
    plainRecords: plainRecords,
    bookOf: bookOf,
  );
  return {
    'id': c.id,
    'query': c.query,
    if (c.book != null) 'book': c.book,
    if (c.set.isNotEmpty) 'setBooks': c.set.length,
    'total': first.total,
    'tierCounts': {
      for (final tier in ContextTier.values)
        tier.name: hits.where((h) => h.tier == tier).length,
    },
    'firstHits': [for (final h in hits.take(5)) h.id],
    'result': failures.isEmpty ? 'ok' : 'FAIL',
    if (failures.isNotEmpty) 'failures': failures,
  };
}

/// Why [hits], every page of one context search, break the tier rules, or
/// an empty list.
///
/// Each hit must sit in the tier [ContextCase.tierOf] gives its book, tiers
/// must not go back, every hit must appear once, and [total] and
/// [countsByBook] must count the hits. Within each collection, the hits
/// must keep [plainPages] or [plainRecords] order (each collection searched
/// on its own, from the library) once split by tier, so the library
/// context ranks every book together. With a book in context, the first
/// hit is in that book when it has any.
List<String> contextFailures(
  ContextCase c, {
  required List<JudgedHit> hits,
  required int total,
  required Map<String, int> countsByBook,
  required List<String> plainPages,
  required List<String> plainRecords,
  required Map<String, String?> bookOf,
}) {
  final failures = <String>[];
  final ids = [for (final h in hits) h.id];
  if (ids.toSet().length != ids.length) failures.add('a hit appears twice');
  if (hits.length != total) {
    failures.add('paged ${hits.length} hits, total says $total');
  }
  for (final (i, h) in hits.indexed) {
    if (h.tier != c.tierOf(h.bookId)) {
      failures.add('${h.id} in ${h.tier.name}, its book belongs in '
          '${c.tierOf(h.bookId).name}');
      break;
    }
    if (i > 0 && h.tier.index < hits[i - 1].tier.index) {
      failures.add('${h.id} in ${h.tier.name} after a lower tier');
      break;
    }
  }
  List<String> byTier(List<String> plain) => [
        for (final tier in ContextTier.values)
          for (final id in plain)
            if (c.tierOf(bookOf[id]) == tier) id,
      ];
  final pageIds = {...plainPages};
  if (!_same(byTier(plainPages), [...ids.where(pageIds.contains)])) {
    failures.add('pages are not in library order within their tiers');
  }
  final recordIds = [...ids.where((id) => !pageIds.contains(id))];
  if (!_same(byTier(plainRecords), recordIds)) {
    failures.add('records are not in library order within their tiers');
  }
  final counted = <String, int>{};
  for (final h in hits) {
    if (h.bookId case final book?) {
      counted.update(book, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  if (counted.length != countsByBook.length ||
      counted.entries.any((e) => countsByBook[e.key] != e.value)) {
    failures.add('countsByBook differs from the hits');
  }
  if (c.book case final book?
      when hits.any((h) => h.bookId == book) && hits.first.bookId != book) {
    failures.add('first hit ${hits.first.id} is not in $book');
  }
  return failures;
}

bool _same(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
