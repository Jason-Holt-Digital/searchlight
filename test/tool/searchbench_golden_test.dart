import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

import '../../tool/searchbench/src/corpus.dart';
import '../../tool/searchbench/src/golden.dart';

void main() {
  group('hitOffsetFailure', () {
    const page = (
      id: 'a#1',
      bookId: 'a',
      number: 1,
      text: 'fireball fire',
      alt: '',
    );
    final query = Query.parse('"fire"');

    test('a range that cuts a longer word fails', () {
      expect(
        hitOffsetFailure(
          page,
          {
            'text': [(start: 0, end: 4)],
          },
          query,
        ),
        isNotNull,
      );
    });

    test('a range over the whole query word passes', () {
      expect(
        hitOffsetFailure(
          page,
          {
            'text': [(start: 9, end: 13)],
          },
          query,
        ),
        isNull,
      );
    });
  });

  group('scan', () {
    final pages = {
      for (final MapEntry(:key, :value) in {
        'a#1': 'Cast Magic Missile at the goblin.',
        'a#2': 'A missile of pure magic.',
        'a#3': 'Use a grid-based map.',
        'a#4': 'Movement is based on a grid.',
        'a#5': 'Jérémie joins the fête.',
        'a#6': 'JEREMIE never came. Roll a d12+2.',
        'a#7': 'Roll a d120 over there.',
      }.entries)
        key: readerWords(value),
    };

    test('a quoted phrase needs its words adjacent and in order', () {
      expect(scan(pages, '"magic missile"'), {'a#1'});
    });

    test('a hyphenated word reads as adjacent words', () {
      expect(scan(pages, 'grid-based'), {'a#3'});
    });

    test('accents and case are ignored on both sides', () {
      expect(scan(pages, 'Jérémie'), {'a#5', 'a#6'});
      expect(scan(pages, 'fete'), {'a#5'});
    });

    test('d12+ matches d12 as a whole word', () {
      expect(scan(pages, 'd12+'), {'a#6'});
    });

    test('a stop word is a whole word too', () {
      expect(scan(pages, 'the'), {'a#1', 'a#5'});
    });
  });

  group('hitTextFailure', () {
    String? failure(String text, String query) => hitTextFailure(
          (id: 'a#1', bookId: 'a', number: 1, text: text, alt: text),
          readerWords(text),
          query,
        );

    test('accepts the query word and its inflections', () {
      expect(failure('Under stress.', 'stress'), isNull);
      expect(failure('Two stresses.', 'stress'), isNull);
      expect(failure('A spell.', 'spells'), isNull);
      expect(failure('Roll two d12s.', 'd12'), isNull);
      expect(failure('They travelled far.', 'travel'), isNull);
    });

    test('flags a page that lacks a query word', () {
      expect(failure('Down the street.', 'stress'), isNotNull);
      expect(failure('Over there.', 'the'), isNotNull);
      expect(failure('A spellbook.', 'spells'), isNotNull);
      expect(failure('An initial roll.', 'initiative'), isNotNull);
    });
  });
}
