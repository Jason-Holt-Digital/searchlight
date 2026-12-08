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
