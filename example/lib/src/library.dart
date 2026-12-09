import 'package:searchlight/searchlight.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

/// One search over the books' pages and the reader's notes.
final class Library {
  Library(this.pages, List<Map<String, Object?>> notes)
      : _notes = Searchlight.create(
          // The analyzer the page index uses by default, so a query
          // matches the same words in pages and notes.
          tokenizer: Tokenizer(stemming: true, useDefaultStopWords: true),
          schema: Schema({
            'kind': const TypedField(SchemaType.enumType),
            'bookId': const TypedField(SchemaType.enumType),
            'page': const TypedField(SchemaType.number),
            'title': const TypedField(SchemaType.string),
            'body': const TypedField(SchemaType.string),
          }),
        ) {
    notes.forEach(_notes.insert);
    _index = SearchIndex([
      pages.retriever,
      Retriever.records(_notes, group: 'bookId', kind: 'kind', page: 'page'),
    ]);
  }

  final PdfPageIndex pages;
  final Searchlight _notes;
  late final SearchIndex _index;

  /// The hits for [input] in [groups] (every hit when null), with the time
  /// the search took. Pass the previous result's [SearchIndexResult.next] as [after]
  /// for the following hits.
  (SearchIndexResult, Duration) search(
    String input,
    Set<String>? groups, {
    SearchIndexCursor? after,
  }) {
    final watch = Stopwatch()..start();
    final result = _index.search(
      Query.parse(input),
      groups: groups,
      limit: 100,
      after: after,
    );
    return (result, watch.elapsed);
  }

  /// The text of [hit] by field, as its match ranges index it.
  Map<String, String> fieldsOf(SearchIndexHit hit) {
    if (hit.document case final document?) {
      return {
        for (final MapEntry(:key, :value) in document.toMap().entries)
          if (value is String) key: value,
      };
    }
    return pages.pageText(hit.group!, hit.page!) ?? const {};
  }
}
