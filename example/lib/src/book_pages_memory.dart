import 'package:searchlight_pdf/searchlight_pdf.dart';

import 'book_pages.dart';

/// Indexes every page of [sources] into a [PdfPageIndex.memory], for the
/// web, where there is no file system. The web reads the pages on every
/// launch, so it ignores [fingerprint].
Future<PdfPageIndex> openBookPages(
  Map<String, PdfTextSource> sources,
  void Function(String status) onStatus, {
  String fingerprint = '',
}) => indexBooks(
  PdfPageIndex.memory(tokenizer: libraryTokenizer),
  sources,
  onStatus,
);
