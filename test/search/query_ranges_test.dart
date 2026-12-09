import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  group('Query.ranges', () {
    List<String> marked(String query, String text, {Tokenizer? tokenizer}) => [
          for (final r in Query.parse(query, tokenizer: tokenizer).ranges(text))
            text.substring(r.start, r.end),
        ];

    test('marks stemmed and diacritic-folded words', () {
      const text = 'Résumé of running wolves';
      expect(marked('"runs"', text), ['running']);
      expect(marked('resume', text), ['Résumé']);
    });

    test('marks the last unquoted word as a prefix only', () {
      expect(marked('fireb', 'fireball and fire'), ['fireball']);
      expect(marked('"fireb"', 'fireball and fire'), isEmpty);
    });

    test('marks a quoted phrase only where its words are adjacent', () {
      expect(
        marked('"magic missile"', 'magic missile, then missile magic'),
        ['magic', 'missile'],
      );
    });

    test('marks a hyphenated query word in both spellings', () {
      expect(
        marked('grid-based', 'a grid-based map, a grid based map'),
        ['grid', 'based', 'grid', 'based'],
      );
    });

    test('marks stop words when the query has nothing else', () {
      expect(marked('the', 'the cat'), ['the']);
    });

    test('marks a clause even when another clause has no match', () {
      final query = Query.parse('wolves dragons');
      expect(query.matches('running wolves'), isFalse);
      expect(marked('wolves dragons', 'running wolves'), ['wolves']);
    });

    test('sorts ranges by start whatever the clause order', () {
      expect(marked('dark fear', 'The fear of the dark'), ['fear', 'dark']);
    });

    test('merges ranges that clauses or occurrences share', () {
      expect(marked('magic "magic missile"', 'magic missile'), [
        'magic',
        'missile',
      ]);
      expect(marked('"ha ha"', 'ha ha ha'), ['ha', 'ha', 'ha']);
      // The prefix also matches the joined word, which spans both parts.
      expect(marked('grid', 'grid-based'), ['grid-based']);
    });

    test('is empty for an empty query', () {
      expect(Query.parse('').ranges('anything'), isEmpty);
    });
  });

  group('Query.ranges agrees with SearchHit.matches', () {
    const documents = [
      'Résumé of running wolves',
      'Fireball and fire, then a fireball again',
      'A grid-based map and a grid based map',
      'Magic missile, then missile magic',
      'The fear of the dark and the fearsome dark',
      'Die Hunde laufen schnell über die Brücke',
    ];
    const queries = [
      'wolves',
      '"runs"',
      'resume',
      'fireb',
      '"fire"',
      'dark fear',
      'grid',
      'grid-based',
      '"magic missile"',
      'the',
      'fear dark',
      'hund',
      'brucke',
    ];
    final tokenizers = {
      'plain': Tokenizer(),
      'english': Tokenizer(stemming: true, useDefaultStopWords: true),
      'german': Tokenizer(
        language: 'german',
        stemming: true,
        useDefaultStopWords: true,
      ),
    };

    for (final MapEntry(key: name, value: tokenizer) in tokenizers.entries) {
      test('with the $name tokenizer', () {
        final db = Searchlight.create(
          tokenizer: tokenizer,
          schema: Schema({'body': const TypedField(SchemaType.string)}),
        );
        for (final (i, text) in documents.indexed) {
          db.insert({'id': '$i', 'body': text});
        }
        var compared = 0;
        for (final input in queries) {
          final query = Query.parse(input, tokenizer: tokenizer);
          final result = db.search(query: query, limit: documents.length);
          for (final hit in result.hits) {
            final text = hit.document.getString('body');
            expect(
              query.ranges(text),
              hit.matches['body'],
              reason: '$input in "$text"',
            );
            compared++;
          }
        }
        expect(compared, greaterThan(5));
      });
    }
  });
}
