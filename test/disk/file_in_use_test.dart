import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:searchlight/searchlight.dart';
import 'package:searchlight/src/disk/file_in_use.dart';
import 'package:test/test.dart';

FileSystemException _error(int code) =>
    FileSystemException('refused', 'manifest.json', OSError('', code));

void main() {
  group('retryWhileInUse', () {
    late int calls;
    late List<int> waits;
    setUp(() {
      calls = 0;
      waits = [];
    });

    // Fails with [code] on the first [failures] calls.
    String run(int code, {required int failures, bool windows = true}) =>
        retryWhileInUse(
          () => ++calls <= failures ? throw _error(code) : 'done',
          windows: windows,
          pause: (wait) => waits.add(wait.inMilliseconds),
        );

    Matcher throwsCode(int code) => throwsA(
      isA<FileSystemException>().having(
        (e) => e.osError?.errorCode,
        'errorCode',
        code,
      ),
    );

    for (final code in [5, 32]) {
      test('succeeds after Windows refuses with error $code', () {
        expect(run(code, failures: 3), 'done');
        expect(calls, 4);
        expect(waits, [1, 2, 4]);
      });

      test('gives up when error $code lasts, with that error', () {
        expect(() => run(code, failures: 1000), throwsCode(code));
        expect(calls, 9);
        expect(waits, [1, 2, 4, 8, 16, 32, 64, 128]);
      });
    }

    // File not found, path not found, disk full.
    for (final code in [2, 3, 112]) {
      test('does not retry error $code', () {
        expect(() => run(code, failures: 1), throwsCode(code));
        expect(calls, 1);
        expect(waits, isEmpty);
      });
    }

    test('does not retry off Windows', () {
      expect(() => run(5, failures: 1, windows: false), throwsCode(5));
      expect(calls, 1);
      expect(waits, isEmpty);
    });
  });

  // Without the retry, Windows refuses some of these reads and writes; other
  // systems never do.
  group('reading in one isolate while another writes', timeout: _slowDisk, () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('file_in_use_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    // Calls [read] until [write], in another isolate, is done.
    Future<void> readWhile(void Function() write, void Function() read) async {
      var writing = true;
      // Ignored so an error that arrives before the await below is not
      // reported as unhandled; the await still throws it.
      final written = Isolate.run(write).whenComplete(() => writing = false)
        ..ignore();
      try {
        while (writing) {
          read();
          await Future<void>.delayed(Duration.zero);
        }
      } finally {
        await written;
      }
    }

    test('DiskCollection', () async {
      final path = dir.path;
      final reader = DiskCollection.open(path)
        ..replaceGroup('seed', [
          DiskPage(1, const {'text': 'dragon'}),
        ]);
      await readWhile(() => _writeText(path), () {
        for (var i = 0; i < 20; i++) {
          reader.refresh();
          final found = reader.search(Query.parse('dragon ')).countsByGroup;
          expect(found, {'seed': 1});
          reader.search(Query.parse('ogre'));
        }
      });
      reader.refresh();
      expect(reader.needsRebuild, isFalse);
      expect(reader.groups.keys, ['seed']);
    });

    test('VectorCollection', () async {
      final path = dir.path;
      final reader = VectorCollection.open(path, spec: _spec)
        ..replaceGroup('seed', [_vector(1)]);
      await readWhile(() => _writeVectors(path), () {
        for (var i = 0; i < 20; i++) {
          reader.refresh();
          expect(
            reader.search(_vector(1).vector, groups: {'seed'}),
            hasLength(1),
          );
        }
      });
      reader.refresh();
      expect(reader.needsRebuild, isFalse);
      expect(reader.groups.keys, ['seed']);
    });
  });
}

const _slowDisk = Timeout(Duration(minutes: 3));

const _spec = VectorSpec(
  model: 'test-model',
  modelSha256: 'm',
  tokenizerSha256: 't',
  runtime: '1.0.0',
  dims: 4,
  windows: 'first512',
);

PageVector _vector(int page) =>
    PageVector(page, Float32List.fromList([1, 0, 0, 0]));

// Each round replaces the manifest five times and deletes segment files.
const _rounds = 100;

void _writeText(String path) {
  final writer = DiskCollection.open(path);
  for (var i = 0; i < _rounds; i++) {
    writer
      ..putBatch('book', 0, [
        DiskPage(1, {'text': 'the ogre starts grappling $i'}),
      ])
      ..putBatch('book', 1, [
        DiskPage(2, {'text': 'the ogre stops grappling $i'}),
      ])
      ..finishGroup('book')
      ..replaceGroup('book', [
        DiskPage(1, {'text': 'ogre $i'}),
      ])
      ..removeGroup('book');
  }
}

void _writeVectors(String path) {
  final writer = VectorCollection.open(path, spec: _spec);
  for (var i = 0; i < _rounds; i++) {
    writer
      ..putBatch('book', 0, [_vector(1)])
      ..putBatch('book', 1, [_vector(2)])
      ..finishGroup('book')
      ..replaceGroup('book', [_vector(1)])
      ..removeGroup('book');
  }
}
