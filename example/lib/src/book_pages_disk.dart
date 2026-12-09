import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:searchlight/searchlight.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

import 'book_pages.dart';

/// Indexes each book in [sources] into a [DiskCollection] in [directory],
/// by default `pages` in the app support folder, skipping books already
/// indexed, and searches it there.
Future<BookPages> openBookPages(
  Map<String, PdfTextSource> sources,
  void Function(String status) onStatus, {
  String? directory,
}) async {
  directory ??= '${(await getApplicationSupportDirectory()).path}/pages';
  // An index from another format or analyzer reads as empty, and
  // PdfBookIndexer would skip its books as already indexed.
  if (DiskCollection.open(directory).needsRebuild) {
    Directory(directory).deleteSync(recursive: true);
  }
  final indexer = PdfBookIndexer(directory);
  for (final MapEntry(key: bookId, value: source) in sources.entries) {
    await for (final progress in indexer.index(source, bookId: bookId)) {
      onStatus('Indexing $bookId: ${progress.pagesRead}/${progress.pageCount}');
    }
  }
  final collection = DiskCollection.open(directory);
  return BookPages(Retriever.pages(collection), collection.pageText);
}
