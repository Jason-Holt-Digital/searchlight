// Times the analyzer the way indexing runs it: `Tokenizer.tokenize` with a
// property name and the cache off (`IndexManager` insert), configured like the
// searchbench Searchlight engine (English, stemming, stop words indexed).
//
// origin/main does not have this file, so the base binary is built from a
// separate worktree with this file copied in:
//
//   git worktree add /tmp/sl1-base af8bd5f
//   cp tool/searchbench/bin/tokenize_perf.dart \
//     /tmp/sl1-base/tool/searchbench/bin/
//   (cd /tmp/sl1-base && dart pub get &&
//     dart compile exe tool/searchbench/bin/tokenize_perf.dart -o /tmp/tp-base)
//   dart compile exe tool/searchbench/bin/tokenize_perf.dart -o /tmp/tp-branch
//
// Then run /tmp/tp-base and /tmp/tp-branch on the same corpus folder in
// alternation and compare the medians of `ms`.
import 'dart:convert';
import 'dart:io';

import 'package:searchlight/searchlight.dart';

import '../src/corpus.dart';

void main(List<String> args) {
  final pages = [
    for (final book in loadCorpus(args.first)) ...book.pages,
  ];
  final strings = [
    for (final page in pages) ...[('text', page.text), ('alt', page.alt)],
  ];
  int run() {
    final tokenizer = Tokenizer(stemming: true);
    final watch = Stopwatch()..start();
    var terms = 0;
    for (final (property, value) in strings) {
      terms += tokenizer
          .tokenize(value, property: property, withCache: false)
          .length;
    }
    watch.stop();
    if (terms == 0) throw StateError('no terms');
    return watch.elapsedMicroseconds;
  }

  run();
  final runs = [for (var i = 0; i < 3; i++) run() / 1000];
  stdout.writeln(
    jsonEncode({'pages': pages.length, 'strings': strings.length, 'ms': runs}),
  );
}
