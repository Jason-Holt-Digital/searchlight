import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:searchlight/searchlight.dart';
import 'package:searchlight/src/disk/disk_collection_io.dart'
    show DiskFiles, debugReaderRetries, openDiskCollection, realDiskFiles;
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late String dir;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('disk_collection_test');
    dir = '${tmp.path}/index';
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  DiskPage page(int n, String text, [String alt = '']) =>
      DiskPage(n, {'text': text, 'alt': alt});

  List<(String, int)> found(
    DiskCollection c,
    String q, {
    Set<String>? groups,
  }) => [
    for (final hit
        in c.search(Query.parse(q), groups: groups, limit: 1 << 30).hits)
      (hit.group, hit.page),
  ];

  Set<(String, int)> foundSet(DiskCollection c, String q) =>
      found(c, q).toSet();

  group('reading pages', () {
    test('readPages equals pageText for every page, batched or merged', () {
      final random = Random(3);
      final pages = [
        for (var n = 1; n <= 70; n++)
          if (n % 7 != 0)
            DiskPage(n, {
              'text': 'page $n ${random.nextInt(1000)}',
              'alt': n.isEven ? 'alt $n' : '',
            }),
      ];
      final c = DiskCollection.open(dir);
      for (var b = 0; b * 32 < pages.length; b++) {
        c.putBatch('book', b, pages.skip(b * 32).take(32).toList());
      }
      void check() {
        final numbers = c.pageNumbers('book');
        expect(numbers, [for (final p in pages) p.number]);
        final read = c.readPages('book', [for (var n = 0; n <= 80; n++) n]);
        expect(read.keys, numbers);
        for (final n in numbers) {
          expect(read[n], c.pageText('book', n));
        }
      }

      check();
      c.finishGroup('book');
      check();
    });

    test('pages the collection lacks are left out, keys ascending', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('book', [page(2, 'two'), page(5, 'five')]);
      expect(c.readPages('book', [9, 5, 1, 2]).keys, [2, 5]);
      expect(c.readPages('book', const []), isEmpty);
      expect(c.readPages('missing', [1]), isEmpty);
      expect(c.pageNumbers('missing'), isEmpty);
    });
  });
  group('matching', () {
    test('"magic missile" matches only the adjacent words', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('book', [
          page(1, 'She casts magic missile at the door.'),
          page(2, 'Magic is not a missile.'),
          page(3, 'A missile, magic or not.'),
          page(4, 'Magic missiles fly.'),
        ]);

      // Page 4 matches too: "missiles" stems to the same word.
      expect(foundSet(c, '"magic missile"'), {('book', 1), ('book', 4)});
      final hit = c
          .search(Query.parse('"magic missile"'))
          .hits
          .firstWhere((h) => h.page == 1);
      expect(hit.matches, {
        'text': [(start: 10, end: 15), (start: 16, end: 23)],
      });
    });

    test('reads the query with its own tokenizer', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('book', [page(1, 'The wolves were running.')]);

      final plain = Tokenizer();
      expect(
        c.search(Query.parse('"runs"', tokenizer: plain)).hits.single.page,
        1,
      );

      final literal = DiskCollection.open('$dir-plain', tokenizer: plain)
        ..replaceGroup('book', [
          page(1, 'The wolves were running.'),
          page(2, 'Wolves run.'),
        ]);
      expect(found(literal, '"running"'), [('book', 1)]);
      expect(found(literal, '"wolves run"'), [('book', 2)]);
    });

    test('match ranges that overlap merge into one', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('book', [page(1, 'boards-basics and bats')]);

      // "b" begins "boards", "basics" and the joined "boardsbasics".
      expect(c.search(Query.parse('b')).hits.single.matches, {
        'text': [(start: 0, end: 13), (start: 18, end: 22)],
      });
    });

    test('a page matches when one field satisfies the whole query', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('book', [
          page(1, 'gridbased movement', 'grid based'),
          page(2, 'the grid', 'unrelated words'),
        ]);

      expect(foundSet(c, 'grid'), {('book', 1), ('book', 2)});
      expect(c.search(Query.parse('grid')).hits.first.page, 1);
      expect(foundSet(c, 'grid movement'), isEmpty);
      expect(foundSet(c, 'gridbased movement'), {('book', 1)});
    });

    test('the last word matches as a prefix and stop-word queries work', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('book', [
          page(1, 'A fireball explodes.'),
          page(2, 'Fire and ice.'),
          page(3, 'The end.'),
        ]);

      expect(foundSet(c, 'fireb'), {('book', 1)});
      expect(foundSet(c, 'fire'), {('book', 1), ('book', 2)});
      expect(foundSet(c, 'the'), {('book', 3)});
      expect(found(c, '?!'), isEmpty);
    });

    test('pages match exactly where Query.matches says they do', () {
      final random = Random(7);
      const words = [
        'magic',
        'missile',
        'fire',
        'ball',
        'fireball',
        'dragon',
        'dragons',
        'grid-based',
        'the',
        'of',
        'a',
        'Éowyn',
        'eowyn',
        'spells',
        'spell',
        'running',
        'runs',
        'd12+',
        'hit',
        'points',
        "owlbear's",
      ];
      String text(int n) => [
        for (var i = 0; i < n; i++) words[random.nextInt(words.length)],
      ].join(random.nextBool() ? ' ' : ', ');
      final books = {
        for (var b = 0; b < 4; b++)
          'book$b': [
            for (var p = 1; p <= 25; p++)
              page(p, text(random.nextInt(12)), text(random.nextInt(3))),
          ],
      };
      final c = DiskCollection.open(dir);
      books.forEach(c.replaceGroup);

      final queries = <String>[
        for (var i = 0; i < 200; i++)
          switch (random.nextInt(4)) {
            0 => '"${text(2)}"',
            1 => words[random.nextInt(words.length)].substring(0, 1),
            _ => text(1 + random.nextInt(3)),
          },
      ];
      for (final q in queries) {
        final query = Query.parse(q);
        final expected = {
          for (final MapEntry(key: id, value: pages) in books.entries)
            for (final p in pages)
              if (p.fields.values.any(query.matches)) (id, p.number),
        };
        expect(foundSet(c, q), expected, reason: q);
      }
    });

    test('every match range covers a word the query asked for', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('book', [
          page(1, 'Éowyn casts fire-ball; the fireballs hit the owlbear.'),
          page(2, 'Grid-based fire ball rules.', 'grid based'),
        ]);
      final tokenizer = Tokenizer(stemming: true);
      for (final q in ['eowyn fireb', '"fire ball"', 'grid based', 'hit']) {
        final query = Query.parse(q);
        final asked = [
          for (final clause in query.clauses) ...clause.tokens,
        ];
        final result = c.search(query);
        expect(result.hits, isNotEmpty, reason: q);
        for (final hit in result.hits) {
          final fields = c.pageText(hit.group, hit.page)!;
          for (final MapEntry(key: field, value: ranges)
              in hit.matches.entries) {
            for (final r in ranges) {
              final word = fields[field]!.substring(r.start, r.end);
              final term = tokenizer.analyze(word).first.term;
              expect(
                asked.any((t) => term.startsWith(t.term)),
                isTrue,
                reason: '$q: "$word" in $field',
              );
            }
          }
        }
      }
    });
  });

  group('ranking and paging', () {
    test('scores use the whole collection, so a group filter keeps them', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('a', [page(1, 'dragon dragon'), page(2, 'lair')])
        ..replaceGroup('b', [page(1, 'dragon'), page(2, 'cave')]);

      final all = c.search(Query.parse('dragon'));
      expect(
        [for (final h in all.hits) (h.group, h.page)],
        [('a', 1), ('b', 1)],
      );
      expect(all.countsByGroup, {'a': 1, 'b': 1});
      final onlyB = c.search(Query.parse('dragon'), groups: {'b'});
      expect(onlyB.hits.single.score, all.hits[1].score);
      expect(onlyB.total, 1);
    });

    test('cursor pages return every hit once, in order', () {
      final c = DiskCollection.open(dir);
      for (final g in ['x', 'y', 'z']) {
        c.replaceGroup(g, [
          for (var p = 1; p <= 7; p++) page(p, 'rune ' * (p % 3 + 1)),
        ]);
      }
      final everything = found(c, 'rune');
      expect(everything, hasLength(21));

      final paged = <(String, int)>[];
      DiskCursor? after;
      do {
        final result = c.search(Query.parse('rune'), limit: 4, after: after);
        expect(result.total, 21);
        paged.addAll([for (final h in result.hits) (h.group, h.page)]);
        after = result.next;
      } while (after != null);
      expect(paged, everything);
    });

    test('cursors can continue after any hit', () {
      final c = DiskCollection.open(dir);
      for (final g in ['x', 'y', 'z']) {
        c.replaceGroup(g, [
          for (var p = 1; p <= 5; p++) page(p, 'rune ' * (p % 3 + 1)),
        ]);
      }
      List<(String, int)> ids(DiskSearchResult r) => [
        for (final h in r.hits) (h.group, h.page),
      ];
      final everything = ids(c.search(Query.parse('rune'), limit: 100));

      final paged = <(String, int)>[];
      DiskCursor? after;
      do {
        final r = c.search(Query.parse('rune'), limit: 4, after: after);
        // Use only the first two hits of each page.
        final used = r.hits.take(2).toList();
        paged.addAll([for (final h in used) (h.group, h.page)]);
        after = used.isEmpty ? null : r.cursorAfter(used.last);
      } while (after != null);
      expect(paged, everything);
    });

    test('cursorAfter rejects a hit from another page', () {
      final c = DiskCollection.open(dir)..replaceGroup('a', [page(1, 'rune')]);
      final first = c.search(Query.parse('rune'));
      final second = c.search(Query.parse('rune'));
      expect(() => second.cursorAfter(first.hits.single), throwsArgumentError);
    });

    test('a cursor from an earlier state throws StateError', () {
      final writes = <String, void Function(DiskCollection)>{
        'finishGroup': (c) => c.finishGroup('w'),
        'replaceGroup': (c) => c.replaceGroup('w', [page(1, 'other')]),
      };
      for (final MapEntry(key: name, value: write) in writes.entries) {
        final path = '${tmp.path}/$name';
        final c = DiskCollection.open(path)
          ..replaceGroup('x', [for (var p = 1; p <= 7; p++) page(p, 'rune')])
          ..putBatch('w', 0, [page(1, 'other')]);
        final reader = DiskCollection.open(path);
        final first = reader.search(Query.parse('rune'), limit: 4);
        expect(first.next, isNotNull);

        write(c);
        // The reader still holds the state the cursor came from.
        final second = reader.search(
          Query.parse('rune'),
          limit: 4,
          after: first.next,
        );
        expect(second.hits, hasLength(3), reason: name);

        reader.refresh();
        expect(
          () => reader.search(Query.parse('rune'), after: first.next),
          throwsStateError,
          reason: name,
        );
        final again = c.search(Query.parse('rune'), limit: 4);
        expect(
          () => c.search(Query.parse('rune'), after: again.next),
          returnsNormally,
        );
        expect(
          () => c.search(Query.parse('rune'), after: first.next),
          throwsStateError,
          reason: name,
        );
      }
    });
  });

  group('groups', () {
    test('batches are searchable at once and merge to the same index', () {
      final pages = [
        for (var p = 1; p <= 10; p++)
          page(p, 'page $p of the ${p.isEven ? 'even' : 'odd'} dragon'),
      ];
      final c = DiskCollection.open(dir)
        ..putBatch('book', 0, pages.sublist(0, 4));
      expect(found(c, 'dragon'), hasLength(4));
      expect(c.groups['book']!.batches, [0]);
      c
        ..putBatch('book', 1, pages.sublist(4, 8))
        ..putBatch('book', 2, pages.sublist(8));
      expect(c.groups['book']!.complete, isFalse);
      expect(c.groups['book']!.batches, [0, 1, 2]);
      final beforeMerge = c.search(Query.parse('even dragon'), limit: 100);

      c.finishGroup('book');
      expect(c.groups['book']!.complete, isTrue);
      expect(c.groups['book']!.batches, isEmpty);
      expect(c.groups['book']!.pages, 10);
      final merged = c.search(Query.parse('even dragon'), limit: 100);

      final whole = DiskCollection.open('${tmp.path}/whole')
        ..replaceGroup('book', pages);
      final reference = whole.search(Query.parse('even dragon'), limit: 100);
      String describe(DiskSearchResult r) => [
        for (final h in r.hits) '${h.page} ${h.score} ${h.matches}',
      ].join('\n');
      expect(describe(merged), describe(reference));
      expect(describe(beforeMerge), describe(reference));
      expect(c.pageText('book', 9), whole.pageText('book', 9));
      expect(Directory('$dir/segments').listSync(), hasLength(1));
    });

    test('batches whose fields come in another order merge correctly', () {
      final c = DiskCollection.open(dir)
        ..putBatch('book', 0, [
          DiskPage(1, const {'alt': 'grid based', 'text': 'gridbased map'}),
        ])
        ..putBatch('book', 1, [
          DiskPage(2, const {'text': 'a grid of rooms'}),
          DiskPage(3, const {'note': 'grid', 'text': 'map'}),
        ])
        ..finishGroup('book');

      expect(foundSet(c, 'grid'), {('book', 1), ('book', 2), ('book', 3)});
      expect(foundSet(c, 'map'), {('book', 1), ('book', 3)});
      expect(c.pageText('book', 3), {'note': 'grid', 'text': 'map'});
      final hit = c
          .search(Query.parse('grid'))
          .hits
          .singleWhere((h) => h.page == 1);
      expect(hit.matches, {
        'alt': [(start: 0, end: 4)],
        'text': [(start: 0, end: 9)],
      });
    });

    test('a complete group refuses batches; page numbers stay unique', () {
      final c = DiskCollection.open(dir)
        ..replaceGroup('book', [page(1, 'one')])
        ..putBatch('other', 0, [page(1, 'one')]);
      expect(
        () => c.putBatch('book', 1, [page(2, 'two')]),
        throwsStateError,
      );
      expect(
        () => c.putBatch('other', 1, [page(1, 'again')]),
        throwsArgumentError,
      );
      expect(
        () => c.replaceGroup('book', [page(3, 'x'), page(3, 'y')]),
        throwsArgumentError,
      );
      expect(() => c.finishGroup('missing'), throwsStateError);
    });

    test('replaying any write gives the same state', () {
      final pages = [for (var p = 1; p <= 6; p++) page(p, 'storm giant $p')];
      final ops = <String, void Function(DiskCollection)>{
        'putBatch': (c) => c.putBatch('b', 1, pages.sublist(3)),
        'finishGroup': (c) => c.finishGroup('b'),
        'replaceGroup': (c) => c.replaceGroup('a', pages.sublist(0, 2)),
        'removeGroup': (c) => c.removeGroup('a'),
      };
      for (final MapEntry(key: name, value: op) in ops.entries) {
        final path = '${tmp.path}/$name';
        final c = DiskCollection.open(path)
          ..replaceGroup('a', [page(1, 'storm')])
          ..putBatch('b', 0, pages.sublist(0, 3));
        op(c);
        final once = _snapshot(DiskCollection.open(path));
        op(c);
        expect(_snapshot(DiskCollection.open(path)), once, reason: name);
        expect(_snapshot(c), once, reason: name);
      }
    });
  });

  group('crash safety', () {
    // Base state: complete group a, group b with batches 0 and 1.
    void base(DiskCollection c) => c
      ..replaceGroup('a', [page(1, 'ancient red dragon'), page(2, 'lair')])
      ..putBatch('b', 0, [page(1, 'blue dragon')])
      ..putBatch('b', 1, [page(2, 'dragon turtle')]);
    const before = {
      'a': {
        'complete': true,
        'batches': <int>[],
        'pages': {1: 'ancient red dragon', 2: 'lair'},
      },
      'b': {
        'complete': false,
        'batches': [0, 1],
        'pages': {1: 'blue dragon', 2: 'dragon turtle'},
      },
    };
    final ops = <String, (void Function(DiskCollection), Map<String, Object>)>{
      'replace new group': (
        (c) => c.replaceGroup('c', [page(1, 'dragon egg')]),
        {
          ...before,
          'c': {
            'complete': true,
            'batches': <int>[],
            'pages': {1: 'dragon egg'},
          },
        },
      ),
      'replace existing group': (
        (c) => c.replaceGroup('a', [page(7, 'dragon hoard')]),
        {
          ...before,
          'a': {
            'complete': true,
            'batches': <int>[],
            'pages': {7: 'dragon hoard'},
          },
        },
      ),
      'put batch': (
        (c) => c.putBatch('b', 2, [page(3, 'dragon wing')]),
        {
          ...before,
          'b': {
            'complete': false,
            'batches': [0, 1, 2],
            'pages': {1: 'blue dragon', 2: 'dragon turtle', 3: 'dragon wing'},
          },
        },
      ),
      'replay batch': (
        (c) => c.putBatch('b', 1, [page(2, 'drake')]),
        {
          ...before,
          'b': {
            'complete': false,
            'batches': [0, 1],
            'pages': {1: 'blue dragon', 2: 'drake'},
          },
        },
      ),
      'finish group': (
        (c) => c.finishGroup('b'),
        {
          ...before,
          'b': {
            'complete': true,
            'batches': <int>[],
            'pages': {1: 'blue dragon', 2: 'dragon turtle'},
          },
        },
      ),
      'remove group': (
        (c) => c.removeGroup('a'),
        {'b': before['b']!},
      ),
    };
    const words = [
      'ancient',
      'red',
      'dragon',
      'lair',
      'blue',
      'turtle',
      'egg',
      'hoard',
      'wing',
      'drake',
    ];

    // The groups, every page's text, and the pages each word finds, as the
    // state literal says.
    Map<String, Object> expected(Map<String, Object> state) => {
      'groups': state,
      'hits': {
        for (final word in words)
          word: [
            for (final MapEntry(key: id, value: group) in state.entries)
              for (final MapEntry(key: n, value: text)
                  in ((group as Map)['pages'] as Map<int, String>).entries)
                if (text.split(' ').contains(word)) '$id#$n',
          ]..sort(),
      },
    };

    // The same, read back from the collection.
    Map<String, Object> observed(DiskCollection c) => {
      'groups': {
        for (final MapEntry(key: id, value: g) in c.groups.entries)
          id: {
            'complete': g.complete,
            'batches': g.batches,
            'pages': {
              for (var n = 1; n <= 9; n++)
                if (c.pageText(id, n) case final fields?) n: fields['text'],
            },
          },
      },
      'hits': {
        for (final word in words)
          word: [for (final (id, n) in found(c, word)) '$id#$n']..sort(),
      },
    };

    for (final MapEntry(key: name, value: (op, after)) in ops.entries) {
      test('a write that stops at any step leaves a whole state: $name', () {
        var crashes = 0;
        for (var step = 0; ; step++) {
          final path = '${tmp.path}/crash$step';
          base(DiskCollection.open(path));
          expect(observed(DiskCollection.open(path)), expected(before));
          final failing = openDiskCollection(path, files: _FailingFiles(step));
          try {
            op(failing);
          } on _Crash {
            crashes++;
            final reopened = DiskCollection.open(path);
            expect(
              observed(reopened),
              anyOf(equals(expected(before)), equals(expected(after))),
              reason: 'step $step',
            );
            // The next write succeeds and leaves only live files.
            reopened.replaceGroup('z', [page(1, 'dragon')]);
            final files = Directory('$path/segments').listSync();
            expect(
              files,
              hasLength(
                reopened.groups.values.fold<int>(
                  0,
                  (n, g) => n + (g.complete ? 1 : g.batches.length),
                ),
              ),
            );
            continue;
          }
          // The write had fewer steps than [step], so it completed.
          expect(observed(DiskCollection.open(path)), expected(after));
          break;
        }
        expect(crashes, greaterThan(1));
      });
    }
  });

  group('damage', () {
    File segment() =>
        Directory('$dir/segments').listSync().whereType<File>().single;

    // Overwrites section [id] of the only segment with 0xFF bytes, which
    // no varint, offset, or UTF-8 string of a whole file holds there.
    void fillSection(int id, [File? damaged]) {
      final file = damaged ?? segment();
      final bytes = file.readAsBytesSync();
      final data = ByteData.sublistView(bytes);
      for (var i = 0; i < data.getUint32(8, Endian.little); i++) {
        if (data.getUint32(16 + i * 12, Endian.little) != id) continue;
        final offset = data.getUint32(20 + i * 12, Endian.little);
        final length = data.getUint32(24 + i * 12, Endian.little);
        bytes.fillRange(offset, offset + length, 0xff);
      }
      file.writeAsBytesSync(bytes);
    }

    final damage = <String, void Function()>{
      'segment cut to half': () {
        final bytes = segment().readAsBytesSync();
        segment().writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      },
      'segment magic overwritten': () {
        final bytes = segment().readAsBytesSync()..fillRange(0, 4, 0);
        segment().writeAsBytesSync(bytes);
      },
      'section count far past the end': () {
        final bytes = segment().readAsBytesSync();
        ByteData.sublistView(bytes).setUint32(8, 0x7fffffff, Endian.little);
        segment().writeAsBytesSync(bytes);
      },
      'dictionary bytes overwritten': () => fillSection(3),
      'postings bytes overwritten': () => fillSection(5),
      'stored text overwritten': () => fillSection(6),
      'manifest of garbage': () =>
          File('$dir/manifest.json').writeAsStringSync('{"format": 1, ['),
      'manifest names a missing segment': () => segment().deleteSync(),
    };

    for (final MapEntry(key: name, value: hurt) in damage.entries) {
      test('$name: drops the pages, needsRebuild, replacing recovers', () {
        DiskCollection.open(dir)
            .replaceGroup('a', [page(1, 'ancient dragon'), page(2, 'lair')]);
        hurt();

        final c = DiskCollection.open(dir);
        // A search reads the dictionary and postings, pageText the stored
        // text.
        expect(
          () {
            found(c, 'ancient dragon');
            c.pageText('a', 1);
          },
          returnsNormally,
        );
        expect(found(c, 'dragon'), isEmpty);
        expect(c.pageText('a', 1), isNull);
        expect(c.needsRebuild, isTrue);
        // A damaged manifest loses every group; a damaged segment keeps its
        // group, empty and incomplete.
        expect(c.groups['a']?.pages ?? 0, 0);
        expect(c.groups['a']?.complete ?? false, isFalse);

        c.replaceGroup('a', [page(1, 'dragon')]);
        expect(c.needsRebuild, isFalse);
        expect(foundSet(c, 'dragon'), {('a', 1)});
        final reopened = DiskCollection.open(dir);
        expect(reopened.needsRebuild, isFalse);
        expect(foundSet(reopened, 'dragon'), {('a', 1)});
        expect(Directory('$dir/segments').listSync(), hasLength(1));
      });
    }

    final manifestEdits = <String, String Function(String)>{
      'a file name outside segments/': (m) =>
          m.replaceFirst(RegExp(r'"\d+\.seg"'), '"../escape.seg"'),
      'negative pages': (m) =>
          m.replaceFirst(RegExp(r'"pages":\d+'), '"pages":-1'),
      'negative tokens': (m) =>
          m.replaceFirst(RegExp(r'"tokens":\d+'), '"tokens":-1'),
      'negative next': (m) =>
          m.replaceFirst(RegExp(r'"next":\d+'), '"next":-1'),
      'negative batch': (m) => m.replaceFirst('"0":', '"-1":'),
    };
    for (final MapEntry(key: name, value: edit) in manifestEdits.entries) {
      test('a manifest with $name reports needsRebuild', () {
        DiskCollection.open(dir).replaceGroup('a', [page(1, 'dragon')]);
        final manifest = File('$dir/manifest.json');
        final edited = edit(manifest.readAsStringSync());
        expect(edited, isNot(manifest.readAsStringSync()));
        manifest.writeAsStringSync(edited);

        final c = DiskCollection.open(dir);
        expect(c.needsRebuild, isTrue);
        expect(c.groups, isEmpty);
        expect(found(c, 'dragon'), isEmpty);
      });
    }

    test('readers skip a section kind they do not know', () {
      DiskCollection.open(dir).replaceGroup('a', [page(1, 'ancient dragon')]);
      final old = segment().readAsBytesSync();
      final count = ByteData.sublistView(old).getUint32(8, Endian.little);
      final tableEnd = 16 + count * 12;
      final grown = Uint8List(old.length + 12 + 4)
        ..setRange(0, 16, old)
        ..setRange(tableEnd + 12, old.length + 12, old, tableEnd)
        ..fillRange(old.length + 12, old.length + 16, 0xab);
      final from = ByteData.sublistView(old);
      final to = ByteData.sublistView(grown)
        ..setUint32(8, count + 1, Endian.little);
      for (var i = 0; i < count; i++) {
        final at = 16 + i * 12;
        to
          ..setUint32(at, from.getUint32(at, Endian.little), Endian.little)
          ..setUint32(
            at + 4,
            from.getUint32(at + 4, Endian.little) + 12,
            Endian.little,
          )
          ..setUint32(
            at + 8,
            from.getUint32(at + 8, Endian.little),
            Endian.little,
          );
      }
      to
        ..setUint32(tableEnd, 99, Endian.little)
        ..setUint32(tableEnd + 4, old.length + 12, Endian.little)
        ..setUint32(tableEnd + 8, 4, Endian.little);
      segment().writeAsBytesSync(grown);

      final c = DiskCollection.open(dir);
      expect(foundSet(c, '"ancient dragon"'), {('a', 1)});
      expect(c.pageText('a', 1), {'text': 'ancient dragon', 'alt': ''});
      expect(c.needsRebuild, isFalse);
    });

    group('in one group', () {
      File segmentOf(String group, int batch) {
        final manifest = jsonDecode(
          File('$dir/manifest.json').readAsStringSync(),
        ) as Map<String, Object?>;
        final groups = manifest['groups']! as Map<String, Object?>;
        final files =
            (groups[group]! as Map<String, Object?>)['files']!
                as Map<String, Object?>;
        final file = files['$batch']! as Map<String, Object?>;
        return File('$dir/segments/${file['name']}');
      }

      final damage = <String, void Function(File)>{
        'missing': (file) => file.deleteSync(),
        'damaged': (file) =>
            file.writeAsBytesSync(file.readAsBytesSync().sublist(0, 20)),
      };

      test('a cursor from before a drop throws StateError', () {
        final c = DiskCollection.open(dir)
          ..replaceGroup('a', [page(1, 'dragon'), page(2, 'dragon')])
          ..replaceGroup('b', [page(1, 'dragon')]);
        final first = c.search(Query.parse('dragon'), limit: 1);
        segmentOf('b', 0).deleteSync();

        expect(
          () => c.search(Query.parse('dragon'), after: first.next),
          throwsStateError,
        );
        expect(foundSet(c, 'dragon'), {('a', 1), ('a', 2)});
      });

      test('a write that throws after a drop still records it', () {
        DiskCollection.open(dir)
          ..putBatch('a', 0, [page(1, 'dragon zero')])
          ..putBatch('a', 1, [page(2, 'dragon one')]);
        segmentOf('a', 0).deleteSync();

        expect(
          () => DiskCollection.open(dir).putBatch('a', 2, [page(2, 'again')]),
          throwsArgumentError,
        );
        final reopened = DiskCollection.open(dir);
        expect(reopened.needsRebuild, isTrue);
        expect(reopened.groups['a']!.batches, [1]);
      });

      test('a write keeps its own error when the drop commit also fails', () {
        DiskCollection.open(dir)
          ..putBatch('a', 0, [page(1, 'dragon zero')])
          ..putBatch('a', 1, [page(2, 'dragon one')]);
        segmentOf('a', 0).deleteSync();

        final c = openDiskCollection(dir, files: _FailingFiles(0));
        expect(
          () => c.putBatch('a', 2, [page(2, 'again')]),
          throwsArgumentError,
        );
        expect(DiskCollection.open(dir).needsRebuild, isFalse);

        found(c, 'dragon');
        expect(DiskCollection.open(dir).needsRebuild, isTrue);
      });

      test(
        'a search whose drop commit fails still reads; a later one commits',
        () {
          DiskCollection.open(dir)
            ..replaceGroup('a', [page(1, 'dragon')])
            ..replaceGroup('b', [page(1, 'dragon')]);
          segmentOf('a', 0).deleteSync();

          final c = openDiskCollection(dir, files: _FailingFiles(0));
          expect(foundSet(c, 'dragon'), {('b', 1)});
          expect(c.needsRebuild, isTrue);
          expect(DiskCollection.open(dir).needsRebuild, isFalse);

          expect(foundSet(c, 'dragon'), {('b', 1)});
          expect(DiskCollection.open(dir).needsRebuild, isTrue);
        },
      );

      test(
        'a read-only collection reads past a damaged group',
        () {
          DiskCollection.open(dir)
            ..replaceGroup('a', [page(1, 'dragon')])
            ..replaceGroup('b', [page(1, 'dragon')]);
          segmentOf('a', 0).writeAsBytesSync([0]);
          Process.runSync('chmod', ['-R', 'a-w', dir]);
          addTearDown(() => Process.runSync('chmod', ['-R', 'u+w', dir]));

          final c = DiskCollection.open(dir);
          expect(foundSet(c, 'dragon'), {('b', 1)});
          expect(c.needsRebuild, isTrue);
          expect(c.pageText('b', 1), {'text': 'dragon', 'alt': ''});
          expect(foundSet(c, 'dragon'), {('b', 1)});
        },
        testOn: '!windows',
      );

      test('a reader with a stale manifest keeps a group whose file was '
          'replaced', () {
        DiskCollection.open(dir).replaceGroup('a', [page(1, 'dragon')]);
        final old = segmentOf('a', 0);
        final bytes = old.readAsBytesSync();
        final reader = DiskCollection.open(dir);
        DiskCollection.open(dir).replaceGroup('a', [page(1, 'red dragon')]);
        // The writer swept the old file. Leave a damaged copy behind, as a
        // sweep that Windows refused would before the file was damaged.
        old.writeAsBytesSync(bytes.sublist(0, 20));

        expect(foundSet(reader, 'dragon'), {('a', 1)});
        expect(reader.needsRebuild, isFalse);
        expect(reader.groups['a']!.complete, isTrue);
        expect(DiskCollection.open(dir).needsRebuild, isFalse);
      });

      test('readPages and pageNumbers with a stale manifest reread it when '
          'a writer swept the file', () {
        DiskCollection.open(dir).replaceGroup('a', [page(1, 'dragon')]);
        final readers = [DiskCollection.open(dir), DiskCollection.open(dir)];
        DiskCollection.open(dir).replaceGroup('a', [page(2, 'red dragon')]);

        final before = debugReaderRetries;
        expect(readers[0].readPages('a', [1, 2]), {
          2: {'text': 'red dragon', 'alt': ''},
        });
        expect(readers[1].pageNumbers('a'), [2]);
        expect(debugReaderRetries, before + 2);
        for (final r in readers) {
          expect(r.needsRebuild, isFalse);
        }
      });

      for (final damaged in [0, 1, 2]) {
        test('finishGroup over postings of batch $damaged of 3 damaged in the '
            'merge drops only that batch', () {
          final words = ['zero', 'one', 'two'];
          final writer = DiskCollection.open(dir)
            ..replaceGroup('b', [page(1, 'dragon')]);
          for (var i = 0; i < 3; i++) {
            writer.putBatch('a', i, [page(i + 1, 'dragon ${words[i]}')]);
          }
          fillSection(5, segmentOf('a', damaged));

          DiskCollection.open(dir).finishGroup('a');
          final reopened = DiskCollection.open(dir);
          final kept = [
            for (var i = 0; i < 3; i++)
              if (i != damaged) i,
          ];
          expect(reopened.needsRebuild, isTrue);
          expect(reopened.groups['a']!.batches, kept);
          expect(
            foundSet(reopened, 'dragon'),
            {('b', 1), for (final i in kept) ('a', i + 1)},
          );
        });
      }
      for (final MapEntry(key: name, value: hurt) in damage.entries) {
        test('putBatch over a $name batch drops only that batch', () {
          DiskCollection.open(dir)
            ..replaceGroup('b', [page(1, 'dragon')])
            ..putBatch('a', 0, [page(1, 'dragon zero')])
            ..putBatch('a', 1, [page(2, 'dragon one')]);
          hurt(segmentOf('a', 0));

          final c = DiskCollection.open(dir)
            ..putBatch('a', 2, [page(3, 'dragon two')]);
          expect(c.needsRebuild, isTrue);
          final reopened = DiskCollection.open(dir);
          expect(reopened.needsRebuild, isTrue);
          expect(reopened.groups['a']!.batches, [1, 2]);
          expect(
            foundSet(reopened, 'dragon'),
            {('b', 1), ('a', 2), ('a', 3)},
          );

          // The group cannot be finished until the dropped batch is put again.
          reopened.finishGroup('a');
          expect(reopened.groups['a']!.complete, isFalse);
          expect(DiskCollection.open(dir).needsRebuild, isTrue);

          reopened
            ..putBatch('a', 0, [page(1, 'dragon zero')])
            ..finishGroup('a');
          expect(reopened.needsRebuild, isFalse);
          final healed = DiskCollection.open(dir);
          expect(healed.needsRebuild, isFalse);
          expect(healed.groups['a']!.complete, isTrue);
          expect(
            foundSet(healed, 'dragon'),
            {('b', 1), ('a', 1), ('a', 2), ('a', 3)},
          );
          expect(Directory('$dir/segments').listSync(), hasLength(2));
        });

        test('finishGroup over a $name batch drops only that batch', () {
          DiskCollection.open(dir)
            ..replaceGroup('b', [page(1, 'dragon')])
            ..putBatch('a', 0, [page(1, 'dragon zero')])
            ..putBatch('a', 1, [page(2, 'dragon one')]);
          hurt(segmentOf('a', 1));

          final c = DiskCollection.open(dir)..finishGroup('a');
          expect(c.needsRebuild, isTrue);
          final reopened = DiskCollection.open(dir);
          expect(reopened.needsRebuild, isTrue);
          expect(reopened.groups['a']!.complete, isFalse);
          expect(reopened.groups['a']!.batches, [0]);
          expect(foundSet(reopened, 'dragon'), {('b', 1), ('a', 1)});
        });

        test('readPages and pageNumbers over a $name batch drop it, like '
            'pageText', () {
          DiskCollection.open(dir)
            ..putBatch('a', 0, [page(1, 'dragon zero')])
            ..putBatch('a', 1, [page(2, 'dragon one')]);
          hurt(segmentOf('a', 0));

          final c = DiskCollection.open(dir);
          expect(c.readPages('a', [1, 2]), {
            2: {'text': 'dragon one', 'alt': ''},
          });
          expect(c.needsRebuild, isTrue);
          expect(c.pageNumbers('a'), [2]);
          expect(c.groups['a']!.batches, [1]);
          final reopened = DiskCollection.open(dir);
          expect(reopened.needsRebuild, isTrue);
          expect(reopened.groups['a']!.batches, [1]);

          final fresh = DiskCollection.open(dir);
          hurt(segmentOf('a', 1));
          expect(fresh.pageNumbers('a'), isEmpty);
          expect(fresh.groups['a']!.batches, isEmpty);
        });

        test('a search over a $name group keeps the other groups', () {
          DiskCollection.open(dir)
            ..replaceGroup('a', [page(1, 'dragon')])
            ..replaceGroup('b', [page(1, 'dragon')]);
          hurt(segmentOf('a', 0));

          final c = DiskCollection.open(dir);
          expect(foundSet(c, 'dragon'), {('b', 1)});
          expect(c.needsRebuild, isTrue);
          expect(c.groups['a']!.pages, 0);
          expect(c.groups['a']!.complete, isFalse);
          final reopened = DiskCollection.open(dir);
          expect(reopened.needsRebuild, isTrue);
          expect(foundSet(reopened, 'dragon'), {('b', 1)});

          reopened.replaceGroup('a', [page(1, 'dragon')]);
          expect(reopened.needsRebuild, isFalse);
          expect(DiskCollection.open(dir).needsRebuild, isFalse);
          expect(Directory('$dir/segments').listSync(), hasLength(2));
        });
      }
    });
  });

  test('a subclass written for 0.4.0 compiles and reads pages through '
      'pageText', () {
    final c = _OnlyPageText();
    expect(c.readPages('g', [3, 2, 2, 1]), {
      1: {'text': 'one'},
      2: {'text': 'two'},
    });
    expect(() => c.pageNumbers('g'), throwsUnsupportedError);
  });

  group('format', () {
    test('another manifest format reports needsRebuild and opens empty', () {
      DiskCollection.open(dir).replaceGroup('a', [page(1, 'dragon')]);
      final manifest = File('$dir/manifest.json');
      manifest.writeAsStringSync(
        manifest.readAsStringSync().replaceFirst('"format":1', '"format":99'),
      );

      final c = DiskCollection.open(dir);
      expect(c.needsRebuild, isTrue);
      expect(c.groups, isEmpty);
      expect(found(c, 'dragon'), isEmpty);

      c.replaceGroup('b', [page(1, 'dragon')]);
      final reopened = DiskCollection.open(dir);
      expect(reopened.needsRebuild, isFalse);
      expect(foundSet(reopened, 'dragon'), {('b', 1)});
      expect(Directory('$dir/segments').listSync(), hasLength(1));
    });

    test('a segment of another version reports needsRebuild when read', () {
      DiskCollection.open(dir).replaceGroup('a', [page(1, 'dragon')]);
      final segment = Directory('$dir/segments').listSync().single as File;
      final bytes = segment.readAsBytesSync();
      ByteData.sublistView(bytes).setUint32(4, 2, Endian.little);
      segment.writeAsBytesSync(bytes);

      final c = DiskCollection.open(dir);
      expect(found(c, 'dragon'), isEmpty);
      expect(c.needsRebuild, isTrue);
      expect(c.groups['a']!.pages, 0);
    });

    test('another analyzer reports needsRebuild', () {
      DiskCollection.open(dir).replaceGroup('a', [page(1, 'dragons')]);

      expect(DiskCollection.open(dir).needsRebuild, isFalse);
      expect(
        DiskCollection.open(dir, tokenizer: Tokenizer()).needsRebuild,
        isTrue,
      );
      expect(
        DiskCollection.open(
          dir,
          tokenizer: Tokenizer(stemming: true, language: 'french'),
        ).needsRebuild,
        isTrue,
      );
    });

    test('accepts a two-letter language code without a rebuild', () {
      DiskCollection.open(dir).replaceGroup('book', [page(1, 'running')]);
      // The analyzer string 0.3.0 wrote; a change here forces every
      // existing collection to rebuild.
      final manifest = File('$dir/manifest.json').readAsStringSync();
      expect(
        (jsonDecode(manifest) as Map<String, Object?>)['analyzer'],
        '1/english/stem',
      );

      final reopened = DiskCollection.open(
        dir,
        tokenizer: Tokenizer(language: 'en', stemming: true),
      );
      expect(reopened.needsRebuild, isFalse);
      expect(found(reopened, 'runs'), [('book', 1)]);
    });

    test('rejects tokenizer settings it cannot record', () {
      for (final tokenizer in [
        Tokenizer(stemmer: (word) => word),
        Tokenizer(tokenizeSkipProperties: {'text'}),
        Tokenizer(stemmerSkipProperties: {'alt'}),
      ]) {
        expect(
          () => DiskCollection.open(dir, tokenizer: tokenizer),
          throwsArgumentError,
        );
      }
    });
    test('the stop-word setting does not change the index', () {
      DiskCollection.open(dir).replaceGroup('a', [page(1, 'the dragons')]);

      for (final tokenizer in [
        Tokenizer(stemming: true),
        Tokenizer(stemming: true, stopWords: ['dragon']),
      ]) {
        final c = DiskCollection.open(dir, tokenizer: tokenizer);
        expect(c.needsRebuild, isFalse);
        expect(foundSet(c, 'the'), {('a', 1)});
        expect(foundSet(c, 'dragon'), {('a', 1)});
      }
    });
  });

  test('values a collection returns cannot be changed', () {
    final fields = {'text': 'dragon'};
    final p = DiskPage(1, fields);
    fields['text'] = 'changed';
    expect(p.fields, {'text': 'dragon'});
    expect(() => p.fields['alt'] = '', throwsUnsupportedError);

    final c = DiskCollection.open(dir)..replaceGroup('a', [p]);
    final result = c.search(Query.parse('dragon'));
    expect(result.hits.clear, throwsUnsupportedError);
    expect(result.countsByGroup.clear, throwsUnsupportedError);
    expect(result.hits.single.matches.clear, throwsUnsupportedError);
    expect(result.hits.single.matches['text']!.clear, throwsUnsupportedError);
    expect(c.groups.clear, throwsUnsupportedError);
    expect(c.pageText('a', 1)!.clear, throwsUnsupportedError);
  });

  test("writers in two isolates keep each other's groups", () async {
    DiskCollection.open(dir);
    Future<void> writer(String name) => Isolate.run(() {
      final c = DiskCollection.open(dir);
      for (var i = 0; i < 25; i++) {
        c.replaceGroup('$name$i', [
          DiskPage(1, {'text': 'dragon $name'}),
        ]);
      }
    });
    await Future.wait([writer('x'), writer('y')]);

    final c = DiskCollection.open(dir);
    expect(c.groups.keys.toSet(), {
      for (var i = 0; i < 25; i++) ...['x$i', 'y$i'],
    });
    expect(c.search(Query.parse('dragon')).total, 50);
    expect(Directory('$dir/segments').listSync(), hasLength(50));
  });

  test(
    'readers in other isolates see whole states while a writer works',
    () async {
      final c = DiskCollection.open(dir)
        ..replaceGroup('seed', [page(1, 'dragon')]);
      final done = '${tmp.path}/done';
      const committedDragonCounts = {1, 3, 5, 6, 11};
      final ready = ReceivePort();
      final readySend = ready.sendPort;
      Future<({Set<int> seen, int retries})> reader() => Isolate.run(() {
        final seen = <int>{};
        final r = DiskCollection.open(dir);
        readySend.send(null);
        while (!File(done).existsSync()) {
          r.refresh();
          seen.add(r.search(Query.parse('dragon')).total);
        }
        return (seen: seen, retries: debugReaderRetries);
      });
      final readers = [for (var i = 0; i < 4; i++) reader()];
      await ready.take(readers.length).drain<void>();
      for (var round = 0; round < 40; round++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        c.putBatch('book', 0, [page(1, 'dragon'), page(2, 'dragon')]);
        await Future<void>.delayed(Duration.zero);
        c
          ..putBatch('book', 1, [page(3, 'dragon'), page(4, 'dragon')])
          ..putBatch('book', 2, [page(5, 'dragon')])
          ..finishGroup('book')
          ..replaceGroup('big', [
            for (var p = 1; p <= 5; p++) page(p, 'dragon'),
          ])
          ..removeGroup('book')
          ..removeGroup('big');
      }
      File(done).createSync();
      final results = await Future.wait(readers);
      final seen = {for (final r in results) ...r.seen};
      expect(committedDragonCounts.containsAll(seen), isTrue, reason: '$seen');
      expect(seen.length, greaterThan(1));
      expect(results.fold<int>(0, (n, r) => n + r.retries), greaterThan(0));
    },
  );
}

