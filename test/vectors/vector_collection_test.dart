import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:searchlight/searchlight.dart';
import 'package:searchlight/src/disk/disk_collection_io.dart';
import 'package:searchlight/src/vectors/vector_collection_io.dart';
import 'package:test/test.dart';

const _spec = VectorSpec(
  model: 'test-model',
  modelSha256: 'm',
  tokenizerSha256: 't',
  runtime: '1.0.0+abc',
  dims: 8,
  windows: 'first512',
);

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

List<PageVector> _pages(math.Random random, Iterable<int> pages) => [
  for (final p in pages) PageVector(p, _unit(random, _spec.dims)),
];

List<(String, int, double)> _view(List<VectorHit> hits) => [
  for (final h in hits) (h.group, h.page, h.score),
];

// Fails the write step [failAt] (counting from 1) and passes the rest to
// the real file system.
final class _FailingFiles implements DiskFiles {
  _FailingFiles(this.failAt);

  final int failAt;
  var _steps = 0;

  void _step() {
    if (++_steps == failAt) throw const FileSystemException('injected');
  }

  @override
  void write(String path, List<Uint8List> chunks) {
    _step();
    realDiskFiles.write(path, chunks);
  }

  @override
  void rename(String from, String to) {
    _step();
    realDiskFiles.rename(from, to);
  }

