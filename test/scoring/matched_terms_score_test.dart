import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  Searchlight create(SearchAlgorithm algorithm, {Tokenizer? tokenizer}) =>
      Searchlight.create(
        algorithm: algorithm,
        tokenizer: tokenizer,
        schema: Schema({'title': const TypedField(SchemaType.string)}),
      );

  test('PT15 scores a quoted word only where it is the whole word (#22)', () {
    final db = create(SearchAlgorithm.pt15)
      ..insert({'id': 'a', 'title': 'fire fireball'});
    addTearDown(db.dispose);

    expect(db.search(query: Query.parse('"fire"')).hits.single.score, 14.0);
    expect(db.search(query: Query.parse('fireb')).hits.single.score, 13.0);
  });

  group('a multi-word match of a whole tokenize-skip value (#23)', () {
    final tokenizer = Tokenizer(tokenizeSkipProperties: {'title'});

    test('earns the QPS exact-match bonus', () {
      final db = create(SearchAlgorithm.qps, tokenizer: tokenizer)
        ..insert({'id': 'a', 'title': 'new york'})
        ..insert({'id': 'b', 'title': 'new yorker'});
      addTearDown(db.dispose);

      final hits =
          db.search(query: Query.parse('new york', tokenizer: tokenizer)).hits;
      final byId = {for (final hit in hits) hit.id: hit.score};
      expect(byId['a']! - byId['b']!, 1.0);
    });
  });
}
