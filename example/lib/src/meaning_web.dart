import 'package:searchlight_pdf/searchlight_pdf.dart';

import 'library.dart';

/// The web build has no file system or ONNX Runtime, so it searches text
/// only.
const meaningSupported = false;

/// Always throws [MeaningUnavailable] on the web.
Future<PageMeaning> startMeaning(
  PdfPageIndex pages,
  Iterable<String> bookIds,
  void Function(String status) onStatus, {
  String fingerprint = '',
  String? directory,
}) async => throw const MeaningUnavailable(
  'Search by meaning runs on macOS; the web build searches text only.',
);

/// Why search by meaning could not start, in words for the reader.
final class MeaningUnavailable implements Exception {
  const MeaningUnavailable(this.reason);

  final String reason;

  @override
  String toString() => reason;
}
