@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

import '../../tool/searchbench/src/context_check.dart';
import '../../tool/searchbench/src/corpus.dart';
import '../../tool/searchbench/src/engines.dart';
import '../../tool/searchbench/src/records.dart';

void main() {
  test('the public context cases hold', () {
    final books = loadCorpus('tool/searchbench/corpus');
    final dir = Directory.systemTemp.createTempSync('searchbench_context');
    addTearDown(() => dir.deleteSync(recursive: true));
    final disk = DiskEngine(dir.path);
    books.forEach(disk.addBook);
    final records = buildRecordIndex(generateRecords(books, 5000));
    final cases = [
      for (final c in loadContextCases('tool/searchbench/golden.yaml'))
        if (c.corpus == 'public') c,
    ];
    expect(cases, isNotEmpty);
    for (final c in cases) {
      final report = checkContext(c, records: records, pages: disk.collection);
      expect(report['result'], 'ok', reason: '${c.id}: ${report['failures']}');
    }
  });

  group('contextFailures', () {
    final c = ContextCase(
      id: 'test',
      query: 'q',
      corpus: 'public',
      book: 'a',
      set: {'a', 'b'},
    );
    final bookOf = {
      'page:c:1': 'c',
      'page:a:1': 'a',
      'page:b:1': 'b',
      'r1': 'a',
      'r2': null,
    };
    const plainPages = ['page:c:1', 'page:a:1', 'page:b:1'];
    const plainRecords = ['r2', 'r1'];
    JudgedHit hit(String id) =>
        (id: id, bookId: bookOf[id], tier: c.tierOf(bookOf[id]));
    final good = [
      hit('r1'),
      hit('page:a:1'),
      hit('page:b:1'),
      hit('r2'),
      hit('page:c:1'),
    ];

    List<String> judge(List<JudgedHit> hits, {int? total}) => contextFailures(
          c,
          hits: hits,
          total: total ?? hits.length,
          countsByBook: {'a': 2, 'b': 1, 'c': 1},
          plainPages: plainPages,
          plainRecords: plainRecords,
          bookOf: bookOf,
        );

    test('a correct result has no failures', () {
      expect(judge(good), isEmpty);
    });

    test('a library hit before a Set hit fails', () {
      final swapped = [good[0], good[1], good[3], good[2], good[4]];
      expect(judge(swapped), contains(contains('after a lower tier')));
    });

    test('a hit labelled with the wrong tier fails', () {
      final wrong = [
        ...good.take(4),
        (id: 'page:c:1', bookId: 'c', tier: ContextTier.currentSet),
      ];
      expect(judge(wrong), contains(contains('belongs in library')));
    });

    test('a hit that repeats across pages fails', () {
      expect(
        judge([...good, good.last], total: 5),
        containsAll([contains('twice'), contains('total says 5')]),
      );
    });

    test('pages out of library order within a tier fail', () {
      final c2 = ContextCase(id: 'lib', query: 'q', corpus: 'public');
      final hits = [
        for (final id in ['page:a:1', 'page:c:1', 'page:b:1', 'r2', 'r1'])
          (id: id, bookId: bookOf[id], tier: ContextTier.library),
      ];
      expect(
        contextFailures(
          c2,
          hits: hits,
          total: 5,
          countsByBook: {'a': 2, 'b': 1, 'c': 1},
          plainPages: plainPages,
          plainRecords: plainRecords,
          bookOf: bookOf,
        ),
        [contains('pages are not in library order')],
      );
    });

    test('counts that differ from the hits fail', () {
      expect(
        contextFailures(
          c,
          hits: good,
          total: 5,
          countsByBook: {'a': 2, 'b': 1},
          plainPages: plainPages,
          plainRecords: plainRecords,
          bookOf: bookOf,
        ),
        [contains('countsByBook')],
      );
    });
  });
}
