import 'package:searchlight/searchlight.dart';

export 'book_pages_disk.dart'
    if (dart.library.js_interop) 'book_pages_memory.dart';

/// A new analyzer like the one [DiskCollection] and [Query.parse] use by
/// default, for the in-memory databases, so a query matches the same words
/// in every index.
Tokenizer englishTokenizer() =>
    Tokenizer(stemming: true, useDefaultStopWords: true);

/// The books' page index: a [Retriever] for [SearchIndex] and the indexed
/// text of each page, for excerpts.
final class BookPages {
  const BookPages(this.retriever, this.pageText);

  final Retriever retriever;

  /// The `text` and `alt` fields of page [page] of [bookId], or null.
  final Map<String, String>? Function(String bookId, int page) pageText;
}
