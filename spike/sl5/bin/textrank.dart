import 'dart:convert';
import 'dart:io';

import 'package:searchlight/searchlight.dart';
import 'package:sl5_spike/corpus.dart';

/// Builds the text index, writes every normalized page as JSON lines, and
/// writes the text search top 50 for each question and keyword form.
///
///     dart run bin/textrank.dart CORPUS OUT_DIR questions.json
void main(List<String> args) {
  final [corpusDir, outDir, questionsPath] = args;
  final pages = readCorpus(corpusDir).toList();
  final collection = DiskCollection.open('$outDir/text');
  final byBook = <String, List<DiskPage>>{};
  for (final p in pages) {
    (byBook[p.book] ??= []).add(DiskPage(p.page, {'text': p.text, 'alt': p.alt}));
  }
  byBook.forEach(collection.replaceGroup);
  File('$outDir/pages.jsonl').writeAsStringSync(
    pages.map((p) => jsonEncode({'id': '${p.book}:${p.page}', 'text': p.text})).join('\n'),
  );
  final questions = (jsonDecode(File(questionsPath).readAsStringSync()) as List).cast<Map<String, Object?>>();
  final ranked = [
    for (final q in questions)
      {
        'id': q['id'],
        for (final form in ['question', 'keywords'])
          form: () {
            final result = collection.search(Query.parse(q[form]! as String), limit: 50);
            return {
              'total': result.total,
              'ids': [for (final h in result.hits) '${h.group}:${h.page}'],
            };
          }(),
      },
  ];
  File('$outDir/text_top50.json').writeAsStringSync(jsonEncode(ranked));
}
