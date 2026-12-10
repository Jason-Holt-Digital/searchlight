import 'dart:typed_data';

import 'package:searchlight/searchlight.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';

import 'book_pages.dart';

/// A vector per page and the function that embeds a query the same way.
typedef PageMeaning = ({
  VectorCollection vectors,
  Future<Float32List> Function(String text) embed,
  Future<void> Function() close,
});

/// One search over the books' pages and the reader's notes, and with
/// [meaning], over the pages' vectors too.
final class Library {
  Library(this.pages, List<Map<String, Object?>> notes, {this.meaning})
    : _notes = Searchlight.create(
        tokenizer: libraryTokenizer,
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
      if (meaning case final meaning?) Retriever.vectors(meaning.vectors),
    ]);
  }

  final PdfPageIndex pages;
  final PageMeaning? meaning;
  final Searchlight _notes;
  late final SearchIndex _index;

  /// The hits for [input] in [groups] (every hit when null), with the time
  /// the search took, including embedding [input] when there is
  /// [meaning]. Pass the previous result's [SearchIndexResult.next] as
  /// [after] for the following hits.
  Future<(SearchIndexResult, Duration)> search(
    String input,
    Set<String>? groups, {
    SearchIndexCursor? after,
  }) async {
    final watch = Stopwatch()..start();
    final vector = await meaning?.embed(input);
    final result = _index.search(
      Query.parse(input),
      vector: vector,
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