// What a reader can observe: groups and the hits for a few queries.
String _snapshot(DiskCollection c) {
  final groups = [
    for (final MapEntry(key: id, value: g) in c.groups.entries)
      '$id ${g.complete} ${g.batches} ${g.pages}',
  ]..sort();
  final hits = [
    for (final q in ['dragon', 'storm', 'lair', 'drake'])
      for (final h in c.search(Query.parse(q), limit: 100).hits)
        '$q ${h.group} ${h.page} ${h.score} ${h.matches}',
  ];
  return [...groups, ...hits].join('\n');
}

// Overrides only the members DiskCollection had in 0.4.0.
final class _OnlyPageText extends DiskCollection {
  _OnlyPageText() : super.internal();

  @override
  String get directory => '';
  @override
  bool get needsRebuild => false;
  @override
  Map<String, DiskGroup> get groups => const {};
  @override
  void refresh() {}
  @override
  void putBatch(String group, int batch, List<DiskPage> pages) {}
  @override
  void finishGroup(String group) {}
  @override
  void replaceGroup(String group, List<DiskPage> pages) {}
  @override
  void removeGroup(String group) {}
  @override
  Map<String, String>? pageText(String group, int page) => switch (page) {
    1 => const {'text': 'one'},
    2 => const {'text': 'two'},
    _ => null,
  };
  @override
  DiskSearchResult search(
    Query query, {
    Set<String>? groups,
    int limit = 50,
    DiskCursor? after,
  }) => throw UnimplementedError();
}

final class _Crash implements Exception {}

// Real file writes that throw at step [failAt]; a failing write first
// leaves half the bytes behind, as a crash mid-write would.
final class _FailingFiles implements DiskFiles {
  _FailingFiles(this.failAt);

  final int failAt;
  int steps = 0;

  void _step() {
    if (steps++ == failAt) throw _Crash();
  }

  @override
  void write(String path, List<Uint8List> chunks) {
    if (steps == failAt) {
      final bytes = [for (final chunk in chunks) ...chunk];
      File(path).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
    }
    _step();
    realDiskFiles.write(path, chunks);
  }

  @override
  void rename(String from, String to) {
    _step();
    realDiskFiles.rename(from, to);
  }

  @override
  void delete(String path) {
    _step();
    realDiskFiles.delete(path);
  }
}
