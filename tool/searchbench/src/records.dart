import 'dart:math' as math;

import 'package:searchlight/searchlight.dart';

import 'corpus.dart';

/// A reader record cut from a corpus page: a highlight, bookmark, page tag,
/// contents entry, or clip, with its text by field.
typedef ReaderRecord = ({
  String id,
  String kind,
  String bookId,
  int page,
  Map<String, String> fields,
});

const _kinds = ['highlight', 'bookmark', 'pageTag', 'contents', 'clip'];
final _word = RegExp(r'\S+');

/// [count] records cut from random pages of [books], the same for the same
/// [seed]. Each record's `text` is a run of 3 to 40 words from its page.
/// Every third record also has a `note` from a random page.
List<ReaderRecord> generateRecords(
  List<Book> books,
  int count, {
  int seed = 1,
}) {
  final pages = [
    for (final book in books) ...book.pages,
  ];
  final random = math.Random(seed);
  Page anyPage() => pages[random.nextInt(pages.length)];
  String snippet(Page page) {
    final words = _word.allMatches(page.text).toList();
    final start = random.nextInt(words.length);
    final end = math.min(words.length, start + 3 + random.nextInt(38));
    return page.text.substring(words[start].start, words[end - 1].end);
  }

  final records = <ReaderRecord>[];
  for (var i = 0; i < count; i++) {
    final page = anyPage();
    final text = snippet(page);
    final note = i % 3 == 0 ? snippet(anyPage()) : null;
    records.add(
      (
        id: 'r$i',
        kind: _kinds[i % _kinds.length],
        bookId: page.bookId,
        page: page.number,
        fields: {'text': text, if (note != null) 'note': note},
      ),
    );
  }
  return records;
}

/// The in-memory index of reader records.
Searchlight buildRecordIndex(List<ReaderRecord> records) {
  final db = Searchlight.create(
    schema: Schema({
      'kind': const TypedField(SchemaType.enumType),
      'bookId': const TypedField(SchemaType.enumType),
      'page': const TypedField(SchemaType.number),
      'text': const TypedField(SchemaType.string),
      'note': const TypedField(SchemaType.string),
    }),
    tokenizer: Tokenizer(
      stemming: true,
      useDefaultStopWords: true,
    ),
  );
  for (final r in records) {
    db.insert({
      'id': r.id,
      'kind': r.kind,
      'bookId': r.bookId,
      'page': r.page,
      ...r.fields,
    });
  }
  return db;
}
