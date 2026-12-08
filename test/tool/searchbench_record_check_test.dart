import 'package:test/test.dart';

import '../../tool/searchbench/src/golden.dart';
import '../../tool/searchbench/src/record_check.dart';
import '../../tool/searchbench/src/records.dart';

void main() {
  test('a known-fail case with counts that differ from its hits fails', () {
    final record = (
      id: 'r1',
      kind: 'highlight',
      bookId: 'a',
      page: 1,
      fields: {'text': 'Cast fireball.'},
    );
    // The index files the record under another book, so its counts
    // disagree with the hits.
    final db = buildRecordIndex([
      (
        id: record.id,
        kind: record.kind,
        bookId: 'b',
        page: record.page,
        fields: record.fields,
      ),
    ]);
    addTearDown(db.dispose);
    final [result] = checkRecords(
      records: [record],
      db: db,
      cases: [
        GoldenCase(
          id: 'fireball',
          query: 'fireball',
          corpus: 'public',
          knownFail: true,
          count: 1,
        ),
      ],
      corpusName: 'public',
    );
    expect(result['countsMatchHits'], isFalse);
    expect(result['result'], 'FAIL');
  });
}
