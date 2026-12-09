@TestOn('browser || node')
library;

import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  test('records search through SearchIndex when compiled for the web', () {
    final db = Searchlight.create(
      schema: Schema({
        'kind': const TypedField(SchemaType.enumType),
        'bookId': const TypedField(SchemaType.enumType),
        'body': const TypedField(SchemaType.string),
      }),
    )
      ..insert({'id': 'a', 'kind': 'page', 'bookId': 'x', 'body': 'fear'})
      ..insert({'id': 'b', 'kind': 'note', 'body': 'fear fear'});
    final result = SearchIndex([Retriever.records(db)])
        .search(Query.parse('fear'), SearchContext(bookId: 'x'));
    expect([for (final h in result.hits) h.id], ['a', 'b']);
    expect(result.hits.first.tier, ContextTier.currentBook);
  });

  test('DiskCollection is native only', () {
    expect(
      () => DiskCollection.open('pages'),
      throwsA(
        isA<UnsupportedError>().having(
          (e) => e.message,
          'message',
          'DiskCollection needs dart:io and dart:ffi',
        ),
      ),
    );
  });
}
