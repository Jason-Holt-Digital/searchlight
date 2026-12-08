import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

typedef Ranges = List<({int start, int end})>;

Searchlight _db({SearchAlgorithm algorithm = SearchAlgorithm.bm25}) =>
    Searchlight.create(
      algorithm: algorithm,
      stemming: true,
      useDefaultStopWords: true,
      schema: Schema({
        'kind': const TypedField(SchemaType.enumType),
        'bookId': const TypedField(SchemaType.enumType),
        'title': const TypedField(SchemaType.string),
        'body': const TypedField(SchemaType.string),
      }),
    );

Map<String, Ranges> _matches(Searchlight db, String query, String id) => db
    .search(query: Query.parse(query), limit: db.count)
    .hits
    .singleWhere((hit) => hit.id == id)
    .matches;

Set<String> _ids(Searchlight db, String query) => {
      for (final hit
          in db.search(query: Query.parse(query), limit: db.count).hits)
        hit.id,
    };

void main() {
  group('search(Query) match ranges', () {
    test('mark each word of a phrase', () {
      final db = _db()..insert({'id': 'a', 'body': 'Cast Magic Missile now'});
      expect(_matches(db, '"magic missile"', 'a'), {
        'body': [(start: 5, end: 10), (start: 11, end: 18)],
      });
    });

    test('a hyphenated query marks each half, not the joined form', () {
      final db = _db()..insert({'id': 'a', 'body': 'grid-based movement'});
      expect(_matches(db, 'grid-based', 'a'), {
        'body': [(start: 0, end: 4), (start: 5, end: 10)],
      });
    });

    test('mark the whole word when case folding changes its length', () {
      final db = _db()..insert({'id': 'a', 'body': 'Straße'});
      expect(_matches(db, 'strasse', 'a'), {
        'body': [(start: 0, end: 6)],
      });
    });

    test(
        'a hyphenated word also indexes its joined form, which spans '
        'both halves', () {
      final db = _db()..insert({'id': 'a', 'body': 'grid-based movement'});
      expect(_matches(db, 'gridbased', 'a'), {
        'body': [(start: 0, end: 10)],
      });
    });

    test('mark whole longer words the last word begins', () {
      final db = _db()..insert({'id': 'a', 'title': 'Fireball and fire'});
      expect(_matches(db, 'fire', 'a'), {
        'title': [(start: 0, end: 8), (start: 13, end: 17)],
      });
    });

    test('leave out fields that do not satisfy the whole query', () {
      final db = _db()
        ..insert({'id': 'a', 'title': 'fire', 'body': 'fire and ice'});
      expect(_matches(db, 'fire ice', 'a').keys, ['body']);
    });

    test('mark stop words when the query has nothing else', () {
      final db = _db()..insert({'id': 'a', 'body': 'Into the woods'});
      expect(_matches(db, 'the', 'a'), {
        'body': [(start: 5, end: 8)],
      });
    });

    test('every range covers a word the query matched', () {
      final db = _db();
      const bodies = [
        'The dragon’s breath: fire-based, 8d6 damage.',
        'Dragonborn and dragons fly; a dragon-rider follows.',
        'Éowyn met the goblin near the cave map.',
        'Roll a d12+2 for hit points, then hit again.',
      ];
      for (final (i, body) in bodies.indexed) {
        db.insert({'id': '$i', 'body': body});
      }
      const queries = [
        'dragon',
        '"dragon rider"',
        'fire-based',
        'eowyn goblin',
        'hit points',
        'd12',
        'the',
        'cave ma',
      ];
      final analyzer = Tokenizer(stemming: true);
      var checked = 0;
      for (final input in queries) {
        final query = Query.parse(input);
        for (final hit in db.search(query: query, limit: db.count).hits) {
          final text = hit.document.getString('body');
          for (final range in hit.matches['body']!) {
            final word = text.substring(range.start, range.end);
            final whole = analyzer
                .analyze(word, keepStopWords: true)
                .where((t) => t.start == 0 && t.end == word.length);
            expect(
              whole.any(
                (t) => query.clauses.any(
                  (c) => c.tokens.indexed.any(
                    (e) =>
                        t.term == e.$2.term ||
                        (c.prefix &&
                            e.$1 == c.tokens.length - 1 &&
                            t.term.startsWith(e.$2.term)),
                  ),
                ),
              ),
              isTrue,
              reason: '"$word" in "$text" for $input',
            );
            checked++;
          }
        }
      }
      expect(checked, greaterThan(10));
    });
  });

  group('search(Query) matching', () {
    test('every algorithm applies the phrase rule', () {
      for (final algorithm in SearchAlgorithm.values) {
        final db = _db(algorithm: algorithm)
          ..insert({'id': 'a', 'body': 'magic missile'})
          ..insert({'id': 'b', 'body': 'missile of magic'});
        expect(_ids(db, '"magic missile"'), {'a'}, reason: algorithm.name);
        expect(_ids(db, 'magic missile'), {'a', 'b'}, reason: algorithm.name);
      }
    });

    test("the query is read with the database's tokenizer", () {
      final db = Searchlight.create(
        schema: Schema({'body': const TypedField(SchemaType.string)}),
      )..insert({'id': 'a', 'body': 'studies'});
      // Query.parse stems by default; this database does not.
      expect(_ids(db, 'studies'), {'a'});
    });

    test('a removed document stops matching, and adding it back restores it',
        () {
      final db = _db()
        ..insert({'id': 'a', 'body': 'owlbear den'})
        ..insert({'id': 'b', 'body': 'owlbear tracks'})
        ..remove('a');
      expect(_ids(db, 'owlbear den'), isEmpty);
      expect(_ids(db, 'owlbear'), {'b'});
      db.insert({'id': 'a', 'body': 'owlbear den'});
      expect(_ids(db, 'owlbear den'), {'a'});
    });

    test('a query with no words matches nothing', () {
      final db = _db()..insert({'id': 'a', 'body': 'anything'});
      expect(db.search(query: Query.parse('?!')).count, 0);
    });
  });

  group('search(Query) counts', () {
    test('count every matching document by book and kind', () {
      final db = _db()
        ..insert({'id': '1', 'bookId': 'srd', 'kind': 'page', 'body': 'fear'})
        ..insert({'id': '2', 'bookId': 'srd', 'kind': 'note', 'body': 'fear'})
        ..insert({'id': '3', 'bookId': 'fate', 'kind': 'page', 'body': 'fear'})
        ..insert({'id': '4', 'kind': 'board', 'body': 'fear'})
        ..insert({'id': '5', 'bookId': 'fate', 'kind': 'page', 'body': 'calm'});
      final result = db.search(query: Query.parse('fear'), limit: 1);
      expect(result.hits, hasLength(1));
      expect(result.countsByBook, {'srd': 2, 'fate': 1});
      expect(result.countsByKind, {'page': 2, 'note': 1, 'board': 1});
    });
  });

  group('search(Query) after a snapshot', () {
    test('restored indexes return the same hits and ranges', () {
      final db = _db()
        ..insert({'id': 'a', 'body': 'Cast magic missile'})
        ..insert({'id': 'b', 'title': 'Missile', 'body': 'a magic missile'});
      for (final restored in [
        Searchlight.fromJson(db.toJson()),
        Searchlight.deserialize(db.serialize()),
      ]) {
        for (final query in ['"magic missile"', 'missile', 'mag']) {
          final before = db.search(query: Query.parse(query)).hits;
          final after = restored.search(query: Query.parse(query)).hits;
          expect(
            [for (final h in after) '${h.id} ${h.matches}'],
            [for (final h in before) '${h.id} ${h.matches}'],
            reason: query,
          );
        }
      }
    });
  });
}
