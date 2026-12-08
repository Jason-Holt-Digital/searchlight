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
    records = Searchlight.create(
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
      Retriever.records(records),
      Retriever.pages(pages),
    ]);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  final fear = Query.parse('fear');
  List<String> ids(SearchIndexResult r) => [for (final h in r.hits) h.id];

  test('with a book in context, its hits rank above every other hit', () {
    final result = index.search(fear, SearchContext(bookId: 'a'), limit: 100);
    expect(ids(result).take(3).toSet(), {'page:a:1', 'page:a:2', 'h-a'});
    expect(
      ids(result).skip(3).toSet(),
      {'page:b:1', 'page:c:1', 'page:c:2', 'n-b', 'bm-c', 'board'},
    );
    expect(
      [for (final h in result.hits) h.tier],
      [
        ...List.filled(3, ContextTier.currentBook),
        ...List.filled(6, ContextTier.library),
      ],
    );
  });

  test('in a Set, Set-book hits rank above every library hit', () {
    final result = index.search(
      fear,
      SearchContext(bookId: 'a', setBookIds: const {'a', 'b'}),
      limit: 100,
    );
    expect(ids(result).take(3).toSet(), {'page:a:1', 'page:a:2', 'h-a'});
    expect(ids(result).skip(3).take(2).toSet(), {'page:b:1', 'n-b'});
    expect(
      ids(result).skip(5).toSet(),
      {'page:c:1', 'page:c:2', 'bm-c', 'board'},
    );
    expect(
      [for (final h in result.hits.skip(3)) h.tier],
      [
        ...List.filled(2, ContextTier.currentSet),
        ...List.filled(4, ContextTier.library),
      ],
    );
  });

  test('in a Set with no book open, Set books rank first', () {
    final result = index.search(
      fear,
      SearchContext(setBookIds: const {'c'}),
      limit: 100,
    );
    expect(
      ids(result).take(3).toSet(),
      {'page:c:1', 'page:c:2', 'bm-c'},
    );
    expect(result.hits.take(3).map((h) => h.tier).toSet(), {
      ContextTier.currentSet,
    });
  });

  test('in the library every book ranks together by relevance', () {
    final result = index.search(fear, SearchContext.library, limit: 100);
    expect(result.hits.map((h) => h.tier).toSet(), {ContextTier.library});
    // Three occurrences in three words beats one in a long page.
    final pageIds = [
      for (final h in result.hits)
        if (h.kind == 'page') h.id,
    ];
    expect(pageIds.first, 'page:c:1');
    expect(pageIds.last, 'page:a:2');
  });

  test('retrievers interleave by rank within a tier', () {
    final result = index.search(fear, SearchContext.library, limit: 100);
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

  test('hits carry kind, book, page and match ranges', () {
    final result = index.search(fear, SearchContext(bookId: 'a'), limit: 100);
    final page = result.hits.firstWhere((h) => h.id == 'page:a:1');
    expect(page.kind, 'page');
    expect(page.bookId, 'a');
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

  test('counts cover every book and kind whatever the context', () {
    final result = index.search(fear, SearchContext(bookId: 'a'), limit: 1);
    expect(result.total, 9);
    expect(result.countsByBook, {'a': 3, 'b': 2, 'c': 3});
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
      SearchContext.library,
      kinds: {'highlight'},
    );
    expect(ids(highlights), ['h-a']);
    expect(highlights.countsByKind, {'highlight': 1});

    final onlyPages = index.search(
      fear,
      SearchContext.library,
      kinds: {'page'},
      limit: 100,
    );
    expect(
      ids(onlyPages).toSet(),
      {'page:a:1', 'page:a:2', 'page:b:1', 'page:c:1', 'page:c:2'},
    );
    expect(onlyPages.total, 5);
  });

  test('a book filter applies to both collections', () {
    final result = index.search(
      fear,
      SearchContext(bookId: 'a'),
      bookIds: {'b'},
      limit: 100,
    );
    expect(ids(result).toSet(), {'page:b:1', 'n-b'});
    expect(result.countsByBook, {'b': 2});
    expect(result.hits.map((h) => h.tier).toSet(), {ContextTier.library});
  });

  test('cursor paging across tiers returns each hit once, in order', () {
    final context = SearchContext(bookId: 'a', setBookIds: const {'a', 'b'});
    final whole = ids(index.search(fear, context, limit: 100));
    final paged = <String>[];
    SearchIndexCursor? after;
    var calls = 0;
    do {
      final page = index.search(fear, context, limit: 2, after: after);
      expect(page.hits.length, lessThanOrEqualTo(2));
      paged.addAll(ids(page));
      after = page.next;
      calls++;
    } while (after != null);
    expect(paged, whole);
    expect(paged, [
      'h-a',
      'page:a:1',
      'page:a:2',
      'n-b',
      'page:b:1',
      'bm-c',
      'page:c:1',
      'board',
      'page:c:2',
    ]);
    expect(calls, 5);
  });

  test('a cursor from another context is refused', () {
    final first = index.search(fear, SearchContext(bookId: 'a'), limit: 1);
    expect(
      () => index.search(fear, SearchContext.library, after: first.next),
      throwsArgumentError,
    );
    expect(
      index.search(fear, SearchContext(bookId: 'a'), after: first.next).hits,
      isNotEmpty,
    );
  });

  test('a cursor from a changed disk collection throws', () {
    final first = index.search(fear, SearchContext.library, limit: 6);
    pages.removeGroup('b');
    expect(
      () => index.search(fear, SearchContext.library, after: first.next),
      throwsStateError,
    );
  });

  test(
      'a disk collection that changes before any of its hits were shown '
      'starts again', () {
    final first = index.search(fear, SearchContext.library, limit: 1);
    expect(first.hits.single.document, isNotNull);
    pages.removeGroup('b');
    final second =
        index.search(fear, SearchContext.library, limit: 1, after: first.next);
    expect(ids(second), ['page:c:1']);
  });

  test('a cursor from changed records throws', () {
    final first = index.search(fear, SearchContext.library, limit: 2);
    expect(first.hits.first.document, isNotNull);
    records.insert({'id': 'new', 'kind': 'note', 'body': 'fear again'});
    expect(
      () => index.search(fear, SearchContext.library, after: first.next),
      throwsStateError,
    );
  });

  test('records that change before any of their hits were shown start again',
      () {
    final pagesFirst = SearchIndex([
      Retriever.pages(pages),
      Retriever.records(records),
    ]);
    final first = pagesFirst.search(fear, SearchContext.library, limit: 1);
    expect(ids(first), ['page:c:1']);
    records.remove('board');
    final second = pagesFirst.search(
      fear,
      SearchContext.library,
      limit: 1,
      after: first.next,
    );
    expect(second.hits.single.document, isNotNull);
    expect(second.total, 8);
  });

  test('a book or kind field that is not an enum is refused', () {
    for (final field in ['bookId', 'kind']) {
      final db = Searchlight.create(
        schema: Schema({
          field: const TypedField(SchemaType.string),
          'body': const TypedField(SchemaType.string),
        }),
      );
      expect(
        () => Retriever.records(db),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.message, 'message', contains(field)),
        ),
      );
    }
  });

  test('contexts with the same book and Set books are equal', () {
    final a = SearchContext(bookId: 'a', setBookIds: const {'a', 'b'});
    final b = SearchContext(bookId: 'a', setBookIds: const {'b', 'a'});
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(SearchContext(), SearchContext.library);
    expect(a == SearchContext(bookId: 'a', setBookIds: const {'a'}), isFalse);
    expect(
      a == SearchContext(bookId: 'b', setBookIds: const {'a', 'b'}),
      isFalse,
    );
  });

  test('records without book and kind fields rank in the library', () {
    final plain = Searchlight.create(
      schema: Schema({'body': const TypedField(SchemaType.string)}),
    )..insert({'id': 'x', 'body': 'fear'});
    final mixed = SearchIndex([Retriever.records(plain)]);
    final ranked = mixed.search(fear, SearchContext(bookId: 'a'));
    expect(ids(ranked), ['x']);
    expect(ranked.hits.single.tier, ContextTier.library);
    expect(ranked.hits.single.kind, isNull);
    expect(
      mixed.search(fear, SearchContext.library, bookIds: {'a'}).hits,
      isEmpty,
    );
    expect(
      mixed.search(fear, SearchContext.library, kinds: {'note'}).hits,
      isEmpty,
    );
  });

  test('a zero limit gives counts and no cursor', () {
    final result = index.search(fear, SearchContext.library, limit: 0);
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
    final hit = SearchIndex([Retriever.records(labelled)])
        .search(fear, SearchContext.library)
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
      () => index.search(fear, SearchContext(bookId: 'a')),
      throwsStateError,
    );
  });

  test('an empty query finds nothing', () {
    final result = index.search(Query.parse('?'), SearchContext.library);
    expect(result.hits, isEmpty);
    expect(result.total, 0);
    expect(result.next, isNull);
  });
}
