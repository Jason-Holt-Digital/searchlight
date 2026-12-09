# Searchlight App Integration Guide

This guide shows how to integrate `searchlight` into a real Dart or Flutter
application.

## What Searchlight Owns

Searchlight owns:

- indexing structured records
- querying those records
- persistence and restore

Your app owns:

- loading or downloading source content
- extracting source content into records
- deciding when indexes are built or refreshed
- rendering results in UI

That separation is intentional. It keeps the core package portable and makes it
easy to reuse with local assets, remote content, or user-imported files.

If you also want snippets, marked ranges, or HTML `<mark>` output, install the
companion package `searchlight_highlight`. If you want reusable Markdown or
HTML extraction, install `searchlight_parsedoc`.

At the `Searchlight` database level, `Searchlight.create()` takes `schema`,
`algorithm` and a `tokenizer`, which sets language, stemming, stop words and
the per-field skip settings.

By default, stemming is off. Snapshots save and restore the tokenizer. A
tokenizer with a custom stemmer callback cannot be saved: `toJson`,
`serialize` and `persist` throw, so rebuild such a database from the source
records.

## Source and File-Type Support

Searchlight's core API works on structured records, not on raw files.

Direct core inputs:

- records inserted with `insert()`
- persisted snapshots restored with `restore()` or `fromJson()`

Source formats your app can support with an extraction layer:

- Markdown
- HTML
- PDF
- CSV, XML, JSON, or custom formats

That distinction matters. Searchlight does not currently ship a public
Markdown, HTML, or PDF parser. Your app or a companion package is responsible
for turning those inputs into record maps that match your schema.

If you insert raw HTML or Markdown strings into searchable fields without
cleaning them first, Searchlight treats them as plain text. Markup tokens,
attribute names, and link destinations may therefore become searchable.

## Recommended Record Shape

Use a small, explicit record shape first. For content-heavy apps, this is a
good baseline:

```dart
{
  'id': 'ember-lance',
  'url': '/spells/ember-lance',
  'title': 'Ember Lance',
  'content': 'A focused lance of heat that ignites dry brush.',
  'type': 'spell',
  'group': 'fire',
}
```

Recommended schema:

```dart
final schema = Schema({
  'url': const TypedField(SchemaType.string),
  'title': const TypedField(SchemaType.string),
  'content': const TypedField(SchemaType.string),
  'type': const TypedField(SchemaType.enumType),
  'group': const TypedField(SchemaType.enumType),
});
```

This shape maps well to docs, glossaries, bestiaries, notes, and extracted PDF
pages.

If you want a reusable extraction layer, keep it in your app or in a companion
package and have it return record maps in your schema shape. If your extraction
logic is small and app-specific, ad hoc conversion functions are often
simpler.

## Build the Index

Create the database once, then insert records as they are prepared.

```dart
final db = Searchlight.create(schema: schema);

for (final record in records) {
  db.insert(record);
}
```

Searchlight indexes records during `insert()`. You do not need a separate
"build index" command inside the database itself.

## Choose an Algorithm

Searchlight exposes the ranking algorithm directly on `Searchlight.create()`.

```dart
final db = Searchlight.create(
  schema: schema,
  algorithm: SearchAlgorithm.bm25,
);
```

Available options:

- `SearchAlgorithm.bm25`: the default general-purpose ranking algorithm
- `SearchAlgorithm.qps`: optimized for proximity-aware scoring, faster search,
  and smaller indexes
- `SearchAlgorithm.pt15`: position-aware scoring that can be useful when
  earlier tokens and token order matter

You can also rebuild an existing database with a different algorithm:

```dart
final pt15Db = db.reindex(algorithm: SearchAlgorithm.pt15);
```

PT15 is intentionally more constrained than BM25: it has no string-property
`where` filters.

If you need the least surprising search feature surface, use BM25 first.

## Restore Instead of Rebuilding at Runtime

For production apps, do the heavier indexing work once, persist the result, and
restore it on later launches.

```dart
Future<void> persistAndRestore(Searchlight db) async {
  final storage = FileStorage(path: 'search-index.cbor');

  await db.persist(storage: storage);

  final restored = await Searchlight.restore(storage: storage);
  print('Restored ${restored.count} documents');
}
```

`FileStorage` is a good default on desktop and mobile. If you want persisted
JSON instead of CBOR, use `format: PersistenceFormat.json` with both
`persist()` and `restore()`. For web or for custom cache layers, use
`toJson()` and `fromJson()` directly or provide your own
`SearchlightStorage` implementation.

A common pattern is:

1. first launch or content refresh: build and persist
2. normal launch: restore and search

## Repository Pattern

Keep Searchlight behind a small service or repository instead of wiring it
directly into widgets.

