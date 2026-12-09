import 'package:searchlight/searchlight.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

export 'book_pages_disk.dart'
    if (dart.library.js_interop) 'book_pages_memory.dart';

/// A new analyzer like the one [DiskCollection] and [Query.parse] use by
/// default, for the notes database, so a query matches the same words in
/// every index.
Tokenizer englishTokenizer() =>
    Tokenizer(stemming: true, useDefaultStopWords: true);

/// Indexes each book of [sources] into [pages], skipping books already
/// indexed, and reports progress through [onStatus].
Future<PdfPageIndex> indexBooks(
  PdfPageIndex pages,
  Map<String, PdfTextSource> sources,
  void Function(String status) onStatus,
) async {
  for (final MapEntry(key: bookId, value: source) in sources.entries) {
    await for (final progress in pages.index(source, bookId: bookId)) {
      onStatus('Indexing $bookId: ${progress.pagesRead}/${progress.pageCount}');
    }
  }
  return pages;
}
