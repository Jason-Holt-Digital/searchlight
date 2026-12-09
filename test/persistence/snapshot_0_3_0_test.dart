@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

/// `snapshot_0_3_0.json` and its hits were written by searchlight 0.3.0
/// with `language: 'en'`, stemming, default stop words and a
/// tokenize-skip `sku` field.
void main() {
  test('a 0.3.0 snapshot restores with the same hits', () {
    Object? read(String name) =>
        jsonDecode(File('test/fixtures/$name').readAsStringSync());
    final restored = Searchlight.fromJson(
      read('snapshot_0_3_0.json')! as Map<String, Object?>,
    );
    final expected = read('snapshot_0_3_0_hits.json')! as Map<String, Object?>;

    expect(restored.language, 'english');
    for (final MapEntry(key: input, value: hits) in expected.entries) {
      final actual = restored.search(query: Query.parse(input)).hits;
      expect(
        [
          for (final hit in actual)
            {
              'id': hit.id,
              'score': hit.score,
              'matches': {
                for (final e in hit.matches.entries)
                  e.key: [
                    for (final r in e.value) [r.start, r.end],
                  ],
              },
            },
        ],
        hits,
        reason: input,
      );
    }
  });
}
