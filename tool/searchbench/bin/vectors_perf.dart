import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:searchlight/searchlight.dart';

import '../src/perf.dart' show loadAverage1;

/// Checks and times `VectorCollection` against exported page vectors.
///
///     dart run tool/searchbench/bin/vectors_perf.dart DIR [OUT.json]
///
/// DIR holds `pages.f32` (one little-endian float32 row per page),
/// `ids.txt` (`<book>:<page>` per row), `queries.f32`, and `expected.json`
/// (the top 5 page ids per query). Pages are written to a temporary
/// directory one book per group, in 32-page batches, then finished.
///
/// Prints how many of the expected top-5 places match, the time to open
/// the directory, and the scan time over every page and over 100,000
/// vectors (the pages plus random unit vectors in extra groups). Repeats
/// everything [_runs] times, each from a fresh directory, and records each
/// run with the 1-minute load average at its start.
void main(List<String> args) {
  final dir = args.first;
  const spec = VectorSpec(
    model: 'multilingual-e5-small',
    modelSha256:
        'f80102d3f2a1229f387d3c81909990d8945513e347b0eab049f7de3c6f98c193',
    tokenizerSha256: 'tokenizer.json',
    runtime: 'python-onnxruntime-1.31.1',
    dims: 384,
    windows: 'first512',
  );
  final pages = _rows('$dir/pages.f32', spec.dims);
  final queries = _rows('$dir/queries.f32', spec.dims);
  final ids = File('$dir/ids.txt').readAsLinesSync();
  final expected = [
    for (final top
        in jsonDecode(File('$dir/expected.json').readAsStringSync()) as List)
      (top as List).cast<String>(),
  ];

  final byBook = <String, List<PageVector>>{};
  for (final (i, id) in ids.indexed) {
    final cut = id.lastIndexOf(':');
    (byBook[id.substring(0, cut)] ??= []).add(
      PageVector(int.parse(id.substring(cut + 1)), pages[i]),
    );
  }
  final runs = [
    for (var run = 1; run <= _runs; run++)
      {
        'run': run,
        'load1': loadAverage1(),
        ..._run(spec, byBook, ids.length, queries, expected),
      },
  ];
  double median(String key) {
    final values = [for (final r in runs) (r[key]! as Map)['p50'] as double]
      ..sort();
    return values[values.length ~/ 2];
  }

  final report = {
    'command': 'vectors-perf',
    'date': DateTime.now().toUtc().toIso8601String(),
    'machine': {
      'os': Platform.operatingSystemVersion,
      'cores': Platform.numberOfProcessors,
      'dart': Platform.version,
    },
    'medianP50Ms': {
      for (final key in ['openMs', 'scanMs', 'scan100kMs']) key: median(key),
    },
    'runs': runs,
  };
  final json = const JsonEncoder.withIndent('  ').convert(report);
  if (args.length > 1) File(args[1]).writeAsStringSync('$json\n');
  stdout.writeln(json);
}

const _runs = 5;

Map<String, Object> _run(
  VectorSpec spec,
  Map<String, List<PageVector>> byBook,
  int vectors,
  List<Float32List> queries,
  List<List<String>> expected,
) {
  final tmp = Directory.systemTemp.createTempSync('vectors_perf');
  try {
    final writer = VectorCollection.open(tmp.path, spec: spec);
    final write = Stopwatch()..start();
    byBook.forEach((book, vectors) {
      for (var b = 0; b * 32 < vectors.length; b++) {
        writer.putBatch(
          book,
          b,
          vectors.sublist(b * 32, math.min((b + 1) * 32, vectors.length)),
        );
      }
      writer.finishGroup(book);
    });
    write.stop();

    final opens = <double>[];
    late VectorCollection store;
    for (var i = 0; i < 11; i++) {
      final sw = Stopwatch()..start();
      store = VectorCollection.open(tmp.path, spec: spec);
      opens.add(sw.elapsedMicroseconds / 1000);
    }

    var matched = 0;
    final mismatches = <Map<String, Object>>[];
    for (final (i, query) in queries.indexed) {
      final hits = store.search(query, limit: 5);
      for (final (r, h) in hits.indexed) {
        final got = '${h.group}:${h.page}';
        if (got == expected[i][r]) {
          matched++;
        } else {
          mismatches.add({
            'query': i,
            'rank': r + 1,
            'expected': expected[i][r],
            'got': got,
            'score': h.score,
          });
        }
      }
    }

    final memory = VectorCollection.memory(spec: spec);
    byBook.forEach(memory.replaceGroup);
    final random = math.Random(1);
    final extra = 100000 - vectors;
    for (var g = 0; g * 1000 < extra; g++) {
      memory.replaceGroup('extra-$g', [
        for (var p = 0; p < math.min(1000, extra - g * 1000); p++)
          PageVector(p, _unit(random, spec.dims)),
      ]);
    }

    return {
      'groups': store.groups.length,
      'vectors': vectors,
      'top5Matched': matched,
      'top5Places': queries.length * 5,
      'mismatches': mismatches,
      'writeMs': write.elapsedMilliseconds,
      'openMs': _summary(opens.skip(1).toList()),
      'scanMs': _scan(store, queries),
      'scan100kMs': _scan(memory, queries),
    };
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

List<Float32List> _rows(String path, int dims) {
  final bytes = File(path).readAsBytesSync();
  final all = Float32List.sublistView(bytes);
  return [
    for (var i = 0; i * dims < all.length; i++)
      Float32List.sublistView(all, i * dims, (i + 1) * dims),
  ];
}

Float32List _unit(math.Random random, int dims) {
  final v = Float32List(dims);
  var norm = 0.0;
  for (var i = 0; i < dims; i++) {
    v[i] = random.nextDouble() * 2 - 1;
    norm += v[i] * v[i];
  }
  norm = math.sqrt(norm);
  for (var i = 0; i < dims; i++) {
    v[i] /= norm;
  }
  return v;
}

// Five rounds over every query after one warm-up round.
Map<String, double> _scan(VectorCollection store, List<Float32List> queries) {
  final times = <double>[];
  for (var round = 0; round < 6; round++) {
    for (final query in queries) {
      final sw = Stopwatch()..start();
      final hits = store.search(query);
      final ms = sw.elapsedMicroseconds / 1000;
      if (hits.length != 50) throw StateError('expected 50 hits');
      if (round > 0) times.add(ms);
    }
  }
  return _summary(times);
}

Map<String, double> _summary(List<double> values) {
  final sorted = [...values]..sort();
  double at(double q) => sorted[((sorted.length - 1) * q).round()];
  return {
    'p50': at(0.5),
    'p90': at(0.9),
    'max': sorted.last,
    'n': sorted.length.toDouble(),
  };
}
