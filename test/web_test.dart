@TestOn('browser || node')
library;

import 'dart:typed_data';

import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  test('records search through SearchIndex when compiled for the web', () {
    final db =
        Searchlight.create(
            schema: Schema({
              'kind': const TypedField(SchemaType.enumType),
              'bookId': const TypedField(SchemaType.enumType),
              'body': const TypedField(SchemaType.string),
            }),
          )
          ..insert({'id': 'a', 'kind': 'page', 'bookId': 'x', 'body': 'fear'})
          ..insert({'id': 'b', 'kind': 'note', 'body': 'fear fear'});
    final index = SearchIndex([
      Retriever.records(db, group: 'bookId', kind: 'kind'),
    ]);
    final result = index.search(Query.parse('fear'), groups: {'x'});
    expect([for (final h in result.hits) h.id], ['a']);
    expect(result.countsByKind, {'page': 1});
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

  test('VectorCollection works in memory and is stored natively only', () {
    const spec = VectorSpec(
      model: 'm',
      modelSha256: 'm',
      tokenizerSha256: 't',
      runtime: 'r',
      dims: 4,
      windows: 'first512',
    );
    final store = VectorCollection.memory(spec: spec)
      ..replaceGroup('book', [
        PageVector(1, Float32List.fromList([1, 0, 0, 0])),
        PageVector(2, Float32List.fromList([0, 1, 0, 0])),
      ]);
    final hits = store.search(Float32List.fromList([0, 1, 0, 0]));
    expect([for (final h in hits) h.page], [2, 1]);
    expect(
      () => VectorCollection.open('vectors', spec: spec),
      throwsA(isA<UnsupportedError>()),
    );
  });

  test('FileStorage is native only', () async {
    final storage = FileStorage(path: 'db.json');
    final unsupported = throwsA(
      isA<UnsupportedError>().having(
        (e) => e.message,
        'message',
        'FileStorage needs dart:io',
      ),
    );
    await expectLater(storage.load(), unsupported);
    await expectLater(storage.save(Uint8List(0)), unsupported);
  });
}
