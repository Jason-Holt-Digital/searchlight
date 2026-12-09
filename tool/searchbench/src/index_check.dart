import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:yaml/yaml.dart';

/// A golden query searched through `SearchIndex`, in [groups] or, when
/// empty, everywhere.
final class IndexCase {
  IndexCase({
    required this.id,
    required this.query,
    required this.corpus,
    this.groups = const {},
  });

  factory IndexCase.fromYaml(YamlMap y) => IndexCase(
    id: y['id'] as String,
    query: y['query'] as String,
    corpus: y['corpus'] as String,
    groups: {...?(y['groups'] as YamlList?)?.cast<String>()},
  );

  final String id;
  final String query;
  final String corpus;
  final Set<String> groups;
}

/// The `index` cases in the golden file at [path].
List<IndexCase> loadIndexCases(String path) {
  final doc = loadYaml(File(path).readAsStringSync()) as YamlMap;
  return [
    for (final c in doc['index'] as YamlList? ?? YamlList())
      IndexCase.fromYaml(c as YamlMap),
  ];
}

/// A hit as the index check judges it.
typedef JudgedHit = ({String id, String? group});

/// Pages through [c] with a `SearchIndex` over [records] and [pages] and
/// judges the result with [indexFailures] against each collection searched
/// on its own.
Map<String, Object?> checkIndex(
  IndexCase c, {
  required Searchlight records,
  required DiskCollection pages,
  int pageSize = 50,
}) {
  final query = Query.parse(c.query);
  final groups = c.groups.isEmpty ? null : c.groups;
  final index = SearchIndex([
    Retriever.records(records, group: 'bookId', kind: 'kind', page: 'page'),
    Retriever.pages(pages),
  ]);
  final hits = <JudgedHit>[];
  SearchIndexResult? first;
  SearchIndexCursor? after;
  do {
    final result = index.search(
      query,
      groups: groups,
      limit: pageSize,
      after: after,
    );
    first ??= result;
    hits.addAll([for (final h in result.hits) (id: h.id, group: h.group)]);
    after = result.next;
  } while (after != null);

  final groupOf = <String, String?>{};
  final plainPages = <String>[];
  for (final h in pages.search(query, groups: groups, limit: 1 << 30).hits) {
    final id = 'page:${h.group}:${h.page}';
    groupOf[id] = h.group;
    plainPages.add(id);
  }
  final plainRecords = <String>[];
  for (final h in records.search(query: query, limit: records.count).hits) {
    final group = h.document.toMap()['bookId'] as String?;
    if (groups != null && !groups.contains(group)) continue;
    groupOf[h.id] = group;
    plainRecords.add(h.id);
  }
  final failures = indexFailures(
    hits: hits,
    groupOf: groupOf,
    total: first.total,
    countsByGroup: first.countsByGroup,
    plainPages: plainPages,
    plainRecords: plainRecords,
  );
  return {
    'id': c.id,
    'query': c.query,
    if (c.groups.isNotEmpty) 'groups': c.groups.length,
    'total': first.total,
    'firstHits': [for (final h in hits.take(5)) h.id],
    'result': failures.isEmpty ? 'ok' : 'FAIL',
    if (failures.isNotEmpty) 'failures': failures,
  };
}

/// Why [hits], every page of one search, break the merge rules, or an empty
/// list.
///
/// Every hit must appear once with the group in [groupOf], the group each
/// collection searched on its own gives it; [total] and [countsByGroup]
/// must count the hits by those groups; and each collection's hits must
/// keep the order of [plainPages] or [plainRecords], that collection
/// searched on its own.
List<String> indexFailures({
  required List<JudgedHit> hits,
  required Map<String, String?> groupOf,
  required int total,
  required Map<String, int> countsByGroup,
  required List<String> plainPages,
  required List<String> plainRecords,
}) {
  final failures = <String>[];
  final ids = [for (final h in hits) h.id];
  if (ids.toSet().length != ids.length) failures.add('a hit appears twice');
  if (hits.length != total) {
    failures.add('paged ${hits.length} hits, total says $total');
  }
  final pageIds = {...plainPages};
  if (!_same(plainPages, [...ids.where(pageIds.contains)])) {
    failures.add('pages are not in their own order');
  }
  if (!_same(plainRecords, [...ids.where((id) => !pageIds.contains(id))])) {
    failures.add('records are not in their own order');
  }
  final counted = <String, int>{};
  for (final h in hits) {
    final group = groupOf[h.id];
    if (h.group != group) {
      failures.add('${h.id} has group ${h.group}, expected $group');
    }
    if (group != null) counted.update(group, (n) => n + 1, ifAbsent: () => 1);
  }
  if (counted.length != countsByGroup.length ||
      counted.entries.any((e) => countsByGroup[e.key] != e.value)) {
    failures.add('countsByGroup differs from the hits');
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
