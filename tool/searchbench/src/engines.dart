import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'corpus.dart';
import 'page_text.dart';

/// A page-text search engine under test.
abstract interface class Engine {
  String get name;

  void addBook(Book book);

  void removeBook(String bookId);

  /// Ids of every page that matches [query], best first.
  List<String> matches(String query);

  /// Runs [query] the way the app does, for timing.
  void query(String query, List<String> bookIds);

  /// Writes the index to disk.
  Future<void> save();

  Future<void> close();
}

/// Searchlight 0.3 search plus a [Query.matches] filter: one prefix search
/// per query word finds the pages that hold them all, and [Query.matches]
/// keeps the ones that satisfy whole words, phrases, and the last-word
/// prefix. Stop words are indexed, so a query of only stop words can find
/// them.
///
/// This is a stand-in until Searchlight has `search(Query)` (SL-2, issue
/// #9). `Searchlight.search` alone has no phrase or adjacency rules, so
/// results here credit the library with matching it does not do yet.
final class SearchlightEngine implements Engine {
  SearchlightEngine._(this._db, this._file);

  /// A new empty index, saved to [file] by [save].
  factory SearchlightEngine.create([String? file]) => SearchlightEngine._(
        Searchlight.create(
          stemming: true,
          schema: Schema({
            // An enum, because string fields filter by token, not by value.
            'bookId': const TypedField(SchemaType.enumType),
            'page': const TypedField(SchemaType.number),
            'text': const TypedField(SchemaType.string),
            'alt': const TypedField(SchemaType.string),
          }),
        ),
        file,
      );

  /// The index saved at [file].
  factory SearchlightEngine.open(String file) => SearchlightEngine._(
        Searchlight.deserialize(File(file).readAsBytesSync()),
        file,
      );

  // The index's analyzer plus English stop words, which drop out of queries.
  static final _queryTokenizer = Tokenizer(
    stemming: true,
    stopWords: stopWordsForLanguage('english').toList(),
  );

  final Searchlight _db;
  final String? _file;

  @override
  String get name => 'searchlight+query';

  @override
  void addBook(Book book) {
    for (final page in book.pages) {
      _db.insert({
        'id': page.id,
        'bookId': page.bookId,
        'page': page.number,
        'text': page.text,
        'alt': page.alt,
      });
    }
  }

  @override
  void removeBook(String bookId) {
    final result = _db.search(
      where: {'bookId': EqFilter(bookId)},
      limit: _db.count,
    );
    _db.removeMultiple([for (final hit in result.hits) hit.id]);
  }

  @override
  List<String> matches(String query) {
    final parsed = Query.parse(query, tokenizer: _queryTokenizer);
    if (parsed.isEmpty) return const [];
    final words = [
      for (final clause in parsed.clauses)
        for (final token in clause.tokens)
          parsed.input.substring(token.start, token.end),
    ];
    // One search per word: with threshold 0, a page with more prefix
    // matches than query words is dropped.
    Map<String, double>? scores;
    var documents = <String, Document>{};
    for (final word in words) {
      final hits = _db
          .search(
            term: word,
            properties: const ['text', 'alt'],
            limit: _db.count,
          )
          .hits;
      final previous = scores;
      scores = {
        for (final hit in hits)
          if (previous == null || previous.containsKey(hit.id))
            hit.id: (previous?[hit.id] ?? 0) + hit.score,
      };
      documents = {for (final hit in hits) hit.id: hit.document};
    }
    final ids = scores!.keys.where((id) {
      final page = documents[id]!;
      return parsed.matches(page.getString('text')) ||
          parsed.matches(page.getString('alt'));
    }).toList();
    return ids..sort((a, b) => scores![b]!.compareTo(scores[a]!));
  }

  @override
  void query(String query, List<String> bookIds) => matches(query);

  @override
  Future<void> save() => _db.persist(storage: FileStorage(path: _file!));

  @override
  Future<void> close() => _db.dispose();
}

/// The disk collection, one group per book. [addBook] writes a book whole;
/// [addBookInBatches] writes it the way Tome Keeper's indexer does.
final class DiskEngine implements Engine {
  /// Opens or creates the collection in [directory].
  DiskEngine(String directory) : _collection = DiskCollection.open(directory);

  final DiskCollection _collection;

  @override
  String get name => 'disk';

  static List<DiskPage> _pages(Iterable<Page> pages) => [
        for (final page in pages)
          DiskPage(page.number, {'text': page.text, 'alt': page.alt}),
      ];

  @override
  void addBook(Book book) =>
      _collection.replaceGroup(book.id, _pages(book.pages));

  /// Adds [book] in 32-page batches, then merges them.
  void addBookInBatches(Book book) {
    for (var batch = 0; batch * 32 < book.pages.length; batch++) {
      _collection.putBatch(
        book.id,
        batch,
        _pages(book.pages.skip(batch * 32).take(32)),
      );
    }
    _collection.finishGroup(book.id);
  }

  @override
  void removeBook(String bookId) => _collection.removeGroup(bookId);

  @override
  List<String> matches(String query) => [
        for (final hit
            in _collection.search(Query.parse(query), limit: 1 << 30).hits)
          '${hit.group}#${hit.page}',
      ];

  @override
  void query(String query, List<String> bookIds) =>
      _collection.search(Query.parse(query), groups: bookIds.toSet());

  @override
  Future<void> save() async {}

