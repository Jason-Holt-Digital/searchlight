import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:searchlight/searchlight.dart';
import 'package:searchlight_example/src/book_pages_disk.dart' as disk;
import 'package:searchlight_example/src/book_pages_memory.dart' as memory;
import 'package:searchlight_example/src/books.dart';
import 'package:searchlight_example/src/library.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

final class _Pages implements PdfTextSource {
  _Pages(this.pages, {this.failAt});

  final List<String> pages;
  final int? failAt;
  final read = <int>[];

  @override
  int get pageCount => pages.length;

  @override
  Future<String> loadPageText(int pageNumber) async {
    if (pageNumber == failAt) throw StateError('read failed');
    read.add(pageNumber);
    return pages[pageNumber - 1];
  }
}

typedef _Open = Future<PdfPageIndex> Function(Map<String, PdfTextSource> sources);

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
      Future<PdfPageIndex> open(String text, String fingerprint) =>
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

    test('a run that stops early resumes under the same fingerprint',
        () async {
      final directory = '${temp.path}/resumed';
      final pages = [for (var i = 1; i <= 40; i++) 'Page $i.'];
      await expectLater(
        disk.openBookPages(
          {Book.fate.id: _Pages(pages, failAt: 35)},
          (_) {},
          directory: directory,
        ),
        throwsStateError,
      );
      final source = _Pages(pages);
      final index = await disk.openBookPages(
        {Book.fate.id: source},
        (_) {},
        directory: directory,
      );
      expect(source.read.first, 33);
      expect(index.progress(Book.fate.id, pageCount: 40).complete, isTrue);
    });

    test('an index written with another analyzer is built again', () async {
      final directory = '${temp.path}/rebuilt';
      await PdfPageIndex.disk(directory, tokenizer: Tokenizer())
          .index(_Pages(['Old text.']), bookId: Book.fate.id)
          .drain<void>();
      File('$directory/fingerprint').writeAsStringSync('');
      final index = await disk.openBookPages(
        {Book.fate.id: _Pages(['New text.'])},
        (_) {},
        directory: directory,
      );
      expect(index.pageText(Book.fate.id, 1)?['text'], 'New text.');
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
      library.search(input, place.groups).$1.hits;

  test('from a book, only its pages and notes match', () {
    expect({
      for (final h in search('fear', Place.fate)) h.id
    }, {
      'page:fate:1',
      'note:compel',
    });
  });

  test('from the Set, notes without a book are left out', () {
    expect({
      for (final h in search('fear', Place.rulebooks)) h.id
    }, {
      'page:fate:1',
      'page:srd:2',
      'note:frightened',
      'note:compel',
    });
  });

  test('from the library, every hit matches', () {
    final result = library.search('fear', Place.library.groups).$1;
    expect(result.hits, hasLength(6));
    expect(result.countsByGroup, {'fate': 2, 'srd': 2});
    expect(result.countsByKind, {'page': 2, 'note': 4});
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
    final hit = search('moonpetal', Place.library).single;
    expect(hit.id, 'note:session-3');
    expect(library.fieldsOf(hit)['title'], 'Session 3 recap');
  });

  test('pages without text are not indexed', () {
    expect(library.pages.pageText(Book.srd.id, 1), isNull);
    expect(library.pages.pageText(Book.srd.id, 2), isNotNull);
  });
}
