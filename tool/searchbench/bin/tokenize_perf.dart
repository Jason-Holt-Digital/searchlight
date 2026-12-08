// Times the tokenizer that indexing runs over every page of a corpus.
// Build it in two checkouts and run the executables in alternation to
// compare analyzers:
//
//   dart compile exe tool/searchbench/bin/tokenize_perf.dart -o /tmp/tp
//   /tmp/tp /path/to/corpus
import 'dart:convert';
import 'dart:io';

import 'package:searchlight/searchlight.dart';

import '../src/corpus.dart';

void main(List<String> args) {
  final texts = [
    for (final book in loadCorpus(args.first))
      for (final page in book.pages) ...[page.text, page.alt],
  ];
  final stopWords = stopWordsForLanguage('english').toList();
  int run() {
    // Indexing tokenizes with the normalization cache off.
    final tokenizer = Tokenizer(stemming: true, stopWords: stopWords);
    final watch = Stopwatch()..start();
    var terms = 0;
    for (final text in texts) {
      terms += tokenizer.tokenize(text, withCache: false).length;
    }
    watch.stop();
    if (terms == 0) throw StateError('no terms');
    return watch.elapsedMicroseconds;
  }

  run();
  final runs = [for (var i = 0; i < 3; i++) run() / 1000];
  stdout.writeln(
    jsonEncode({'pages': texts.length ~/ 2, 'ms': runs}),
  );
}
