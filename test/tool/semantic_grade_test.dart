import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../tool/searchbench/semantic/grade.dart';

const _dir = 'tool/searchbench/semantic';

void main() {
  group('grade', () {
    const relevant = {'r1', 'r2', 'r3'};

    test('the first relevant page moving up is better', () {
      expect(grade(['r1', 'x', 'x'], ['x', 'r1'], relevant), Verdict.better);
    });

    test('two more relevant pages is better, one more is same', () {
      expect(
        grade(['r1', 'r2', 'r3'], ['r1', 'x', 'x'], relevant),
        Verdict.better,
      );
      expect(
        grade(['r1', 'r2', 'x'], ['r1', 'x', 'x'], relevant),
        Verdict.same,
      );
    });

    test('the opposite of better is worse', () {
      expect(grade(['x', 'r1'], ['r1', 'x'], relevant), Verdict.worse);
      expect(
        grade(['r1', 'x', 'x'], ['r1', 'r2', 'r3'], relevant),
        Verdict.worse,
      );
    });

    test('better and worse at once is same', () {
      // The first relevant page moves up from rank 2 to 1, and two
      // relevant pages are lost.
      expect(
        grade(['r1', 'x', 'x', 'x', 'x'], ['x', 'r1', 'r2', 'r3'], relevant),
        Verdict.same,
      );
    });

    test('no relevant page on either side is same', () {
      expect(grade(['x', 'y'], ['y', 'x'], relevant), Verdict.same);
    });

    test('only the top 5 counts', () {
      expect(
        grade(['a', 'b', 'c', 'd', 'e', 'r1'], ['a'], relevant),
        Verdict.same,
      );
      expect(
        grade(
          ['a', 'b', 'c', 'd', 'r1'],
          ['a', 'b', 'c', 'd', 'e', 'r1'],
          relevant,
        ),
        Verdict.better,
      );
    });
  });

  test('every tuning question has relevant pages', () {
    final questions = _json('questions.json')! as List<Object?>;
    final judgments = loadJudgments('$_dir/judgments.json');
    expect(
      judgments.keys.toSet(),
      {for (final q in questions) (q! as Map)['id']},
    );
    expect(judgments.values.every((pages) => pages.isNotEmpty), isTrue);
  });

  test('held-out and no-answer ids do not reuse tuning ids', () {
    final heldOut = _json('heldout.json')! as Map<String, Object?>;
    final ids = [
      for (final key in ['heldOut', 'noAnswer'])
        for (final q in heldOut[key]! as List<Object?>) (q! as Map)['id'],
    ];
    expect(ids.toSet(), hasLength(30));
    expect(ids.every((id) => (id! as int) > 100), isTrue);
  });

  // The trial's ranked lists for multilingual-e5-small (SL-5 second pass),
  // regraded with this grader.
  group('reproduces the SL-5 trial', () {
    final trial = [
      for (final row in (_json('trial.json')! as Map)['questions'] as List)
        (
          id: (row as Map)['id'] as int,
          lists: {
            for (final system in ['text', 'hybrid', 'vector'])
              for (final MapEntry(:key, :value)
                  in (row[system] as Map<String, Object?>).entries)
                '$system.$key': (value! as List).cast<String>(),
          },
        ),
    ];
    final judgments = loadJudgments('$_dir/judgments.json');

    ({Map<Verdict, int> counts, List<int> worse}) regrade(String form) {
      final verdicts = {
        for (final row in trial)
          row.id: grade(
            row.lists['hybrid.$form']!,
            row.lists['text.$form']!,
            judgments[row.id]!,
          ),
      };
      return (
        counts: tally(verdicts.values),
        worse: [
          for (final MapEntry(:key, :value) in verdicts.entries)
            if (value == Verdict.worse) key,
        ],
      );
    }

    test('as typed: 12 better, 8 same, 0 worse', () {
      expect(regrade('question').counts, {
        Verdict.better: 12,
        Verdict.same: 8,
        Verdict.worse: 0,
      });
    });

    test('rules keyword: 8 better, 8 same, 4 worse (6, 7, 12, 18)', () {
      final r = regrade('keywords');
      expect(r.counts, {Verdict.better: 8, Verdict.same: 8, Verdict.worse: 4});
      expect(r.worse, [6, 7, 12, 18]);
    });

    test('vector top 5 holds a relevant page for 18 / 9 / 11 of 20 '
        '(English / German / Spanish)', () {
      int hits(String form) => trial
          .where((r) => r.lists['vector.$form']!.any(judgments[r.id]!.contains))
          .length;
      expect([hits('question'), hits('de'), hits('es')], [18, 9, 11]);
    });
  });
}

Object? _json(String name) =>
    jsonDecode(File('$_dir/$name').readAsStringSync());
