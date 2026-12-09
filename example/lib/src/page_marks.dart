import 'package:pdfrx/pdfrx.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

/// Reads a PDF's pages for [PdfBookIndexer] and the web page index.
final class PdfrxTextSource implements PdfTextSource {
  PdfrxTextSource(this.document);

  final PdfDocument document;

  @override
  int get pageCount => document.pages.length;

  @override
  Future<String> loadPageText(int pageNumber) async =>
      (await document.pages[pageNumber - 1].loadText())?.fullText ?? '';
}

/// The boxes that mark [matches], a page hit's ranges, on [page], in PDF
/// page coordinates.
Future<List<PdfRect>> pageMarks(
  PdfPage page,
  Map<String, List<({int start, int end})>> matches,
) async {
  final raw = await page.loadText();
  if (raw == null) return const [];
  final lines = PageTextLines(raw.fullText, [
    for (final r in raw.charRects) PageRect(r.left, r.top, r.right, r.bottom),
  ]);
  return [
    for (final match in matchBoxes(
      normalizePdfPageText(raw.fullText),
      lines,
      matches,
    ))
      for (final box in match)
        PdfRect(box.left, box.top, box.right, box.bottom),
  ];
}