  @override
  Future<void> close() async {}
}

/// Tome Keeper's SQLite FTS5 page index and query, copied from Tome Keeper
/// at c9b9ebdb (app_database.dart `_createSearchPagesFts`,
/// drift_search_repository.dart `searchText` and `ftsMatchQuery`).
final class Fts5Engine implements Engine {
  /// Opens or creates the index at [path], in memory when null.
  Fts5Engine([String? path])
      : _db =
            path == null ? sql.sqlite3.openInMemory() : sql.sqlite3.open(path) {
    final fresh = _db
        .select(
          "SELECT 1 FROM sqlite_master WHERE name = 'search_pages'",
        )
        .isEmpty;
    if (!fresh) return;
    _db
      ..execute('PRAGMA journal_mode=WAL')
      ..execute('''
CREATE TABLE search_pages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  book_id TEXT NOT NULL,
  page_number INTEGER NOT NULL,
  text TEXT NOT NULL,
  alt TEXT NOT NULL
)''')
      ..execute('CREATE INDEX search_pages_book ON search_pages(book_id)')
      ..execute(
        'CREATE VIRTUAL TABLE search_pages_fts USING '
        "fts5(text, alt, content='search_pages', content_rowid='id', "
        "tokenize='porter unicode61 remove_diacritics 2', prefix='2 3')",
      )
      ..execute('''
CREATE TRIGGER search_pages_ai AFTER INSERT ON search_pages BEGIN
  INSERT INTO search_pages_fts(rowid, text, alt)
  VALUES (new.id, new.text, new.alt);
END;''')
      ..execute('''
CREATE TRIGGER search_pages_ad AFTER DELETE ON search_pages BEGIN
  INSERT INTO search_pages_fts(search_pages_fts, rowid, text, alt)
  VALUES ('delete', old.id, old.text, old.alt);
END;''');
  }

  final sql.Database _db;

  @override
  String get name => 'fts5';

  @override
  void addBook(Book book) {
    final insert = _db.prepare(
      'INSERT INTO search_pages(book_id, page_number, text, alt) '
      'VALUES (?, ?, ?, ?)',
    );
    // Tome Keeper commits every 32 pages.
    for (var i = 0; i < book.pages.length; i += 32) {
      _db.execute('BEGIN');
      for (final page in book.pages.skip(i).take(32)) {
        insert.execute([book.id, page.number, page.text, page.alt]);
      }
      _db.execute('COMMIT');
    }
    insert.dispose();
  }

  @override
  void removeBook(String bookId) =>
      _db.execute('DELETE FROM search_pages WHERE book_id = ?', [bookId]);

  @override
  List<String> matches(String query) {
    final match = ftsMatchQuery(query);
    if (match == null) return const [];
    return [
      for (final row in _db.select(
        '''
SELECT sp.book_id AS b, sp.page_number AS p
FROM search_pages_fts
JOIN search_pages sp ON sp.id = search_pages_fts.rowid
WHERE search_pages_fts MATCH ?
ORDER BY bm25(search_pages_fts)''',
        [match],
      ))
        '${row['b']}#${row['p']}',
    ];
  }

  @override
  void query(String query, List<String> bookIds) {
    final match = ftsMatchQuery(query);
    if (match == null || bookIds.isEmpty) return;
    final books = List.filled(bookIds.length, '?').join(', ');
    final order = [
      for (var i = 0; i < bookIds.length; i++) 'WHEN ? THEN $i',
    ].join(' ');
    _db
      ..select(
        '''
SELECT sp.book_id AS bookId, count(*) AS pages
FROM search_pages_fts
JOIN search_pages sp ON sp.id = search_pages_fts.rowid
WHERE search_pages_fts MATCH ? AND sp.book_id IN ($books)
GROUP BY sp.book_id''',
        [match, ...bookIds],
      )
      ..select(
        '''
SELECT
  sp.book_id AS bookId,
  sp.page_number AS pageNumber,
  snippet(search_pages_fts, 0, '[', ']', '…', 10) AS snippet
FROM search_pages_fts
JOIN search_pages sp ON sp.id = search_pages_fts.rowid
WHERE search_pages_fts MATCH ? AND sp.book_id IN ($books)
ORDER BY CASE sp.book_id $order END, bm25(search_pages_fts)
LIMIT ? OFFSET ?''',
        [match, ...bookIds, ...bookIds, 50, 0],
      );
  }

  @override
  Future<void> save() async => _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');

  @override
  Future<void> close() async => _db.dispose();
}

/// Tome Keeper's `ftsMatchQuery`: every word quoted, quoted text as a phrase,
/// the last word also as a prefix.
String? ftsMatchQuery(String input) {
  final parts = normalizePdfPageText(input).text.split('"');
  final terms = <String>[];
  for (var i = 0; i < parts.length; i++) {
    final words = [for (final m in _ftsWord.allMatches(parts[i])) m[0]!];
    if (words.isEmpty) continue;
    if (i.isOdd) {
      terms.add('"${words.join(' ')}"');
    } else {
      terms.addAll([for (final word in words) '"$word"']);
    }
  }
  if (terms.isEmpty) return null;
  if (parts.length.isOdd && _ftsWord.hasMatch(parts.last)) {
    terms.last = '${terms.last}*';
  }
  return terms.join(' ');
}

final _ftsWord = RegExp(r'[\p{L}\p{N}]+', unicode: true);
