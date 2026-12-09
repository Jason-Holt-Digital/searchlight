import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

import '../helpers/search_fixture_loader.dart';

Schema _fixtureSchema() {
  return Schema({
    'url': const TypedField(SchemaType.string),
    'title': const TypedField(SchemaType.string),
    'content': const TypedField(SchemaType.string),
    'type': const TypedField(SchemaType.enumType),
    'group': const TypedField(SchemaType.enumType),
  });
}

Searchlight _createDbFromFixture(SearchFixture fixture) {
  final db = Searchlight.create(schema: _fixtureSchema());
  for (final record in fixture.records) {
    db.insert({
      'url': record.url,
      'title': record.title,
      'content': record.content,
      'type': record.type,
      'group': record.group,
    });
  }
  return db;
}

void _assertExpectation(Searchlight db, SearchFixtureExpectation query) {
  final where = query.whereField == null
      ? null
      : <String, Filter>{
          query.whereField!: eq(query.whereEq!),
        };

  final result = db.search(
    query: Query.parse(query.term),
    properties: query.properties,
    limit: query.limit,
    where: where,
  );

  if (query.expectEmpty) {
    expect(result.hits, isEmpty, reason: 'Expected no hits for ${query.name}');
    return;
  }

  expect(result.hits, isNotEmpty, reason: 'No hits for ${query.name}');
  expect(
    result.hits.first.document.getString('url'),
    query.expectedTopUrl,
    reason: 'Unexpected top hit for ${query.name}',
  );

  if (query.assertHighlight) {
    final field = query.highlightField ?? 'content';
    expect(
      result.hits.first.matches[field],
      isNotEmpty,
      reason: 'Expected highlight positions for ${query.name}',
    );
  }

  if (query.assertJsonRoundTrip) {
    final restored = Searchlight.fromJson(db.toJson());
    final restoredResult = restored.search(
      query: Query.parse(query.term),
      properties: query.properties,
      limit: query.limit,
      where: where,
    );
    expect(restoredResult.hits, isNotEmpty);
    expect(
      restoredResult.hits.first.document.getString('url'),
      query.expectedTopUrl,
      reason: 'Round-trip mismatch for ${query.name}',
    );
  }
}

SearchFixtureExpectation _expectationByName(
  Map<String, SearchFixtureExpectation> byName,
  String name,
) {
  final query = byName[name];
  expect(query, isNotNull, reason: 'Missing fixture expectation "$name"');
  return query!;
}

void main() {
  group('fixture expectations', () {
    late SearchFixture fixture;
    late Map<String, SearchFixtureExpectation> byName;

    setUpAll(() async {
      fixture = await loadSearchFixture();
      byName = {
        for (final expectation in fixture.expectations)
          expectation.name: expectation,
      };
    });

    test('title match query', () {
      final db = _createDbFromFixture(fixture);
      _assertExpectation(db, _expectationByName(byName, 'title match query'));
    });

    test('content match query', () {
      final db = _createDbFromFixture(fixture);
      _assertExpectation(
        db,
        _expectationByName(byName, 'content match query'),
      );
    });

    test('mixed properties query', () {
      final db = _createDbFromFixture(fixture);
      _assertExpectation(
        db,
        _expectationByName(byName, 'mixed properties query'),
      );
    });

    test('enum filter and highlight query', () {
      final db = _createDbFromFixture(fixture);
      _assertExpectation(
        db,
        _expectationByName(byName, 'enum filter and highlight query'),
      );
    });

    test('properties exclude url yields no hits', () {
      final db = _createDbFromFixture(fixture);
      _assertExpectation(
        db,
        _expectationByName(byName, 'properties exclude url yields no hits'),
      );
    });

    test('properties include url yields hit', () {
      final db = _createDbFromFixture(fixture);
      _assertExpectation(
        db,
        _expectationByName(byName, 'properties include url yields hit'),
      );
    });

    test('where filter excludes natural match', () {
      final db = _createDbFromFixture(fixture);
      _assertExpectation(
        db,
        _expectationByName(byName, 'where filter excludes natural match'),
      );
    });
  });
}
