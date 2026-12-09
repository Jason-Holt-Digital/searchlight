import 'package:searchlight/searchlight.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

import 'book_pages.dart';

/// Indexes every page of [sources] into an in-memory [Searchlight]
/// database, for the web, where [DiskCollection] has no file system. The
/// records carry `kind` and `bookId` enum fields, so [SearchIndex] ranks
/// and filters them as it does pages on disk. The web reads the pages on
/// every launch, so it ignores [fingerprint].
Future<BookPages> openBookPages(
  Map<String, PdfTextSource> sources,
  void Function(String status) onStatus, {
  String fingerprint = '',
}) async {
  final db = Searchlight.create(
    tokenizer: englishTokenizer(),
    schema: Schema({
      'kind': const TypedField(SchemaType.enumType),
      'bookId': const TypedField(SchemaType.enumType),
      'page': const TypedField(SchemaType.number),
      'text': const TypedField(SchemaType.string),
      'alt': const TypedField(SchemaType.string),
    }),
  );
  // Mirrors the page records PdfBookIndexer writes and Retriever.pages
  // reads: id `page:<bookId>:<page>`, kind `page`, `text` and `alt`
  // fields, and no record for a page without text.
  for (final MapEntry(key: bookId, value: source) in sources.entries) {
    for (var page = 1; page <= source.pageCount; page++) {
      final text = normalizePdfPageText(await source.loadPageText(page));
      if (text.text.isEmpty) continue;
      db.insert({
        'id': 'page:$bookId:$page',
        'kind': 'page',
        'bookId': bookId,
        'page': page,
        'text': text.text,
        'alt': text.alt,
      });
      if (page % 25 == 0) {
        onStatus('Indexing $bookId: $page/${source.pageCount}');
      }
    }
  }
  return BookPages(
      Retriever.records(db, group: 'bookId', kind: 'kind', page: 'page'),
      (bookId, page) {
    final data = db.getById('page:$bookId:$page')?.toMap();
    if (data == null) return null;
    return {'text': data['text']! as String, 'alt': data['alt']! as String};
  });
}
