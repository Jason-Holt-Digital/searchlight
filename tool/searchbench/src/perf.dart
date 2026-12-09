import 'dart:convert';
import 'dart:io';

import 'corpus.dart';
import 'engines.dart';

/// Runs [rounds] rounds of build, query and update for [engines], each
/// step in a fresh process, rotating which engine goes first. With
/// [addBook], each round also removes that book and adds it back in
/// 32-page batches.
///
/// An engine written `name@EXE` runs in EXE, a searchbench executable
/// compiled from another checkout, so one run interleaves two versions of
/// the code.
Future<Map<String, Object?>> perf({
  required String corpusDir,
  required List<String> queries,
  required int rounds,
  required String dataDir,
  required List<String> engines,
  String? addBook,
  Map<String, Object?>? baseline,
}) async {
  final steps = [
    'build',
    'query',
    'update',
    if (addBook != null) 'add-batches',
  ];
  final cores = Platform.numberOfProcessors;
  final runs = <Map<String, Object?>>[];
  final loads = <double>[];
  for (var round = 1; round <= rounds; round++) {
    final shift = (round - 1) % engines.length;
    final order = [...engines.skip(shift), ...engines.take(shift)];
    for (final engine in order) {
      final load = loadAverage1();
      loads.add(load);
      final run = <String, Object?>{
        'round': round,
        'engine': engine,
        'load1': load,
      };
      for (final step in steps) {
        stderr.writeln('round $round $engine $step');
        run[step] = await _child(
          engine,
          step,
          corpusDir,
          dataDir,
          queries,
          addBook,
        );
      }
      runs.add(run);
    }
  }
  final summary = {
    for (final engine in engines)
      engine: _summarize(
        [
          for (final run in runs)
            if (run['engine'] == engine) run,
        ],
        steps,
      ),
  };
  return {
    'machine': {
      'os': Platform.operatingSystemVersion,
      'cores': cores,
      'dart': Platform.version,
    },
    'rounds': rounds,
    'loads1': loads,
    'verdict': loads.any((l) => l > cores) ? 'INCONCLUSIVE' : 'OK',
    'verdictRule': 'INCONCLUSIVE when any 1-minute load average > cores',
    'summary': summary,
    if (summary['disk'] case final Map<String, Object?> disk?)
      if (summary['fts5'] case final Map<String, Object?> fts5?)
        'gates': _diskGates(disk, fts5),
    'p50VsFirstEngineMs': {
      for (final engine in engines)
        engine:
            _num(summary[engine]!['query.p50OfQueryMediansMs']) -
            _num(summary[engines.first]!['query.p50OfQueryMediansMs']),
    },
    if (baseline != null) 'vsBaseline': _compare(summary, baseline),
    'runs': runs,
  };
}

/// The 1-minute load average from `uptime`, on macOS and Linux.
double loadAverage1() {
  final out = Process.runSync('uptime', const []).stdout as String;
  final m = RegExp(r'load averages?: ([\d.]+)').firstMatch(out);
  if (m == null) throw StateError('cannot read load from: $out');
  return double.parse(m[1]!);
}

Future<Map<String, Object?>> _child(
  String engine,
  String step,
  String corpusDir,
  String dataDir,
  List<String> queries,
  String? addBook,
) async {
  final [name, ...other] = engine.split('@');
  final script = Platform.script.toFilePath();
  final result = await Process.run(
    other.isEmpty ? Platform.resolvedExecutable : other.single,
    [
      if (other.isEmpty && script.endsWith('.dart')) script,
      'perf-step',
      name,
      step,
      corpusDir,
      if (other.isEmpty) dataDir else '$dataDir/other',
      jsonEncode(queries),
      addBook ?? '',
    ],
  );
  if (result.exitCode != 0) {
    throw StateError('perf-step $engine $step failed: ${result.stderr}');
  }
  return jsonDecode(result.stdout as String) as Map<String, Object?>;
}

