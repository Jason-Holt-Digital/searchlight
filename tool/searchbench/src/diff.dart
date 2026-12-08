import 'engines.dart';

/// Per-query page-set overlap between [searchlight] and [fts5], and between
/// [searchlight] and [disk], with the queries where the disk collection
/// returns different pages. `searchbench diff` exits 1 when there are any.
({Map<String, Object?> report, List<String> differ}) diffEngines(
  List<String> queries,
  Engine searchlight,
  Engine fts5,
  Engine disk,
) {
  final vsDisk = [for (final q in queries) _overlap(q, searchlight, disk)];
  final differ = [
    for (final o in vsDisk)
      if (o['jaccard'] != 1.0) o['query']! as String,
  ];
  return (
    report: {
      'diskSameAsSearchlight': differ.isEmpty,
      'queries': [for (final q in queries) _overlap(q, searchlight, fts5)],
      'diskQueries': vsDisk,
    },
    differ: differ,
  );
}

Map<String, Object?> _overlap(String q, Engine searchlight, Engine other) {
  final sa = {for (final hit in searchlight.matches(q)) hit.id};
  final sb = {for (final hit in other.matches(q)) hit.id};
  final both = sa.intersection(sb).length;
  final union = sa.union(sb).length;
  final only = 'only${other.name[0].toUpperCase()}${other.name.substring(1)}';
  return {
    'query': q,
    searchlight.name: sa.length,
    other.name: sb.length,
    'both': both,
    'onlySearchlight': sa.length - both,
    only: sb.length - both,
    'jaccard': union == 0 ? 1.0 : both / union,
    'onlySearchlightSample': sa.difference(sb).take(3).toList(),
    '${only}Sample': sb.difference(sa).take(3).toList(),
  };
}
