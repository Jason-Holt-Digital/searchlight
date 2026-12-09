import 'dart:io';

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
}
