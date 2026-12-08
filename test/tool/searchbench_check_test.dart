@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:test/test.dart';

import '../../tool/searchbench/src/corpus.dart';
import '../../tool/searchbench/src/diff.dart';
import '../../tool/searchbench/src/engines.dart';
import '../../tool/searchbench/src/golden.dart';

void main() {
  late List<Book> books;
  late List<Engine> engines;
  late List<GoldenCase> golden;
  late Directory diskDir;

  setUpAll(() {
    books = loadCorpus('tool/searchbench/corpus');
    diskDir = Directory.systemTemp.createTempSync('searchbench_check_test');
    engines = [
      SearchlightEngine.create(),
      Fts5Engine(),
      DiskEngine(diskDir.path),
    ];
    for (final engine in engines) {
      books.forEach(engine.addBook);
    }
    golden = loadGolden('tool/searchbench/golden.yaml');
  });
  tearDownAll(() => diskDir.deleteSync(recursive: true));

  List<String?> failures(List<GoldenCase> cases, {List<Engine>? using}) => [
        for (final r in check(
          books: books,
          cases: cases,
          corpusName: 'public',
          engines: using ?? engines,
        ))
          if (r.failure != null) '${r.golden.id}: ${r.failure}',
      ];

  GoldenCase copy(
    GoldenCase c, {
    Set<String>? pages,
    int? count,
    bool? knownFail,
  }) =>
      GoldenCase(
        id: c.id,
        query: c.query,
        corpus: c.corpus,
        knownFail: knownFail ?? c.knownFail,
        pages: pages ?? c.pages,
        count: count ?? c.count,
      );

  test('unchanged pass and known-fail cases hold', () {
    final unchanged =
        golden.where((c) => c.id == 'fireball' || c.id == 'dragon');
    expect(failures(unchanged.toList()), isEmpty);
  });

  test('an expected page moved by one fails its case', () {
    final fireball = golden.singleWhere((c) => c.id == 'fireball');
    final pages = {...fireball.pages!};
    final last = pages.last;
    final hash = last.lastIndexOf('#');
    final page = int.parse(last.substring(hash + 1));
    final moved = '${last.substring(0, hash)}#${page + 1}';
    expect(pages, isNot(contains(moved)));
    pages
      ..remove(last)
      ..add(moved);
    expect(
      failures([copy(fireball, pages: pages)]),
      [contains('golden pages differ')],
    );
  });

  test('a count off by one fails its case', () {
    final the = golden.singleWhere((c) => c.id == 'the');
    expect(
      failures([copy(the, count: the.count! + 1)]),
      [contains('golden count')],
    );
  });

  test('a known-fail case that now passes fails the check', () {
    final fireball = golden.singleWhere((c) => c.id == 'fireball');
    expect(
      failures([copy(fireball, knownFail: true)]),
      [contains('now passes')],
    );
  });

  test('the disk engine returns the pages Searchlight returns', () {
    final [searchlight, _, disk] = engines;
    for (final c in golden.where((c) => c.corpus == 'public')) {
      expect(
        {for (final hit in disk.matches(c.query)) _marks(hit)},
        {for (final hit in searchlight.matches(c.query)) _marks(hit)},
        reason: c.query,
      );
    }
  });

  test('books added in 32-page batches give the same results', () {
    final dir = Directory('${diskDir.path}/batched');
    final batched = DiskEngine(dir.path);
    for (final file in corpusFiles('tool/searchbench/corpus')) {
      final id = bookId(file);
      for (final (batch, pages) in bookBatches(file).indexed) {
        batched.addBatch(id, batch, pages);
      }
      batched.finishBook(id);
    }
    final whole = engines[2];
    for (final c in golden.where((c) => c.corpus == 'public')) {
      expect(
        batched.matches(c.query).map(_marks),
        whole.matches(c.query).map(_marks),
        reason: c.query,
      );
    }
  });

  test('diff flags every query where the disk collection differs', () {
    final [searchlight, fts5, disk] = engines;
    final queries = [
      for (final c in golden)
        if (c.corpus == 'public') c.query,
    ];
    expect(diffEngines(queries, searchlight, fts5, disk).differ, isEmpty);

    final missing = books.first;
    final partial = DiskEngine('${diskDir.path}/partial');
    books.skip(1).forEach(partial.addBook);
    final expected = [
      for (final q in queries)
        if (searchlight
            .matches(q)
            .any((hit) => hit.id.startsWith('${missing.id}#')))
          q,
    ];
    expect(expected, isNotEmpty);
    final result = diffEngines(queries, searchlight, fts5, partial);
    expect(result.differ, expected);
    expect(result.report['diskSameAsSearchlight'], isFalse);
  });

  test('a match range shifted by one character fails its case', () {
    final fireball = golden.singleWhere((c) => c.id == 'fireball');
    expect(
      failures([fireball], using: [_Shifted(engines.first)]),
      [contains('missed 0 and returned 21 wrong pages')],
    );
  });

  test('a pass case the engine fails fails the check', () {
    final the = golden.singleWhere((c) => c.id == 'the');
    expect(
      failures([the], using: [_NoHits()]),
      [contains('missed 581 and returned 0 wrong pages')],
    );
  });

  test('a first hit with a range in an unknown field is reported', () {
    final fireball = golden.singleWhere((c) => c.id == 'fireball');
    expect(
      failures([fireball], using: [_UnknownField(engines.first)]),
      [contains('missed 0 and returned 1 wrong pages')],
    );
  });

  test('a pass case whose engine returns wrong pages fails the check', () {
    final fireBall = golden.singleWhere((c) => c.id == 'fire-ball');
    expect(
      failures([copy(fireBall, knownFail: false)]),
      [matches(RegExp(r'missed 0 and returned [1-9]\d* wrong pages'))],
    );
  });
}

// A hit's page and marked words, comparable across engines.
String _marks(Hit hit) {
  final fields = hit.ranges!.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  return '${hit.id} ${[for (final f in fields) '${f.key}: ${f.value}']}';
}

// [engine] with every match range moved one character right.
final class _Shifted implements Engine {
  _Shifted(this.engine);

  final Engine engine;

  @override
  String get name => statusEngine;

  @override
  List<Hit> matches(String query) => [
        for (final hit in engine.matches(query))
          (
            id: hit.id,
            ranges: {
              for (final MapEntry(:key, :value) in hit.ranges!.entries)
                key: [
                  for (final r in value) (start: r.start + 1, end: r.end + 1),
                ],
            },
          ),
      ];

  @override
  void addBook(Book book) {}

  @override
  void removeBook(String bookId) {}

  @override
  void query(String query, List<String> bookIds) {}

  @override
  Future<void> save() async {}

  @override
  Future<void> close() async {}
}

// [engine] with its first hit's ranges moved to a field pages lack.
final class _UnknownField extends _Shifted {
  _UnknownField(super.engine);

  @override
  List<Hit> matches(String query) {
    final [first, ...rest] = engine.matches(query);
    return [
      (
        id: first.id,
        ranges: {
          'body': [(start: 0, end: 1)],
        },
      ),
      ...rest,
    ];
  }
}

final class _NoHits implements Engine {
  @override
  String get name => statusEngine;

  @override
  List<Hit> matches(String query) => const [];

  @override
  void addBook(Book book) {}

  @override
  void removeBook(String bookId) {}

  @override
  void query(String query, List<String> bookIds) {}

  @override
  Future<void> save() async {}

  @override
  Future<void> close() async {}
}
