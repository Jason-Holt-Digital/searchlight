import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late DiskCollection pages;
  late Searchlight records;
  late SearchIndex index;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('search_index_test');
    pages = DiskCollection.open(dir.path)
      ..replaceGroup('a', [
        DiskPage(1, const {'text': 'fear'}),
        DiskPage(2, const {'text': 'fear and many more words in a long page'}),
      ])
      ..replaceGroup('b', [
        DiskPage(1, const {'text': 'fear fear'}),
      ])
      ..replaceGroup('c', [
        DiskPage(1, const {'text': 'fear fear fear'}),
        DiskPage(2, const {'text': 'fear of the dark'}),
        DiskPage(3, const {'text': 'nothing to see'}),
      ]);
    records =
        Searchlight.create(
            schema: Schema({
              'kind': const TypedField(SchemaType.enumType),
              'bookId': const TypedField(SchemaType.enumType),
              'page': const TypedField(SchemaType.number),
              'body': const TypedField(SchemaType.string),
            }),
          )
          ..insert({
            'id': 'h-a',
            'kind': 'highlight',
            'bookId': 'a',
            'page': 3,
            'body': 'fear itself',
          })
          ..insert({'id': 'n-b', 'kind': 'note', 'bookId': 'b', 'body': 'fear'})
          ..insert({
            'id': 'bm-c',
            'kind': 'bookmark',
            'bookId': 'c',
            'page': 1,
            'body': 'fear chapter',
          })
          ..insert({'id': 'board', 'kind': 'board', 'body': 'fear board'})
          ..insert(
            {'id': 'other', 'kind': 'note', 'bookId': 'a', 'body': 'unrelated'},
          );
    index = SearchIndex([
      Retriever.records(records, group: 'bookId', kind: 'kind', page: 'page'),
      Retriever.pages(pages),
    ]);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  final fear = Query.parse('fear');
  List<String> ids(SearchIndexResult r) => [for (final h in r.hits) h.id];

  test('every group ranks together by relevance', () {
    final result = index.search(fear, limit: 100);
    // Three occurrences in three words beats one in a long page.
    final pageIds = [
      for (final h in result.hits)
        if (h.kind == 'page') h.id,
    ];
    expect(pageIds.first, 'page:c:1');
    expect(pageIds.last, 'page:a:2');
  });

  test('retrievers interleave by rank', () {
    final result = index.search(fear, limit: 100);
    expect(
      [
        for (final h in result.hits)
          if (h.document == null) 'page' else 'record',
      ],
      [
        'record',
        'page',
        'record',
        'page',
        'record',
        'page',
        'record',
        'page',
        'page',
      ],
    );
  });

  test('hits carry kind, group, page and match ranges', () {
    final result = index.search(fear, limit: 100);
    final page = result.hits.firstWhere((h) => h.id == 'page:a:1');
    expect(page.kind, 'page');
    expect(page.group, 'a');
    expect(page.page, 1);
    expect(page.matches, {
      'text': [(start: 0, end: 4)],
    });
    final highlight = result.hits.firstWhere((h) => h.id == 'h-a');
    expect(highlight.kind, 'highlight');
    expect(highlight.page, 3);
    expect(highlight.document?.getString('body'), 'fear itself');
    expect(highlight.matches, {
      'body': [(start: 0, end: 4)],
    });
  });

  test('counts cover every group and kind over every page', () {
    final result = index.search(fear, limit: 1);
    expect(result.total, 9);
    expect(result.countsByGroup, {'a': 3, 'b': 2, 'c': 3});
    expect(result.countsByKind, {
      'page': 5,
      'highlight': 1,
      'note': 1,
      'bookmark': 1,
      'board': 1,
    });
  });

  test('a kind filter applies to both collections', () {
    final highlights = index.search(
      fear,
      kinds: {'highlight'},
    );
    expect(ids(highlights), ['h-a']);
    expect(highlights.countsByKind, {'highlight': 1});

    final onlyPages = index.search(
      fear,
      kinds: {'page'},
      limit: 100,
    );
    expect(
      ids(onlyPages).toSet(),
      {'page:a:1', 'page:a:2', 'page:b:1', 'page:c:1', 'page:c:2'},
    );
    expect(onlyPages.total, 5);
  });

  test('a group filter applies to both collections', () {
    final result = index.search(
      fear,
      groups: {'b'},
      limit: 100,
    );
    expect(ids(result).toSet(), {'page:b:1', 'n-b'});
    expect(result.countsByGroup, {'b': 2});
  });

  test('cursor paging returns each hit once, in order', () {
    final whole = ids(index.search(fear, limit: 100));
    final paged = <String>[];
    SearchIndexCursor? after;
    var calls = 0;
    do {
      final page = index.search(fear, limit: 2, after: after);
      expect(page.hits.length, lessThanOrEqualTo(2));
      paged.addAll(ids(page));
      after = page.next;
      calls++;
    } while (after != null);
    expect(paged, whole);
    expect(paged, hasLength(9));
    expect(calls, 5);
  });

  test('a cursor from a changed disk collection throws', () {
    final first = index.search(fear, limit: 6);
    pages.removeGroup('b');
    expect(
      () => index.search(fear, after: first.next),
      throwsStateError,
    );
  });

  test('a disk collection that changes before any of its hits were shown '
      'starts again', () {
    final first = index.search(fear, limit: 1);
    expect(first.hits.single.document, isNotNull);
    pages.removeGroup('b');
    final second = index.search(fear, limit: 1, after: first.next);
    expect(ids(second), ['page:c:1']);
  });

  test('a cursor from changed records throws', () {
    final first = index.search(fear, limit: 2);
    expect(first.hits.first.document, isNotNull);
    records.insert({'id': 'new', 'kind': 'note', 'body': 'fear again'});
    expect(
      () => index.search(fear, after: first.next),
      throwsStateError,
    );
  });

  test(
    'records that change before any of their hits were shown start again',
    () {
      final pagesFirst = SearchIndex([
        Retriever.pages(pages),
        Retriever.records(records, group: 'bookId', kind: 'kind', page: 'page'),
      ]);
      final first = pagesFirst.search(fear, limit: 1);
      expect(ids(first), ['page:c:1']);
      records.remove('board');
      final second = pagesFirst.search(
        fear,
        limit: 1,
        after: first.next,
      );
      expect(second.hits.single.document, isNotNull);
      expect(second.total, 8);
    },
  );

  test('a group or kind field that is not a top-level enum is refused', () {
    for (final field in ['bookId', 'kind']) {
      for (final schema in [
        Schema({field: const TypedField(SchemaType.string)}),
        Schema({
          field: const NestedField({'id': TypedField(SchemaType.enumType)}),
        }),
        Schema({'body': const TypedField(SchemaType.string)}),
      ]) {
        final db = Searchlight.create(schema: schema);
        expect(
          () => Retriever.records(
            db,
            group: field == 'bookId' ? field : null,
            kind: field == 'kind' ? field : null,
          ),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.message,
              'message',
              contains(field),
            ),
          ),
        );
      }
    }
  });

  test('records can name any group, kind and page fields', () {
    final db =
        Searchlight.create(
            schema: Schema({
              'shelf': const TypedField(SchemaType.enumType),
              'type': const TypedField(SchemaType.enumType),
              'at': const TypedField(SchemaType.number),
              'body': const TypedField(SchemaType.string),
            }),
          )
          ..insert(
            {'id': 'x', 'shelf': 's1', 'type': 'clip', 'at': 4, 'body': 'fear'},
          )
          ..insert({'id': 'y', 'shelf': 's2', 'type': 'note', 'body': 'fear'});
    final named = SearchIndex([
      Retriever.records(db, group: 'shelf', kind: 'type', page: 'at'),
    ]);
    final result = named.search(fear, groups: {'s1'}, kinds: {'clip'});
    final hit = result.hits.single;
    expect((hit.id, hit.group, hit.kind, hit.page), ('x', 's1', 'clip', 4));
    expect(result.countsByGroup, {'s1': 1});
    expect(result.countsByKind, {'clip': 1});
  });

  test('cursor paging with filters returns each filtered hit once', () {
    final groups = {'a', 'c'};
    final kinds = {'page', 'bookmark'};
    final whole = ids(
      index.search(fear, groups: groups, kinds: kinds, limit: 100),
    );
    final paged = <String>[];
    SearchIndexCursor? after;
    do {
      final page = index.search(
        fear,
        groups: groups,
        kinds: kinds,
        limit: 2,
        after: after,
      );
      paged.addAll(ids(page));
      after = page.next;
    } while (after != null);
    expect(paged, whole);
    expect(
      paged.toSet(),
      {'page:a:1', 'page:a:2', 'page:c:1', 'page:c:2', 'bm-c'},
    );
  });
  test(
    'records without group and kind fields match no group or kind filter',
    () {
      final plain = Searchlight.create(
        schema: Schema({'body': const TypedField(SchemaType.string)}),
      )..insert({'id': 'x', 'body': 'fear'});
      final mixed = SearchIndex([Retriever.records(plain)]);
      final ranked = mixed.search(fear);
      expect(ids(ranked), ['x']);
      expect(ranked.hits.single.kind, isNull);
      expect(
        mixed.search(fear, groups: {'a'}).hits,
        isEmpty,
      );
      expect(
        mixed.search(fear, kinds: {'note'}).hits,
        isEmpty,
      );
    },
  );

  test('a zero limit gives counts and no cursor', () {
    final result = index.search(fear, limit: 0);
    expect(result.hits, isEmpty);
    expect(result.total, 9);
    expect(result.next, isNull);
  });

  test('a page label that is not a number gives no page number', () {
    final labelled = Searchlight.create(
      schema: Schema({
        'page': const TypedField(SchemaType.string),
        'body': const TypedField(SchemaType.string),
      }),
    )..insert({'id': 'x', 'page': 'iv', 'body': 'fear'});
    final hit = SearchIndex([Retriever.records(labelled, page: 'page')])
        .search(fear)
        .hits
        .single;
    expect(hit.page, isNull);
  });

  test('a database with pinning rules is refused', () {
    records.insertPin(
      const SearchlightPinRule(
        id: 'pin',
        conditions: [
          SearchlightPinCondition.contains('fear'),
        ],
        consequence: SearchlightPinConsequence(
          promote: [SearchlightPinPromotion(docId: 'board', position: 0)],
        ),
      ),
    );
    expect(
      () => index.search(fear),
      throwsStateError,
    );
  });

  test('an empty query finds nothing', () {
    final result = index.search(Query.parse('?'));
    expect(result.hits, isEmpty);
    expect(result.total, 0);
    expect(result.next, isNull);
  });

  group('with a vector', _withVectors);
}

