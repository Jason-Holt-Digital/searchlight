import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  group('Query', () {
    test('grid-based needs grid and based as adjacent words', () {
      final query = Query.parse('grid-based');
      expect(query.matches('Use a grid-based map.'), isTrue);
      expect(query.matches('Use a grid based map.'), isTrue);
      expect(query.matches('Movement is based on a grid.'), isFalse);
    });

    test('"magic missile" needs the words adjacent and in order', () {
      final query = Query.parse('"magic missile"');
      expect(query.matches('Cast Magic Missile at the goblin.'), isTrue);
      expect(query.matches('Two magic missiles.'), isTrue);
      expect(query.matches('A missile of pure magic.'), isFalse);
      expect(query.matches('Magic: a missile.'), isFalse);
    });

    test('the, a stop-word-only query, matches the whole word', () {
      final query = Query.parse('the');
      expect(query.matches('Over the hill.'), isTrue);
      expect(query.matches('Over there.'), isFalse);
      expect(Query.parse('a').matches('An apple.'), isFalse);
    });

    test('d12+ matches d12 and ignores the punctuation', () {
      final query = Query.parse('d12+');
      expect(query.matches('Roll a d12+2.'), isTrue);
      expect(query.matches('Roll a d12.'), isTrue);
      expect(query.matches('Roll a d10 or d8.'), isFalse);
    });

    test('punctuation alone parses to an empty query that matches nothing', () {
      final query = Query.parse('+ -- "');
      expect(query.isEmpty, isTrue);
      expect(query.matches('+ -- "'), isFalse);
    });

    test('every word is required', () {
      final query = Query.parse('hit points');
      expect(query.matches('You lose hit points.'), isTrue);
      expect(query.matches('Points of light.'), isFalse);
    });

    test('only the last word matches as a prefix', () {
      expect(Query.parse('fire bal').matches('a ball of fire'), isTrue);
      expect(Query.parse('fir ball').matches('a ball of fire'), isFalse);
      expect(Query.parse('"fire bal"').matches('fire ball'), isFalse);
    });

    test('stop words drop out of a query that has other words', () {
      expect(Query.parse('the dragon').matches('A dragon appears.'), isTrue);
    });

    test('a quoted stop word keeps its place in the phrase', () {
      final query = Query.parse('"ball of fire"');
      expect(query.matches('A ball of fire.'), isTrue);
      expect(query.matches('A ball, fire.'), isFalse);
    });

    test('case, diacritics and inflections are ignored', () {
      const record = "Éowyn's goblin cave map";
      expect(Query.parse('eowyn').matches(record), isTrue);
      expect(Query.parse('goblin map').matches(record), isTrue);
      expect(Query.parse('goblins maps').matches(record), isTrue);
      expect(Query.parse('Jérémie').matches('JEREMIE came.'), isTrue);
    });

    test('trailing punctuation and stop words keep the prefix', () {
      for (final input in ['fireb ?', 'fireb +']) {
        final query = Query.parse(input);
        expect(query.clauses.single.prefix, isTrue, reason: input);
        expect(query.matches('A fireball.'), isTrue, reason: input);
      }
      final bag = Query.parse('bag of');
      expect(bag.clauses.single.prefix, isTrue);
      expect(bag.matches('A bag of holding.'), isTrue);
      expect(bag.matches('Baggage.'), isTrue);
    });

    test('punctuation between words splits them into separate words', () {
      final strDex = Query.parse('str/dex');
      expect(strDex.clauses, hasLength(2));
      expect(strDex.matches('Add DEX, then STR.'), isTrue);
      expect(strDex.matches('Add STR and DEX.'), isTrue);
      expect(Query.parse('fire,ice').matches('Ice, then fire.'), isTrue);
    });

    test("an apostrophe splits a word as the tokenizer does: owlbear's", () {
      final query = Query.parse("owlbear's");
      expect(
        [for (final c in query.clauses) c.tokens.map((t) => t.term).toList()],
        [
          ['owlbear'],
          ['s'],
        ],
      );
      expect(query.matches("The owlbear's den."), isTrue);
      expect(query.matches('Owlbears sleep.'), isTrue);
    });

    test('a hyphenated word stays one phrase clause', () {
      final query = Query.parse('grid-based maps');
      expect(query.clauses, hasLength(2));
      expect(query.clauses.first.tokens.map((t) => t.term), ['grid', 'base']);
    });

    test('empty and whitespace-only input parse to an empty query', () {
      for (final input in ['', '  \t\n ']) {
        final query = Query.parse(input);
        expect(query.isEmpty, isTrue);
        expect(query.matches('anything'), isFalse);
      }
    });

    test('an unclosed quote is a phrase to the end, with no prefix', () {
      final query = Query.parse('"magic missil');
      expect(query.clauses.single.prefix, isFalse);
      expect(query.matches('Cast magic missile.'), isTrue);
      expect(query.matches('A missile of magic.'), isFalse);
      expect(query.matches('Magic missiles.'), isTrue);
      expect(Query.parse('"magic missi').matches('Magic missile.'), isFalse);
    });

    test('queries are values and their lists cannot change', () {
      expect(Query.parse('fire bal'), Query.parse('fire bal'));
      expect(
        Query.parse('fire bal').hashCode,
        Query.parse('fire bal').hashCode,
      );
      expect(Query.parse('fire bal'), isNot(Query.parse('fire ball')));
      final query = Query.parse('"magic missile"');
      expect(query.clauses.clear, throwsUnsupportedError);
      expect(() => query.clauses.first.tokens.clear(), throwsUnsupportedError);
    });

    test('clauses expose the analyzed tokens', () {
      final query = Query.parse('"magic missile" fire-bal');
      expect(query.clauses, hasLength(2));
      expect(query.clauses.first.tokens.map((t) => t.term), [
        'magic',
        'missil',
      ]);
      expect(query.clauses.first.prefix, isFalse);
      expect(query.clauses.last.tokens.map((t) => t.term), ['fire', 'bal']);
      expect(query.clauses.last.prefix, isTrue);
    });
  });
}