```dart
final class SearchRepository {
  SearchRepository(this._db);

  final Searchlight _db;

  SearchResult search(String query) {
    // Query.parse('') matches nothing; a null query lists every document.
    return _db.search(
      query: query.trim().isEmpty ? null : Query.parse(query),
      properties: const ['title', 'content'],
      limit: 10,
    );
  }
}
```

This makes it easier to swap data sources, rebuild indexes, or move from raw
records to persisted snapshots later.

## Render Search Results

Searchlight returns `SearchHit` objects with the external ID, score,
document, and `matches`: the matched words as UTF-16 ranges by field.

```dart
final result = repository.search('ember');

for (final hit in result.hits) {
  final title = hit.document.getString('title');
  final content = hit.document.getString('content');
}
```

If you want snippets or marked ranges, use `searchlight_highlight` after
search:

```dart
import 'package:searchlight_highlight/searchlight_highlight.dart';

final highlighter = Highlight();

String buildExcerpt(SearchHit hit, String query) {
  final content = hit.document.getString('content');
  final result = highlighter.highlight(content, query);
  return result.trim(180);
}
```

## One Search Over Records and Page Text

When an app searches both small records (notes, bookmarks, tags) and the
page text of many books, keep the records in a `Searchlight` database and
the pages in a `DiskCollection`, then search both through one
`SearchIndex`:

```dart
final records = Searchlight.create(
  tokenizer: Tokenizer(stemming: true, useDefaultStopWords: true),
  schema: Schema({
    'kind': const TypedField(SchemaType.enumType),
    'bookId': const TypedField(SchemaType.enumType),
    'page': const TypedField(SchemaType.number),
    'text': const TypedField(SchemaType.string),
  }),
);
final pages = DiskCollection.open('$supportDir/pages');
final index = SearchIndex([
  Retriever.records(records, group: 'bookId', kind: 'kind', page: 'page'),
  Retriever.pages(pages),
]);

SearchIndexResult search(String input, {Set<String>? books}) =>
    index.search(Query.parse(input), groups: books);
```

- Index each book's pages as one group whose id is the book id; the
  records' `bookId` uses the same ids.
- Name the record fields that hold the book and kind, and declare them as
  enum fields. A book filter skips records without a book; without the
  field names, a book or kind filter finds no records. `Retriever.records`
  throws `ArgumentError` when either field has another type.
- Pass `groups` to search only some books, such as the open book or the
  books of the open Set, and `kinds` to search only some kinds.
- To rank the open book above the rest, run one search per scope; use
  `limit: 0` for counts alone (`countsByGroup`, `countsByKind`).
- Page with `result.next`. A cursor throws `StateError` once the records
  or the disk collection have changed; search again from the first page.
- `SearchIndex.search` blocks on file I/O when it reads the disk
  collection, so call it off the UI isolate.

## Choose When to Reindex

Typical triggers:

- app receives fresh remote content
- user imports a new file
- app updates a local content bundle
- search schema changes between app versions

If your app caches source content locally, a good rule is:

- rebuild when source content changes
- otherwise restore the last saved snapshot

## Working with PDFs

Today, `searchlight` does not parse or render PDFs.

To search PDF content in an app, you need a PDF extraction layer that produces
records with enough metadata for your viewer. A practical page-level record
shape looks like this:

```dart
{
  'id': 'rules-p12',
  'documentId': 'rules',
  'page': 12,
  'title': 'Rules Reference',
  'content': 'Extracted text from page 12...',
}
```

If you want to filter or sort on `documentId` or `page`, declare those fields
in the schema. Only schema-declared fields participate in indexing, filtering,
faceting, grouping, and sorting.

For example:

```dart
final pdfSchema = Schema({
  'documentId': const TypedField(SchemaType.enumType),
  'page': const TypedField(SchemaType.number),
  'title': const TypedField(SchemaType.string),
  'content': const TypedField(SchemaType.string),
});
```

Then:

1. extract text and page metadata from the PDF
2. insert page records into Searchlight
3. search against `title` and `content`
4. map the selected hit back to the PDF viewer

If you also need exact text rectangles for in-view highlights, the extraction
layer must preserve that PDF positioning data. That work belongs in PDF-
specific app code or in a future companion package above the core library.

## Validation Workflow in This Repository

This repository includes a validation setup you can study or reuse:

- `example/`: Flutter app that indexes two PDF rulebooks with
  `searchlight_pdf`, searches them and a few notes through `SearchIndex`,
  and marks the matches on the page
- `test/integration/search_fixture_integration_test.dart`: realistic corpus
  assertions
- `test/integration/source_format_behavior_test.dart`: raw HTML/Markdown
  tokenization behavior

Use those as implementation references when wiring Searchlight into your app.
