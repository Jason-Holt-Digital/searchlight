import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

import 'book_pages.dart';

/// Indexes each book in [sources] into a [PdfPageIndex.disk] in
/// [directory], by default `pages` in the app support folder, resuming
/// books already started. An index built under another [fingerprint],
/// which identifies the books' content, is built again.
Future<PdfPageIndex> openBookPages(
  Map<String, PdfTextSource> sources,
  void Function(String status) onStatus, {
  String fingerprint = '',
  String? directory,
}) async {
  directory ??= '${(await getApplicationSupportDirectory()).path}/pages';
  final stamp = File('$directory/fingerprint');
  var pages = PdfPageIndex.disk(directory, tokenizer: libraryTokenizer);
  // An index from another format or analyzer reads as empty, and indexing
  // would skip its books as already indexed, as it would books whose PDFs
  // changed.
  if (pages.needsRebuild ||
      !stamp.existsSync() ||
      stamp.readAsStringSync() != fingerprint) {
    Directory(directory).deleteSync(recursive: true);
    pages = PdfPageIndex.disk(directory, tokenizer: libraryTokenizer);
    // Stamped before indexing, so a run that stops early resumes.
    stamp.writeAsStringSync(fingerprint);
  }
  return indexBooks(pages, sources, onStatus);
}
