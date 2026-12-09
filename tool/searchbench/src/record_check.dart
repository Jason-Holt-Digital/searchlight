import 'package:searchlight/searchlight.dart';

import 'corpus.dart';
import 'golden.dart';
import 'records.dart';

/// Runs the golden queries of [corpusName] over [records] in [db].
///
/// A record is expected when one of its fields passes the reader scan. A
/// `pass` case fails when the index misses an expected record, returns one
/// whose fields lack the query words, marks a word the query did not match,
/// or counts hits by `bookId` or `kind` differently from its hits.
/// `known-fail` cases are judged on their counts alone: their reasons are
/// about page text, and a small record may not hold the words that trip
/// them.
List<Map<String, Object?>> checkRecords({
  required List<ReaderRecord> records,
  required Searchlight db,
  required List<GoldenCase> cases,
  required String corpusName,
}) {
  final byId = {for (final r in records) r.id: r};
  final fieldWords = {
    for (final r in records)
      for (final MapEntry(key: field, value: text) in r.fields.entries)
        '${r.id}\t$field': readerWords(text),
  };
  return [
    for (final golden in cases.where((c) => c.corpus == corpusName))
      _checkCase(golden, byId, fieldWords, db),
  ];
}

Map<String, Object?> _checkCase(
  GoldenCase golden,
  Map<String, ReaderRecord> byId,
  Map<String, List<String>> fieldWords,
  Searchlight db,
) {
  final expected = {
    for (final key in scan(fieldWords, golden.query)) key.split('\t').first,
  };
  final query = Query.parse(golden.query);
  final (result, counts) = db.searchCounting(
    query: query,
    limit: db.count,
    countFields: ['bookId', 'kind'],
  );
  final returned = {for (final hit in result.hits) hit.id};
  final missed = expected.difference(returned).toList();
  final wrong = <String>[];
  final books = <String, int>{};
  final kinds = <String, int>{};
  String? firstExcerpt;
  for (final (i, hit) in result.hits.indexed) {
    final record = byId[hit.id]!;
    books.update(record.bookId, (n) => n + 1, ifAbsent: () => 1);
    kinds.update(record.kind, (n) => n + 1, ifAbsent: () => 1);
    final why = _recordFailure(record, hit.matches, golden.query, query);
    if (why != null) {
      wrong.add('${hit.id}: $why');
    } else if (i == 0) {
      firstExcerpt = _recordExcerpt(record, hit.matches);
    }
  }
  final countsOk = _same(counts['bookId']!, books) &&
      _same(counts['kind']!, kinds) &&
      result.count == returned.length;
  final found = missed.isEmpty && wrong.isEmpty;
  return {
    'id': golden.id,
    'query': golden.query,
    'status': golden.knownFail ? 'known-fail' : 'pass',
    'expected': expected.length,
    'returned': returned.length,
    'missed': missed.length,
    'wrong': wrong.length,
    if (missed.isNotEmpty) 'missedSample': missed.take(5).toList(),
    if (wrong.isNotEmpty) 'wrongSample': wrong.take(5).toList(),
    'countsByKind': counts['kind'],
    'countsMatchHits': countsOk,
    if (firstExcerpt != null) 'excerpt': firstExcerpt,
    'result': (found || golden.knownFail) && countsOk ? 'ok' : 'FAIL',
  };
}

String? _recordFailure(
  ReaderRecord record,
  Ranges ranges,
  String input,
  Query query,
) {
  final holds = record.fields.values.any(
    (text) =>
        hitTextFailure(_page(record, text), readerWords(text), input) == null,
  );
  if (!holds) return 'query words not in any field';
  if (ranges.isEmpty) return 'no match ranges';
  for (final MapEntry(key: field, value: list) in ranges.entries) {
    final text = record.fields[field];
    if (text == null) return 'range in unknown field $field';
    final why = hitOffsetFailure(_page(record, text), {'text': list}, query);
    if (why != null) return '$field: $why';
  }
  return null;
}

// A record field as a page, so the page checks apply to it.
Page _page(ReaderRecord record, String text) => (
      id: record.id,
      bookId: record.bookId,
      number: record.page,
      text: text,
      alt: '',
    );

String _recordExcerpt(ReaderRecord record, Ranges ranges) {
  final field = ranges.keys.first;
  final text = excerpt(_page(record, record.fields[field]!), {
    'text': ranges[field]!,
  });
  return '$field${text.substring('text'.length)}';
}

bool _same(Map<String, int> a, Map<String, int> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
