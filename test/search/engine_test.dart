// Copyright 2024 Kingdom Seed. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';

import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  group('Searchlight search()', () {
    late Searchlight db;

    setUp(() {
      db = Searchlight.create(
        schema: Schema({
          'title': const TypedField(SchemaType.string),
          'body': const TypedField(SchemaType.string),
          'price': const TypedField(SchemaType.number),
        }),
      );
    });

    test('search by matching term returns the document with score > 0', () {
      db.insert({
        'id': 'doc1',
        'title': 'hello world',
        'body': 'foo',
        'price': 10,
      });

      final result = db.search(query: Query.parse('hello'));

      expect(result.count, 1);
      expect(result.hits, hasLength(1));
      expect(result.hits.first.id, 'doc1');
      expect(result.hits.first.score, greaterThan(0));
    });

    test('search returns results sorted by score descending', () {
      // Doc with "hello" in title only
      db
        ..insert(
          {'id': 'a', 'title': 'hello', 'body': 'nothing', 'price': 1},
        )
        // Doc with "hello" in both title and body — higher relevance
        ..insert({
          'id': 'b',
          'title': 'hello world',
          'body': 'hello again',
          'price': 2,
        });

      final result = db.search(query: Query.parse('hello'));

      expect(result.hits.length, greaterThanOrEqualTo(2));
      // First hit should have score >= second hit
      expect(
        result.hits[0].score,
        greaterThanOrEqualTo(result.hits[1].score),
      );
    });

    test('search with limit restricts result count', () {
      db
        ..insert(
          {'id': 'a', 'title': 'hello alpha', 'body': 'x', 'price': 1},
        )
        ..insert(
          {'id': 'b', 'title': 'hello beta', 'body': 'x', 'price': 2},
        )
        ..insert(
          {'id': 'c', 'title': 'hello gamma', 'body': 'x', 'price': 3},
        );

      final result = db.search(query: Query.parse('hello'), limit: 2);

      expect(result.hits, hasLength(2));
      expect(result.count, 3); // total matches, not just page
    });

    test('search with offset skips results', () {
      db
        ..insert(
          {'id': 'a', 'title': 'hello alpha', 'body': 'x', 'price': 1},
        )
        ..insert(
          {'id': 'b', 'title': 'hello beta', 'body': 'x', 'price': 2},
        )
        ..insert(
          {'id': 'c', 'title': 'hello gamma', 'body': 'x', 'price': 3},
        );

      final all = db.search(query: Query.parse('hello'));
      final page2 = db.search(query: Query.parse('hello'), offset: 1);

      expect(page2.hits, hasLength(2));
      expect(page2.count, 3); // total is still 3
      // The first hit from page2 should be the second hit from all
      expect(page2.hits.first.id, all.hits[1].id);
    });

    test('search with no matching term returns empty results', () {
      db.insert(
        {'id': 'a', 'title': 'hello world', 'body': 'x', 'price': 1},
      );

      final result = db.search(query: Query.parse('nonexistent'));

      expect(result.count, 0);
      expect(result.hits, isEmpty);
    });

    test('search with empty term returns all documents with score 0', () {
      db
        ..insert(
          {'id': 'a', 'title': 'hello', 'body': 'x', 'price': 1},
        )
        ..insert(
          {'id': 'b', 'title': 'world', 'body': 'y', 'price': 2},
        );

      final result = db.search(); // empty term

      expect(result.count, 2);
      expect(result.hits, hasLength(2));
      for (final hit in result.hits) {
        expect(hit.score, 0.0);
      }
    });

    test('search with properties restricts which fields are searched', () {
      // "hello" appears only in body, not in title
      db.insert(
        {'id': 'a', 'title': 'world', 'body': 'hello', 'price': 1},
      );

      // Search only title — should NOT find "hello"
      final titleOnly = db.search(
        query: Query.parse('hello'),
        properties: ['title'],
      );
      expect(titleOnly.count, 0);

      // Search only body — should find "hello"
      final bodyOnly = db.search(
        query: Query.parse('hello'),
        properties: ['body'],
      );
      expect(bodyOnly.count, 1);
      expect(bodyOnly.hits.first.id, 'a');
    });

    test('search requires every query word', () {
      db
        ..insert({
          'id': 'a',
          'title': 'hello world',
          'body': 'x',
          'price': 1,
        })
        ..insert({
          'id': 'b',
          'title': 'hello',
          'body': 'x',
          'price': 2,
        });

      final result = db.search(query: Query.parse('hello world'));

      // Only 'a' holds both words.
      expect(result.hits.map((h) => h.id), ['a']);
    });

    test('search with boost increases score for boosted fields', () {
      // Doc 'a' has "hello" in body only
      db
        ..insert(
          {'id': 'a', 'title': 'nothing', 'body': 'hello', 'price': 1},
        )
        // Doc 'b' has "hello" in title only
        ..insert(
          {'id': 'b', 'title': 'hello', 'body': 'nothing', 'price': 2},
        );

      // Without boost, scores may be similar
      final noBoosted = db.search(query: Query.parse('hello'));

      // With heavy boost on body, doc 'a' should score higher
      final boosted = db.search(
        query: Query.parse('hello'),
        boost: {'body': 10.0},
      );

      // Find doc 'a' score in both
      final aScoreNoBoosted = noBoosted.hits
          .firstWhere((h) => h.id == 'a')
          .score;
      final aScoreBoosted = boosted.hits.firstWhere((h) => h.id == 'a').score;

      expect(aScoreBoosted, greaterThan(aScoreNoBoosted));
    });

    test('count in SearchResult reflects total matches, not just page', () {
      for (var i = 0; i < 25; i++) {
        db.insert({
          'id': 'doc$i',
          'title': 'hello $i',
          'body': 'x',
          'price': i,
        });
      }

      // Default limit is 10
      final result = db.search(query: Query.parse('hello'));

      expect(result.hits, hasLength(10));
      expect(result.count, 25);
    });

    test('elapsed in SearchResult is a structured non-negative payload', () {
      db.insert(
        {'id': 'a', 'title': 'hello', 'body': 'x', 'price': 1},
      );

      final result = db.search(query: Query.parse('hello'));

      expect(result.elapsed, isA<SearchlightElapsedTime>());
      expect(result.elapsed.raw, greaterThanOrEqualTo(0));
      expect(result.elapsed.formatted, isNotEmpty);
      expect(result.elapsed.duration, isA<Duration>());
    });

    test('after remove, search no longer finds the document', () {
      db.insert(
        {'id': 'a', 'title': 'hello world', 'body': 'x', 'price': 1},
      );

      // Verify it's findable before removal
      final before = db.search(query: Query.parse('hello'));
      expect(before.count, 1);

      db.remove('a');

      final after = db.search(query: Query.parse('hello'));
      expect(after.count, 0);
      expect(after.hits, isEmpty);
    });

    test('not filter count matches hits after deleting a document', () {
      final filteredDb =
          Searchlight.create(
              schema: Schema({
                'title': const TypedField(SchemaType.string),
                'active': const TypedField(SchemaType.boolean),
              }),
            )
            ..insert({'id': 'doc1', 'title': 'hello alpha', 'active': true})
            ..insert({'id': 'doc2', 'title': 'hello beta', 'active': false})
            ..insert({'id': 'doc3', 'title': 'hello gamma', 'active': true})
            ..remove('doc2');

      final result = filteredDb.search(
        query: Query.parse('hello'),
        where: {
          'logic': not({'active': eq(false)}),
        },
      );

      expect(result.count, 2);
      expect(result.hits, hasLength(2));
      expect(result.hits.map((h) => h.id).toSet(), {'doc1', 'doc3'});
    });

    test('a quoted word matches only the whole word', () {
      db
        ..insert({
          'id': 'a',
          'title': 'hello world',
          'body': 'greetings',
          'price': 1,
        })
        ..insert({
          'id': 'b',
          'title': 'helloworld together',
          'body': 'no space',
          'price': 2,
        })
        ..insert({
          'id': 'c',
          'title': 'say hello now',
          'body': 'greeting again',
          'price': 3,
        });

      final quoted = db.search(query: Query.parse('"hello"'));
      final prefix = db.search(query: Query.parse('hello'));

      // An unquoted last word is also a prefix, so it finds 'helloworld'.
      expect(quoted.hits.map((h) => h.id).toSet(), {'a', 'c'});
      expect(prefix.hits.map((h) => h.id).toSet(), {'a', 'b', 'c'});
    });

    // Item 6: Empty term + properties triggers search path
    test('empty term with properties triggers search (returns all docs)', () {
      db
        ..insert(
          {'id': 'a', 'title': 'hello world', 'body': 'foo', 'price': 1},
        )
        ..insert(
          {'id': 'b', 'title': 'goodbye moon', 'body': 'bar', 'price': 2},
        );

      // In Orama: term='' + properties=['title'] triggers index.search()
      // which pushes '' token and returns all docs that have the property
      final result = db.search(properties: ['title']);

      // Should trigger the search path and find all docs with 'title'
      expect(result.count, 2);
      final ids = result.hits.map((h) => h.id).toSet();
      expect(ids, containsAll(['a', 'b']));
    });

    test('after update, search finds the new document content', () {
      db
        ..insert(
          {'id': 'a', 'title': 'hello world', 'body': 'x', 'price': 1},
        )
        // Update: change title from "hello world" to "goodbye moon"
        ..update('a', {
          'id': 'a',
          'title': 'goodbye moon',
          'body': 'x',
          'price': 1,
        });

      // Old term should not match
      final oldResult = db.search(query: Query.parse('hello'));
      expect(oldResult.count, 0);

      // New term should match
      final newResult = db.search(query: Query.parse('goodbye'));
      expect(newResult.count, 1);
      expect(newResult.hits.first.id, 'a');
    });

    test('search runs beforeSearch then afterSearch hooks', () {
      final calls = <String>[];
      late SearchlightSearchParams capturedParams;
      late SearchResult capturedResults;
      late String capturedLanguage;
      final hookedDb =
          Searchlight.create(
            schema: Schema({
              'title': const TypedField(SchemaType.string),
              'body': const TypedField(SchemaType.string),
              'price': const TypedField(SchemaType.number),
            }),
            plugins: [
              SearchlightPlugin(
                name: 'hooks',
                beforeSearch: (_, params, language) {
                  calls.add('beforeSearch');
                  capturedParams = params;
                  capturedLanguage = language;
                },
                afterSearch: (_, params, language, results) {
                  calls.add('afterSearch');
                  capturedParams = params;
                  capturedLanguage = language;
                  capturedResults = results as SearchResult;
                },
              ),
            ],
          )..insert({
            'id': 'doc-1',
            'title': 'hello world',
            'body': 'x',
            'price': 1,
          });
      final result = hookedDb.search(query: Query.parse('hello'), limit: 1);

      expect(calls, <String>['beforeSearch', 'afterSearch']);
      expect((capturedParams['query']! as Query).input, 'hello');
      expect(capturedParams['limit'], 1);
      expect(capturedLanguage, 'english');
      expect(capturedResults.count, result.count);
      expect(capturedResults.hits.first.id, result.hits.first.id);
    });

    test('search accepts named synchronous FutureOr<void> hooks', () {
      final calls = <String>[];

      FutureOr<void> beforeHook(
        Object _,
        SearchlightSearchParams _,
        String _,
      ) {
        calls.add('beforeSearch');
      }

      FutureOr<void> afterHook(
        Object _,
        SearchlightSearchParams _,
        String _,
        Object _,
      ) {
        calls.add('afterSearch');
      }

      final hookedDb =
          Searchlight.create(
            schema: Schema({
              'title': const TypedField(SchemaType.string),
              'body': const TypedField(SchemaType.string),
              'price': const TypedField(SchemaType.number),
            }),
            plugins: [
              SearchlightPlugin(
                name: 'hooks',
                beforeSearch: beforeHook,
                afterSearch: afterHook,
              ),
            ],
          )..insert({
            'id': 'doc-1',
            'title': 'hello world',
            'body': 'x',
            'price': 1,
          });
      final result = hookedDb.search(query: Query.parse('hello'));

      expect(result.hits.single.id, 'doc-1');
      expect(calls, <String>['beforeSearch', 'afterSearch']);
    });

    test('search rejects async beforeSearch hook before invocation', () {
      var sideEffectRan = false;
      final hookedDb =
          Searchlight.create(
            schema: Schema({
              'title': const TypedField(SchemaType.string),
              'body': const TypedField(SchemaType.string),
              'price': const TypedField(SchemaType.number),
            }),
            plugins: [
              SearchlightPlugin(
                name: 'hooks',
                beforeSearch: (_, _, _) async {
                  sideEffectRan = true;
                },
              ),
            ],
          )..insert({
            'id': 'doc-1',
            'title': 'hello world',
            'body': 'x',
            'price': 1,
          });
      expect(
        () => hookedDb.search(query: Query.parse('hello')),
        throwsA(isA<UnsupportedError>()),
      );
      expect(sideEffectRan, isFalse);
    });

    test(
      'search rejects async afterSearch hook before running any search hooks',
      () {
        var beforeHookRan = false;
        var afterHookRan = false;
        final hookedDb =
            Searchlight.create(
              schema: Schema({
                'title': const TypedField(SchemaType.string),
                'body': const TypedField(SchemaType.string),
                'price': const TypedField(SchemaType.number),
              }),
              plugins: [
                SearchlightPlugin(
                  name: 'hooks',
                  beforeSearch: (_, _, _) {
                    beforeHookRan = true;
                  },
                  afterSearch: (_, _, _, _) async {
                    afterHookRan = true;
                  },
                ),
              ],
            )..insert({
              'id': 'doc-1',
              'title': 'hello world',
              'body': 'x',
              'price': 1,
            });
        expect(
          () => hookedDb.search(query: Query.parse('hello')),
          throwsA(isA<UnsupportedError>()),
        );
        expect(beforeHookRan, isFalse);
        expect(afterHookRan, isFalse);
      },
    );
  });
}
