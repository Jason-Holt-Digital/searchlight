import 'dart:io';

import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'page_text.dart';

/// One searchable page: normalized the way Tome Keeper indexes it.
typedef Page = ({
  String id,
  String bookId,
  int number,
  String text,
  String alt
});

/// A book from a corpus directory: `<bookId>.txt`, pages separated by form
/// feeds. Blank pages are dropped, as Tome Keeper drops them.
final class Book {
  Book(this.id, this.pages);

  final String id;
  final List<Page> pages;
}

/// Every `*.txt` book file in [dir], sorted by name.
List<File> corpusFiles(String dir) {
  final files = Directory(dir)
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.txt'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  if (files.isEmpty) throw ArgumentError('no .txt books in $dir');
  return files;
}

/// The book id of a corpus [file]: its name without `.txt`.
String bookId(File file) {
  final name = file.uri.pathSegments.last;
  return name.substring(0, name.length - '.txt'.length);
}

/// Every book in [dir], sorted by id.
List<Book> loadCorpus(String dir) => corpusFiles(dir).map(loadBook).toList();

Book loadBook(File file) {
  final id = bookId(file);
  final parts = file.readAsStringSync().split('\f');
  return Book(id, [
    for (var i = 0; i < parts.length; i++)
      if (_page(id, i, parts[i]) case final page?) page,
  ]);
}

/// The pages of [file] in batches of [size] PDF pages, each normalized only
/// when its batch is reached, as Tome Keeper reads a book while indexing it.
Iterable<List<Page>> bookBatches(File file, {int size = 32}) sync* {
  final id = bookId(file);
  final parts = file.readAsStringSync().split('\f');
  for (var first = 0; first < parts.length; first += size) {
    yield [
      for (var i = first; i < first + size && i < parts.length; i++)
        if (_page(id, i, parts[i]) case final page?) page,
    ];
  }
}

// Page [index] (0-based) of book [id], or null when it has no text.
Page? _page(String id, int index, String raw) {
  final normalized = normalizePdfPageText(raw);
  if (normalized.text.trim().isEmpty) return null;
  return (
    id: '$id#${index + 1}',
    bookId: id,
    number: index + 1,
    text: normalized.text,
    alt: normalized.alt,
  );
}

final _combiningMark = RegExp(r'\p{Mn}', unicode: true);
final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// Lowercase with diacritics removed, so `Jérémie` reads as `jeremie`.
String fold(String s) =>
    unorm.nfd(s).replaceAll(_combiningMark, '').toLowerCase();

/// The words a reader sees in [s]: folded runs of letters and digits.
List<String> readerWords(String s) =>
    [for (final m in _word.allMatches(fold(s))) m[0]!];
