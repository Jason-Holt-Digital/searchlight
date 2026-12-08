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

/// Every `*.txt` book in [dir], sorted by id.
List<Book> loadCorpus(String dir) {
  final files = Directory(dir)
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.txt'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  if (files.isEmpty) throw ArgumentError('no .txt books in $dir');
  return [for (final file in files) _loadBook(file)];
}

Book _loadBook(File file) {
  final name = file.uri.pathSegments.last;
  final id = name.substring(0, name.length - '.txt'.length);
  final parts = file.readAsStringSync().split('\f');
  final pages = <Page>[];
  for (var i = 0; i < parts.length; i++) {
    final normalized = normalizePdfPageText(parts[i]);
    if (normalized.text.trim().isEmpty) continue;
    pages.add(
      (
        id: '$id#${i + 1}',
        bookId: id,
        number: i + 1,
        text: normalized.text,
        alt: normalized.alt,
      ),
    );
  }
  return Book(id, pages);
}

final _combiningMark = RegExp(r'\p{Mn}', unicode: true);
final _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

/// Lowercase with diacritics removed, so `Jérémie` reads as `jeremie`.
String fold(String s) =>
    unorm.nfd(s).replaceAll(_combiningMark, '').toLowerCase();

/// The words a reader sees in [s]: folded runs of letters and digits.
List<String> readerWords(String s) =>
    [for (final m in _word.allMatches(fold(s))) m[0]!];
