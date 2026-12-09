import 'dart:convert';
import 'dart:io';

import '../src/corpus.dart';
import '../src/diff.dart';
import '../src/engines.dart';
import '../src/golden.dart';
import '../src/index_check.dart';
import '../src/perf.dart';
import '../src/record_check.dart';
import '../src/records.dart';

const _usage = '''
Usage: dart run tool/searchbench/bin/searchbench.dart <command> [options]

Commands:
  check   Run the golden queries through Searchlight and the FTS5 oracle,
          and the index cases through SearchIndex over the disk
          collection and 5,000 generated reader records. Exits 1 when a
          pass case fails, a known-fail case passes, or an index case
          breaks the merge rules.
          With --records N, run them over N reader records cut from the
          corpus pages instead; exits 1 when a pass case fails there.
  diff    Per-query page-set overlap between Searchlight and FTS5, and
          between Searchlight and the disk collection. Exits 1 when the
          disk collection and Searchlight return different pages.
  perf    Build, open, query, add and remove timings and peak memory.
  expect  Print the reader scan for --query, to write a golden case.

Options:
  --corpus DIR        Folder of <book>.txt files, pages split by form feeds.
  --corpus-name NAME  Which golden cases to run (default: public).
  --golden FILE       Golden file (default: tool/searchbench/golden.yaml).
  --label LABEL       Also write tool/searchbench/results/<label>-<date>.json.
  --rounds N          perf rounds (default: 5).
  --baseline FILE     perf report to compare against.
  --engines LIST      perf engines, comma-separated (default:
                      searchlight,fts5,disk). Also index (SearchIndex
                      over every book), index-book=ID (limited to book
                      ID), and NAME@EXE (NAME run by EXE, a
                      searchbench compiled from another checkout).
  --add-book ID       perf: also time adding this book in 32-page batches.
  --data DIR          perf index folder (default: a new temp folder).
  --query TEXT        expect: the query to scan.
  --records N         check: search N generated reader records.''';

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first == '--help') {
    stderr.writeln(_usage);
    exit(64);
  }
  if (args.first == 'perf-step') return perfStep(args.sublist(1));
  final options = <String, String>{};
  for (var i = 1; i < args.length; i += 2) {
    if (!args[i].startsWith('--') || i + 1 >= args.length) {
      stderr.writeln('bad option ${args[i]}\n$_usage');
      exit(64);
    }
    options[args[i].substring(2)] = args[i + 1];
  }
  final corpusDir = options['corpus'];
  if (corpusDir == null) {
    stderr.writeln('--corpus is required\n$_usage');
    exit(64);
  }
  final corpusName = options['corpus-name'] ?? 'public';
  final goldenPath = options['golden'] ?? 'tool/searchbench/golden.yaml';
  late final golden = loadGolden(goldenPath);
  late final queries = {
    for (final c in golden)
      if (c.corpus == corpusName) c.query,
  }.toList();

  final report = <String, Object?>{
    'command': args.first,
    'date': DateTime.now().toUtc().toIso8601String(),
    'corpus': corpusName,
  };
  var exitCode = 0;
  switch (args.first) {
    case 'check' when options['records'] != null:
      final books = loadCorpus(corpusDir);
      final records = generateRecords(books, int.parse(options['records']!));
      final results = checkRecords(
        records: records,
        db: buildRecordIndex(records),
        cases: golden,
        corpusName: corpusName,
      );
      final failures = results.where((r) => r['result'] != 'ok').toList();
      report
        ..addAll(_corpusSize(books))
        ..['records'] = records.length
        ..['summary'] = {
          'cases': results.length,
          'failures': failures.length,
        }
        ..['cases'] = results;
      for (final r in failures) {
        stderr.writeln(
          'FAIL ${r['id']}: missed ${r['missed']}, '
          'wrong ${r['wrong']}, counts match ${r['countsMatchHits']}',
        );
      }
      if (failures.isNotEmpty) exitCode = 1;
    case 'check':
      final books = loadCorpus(corpusDir);
      final engines = await _buildEngines(books);
      final results = check(
        books: books,
        cases: golden,
        corpusName: corpusName,
        engines: engines,
      );
      final failures = results.where((r) => r.failure != null).toList();
      final records = buildRecordIndex(generateRecords(books, 5000));
      final indexCases = [
        for (final c in loadIndexCases(goldenPath))
          if (c.corpus == corpusName)
            checkIndex(
              c,
              records: records,
              pages: (engines[2] as DiskEngine).collection,
            ),
      ];
      final indexFailures = indexCases
          .where((r) => r['result'] != 'ok')
          .toList();
      report
        ..addAll(_corpusSize(books))
        ..['summary'] = {
          'cases': results.length,
          'pass': results.where((r) => !r.golden.knownFail).length,
          'knownFail': results.where((r) => r.golden.knownFail).length,
          'failures': failures.length,
          'indexCases': indexCases.length,
          'indexFailures': indexFailures.length,
        }
        ..['cases'] = [for (final r in results) r.toJson()]
        ..['index'] = indexCases;
      for (final r in failures) {
        stderr.writeln('FAIL ${r.golden.id}: ${r.failure}');
      }
      for (final r in indexFailures) {
        stderr.writeln('FAIL ${r['id']}: ${r['failures']}');
      }
      if (failures.isNotEmpty || indexFailures.isNotEmpty) exitCode = 1;
    case 'diff':
      final books = loadCorpus(corpusDir);
      final [searchlight, fts5, disk] = await _buildEngines(books);
      final (report: diff, :differ) = diffEngines(
        queries,
        searchlight,
        fts5,
        disk,
      );
      report
        ..addAll(_corpusSize(books))
        ..addAll(diff);
      for (final q in differ) {
        stderr.writeln('DIFF disk and searchlight differ on $q');
      }
      if (differ.isNotEmpty) exitCode = 1;
    case 'perf':
      final baseline = options['baseline'];
      report.addAll(
        await perf(
          corpusDir: corpusDir,
          queries: queries,
          rounds: int.parse(options['rounds'] ?? '5'),
          engines: (options['engines'] ?? 'searchlight,fts5,disk').split(','),
          addBook: options['add-book'],
          dataDir:
              options['data'] ??
              Directory.systemTemp.createTempSync('searchbench').path,
          baseline: baseline == null
              ? null
              : jsonDecode(File(baseline).readAsStringSync())
                    as Map<String, Object?>,
        ),
      );
    case 'expect':
      final query = options['query'];
      if (query == null) {
        stderr.writeln('expect needs --query');
        exit(64);
      }
      final pages = scan(pageWords(loadCorpus(corpusDir)), query);
      final byBook = <String, List<int>>{};
      for (final id in pages) {
        final i = id.lastIndexOf('#');
        (byBook[id.substring(0, i)] ??= []).add(int.parse(id.substring(i + 1)));
      }
      report
        ..['query'] = query
        ..['count'] = pages.length
        ..['pages'] = {
          for (final MapEntry(:key, :value) in byBook.entries)
            key: value..sort(),
        };
    default:
      stderr.writeln('unknown command ${args.first}\n$_usage');
      exit(64);
  }
  final json = const JsonEncoder.withIndent('  ').convert(report);
  stdout.writeln(json);
  if (options['label'] case final label?) {
    final date = DateTime.now().toIso8601String().substring(0, 10);
    // Excerpts quote page text, and only the public corpus may be published.
    final saved = corpusName == 'public'
        ? json
        : const JsonEncoder.withIndent('  ').convert(_withoutExcerpts(report));
    final file = File('tool/searchbench/results/$label-$date.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('$saved\n');
    stderr.writeln('wrote ${file.path}');
  }
  _diskDir?.deleteSync(recursive: true);
  exit(exitCode);
}

Directory? _diskDir;

Object? _withoutExcerpts(Object? json) => switch (json) {
  Map() => {
    for (final MapEntry(:key, :value) in json.entries)
      if (key != 'excerpt') key: _withoutExcerpts(value),
  },
  List() => json.map(_withoutExcerpts).toList(),
  _ => json,
};

Future<List<Engine>> _buildEngines(List<Book> books) async {
  final engines = <Engine>[
    SearchlightEngine.create(),
    Fts5Engine(),
    DiskEngine(
      (_diskDir = Directory.systemTemp.createTempSync('sb-disk')).path,
    ),
  ];
  for (final engine in engines) {
    books.forEach(engine.addBook);
  }
  return engines;
}

Map<String, Object?> _corpusSize(List<Book> books) => {
  'books': books.length,
  'pages': books.fold<int>(0, (n, b) => n + b.pages.length),
};