void _withVectors() {
  late Directory dir;
  late DiskCollection pages;
  late VectorCollection vectors;
  late SearchIndex index;
  const spec = VectorSpec(
    model: 'm',
    modelSha256: 'm',
    tokenizerSha256: 't',
    runtime: 'r',
    dims: 4,
    windows: 'first512',
  );
  final q = Float32List.fromList([1, 0, 0, 0]);
  final off = Float32List.fromList([0, 1, 0, 0]);
  Float32List toward(double cos) =>
      Float32List.fromList([cos, math.sqrt(1 - cos * cos), 0, 0]);
  final fear = Query.parse('fear');
  List<String> ids(SearchIndexResult r) => [for (final h in r.hits) h.id];

  // Only the five pages that point toward q; the rest tie at 0.
  const five = HybridMerge(vectorLimit: 5);

  List<String> pageAll(Query query, {int limit = 10}) {
    final all = <String>[];
    SearchIndexCursor? after;
    do {
      final r = index.search(
        query,
        vector: q,
        merge: five,
        limit: limit,
        after: after,
      );
      all.addAll(ids(r));
      after = r.next;
    } while (after != null);
    return all;
  }

  // Page n of group g holds 'fear' and n filler words, so text rank n is
  // page n.
  setUp(() {
    dir = Directory.systemTemp.createTempSync('search_index_vectors');
    pages = DiskCollection.open(dir.path)
      ..replaceGroup('g', [
        for (var n = 1; n <= 250; n++)
          DiskPage(n, {'text': 'fear ${List.filled(n, 'word').join(' ')}'}),
      ])
      ..replaceGroup('v', [
        DiskPage(1, const {'text': 'nothing here'}),
        DiskPage(2, const {'text': 'dark only'}),
        DiskPage(3, const {'text': 'quiet'}),
      ]);
    vectors = VectorCollection.memory(spec: spec)
      ..replaceGroup('g', [
        for (var n = 1; n <= 250; n++)
          PageVector(n, switch (n) {
            80 => q,
            230 => toward(0.99),
            _ => off,
          }),
      ])
      ..replaceGroup('v', [
        PageVector(1, toward(0.98)),
        PageVector(2, toward(0.97)),
        PageVector(3, toward(0.96)),
      ]);
    index = SearchIndex([Retriever.pages(pages), Retriever.vectors(vectors)]);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('without a vector, results equal a text-only index on random '
      'retriever lists', () {
    final random = math.Random(42);
    const words = ['fear', 'dark', 'light', 'ember', 'stone', 'river'];
    Searchlight db(int n) {
      final d = Searchlight.create(
        schema: Schema({
          'kind': const TypedField(SchemaType.enumType),
          'book': const TypedField(SchemaType.enumType),
          'body': const TypedField(SchemaType.string),
        }),
      );
      for (var i = 0; i < n; i++) {
        d.insert({
          'id': 'r$n-$i',
          'kind': random.nextBool() ? 'note' : 'highlight',
          'book': 'b${random.nextInt(4)}',
          'body': [
            for (var w = 0; w < 1 + random.nextInt(8); w++)
              words[random.nextInt(words.length)],
          ].join(' '),
        });
      }
      return d;
    }

    for (var trial = 0; trial < 20; trial++) {
      final a = Retriever.records(db(30), group: 'book', kind: 'kind');
      final b = Retriever.records(db(17), group: 'book', kind: 'kind');
      final plain = SearchIndex([a, Retriever.pages(pages), b]);
      final mixed = SearchIndex([
        a,
        Retriever.vectors(vectors),
        Retriever.pages(pages),
        b,
      ]);
      final query = Query.parse(words[random.nextInt(words.length)]);
      final limit = 1 + random.nextInt(40);
      SearchIndexCursor? pa;
      SearchIndexCursor? pb;
      do {
        final x = plain.search(query, limit: limit, after: pa);
        final y = mixed.search(query, limit: limit, after: pb);
        expect(ids(y), ids(x));
        expect(
          [for (final h in y.hits) h.score],
          [
            for (final h in x.hits) h.score,
          ],
        );
        expect(y.total, x.total);
        expect(y.countsByGroup, x.countsByGroup);
        expect(y.countsByKind, x.countsByKind);
        expect(y.vectorOnlyByGroup, isEmpty);
        expect(y.next == null, x.next == null);
        pa = x.next;
        pb = y.next;
      } while (pa != null);
    }
  });

  test('a page both found appears once and is not vector-only', () {
    final r = index.search(fear, vector: q, merge: five, limit: 300);
    expect(ids(r).where((id) => id == 'page:g:80'), hasLength(1));
    final hit = r.hits.firstWhere((h) => h.id == 'page:g:80');
    expect(hit.vectorOnly, isFalse);
    expect(hit.matches['text'], isNotEmpty);
  });

  test('a text rank 80 page that vectors promote reaches page 1, and no '
      'page appears twice across cursor pages', () {
    final first = index.search(fear, vector: q, merge: five, limit: 10);
    // Right after the five text hits the guard keeps in place.
    expect(ids(first).take(6), [
      for (var n = 1; n <= 5; n++) 'page:g:$n',
      'page:g:80',
    ]);
    final all = pageAll(fear);
    expect(all.toSet(), hasLength(all.length));
    expect(all.toSet(), {
      for (var n = 1; n <= 250; n++) 'page:g:$n',
      'page:v:1',
      'page:v:2',
      'page:v:3',
    });
    // Page 230 is beyond the 200-hit text window, so vectors put it in the
    // window and text paging skips it later.
    expect(all.indexOf('page:g:230'), lessThan(200));
  });

  test('paging gives the same order at every page size', () {
    final whole = pageAll(fear, limit: 1000);
    for (final limit in [1, 7, 50, 199, 200, 201]) {
      expect(pageAll(fear, limit: limit), whole, reason: 'limit $limit');
    }
  });

  test('counts: text hits by group and kind, vector-only by group', () {
    final r = index.search(fear, vector: q, merge: five, limit: 1);
    expect(r.countsByGroup, {'g': 250});
    expect(r.countsByKind, {'page': 250});
    expect(r.vectorOnlyByGroup, {'g': 1, 'v': 3});
    expect(r.total, 254);
  });

  test('a vector-only page marks the query words in its stored text', () {
    final r = index.search(
      Query.parse('dark fear'),
      vector: q,
      merge: five,
    );
    final hit = r.hits.firstWhere((h) => h.id == 'page:v:2');
    expect(hit.vectorOnly, isTrue);
    expect(hit.document, isNull);
    expect(hit.matches, {
      'text': [(start: 0, end: 4)],
    });
    expect(r.hits.firstWhere((h) => h.id == 'page:v:1').matches, isEmpty);
  });

  test('a cursor throws StateError after a vector commit', () {
    final first = index.search(fear, vector: q, limit: 5);
    vectors.putBatch('new', 0, [PageVector(1, q)]);
    expect(
      () => index.search(fear, vector: q, after: first.next),
      throwsStateError,
    );
  });

  test('a cursor throws StateError after a text commit inside the window', () {
    final first = index.search(fear, vector: q, limit: 5);
    pages.removeGroup('v');
    expect(
      () => index.search(fear, vector: q, after: first.next),
      throwsStateError,
    );
  });

  test('a cursor from a search with a vector needs one, and the reverse', () {
    final hybrid = index.search(fear, vector: q, limit: 5);
    final plain = index.search(fear, limit: 5);
    expect(() => index.search(fear, after: hybrid.next), throwsArgumentError);
    expect(
      () => index.search(fear, vector: q, after: plain.next),
      throwsArgumentError,
    );
  });

  test('with protectTop 3, text ranks 1 to 3 keep their ranks '
      'whenever text has 5 or more hits', () {
    final random = math.Random(7);
    const merge = HybridMerge(protectTop: 3, vectorWeight: 4);
    for (var trial = 0; trial < 30; trial++) {
      final textPages = 1 + random.nextInt(12);
      pages
        ..replaceGroup('g', [
          for (var n = 1; n <= textPages; n++)
            DiskPage(n, {'text': 'fear ${List.filled(n, 'word').join(' ')}'}),
        ])
        ..removeGroup('v');
      vectors
        ..replaceGroup('g', [
          for (var n = 1; n <= textPages; n++)
            PageVector(n, toward(random.nextDouble() * 0.9)),
        ])
        ..replaceGroup('v', [
          for (var n = 1; n <= 10; n++)
            PageVector(n, toward(0.91 + random.nextDouble() * 0.09)),
        ]);
      final hits = index.search(fear, vector: q, merge: merge).hits;
      final firstVectorOnly = hits.indexWhere((h) => h.vectorOnly);
      expect(firstVectorOnly, isNonNegative);
      if (textPages >= 5) {
        expect(ids(index.search(fear, vector: q, merge: merge)).take(3), [
          'page:g:1',
          'page:g:2',
          'page:g:3',
        ]);
      }
    }
  });

  test('with fewer than 5 text hits, vector-only pages can lead', () {
    pages.replaceGroup('g', [
      DiskPage(1, const {'text': 'fear'}),
      DiskPage(2, const {'text': 'fear word'}),
    ]);
    vectors.replaceGroup('g', [PageVector(1, off), PageVector(2, off)]);
    const heavier = HybridMerge(vectorLimit: 3, vectorWeight: 2);
    final r = index.search(fear, vector: q, merge: heavier);
    expect(r.hits.first.vectorOnly, isTrue);
  });

  test('only page hits count toward the guard: 5 record hits and 2 pages '
      'let vector-only pages lead', () {
    pages.replaceGroup('g', [
      DiskPage(1, const {'text': 'fear'}),
      DiskPage(2, const {'text': 'fear word'}),
    ]);
    vectors.replaceGroup('g', [PageVector(1, off), PageVector(2, off)]);
    final notes = Searchlight.create(
      schema: Schema({'body': const TypedField(SchemaType.string)}),
    );
    for (var i = 0; i < 5; i++) {
      notes.insert({'id': 'note-$i', 'body': 'fear note $i'});
    }
    final mixed = SearchIndex([
      Retriever.records(notes),
      Retriever.pages(pages),
      Retriever.vectors(vectors),
    ]);
    const heavier = HybridMerge(vectorLimit: 3, vectorWeight: 2);
    final r = mixed.search(fear, vector: q, merge: heavier);
    expect(r.hits.first.vectorOnly, isTrue);
  });

  test('paging never ends on an empty page when the text after the window '
      'holds only pages vectors already showed', () {
    for (final n in [202, 250]) {
      pages.replaceGroup('g', [
        for (var p = 1; p <= n; p++)
          DiskPage(p, {'text': 'fear ${List.filled(p, 'word').join(' ')}'}),
      ]);
      // Text ranks n - 1 and n sit past the 200-hit window; vectors show
      // them in it, so text paging skips them at the very end.
      vectors.replaceGroup('g', [
        for (var p = 1; p <= n; p++) PageVector(p, p >= n - 1 ? q : off),
      ]);
      for (final limit in [1, 2, 3, 7, 50, 205, 300]) {
        final shown = <String>[];
        SearchIndexCursor? after;
        do {
          final r = index.search(
            fear,
            vector: q,
            merge: five,
            limit: limit,
            after: after,
          );
          expect(
            r.hits,
            isNotEmpty,
            reason: 'n $n, limit $limit, after ${shown.length} hits',
          );
          shown.addAll(ids(r));
          after = r.next;
        } while (after != null);
        expect(shown.toSet(), hasLength(n + 3), reason: 'n $n, limit $limit');
        expect(shown, hasLength(n + 3));
      }
    }
  });

  test('the floor drops vector hits under the median plus minMargin', () {
    final r = index.search(
      Query.parse('absent'),
      vector: q,
      merge: const HybridMerge(minMargin: 0.5),
      limit: 100,
    );
    expect(ids(r).toSet(), {
      'page:g:80',
      'page:g:230',
      'page:v:1',
      'page:v:2',
      'page:v:3',
    });
    final none = index.search(Query.parse('absent'), vector: q, limit: 100);
    expect(none.total, 50);
  });

  test('a kind filter without the vectors kind leaves text only', () {
    final r = index.search(fear, vector: q, kinds: {'note'});
    expect(r.hits, isEmpty);
    expect(r.vectorOnlyByGroup, isEmpty);
  });

  test('an index holds at most one Retriever.vectors', () {
    expect(
      () =>
          SearchIndex([Retriever.vectors(vectors), Retriever.vectors(vectors)]),
      throwsArgumentError,
    );
  });
}
