@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:test/test.dart';

import '../../tool/searchbench/src/corpus.dart';
import '../../tool/searchbench/src/engines.dart';
import '../../tool/searchbench/src/index_check.dart';
import '../../tool/searchbench/src/records.dart';

void main() {
  test('the public index cases hold', () {
    final books = loadCorpus('tool/searchbench/corpus');
    final dir = Directory.systemTemp.createTempSync('searchbench_index');
    addTearDown(() => dir.deleteSync(recursive: true));
    final disk = DiskEngine(dir.path);
    books.forEach(disk.addBook);
    final records = buildRecordIndex(generateRecords(books, 5000));
    final cases = [
      for (final c in loadIndexCases('tool/searchbench/golden.yaml'))
        if (c.corpus == 'public') c,
    ];
    expect(cases, isNotEmpty);
    for (final c in cases) {
      final report = checkIndex(c, records: records, pages: disk.collection);
      expect(report['result'], 'ok', reason: '${c.id}: ${report['failures']}');
    }
  });

  group('indexFailures', () {
    const plainPages = ['page:c:1', 'page:a:1', 'page:b:1'];
    const plainRecords = ['r2', 'r1'];
    const groupOf = {
      'page:c:1': 'c',
      'page:a:1': 'a',
      'page:b:1': 'b',
      'r1': 'a',
      'r2': null,
    };
    JudgedHit hit(String id) => (id: id, group: groupOf[id]);
    final good = [
      for (final id in ['r2', 'page:c:1', 'r1', 'page:a:1', 'page:b:1'])
        hit(id),
    ];

    List<String> judge(
      List<JudgedHit> hits, {
      int? total,
      Map<String, int> counts = const {'a': 2, 'b': 1, 'c': 1},
    }) =>
        indexFailures(
          hits: hits,
          groupOf: groupOf,
          total: total ?? hits.length,
          countsByGroup: counts,
          plainPages: plainPages,
          plainRecords: plainRecords,
        );

    test('a correct result has no failures', () {
      expect(judge(good), isEmpty);
    });

    test('a hit that repeats across pages fails', () {
      expect(
        judge([...good, good.last], total: 5),
        containsAll([contains('twice'), contains('total says 5')]),
      );
    });

    test('pages out of their own order fail', () {
      final swapped = [good[0], good[3], good[2], good[1], good[4]];
      expect(judge(swapped), [contains('pages are not in their own order')]);
    });

    test('a hit with the wrong group fails', () {
      final wrong = [...good.take(4), (id: 'page:b:1', group: 'a')];
      expect(judge(wrong), [contains('page:b:1 has group a')]);
    });

    test('counts that differ from the hits fail', () {
      expect(
        judge(good, counts: {'a': 2, 'b': 1}),
        [contains('countsByGroup')],
      );
    });
  });
}
