import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:searchlight/searchlight.dart';
import 'package:searchlight_example/src/book_pages.dart' show BookPages;
import 'package:searchlight_example/src/book_pages_disk.dart' as disk;
import 'package:searchlight_example/src/book_pages_memory.dart' as memory;
import 'package:searchlight_example/src/books.dart';
import 'package:searchlight_example/src/library.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

final class _Pages implements PdfTextSource {
  _Pages(this.pages);

  final List<String> pages;

  @override
  int get pageCount => pages.length;

  @override
  Future<String> loadPageText(int pageNumber) async => pages[pageNumber - 1];
}

typedef _Open = Future<BookPages> Function(Map<String, PdfTextSource> sources);

void main() {
  group(
    'in memory',
    () => _searchTests((sources) => memory.openBookPages(sources, (_) {})),
  );

  group('on disk', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync('book_pages'));
    tearDown(() => temp.deleteSync(recursive: true));
    _searchTests(
      (sources) =>
          disk.openBookPages(sources, (_) {}, directory: '${temp.path}/pages'),
    );

    test('books with another fingerprint are indexed again', () async {
      Future<BookPages> open(String text, String fingerprint) =>
          disk.openBookPages(
            {
              Book.fate.id: _Pages([text]),
            },
            (_) {},
            fingerprint: fingerprint,
            directory: '${temp.path}/pages',
          );
      await open('Old text.', 'a');
      expect((await open('New text.', 'a')).pageText(Book.fate.id, 1), {
        'text': 'Old text.',
        'alt': '',
      });
      expect((await open('New text.', 'b')).pageText(Book.fate.id, 1), {
        'text': 'New text.',
        'alt': '',
      });
    });
  });
}

void _searchTests(_Open open) {
  late Library library;

  setUp(() async {
    final pages = await open({
      Book.fate.id: _Pages([
        'Fear is an aspect.',
        // pdfium marks a word split across lines with U+0002.
        'Use grid\u0002\r\nbased movement.',
      ]),
      Book.srd.id: _Pages(['', 'The frightened creature knows fear.']),
    });
    library = Library(pages, sampleNotes);
  });

  List<SearchIndexHit> search(String input, Place place) =>
      library.search(input, place.context).$1.hits;

  test('from a book, its pages and notes rank first', () {
    final hits = search('fear', Place.fate);
    final current = hits.takeWhile((h) => h.tier == ContextTier.currentBook);
    expect({for (final h in current) h.id}, {'page:fate:1', 'note:compel'});
    expect(
      hits.skip(current.length).map((h) => h.bookId),
      isNot(contains('fate')),
    );
  });

  test('from the Set, notes outside its books rank last', () {
    final hits = search('fear', Place.rulebooks);
    expect(
      [for (final h in hits) h.tier],
      [
        ...List.filled(4, ContextTier.currentSet),
        ContextTier.library,
        ContextTier.library,
      ],
    );
    expect(
      {for (final h in hits.skip(4)) h.id},
      {'note:session-3', 'note:villain'},
    );
  });

  test('from the library, every hit ranks together', () {
    final hits = search('fear', Place.library);
    expect(hits, hasLength(6));
    expect(hits.every((h) => h.tier == ContextTier.library), isTrue);
  });

  test('a stop word in the query need not match', () {
    expect(
      {for (final h in search('fear of', Place.library)) h.id},
      {
        'page:fate:1',
        'page:srd:2',
        'note:session-3',
        'note:frightened',
        'note:compel',
        'note:villain',
      },
    );
  });

  test('a hyphenated word split across lines matches both halves', () {
    final hit = search('grid-based', Place.library).single;
    expect(hit.id, 'page:fate:2');
    final alt = library.fieldsOf(hit)['alt']!;
    expect(
      [for (final r in hit.matches['alt']!) alt.substring(r.start, r.end)],
      ['grid', 'based'],
    );
  });

  test('a word from the middle of a note finds the note', () {
    final hit = search('moonpetal', Place.srd).single;
    expect(hit.id, 'note:session-3');
    expect(library.fieldsOf(hit)['title'], 'Session 3 recap');
  });

  test('pages without text are not indexed', () {
    expect(library.pages.pageText(Book.srd.id, 1), isNull);
    expect(library.pages.pageText(Book.srd.id, 2), isNotNull);
  });
}
