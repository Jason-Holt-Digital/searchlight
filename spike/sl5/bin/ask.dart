import 'dart:convert';
import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:sl5_spike/embedder.dart';
import 'package:sl5_spike/vectors.dart';

/// Runs each question, and its keyword form, through text search, the
/// vector scan, and their fusion. Writes ranked page ids and timings to
/// RESULTS.json, and page heads for grading to HEADS.json (private).
///
///     dart run bin/ask.dart MODEL.onnx OUT_DIR QUESTIONS.json RESULTS.json HEADS.json
void main(List<String> args) {
  final [modelPath, outDir, questionsPath, resultsPath, headsPath] = args;
  final questions = (jsonDecode(File(questionsPath).readAsStringSync()) as List)
      .cast<Map<String, Object?>>();
  final collection = DiskCollection.open('$outDir/text');
  final vectorLoad = Stopwatch()..start();
  final section = VectorSection.read('$outDir/vectors.slv');
  vectorLoad.stop();
  final embedder = ArcticEmbedder.load(modelPath);
  embedder.embedQuery('warm up');

  const top = 5;
  final heads = <String, String>{};
  String head(String id) {
    final [book, page] = id.split(':');
    return heads[id] ??= collection.pageText(book, int.parse(page))!['text']!;
  }

  final results = <Object?>[];
  for (final q in questions) {
    final runs = <String, Object?>{};
    for (final form in ['question', 'keywords']) {
      final input = q[form]! as String;
      final w = Stopwatch()..start();
      final textResult = collection.search(Query.parse(input), limit: 50);
      final textMs = w.elapsedMicroseconds / 1000;
      final textIds = [for (final h in textResult.hits) '${h.group}:${h.page}'];
      w
        ..reset()
        ..start();
      final vector = embedder.embedQuery(input);
      final embedMs = w.elapsedMicroseconds / 1000;
      w
        ..reset()
        ..start();
      final scanned = section.scan(vector);
      final scanMs = w.elapsedMicroseconds / 1000;
      final vectorIds = [for (final s in scanned) '${s.group}:${s.page}'];
      final hybridIds = reciprocalRankFusion([textIds, vectorIds]);
      for (final id in [
        ...textIds.take(top),
        ...vectorIds.take(top),
        ...hybridIds.take(top),
      ]) {
        head(id);
      }
      runs[form] = {
        'input': input,
        'textTotal': textResult.total,
        'text': textIds.take(top).toList(),
        'vector': vectorIds.take(top).toList(),
        'hybrid': hybridIds.take(top).toList(),
        'ms': {'text': textMs, 'embedQuery': embedMs, 'scan': scanMs},
      };
    }
    results.add({...q, 'runs': runs});
  }
  embedder.close();
  File(resultsPath).writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'vectorSectionLoadMs': vectorLoad.elapsedMilliseconds,
      'pagesScanned': section.length,
      'results': results,
    }),
  );
  File(
    headsPath,
  ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(heads));
}