  @override
  void delete(String path) => realDiskFiles.delete(path);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('vectors_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('quantized scores stay within 0.004 of float cosine', () {
    const spec = VectorSpec(
      model: 'm',
      modelSha256: 'm',
      tokenizerSha256: 't',
      runtime: 'r',
      dims: 384,
      windows: 'first512',
    );
    final random = math.Random(1);
    final vectors = [
      for (var p = 0; p < 500; p++) PageVector(p, _unit(random, 384)),
    ];
    final store = VectorCollection.memory(spec: spec)
      ..replaceGroup('g', vectors);
    var worst = 0.0;
    for (var q = 0; q < 20; q++) {
      final query = _unit(random, 384);
      for (final hit in store.search(query, limit: 500)) {
        final v = vectors[hit.page].vector;
        var exact = 0.0;
        for (var d = 0; d < 384; d++) {
          exact += query[d] * v[d];
        }
        worst = math.max(worst, (hit.score - exact).abs());
      }
    }
    expect(worst, lessThan(0.004));
  });

  test('disk and memory return identical hits', () {
    final random = math.Random(2);
    final disk = VectorCollection.open(dir.path, spec: _spec);
    final memory = VectorCollection.memory(spec: _spec);
    for (final c in [disk, memory]) {
      final r = math.Random(3);
      c
        ..putBatch('a', 0, _pages(r, [1, 2, 3]))
        ..putBatch('a', 1, _pages(r, [4, 5]))
        ..putBatch('a', 2, const [])
        ..replaceGroup('b', _pages(r, List.generate(40, (i) => i)))
        ..finishGroup('a');
    }
    for (var q = 0; q < 10; q++) {
      final query = _unit(random, _spec.dims);
      expect(_view(disk.search(query)), _view(memory.search(query)));
      expect(
        _view(disk.search(query, groups: {'a'}, limit: 3)),
        _view(memory.search(query, groups: {'a'}, limit: 3)),
      );
    }
    final reopened = VectorCollection.open(dir.path, spec: _spec);
    final query = _unit(random, _spec.dims);
    expect(_view(reopened.search(query)), _view(memory.search(query)));
  });

  test('search ranks pages by their best window and filters groups', () {
    Float32List axis(int i) => Float32List(8)..[i] = 1;
    final c = VectorCollection.memory(spec: _spec)
      ..replaceGroup('a', [
        PageVector(1, axis(0)),
        PageVector(1, axis(1), window: 1),
        PageVector(2, axis(2)),
      ])
      ..replaceGroup('b', [PageVector(1, axis(1))]);
    final hits = c.search(axis(1));
    expect(
      [for (final h in hits) (h.group, h.page)],
      [
        ('a', 1),
        ('b', 1),
        ('a', 2),
      ],
    );
    expect(hits.first.score, closeTo(1, 1e-6));
    final inB = c.search(axis(1), groups: {'b'});
    expect([for (final h in inB) (h.group, h.page)], [('b', 1)]);
    expect(c.search(axis(1), limit: 1), hasLength(1));
    expect(c.groups['a']!.pages, 2);
  });

  test('batches, finishing, replacing and removing', () {
    final random = math.Random(4);
    final c = VectorCollection.open(dir.path, spec: _spec)
      ..putBatch('a', 0, _pages(random, [1, 2]))
      ..putBatch('a', 1, const []);
    expect(c.groups['a']!.batches, [0, 1]);
    expect(c.groups['a']!.complete, isFalse);
    expect(
      () => c.putBatch('a', 2, _pages(random, [2])),
      throwsArgumentError,
    );
    c.finishGroup('a');
    expect(c.groups['a']!.complete, isTrue);
    expect(c.groups['a']!.pages, 2);
    expect(() => c.putBatch('a', 3, const []), throwsStateError);
    expect(() => c.finishGroup('missing'), throwsStateError);
    c.removeGroup('a');
    expect(c.groups, isEmpty);
    expect(Directory('${dir.path}/vectors').listSync(), isEmpty);
  });

  test('rejects vectors of the wrong length, NaN and repeats', () {
    final c = VectorCollection.memory(spec: _spec);
    expect(
      () => c.replaceGroup('a', [PageVector(1, Float32List(4))]),
      throwsArgumentError,
    );
    expect(
      () => c.replaceGroup('a', [PageVector(1, Float32List(8)..[0] = 0 / 0)]),
      throwsArgumentError,
    );
    expect(
      () => c.replaceGroup('a', [
        PageVector(1, Float32List(8)),
        PageVector(1, Float32List(8)),
      ]),
      throwsArgumentError,
    );
    expect(() => c.search(Float32List(4)), throwsArgumentError);
    expect(
      () => VectorCollection.memory(
        spec: const VectorSpec(
          model: 'm',
          modelSha256: 'm',
          tokenizerSha256: 't',
          runtime: 'r',
          dims: 6,
          windows: 'w',
        ),
      ),
      throwsArgumentError,
    );
  });

  test('generation changes on every commit and on refresh', () {
    final random = math.Random(5);
    final a = VectorCollection.open(dir.path, spec: _spec);
    final b = VectorCollection.open(dir.path, spec: _spec);
    final start = a.generation;
    a.putBatch('x', 0, _pages(random, [1]));
    final afterPut = a.generation;
    expect(afterPut, isNot(start));
    a.finishGroup('x');
    expect(a.generation, isNot(afterPut));
    final seen = b.generation;
    b.refresh();
    expect(b.generation, isNot(seen));
    final settled = b.generation;
    b.refresh();
    expect(b.generation, settled);

    final memory = VectorCollection.memory(spec: _spec);
    final before = memory.generation;
    memory.putBatch('x', 0, const []);
    expect(memory.generation, isNot(before));
  });

  group('a reset keeps needsRebuild across writes and reopens until '
      'finishRebuild', () {
    const other = VectorSpec(
      model: 'test-model',
      modelSha256: 'm',
      tokenizerSha256: 't',
      runtime: '1.0.1+def',
      dims: 8,
      windows: 'first512',
    );

    setUp(() {
      final random = math.Random(6);
      VectorCollection.open(dir.path, spec: _spec)
        ..replaceGroup('a', _pages(random, [1]))
        ..replaceGroup('b', _pages(random, [1]));
    });

    void expectRebuildHolds(VectorSpec spec) {
      final random = math.Random(10);
      final c = VectorCollection.open(dir.path, spec: spec);
      expect(c.needsRebuild, isTrue);
      expect(c.groups, isEmpty);
      c.replaceGroup('a', _pages(random, [1]));
      expect(c.needsRebuild, isTrue, reason: 'group b has no vectors yet');
      expect(
        VectorCollection.open(dir.path, spec: spec).needsRebuild,
        isTrue,
        reason: 'a reopen after a partial rebuild',
      );
      c
        ..replaceGroup('b', _pages(random, [1]))
        ..finishRebuild();
      expect(c.needsRebuild, isFalse);
      expect(c.groups.keys, unorderedEquals(['a', 'b']));
      expect(VectorCollection.open(dir.path, spec: spec).needsRebuild, isFalse);
      expect(Directory('${dir.path}/vectors').listSync(), hasLength(2));
    }

    test('after another spec', () => expectRebuildHolds(other));

    test('after a damaged manifest', () {
      File('${dir.path}/manifest.json').writeAsStringSync('{');
      expectRebuildHolds(_spec);
    });

    test('a damaged file still needs its group after finishRebuild', () {
      VectorCollection.open(dir.path, spec: other)
        ..putBatch('a', 0, _pages(math.Random(11), [1]))
        ..putBatch('a', 1, _pages(math.Random(12), [2]));
      final manifest = jsonDecode(
        File('${dir.path}/manifest.json').readAsStringSync(),
      ) as Map<String, Object?>;
      final a = (manifest['groups']! as Map<String, Object?>)['a']! as Map;
      final batch1 = (a['files']! as Map)['1']! as String;
      File('${dir.path}/vectors/$batch1').writeAsBytesSync(const [0]);
      final reopened = VectorCollection.open(dir.path, spec: other)
        ..finishRebuild();
      expect(reopened.groups['a']!.batches, [0]);
      expect(reopened.needsRebuild, isTrue);
    });
  });

  group('damaged files', () {
    late String batch1;

    setUp(() {
      final random = math.Random(7);
      VectorCollection.open(dir.path, spec: _spec)
        ..putBatch('a', 0, _pages(random, [1, 2]))
        ..putBatch('a', 1, _pages(random, [3]))
        ..replaceGroup('b', _pages(random, [1]));
      batch1 = '${dir.path}/vectors/1.vec';
    });

    void expectDropped(VectorCollection c) {
      expect(c.needsRebuild, isTrue);
      expect(c.groups['a']!.batches, [0]);
      expect(c.groups['b']!.complete, isTrue);
      final query = Float32List(8)..[0] = 1;
      expect(
        {for (final h in c.search(query)) (h.group, h.page)},
        {
          ('a', 1),
          ('a', 2),
          ('b', 1),
        },
      );
    }

    test('a truncated file is dropped', () {
      final bytes = File(batch1).readAsBytesSync();
      File(batch1).writeAsBytesSync(bytes.sublist(0, bytes.length - 1));
      expectDropped(VectorCollection.open(dir.path, spec: _spec));
      // The drop is recorded, so a later open sees it too.
      expectDropped(VectorCollection.open(dir.path, spec: _spec));
    });

    test('a NaN scale is dropped', () {
      final bytes = File(batch1).readAsBytesSync();
      ByteData.sublistView(bytes).setFloat32(16 + 4, double.nan, Endian.little);
      File(batch1).writeAsBytesSync(bytes);
      expectDropped(VectorCollection.open(dir.path, spec: _spec));
    });

    test('a missing file is dropped', () {
      File(batch1).deleteSync();
      expectDropped(VectorCollection.open(dir.path, spec: _spec));
    });

    test('the group stays incomplete until the batch is put again', () {
      File(batch1).deleteSync();
      final c = VectorCollection.open(dir.path, spec: _spec)..finishGroup('a');
      expect(c.groups['a']!.complete, isFalse);
      c
        ..putBatch('a', 1, _pages(math.Random(8), [3]))
        ..finishGroup('a');
      expect(c.groups['a']!.complete, isTrue);
      expect(c.needsRebuild, isFalse);
    });

    test('a damaged manifest opens empty with needsRebuild', () {
      File('${dir.path}/manifest.json').writeAsStringSync('{');
      final c = VectorCollection.open(dir.path, spec: _spec);
      expect(c.needsRebuild, isTrue);
      expect(c.groups, isEmpty);
    });
  });

  test('a writer killed between temp write and rename keeps the old state', () {
    final random = math.Random(9);
    VectorCollection.open(
      dir.path,
      spec: _spec,
    ).replaceGroup('a', _pages(random, [1]));
    // Steps: write batch tmp, rename batch, write manifest tmp, rename
    // manifest.
    for (final failAt in [2, 4]) {
      final c = openVectorCollection(
        dir.path,
        _spec,
        files: _FailingFiles(failAt),
      );
      expect(
        () => c.replaceGroup('b', _pages(random, [1])),
        throwsA(isA<FileSystemException>()),
      );
      final reader = VectorCollection.open(dir.path, spec: _spec);
      expect(reader.groups.keys, ['a']);
      expect(reader.needsRebuild, isFalse);
    }
    // The next write sweeps the leftovers.
    VectorCollection.open(dir.path, spec: _spec).removeGroup('a');
    expect(Directory('${dir.path}/vectors').listSync(), isEmpty);
  });

  test('a second isolate sees a commit after refresh', () async {
    final c = VectorCollection.open(dir.path, spec: _spec);
    final path = dir.path;
    await Isolate.run(() {
      VectorCollection.open(
        path,
        spec: _spec,
      ).replaceGroup('other', [PageVector(7, Float32List(8)..[3] = 1)]);
    });
    expect(c.groups, isEmpty);
    c.refresh();
    expect(c.groups.keys, ['other']);
    final hit = c.search(Float32List(8)..[3] = 1).single;
    expect((hit.group, hit.page), ('other', 7));
    expect(hit.score, closeTo(1, 1e-6));
  });
}