/// One measured step in this process; prints its JSON on stdout.
Future<void> perfStep(List<String> args) async {
  final [engineName, step, corpusDir, dataDir, queriesJson, addBook] = args;
  final dir = '$dataDir/$engineName';
  final file = switch (engineName) {
    'searchlight' => '$dir/index.cbor',
    'fts5' => '$dir/search.db',
    _ => '$dir/collection',
  };
  final out = <String, Object?>{};
  final watch = Stopwatch();
  T timed<T>(String key, T Function() f) {
    watch
      ..reset()
      ..start();
    final r = f();
    out[key] = watch.elapsedMicroseconds / 1000;
    return r;
  }

  Future<void> timedAsync(String key, Future<void> Function() f) async {
    watch
      ..reset()
      ..start();
    await f();
    out[key] = watch.elapsedMicroseconds / 1000;
  }

  Engine open() => switch (engineName) {
    'searchlight' => SearchlightEngine.open(file),
    'fts5' => Fts5Engine(file),
    'disk' => DiskEngine(file),
    'index' => IndexEngine(file),
    _ when engineName.startsWith('index-book=') => IndexEngine(
      file,
      book: engineName.substring('index-book='.length),
    ),
    _ => throw ArgumentError('unknown engine $engineName'),
  };

  switch (step) {
    case 'build':
      final d = Directory(dir);
      if (d.existsSync()) d.deleteSync(recursive: true);
      d.createSync(recursive: true);
      final books = timed('loadMs', () => loadCorpus(corpusDir));
      out
        ..['books'] = books.length
        ..['pages'] = books.fold<int>(0, (n, b) => n + b.pages.length);
      final engine = engineName == 'searchlight'
          ? SearchlightEngine.create(file)
          : open();
      timed('indexMs', () => books.forEach(engine.addBook));
      await timedAsync('saveMs', engine.save);
      out['diskBytes'] = d
          .listSync(recursive: true)
          .whereType<File>()
          .fold<int>(0, (n, f) => n + f.lengthSync());
      await engine.close();
    case 'query':
      final books = corpusFiles(corpusDir).map(bookId).toList();
      final engine = timed('openMs', open);
      out['rssAfterOpenMb'] = _mb(ProcessInfo.currentRss);
      final queries = [
        for (final q in (jsonDecode(queriesJson) as List).cast<String>())
          _timeQuery(engine, q, books),
      ];
      // The disk collection reads segment metadata on its first search, so
      // open alone understates the wait before the first answer.
      out
        ..['openAndFirstQueryMs'] =
            _num(out['openMs']) + _num(queries.first['firstMs'])
        ..['queries'] = queries
        ..['rssAfterQueriesMb'] = _mb(ProcessInfo.currentRss);
      await engine.close();
    case 'update':
      // Loading only this book keeps the rest of the corpus out of maxRss.
      final files = corpusFiles(corpusDir)
        ..sort((a, b) => a.lengthSync().compareTo(b.lengthSync()));
      final book = loadBook(files[files.length ~/ 2]);
      out
        ..['book'] = book.id
        ..['bookPages'] = book.pages.length;
      final engine = open();
      timed('removeMs', () => engine.removeBook(book.id));
      await timedAsync('removeSaveMs', engine.save);
      timed('addMs', () => engine.addBook(book));
      await timedAsync('addSaveMs', engine.save);
      await engine.close();
    case 'add-batches':
      // maxRss covers the whole step: opening the index, removing the book,
      // and adding it back one 32-page batch at a time, each batch read and
      // normalized when it is reached. FTS5 adds each batch in one
      // transaction.
      final engine = timed('openMs', open);
      final file = File('$corpusDir/$addBook.txt');
      final id = bookId(file);
      engine.removeBook(id);
      await engine.save();
      out['rssBeforeAddMb'] = _mb(ProcessInfo.currentRss);
      var pages = 0;
      timed('addMs', () {
        for (final (batch, batchPages) in bookBatches(file).indexed) {
          pages += batchPages.length;
          if (engine is DiskEngine) {
            engine.addBatch(id, batch, batchPages);
          } else {
            engine.addBook(Book(id, batchPages));
          }
        }
        if (engine is DiskEngine) engine.finishBook(id);
      });
      out
        ..['book'] = id
        ..['bookPages'] = pages;
      await timedAsync('addSaveMs', engine.save);
      await engine.close();
    default:
      throw ArgumentError('unknown perf step $step');
  }
  out['maxRssMb'] = _mb(ProcessInfo.maxRss);
  stdout.writeln(jsonEncode(out));
}

Map<String, Object?> _timeQuery(Engine engine, String q, List<String> books) {
  final times = <double>[];
  for (var i = 0; i < 5; i++) {
    final watch = Stopwatch()..start();
    engine.query(q, books);
    times.add(watch.elapsedMicroseconds / 1000);
  }
  return {'q': q, 'firstMs': times.first, 'medianMs': _median(times)};
}

