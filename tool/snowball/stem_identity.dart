import 'dart:convert';
import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:searchlight/src/text/stemmer.dart';
import 'package:snowball_stemmer/snowball_stemmer.dart';

import '../searchbench/src/corpus.dart';

/// Checks that Searchlight's English stemmer gives the same stem as
/// `snowball_stemmer` 0.1.0 for every word it is given, so indexes built
/// before the switch stay valid.
///
/// Usage: stem_identity [--words FILE]... [--corpus DIR]...
///
/// `--words` reads one word per line, such as Snowball's english/voc.txt.
/// `--corpus` reads a searchbench corpus and checks every unique term the
/// tokenizer feeds the stemmer. Prints one JSON line per source and exits 1
/// on any difference.
void main(List<String> args) {
  final ours = createStemmer('english')!;
  final reference = SnowballStemmer(Algorithm.english).stem;
  var failed = false;
  for (var i = 0; i + 1 < args.length; i += 2) {
    final [flag, path] = args.sublist(i, i + 2);
    final words = switch (flag) {
      '--words' => File(path).readAsLinesSync().toSet(),
      '--corpus' => _corpusTerms(path),
      _ => throw ArgumentError('unknown flag $flag'),
    };
    final mismatches = [
      for (final word in words)
        if (ours(word) != reference(word)) word,
    ];
    failed |= mismatches.isNotEmpty;
    stdout.writeln(
      jsonEncode({
        'source': path,
        'words': words.length,
        'changedByStemming': words.where((w) => reference(w) != w).length,
        'mismatches': mismatches.length,
        'firstMismatches': mismatches.take(20).toList(),
      }),
    );
  }
  if (failed) exitCode = 1;
}

Set<String> _corpusTerms(String dir) {
  final tokenizer = Tokenizer();
  return {
    for (final book in loadCorpus(dir))
      for (final page in book.pages)
        for (final text in [page.text, page.alt])
          for (final token in tokenizer.analyze(text, keepStopWords: true))
            token.term,
  };
}
