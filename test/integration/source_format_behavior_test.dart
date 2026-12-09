import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  group('source format behavior', () {
    test(
      'raw HTML is indexed as plain text, including markup tokens',
      () async {
        final db =
            Searchlight.create(
              schema: Schema({
                'content': const TypedField(SchemaType.string),
              }),
            )..insert({
              'content': '<h1 class="hero">Ember Lance</h1><p>Fire spell</p>',
            });

        final visibleText = db.search(
          query: Query.parse('ember'),
          properties: const ['content'],
        );
        final tagName = db.search(
          query: Query.parse('h1'),
          properties: const ['content'],
        );
        final attributeToken = db.search(
          query: Query.parse('hero'),
          properties: const ['content'],
        );

        expect(visibleText.count, 1);
        expect(tagName.count, 1);
        expect(attributeToken.count, 1);
      },
    );

    test(
      'raw Markdown is indexed as plain text, '
      'including link destination tokens',
      () async {
        final db =
            Searchlight.create(
              schema: Schema({
                'content': const TypedField(SchemaType.string),
              }),
            )..insert({
              'content':
                  '# Ember Lance\n\nSee [spell notes](/spells/ember-lance).',
            });

        final visibleText = db.search(
          query: Query.parse('notes'),
          properties: const ['content'],
        );
        final linkDestination = db.search(
          query: Query.parse('spells'),
          properties: const ['content'],
        );

        expect(visibleText.count, 1);
        expect(linkDestination.count, 1);
      },
    );
  });
}