double _mb(int bytes) => (bytes / (1 << 20) * 10).round() / 10;

double _median(List<double> xs) {
  final s = [...xs]..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}

Map<String, Object?> _spread(List<double> xs) => {
  'median': _median(xs),
  'min': xs.reduce((a, b) => a < b ? a : b),
  'max': xs.reduce((a, b) => a > b ? a : b),
};

double _num(Object? v) => (v! as num).toDouble();

Map<String, Object?> _summarize(
  List<Map<String, Object?>> runs,
  List<String> steps,
) {
  Map<String, Object?> step(String name) =>
      (runs.first[name]! as Map).cast<String, Object?>();
  List<double> values(String stepName, String key) => [
    for (final run in runs) _num((run[stepName]! as Map<String, Object?>)[key]),
  ];

  final metrics = <String, Object?>{};
  for (final stepName in steps) {
    for (final MapEntry(:key, :value) in step(stepName).entries) {
      if (value is num) {
        metrics['$stepName.$key'] = _spread(values(stepName, key));
      }
    }
  }
  final perQuery = <String, double>{};
  final firstPerQuery = <String, double>{};
  for (final q in step('query')['queries']! as List) {
    final name = (q as Map)['q'] as String;
    List<double> of(String key) => [
      for (final run in runs)
        for (final r
            in ((run['query']! as Map)['queries'] as List)
                .cast<Map<String, Object?>>())
          if (r['q'] == name) _num(r[key]),
    ];
    perQuery[name] = _median(of('medianMs'));
    firstPerQuery[name] = _median(of('firstMs'));
  }
  final medians = perQuery.values.toList();
  return {
    ...metrics,
    'query.p50OfQueryMediansMs': _median(medians),
    'query.slowestQueryMedianMs': medians.reduce((a, b) => a > b ? a : b),
    'query.perQueryMedianMs': perQuery,
    'query.perQueryFirstMs': firstPerQuery,
    'peakRssMb': [
      for (final run in runs)
        for (final s in steps)
          _num((run[s]! as Map<String, Object?>)['maxRssMb']),
    ].reduce((a, b) => a > b ? a : b),
  };
}

/// Current median over baseline median for every metric both reports have.
Map<String, Object?> _compare(
  Map<String, Object?> summary,
  Map<String, Object?> baseline,
) {
  final base = baseline['summary'] as Map<String, Object?>?;
  if (base == null) throw const FormatException('baseline has no summary');
  double? valueOf(Object? v) => switch (v) {
    num() => v.toDouble(),
    {'median': final num m} => m.toDouble(),
    _ => null,
  };
  return {
    for (final engine in summary.keys)
      if (base[engine] case final Map<String, Object?> b)
        engine: {
          for (final MapEntry(:key, :value)
              in (summary[engine]! as Map<String, Object?>).entries)
            if ((valueOf(value), valueOf(b[key])) case (final now?, final then?)
                when then > 0)
              key: {'now': now, 'baseline': then, 'ratio': now / then},
        },
  };
}

/// Issue #10's perf gates for the disk collection, judged against FTS5 in
/// the same run. Times use the median over rounds; memory uses the worst
/// round. The open gate counts open plus the first query, because the
/// collection reads its metadata on the first search.
Map<String, Object?> _diskGates(
  Map<String, Object?> disk,
  Map<String, Object?> fts5,
) {
  double stat(String key, String which) =>
      _num((disk[key]! as Map<String, Object?>)[which]);
  Map<String, Object?> gate(double value, double limit) => {
    'value': value,
    'limit': limit,
    'pass': value <= limit,
  };
  return {
    'openAndFirstQueryMs': gate(
      stat('query.openAndFirstQueryMs', 'median'),
      100,
    ),
    'allBooksQueryP50Ms': gate(
      _num(disk['query.p50OfQueryMediansMs']),
      _num(fts5['query.p50OfQueryMediansMs']),
    ),
    'rssAfterQueriesMb': gate(stat('query.rssAfterQueriesMb', 'max'), 60),
    if (disk.containsKey('add-batches.maxRssMb'))
      'addBookPeakRssMb': gate(stat('add-batches.maxRssMb', 'max'), 80),
  };
}
