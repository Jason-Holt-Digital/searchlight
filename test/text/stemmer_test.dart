import 'dart:io';

import 'package:searchlight/src/text/stemmer.dart';
import 'package:snowball_stemmer/snowball_stemmer.dart';
import 'package:test/test.dart';

void main() {
  group('Stemmer', () {
    test('English stem of running is run', () {
      final stem = createStemmer('english');
      expect(stem, isNotNull);
      expect(stem!('running'), equals('run'));
    });

    test('English stem of dogs is dog', () {
      final stem = createStemmer('english');
      expect(stem, isNotNull);
      expect(stem!('dogs'), equals('dog'));
    });

    // Every tenth word of Snowball's english/voc.txt. Indexes on disk hold
    // stems, so English must stem exactly as snowball_stemmer 0.1.0 did.
    // tool/snowball/stem_identity.dart checks the full list and corpora.
    test('English stems match snowball_stemmer 0.1.0', () {
      final stem = createStemmer('english')!;
      final reference = SnowballStemmer(Algorithm.english).stem;
      final words = File(
        'test/text/snowball_english_voc_sample.txt',
      ).readAsLinesSync();
      expect(words, hasLength(4265));
      final mismatches = words.where((w) => stem(w) != reference(w));
      expect(mismatches, isEmpty);
    });

    test('returns null for unsupported language', () {
      expect(createStemmer('klingon'), isNull);
    });
  });
}
