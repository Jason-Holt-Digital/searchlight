import 'dart:io';

import 'package:searchlight_pdf/searchlight_pdf.dart';

/// The bakeoff corpus: `pdftotext` output, one file per PDF, pages split by
/// form feeds. Blank pages are skipped.
Iterable<({String book, int page, String text, String alt})> readCorpus(
  String dir,
) sync* {
  final files =
      Directory(dir)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.txt'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final book = file.uri.pathSegments.last.replaceAll('.txt', '');
    final pages = file.readAsStringSync().split('\f');
    for (var i = 0; i < pages.length; i++) {
      final normalized = normalizePdfPageText(pages[i]);
      if (normalized.text.isEmpty) continue;
      yield (
        book: book,
        page: i + 1,
        text: normalized.text,
        alt: normalized.alt,
      );
    }
  }
}
