import 'dart:convert';
import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:sl5_spike/corpus.dart';
import 'package:sl5_spike/embedder.dart';
import 'package:sl5_spike/vectors.dart';

/// Builds the text index and the vector section for the whole corpus and
/// prints timing as JSON.
///
///     dart run bin/build.dart CORPUS_DIR MODEL.onnx OUT_DIR
void main(List<String> args) {
  final [corpusDir, modelPath, outDir] = args;
  Directory(outDir).createSync(recursive: true);
  final pages = readCorpus(corpusDir).toList();

  final textWatch = Stopwatch()..start();
  final collection = DiskCollection.open('$outDir/text');
  final byBook = <String, List<DiskPage>>{};
  for (final p in pages) {
    (byBook[p.book] ??= []).add(
      DiskPage(p.page, {'text': p.text, 'alt': p.alt}),
    );
  }
  byBook.forEach(collection.replaceGroup);
  textWatch.stop();

  final loadWatch = Stopwatch()..start();
  final embedder = ArcticEmbedder.load(modelPath);
  loadWatch.stop();

  final section = VectorSection(ArcticEmbedder.dimensions);
  final tokenizeUs = <int>[];
  final inferUs = <int>[];
  final tokens = <int>[];
  var truncated = 0;
  final watch = Stopwatch();
  final all = Stopwatch()..start();
  for (final (i, p) in pages.indexed) {
    watch
      ..reset()
      ..start();
    final t = ArcticEmbedder.tokenize(p.text);
    tokenizeUs.add(watch.elapsedMicroseconds);
    watch
      ..reset()
      ..start();
    section.add(p.book, p.page, embedder.embedTokens(t.ids));
    inferUs.add(watch.elapsedMicroseconds);
    tokens.add(t.ids.length);
    if (t.fullLength > t.ids.length) truncated++;
    if (i % 1000 == 0)
      stderr.writeln(
        'embedded $i/${pages.length} rss=${ProcessInfo.currentRss >> 20} MB',
      );
  }
  all.stop();
  section.write('$outDir/vectors.slv');
  embedder.close();

  int pct(List<int> xs, double q) =>
      (xs.toList()..sort())[((xs.length - 1) * q).round()];
  final vectorBytes = File('$outDir/vectors.slv').lengthSync();
  final textBytes = Directory('$outDir/text')
      .listSync(recursive: true)
      .whereType<File>()
      .fold<int>(0, (s, f) => s + f.lengthSync());
  print(
    const JsonEncoder.withIndent('  ').convert({
      'books': byBook.length,
      'pages': pages.length,
      'textIndexBuildMs': textWatch.elapsedMilliseconds,
      'textIndexBytes': textBytes,
      'modelLoadMs': loadWatch.elapsedMilliseconds,
      'embedAllMs': all.elapsedMilliseconds,
      'tokenizeUs': {
        'p50': pct(tokenizeUs, .5),
        'p90': pct(tokenizeUs, .9),
        'max': pct(tokenizeUs, 1),
      },
      'inferUs': {
        'p50': pct(inferUs, .5),
        'p90': pct(inferUs, .9),
        'max': pct(inferUs, 1),
      },
      'tokensPerPage': {
        'p50': pct(tokens, .5),
        'p90': pct(tokens, .9),
        'max': pct(tokens, 1),
      },
      'pagesTruncatedAt512': truncated,
      'vectorBytes': vectorBytes,
      'vectorBytesPer10kPages': (vectorBytes * 10000 / pages.length).round(),
      'maxRssMb': ProcessInfo.maxRss >> 20,
    }),
  );
}
