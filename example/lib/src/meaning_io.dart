import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:searchlight/searchlight.dart';
import 'package:searchlight_pdf/searchlight_pdf.dart';
import 'package:searchlight_semantic/searchlight_semantic.dart';

import 'library.dart';

/// Whether this build can search by meaning: macOS only, since the example
/// has no other desktop or mobile target.
final meaningSupported = Platform.isMacOS;

/// Where each model file is downloaded from, pinned to the bytes
/// [E5Model] checks.
const modelUrls = {
  E5Model.modelFile:
      'https://huggingface.co/Xenova/multilingual-e5-small/resolve/'
      '761b726dd34fb83930e26aab4e9ac3899aa1fa78/onnx/model_quantized.onnx',
  E5Model.tokenizerFile:
      'https://github.com/Jason-Holt-Digital/searchlight_semantic/releases/'
      'download/tokenizer-e5-small-v1/tokenizer.e5tk',
};

/// Turns on search by meaning: checks the Mac, downloads the model once,
/// loads it under a [SemanticLoadGuard], and adds a vector for every page
/// of [bookIds] that does not have one; vectors written under another
/// [fingerprint] of the books are dropped first. Reports each step through
/// [onStatus]. Throws [MeaningUnavailable] with a reason the reader can
/// see.
Future<PageMeaning> startMeaning(
  PdfPageIndex pages,
  Iterable<String> bookIds,
  void Function(String status) onStatus, {
  String fingerprint = '',
  String? directory,
}) async {
  if (!meaningSupported) {
    throw const MeaningUnavailable('Search by meaning runs on macOS only.');
  }
  directory ??= '${(await getApplicationSupportDirectory()).path}/meaning';
  Directory('$directory/model').createSync(recursive: true);

  void checkDevice() {
    final capability = SemanticCapability.check(_macFacts());
    if (!capability.isSupported) throw MeaningUnavailable(capability.reason!);
  }

  checkDevice();
  final model = E5Model('$directory/model');
  await _download(model, onStatus);
  checkDevice();

  final guard = SemanticLoadGuard(directory);
  if (guard.state != LoadGuardState.clear) {
    throw const MeaningUnavailable(
      'The app stopped while loading the model last time, so search by '
      'meaning stays off. Delete the meaning folder to try again.',
    );
  }
  onStatus('Loading the model');
  guard.begin();
  final worker = await EmbedWorker.start(model);
  try {
    await worker.query('warm up');
    guard.succeeded();
    final stamp = File('$directory/vectors.fingerprint');
    if (!stamp.existsSync() || stamp.readAsStringSync() != fingerprint) {
      final old = Directory('$directory/vectors');
      if (old.existsSync()) old.deleteSync(recursive: true);
      stamp.writeAsStringSync(fingerprint);
    }
    final vectors = VectorCollection.open(
      '$directory/vectors',
      spec: SemanticPageIndex.spec(worker.runtime),
    );
    final indexer = SemanticPageIndex(vectors, worker.passage);
    for (final bookId in bookIds) {
      await for (final progress in indexer.index(
        bookId,
        pages.pages(bookId),
        (numbers) => pages.readPages(bookId, numbers),
      )) {
        onStatus(
          'Adding meaning to $bookId: '
          '${progress.pagesDone}/${progress.pageCount}',
        );
      }
    }
    if (vectors.needsRebuild) vectors.finishRebuild();
    return (vectors: vectors, embed: worker.query, close: worker.close);
  } catch (_) {
    await worker.close();
    rethrow;
  }
}

/// Why search by meaning could not start, in words for the reader.
final class MeaningUnavailable implements Exception {
  const MeaningUnavailable(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

/// Downloads each file of [model] that is missing. A file is checked
/// against its pinned SHA-256 under a `.part` name and only then renamed,
/// so a file with the final name has passed the check.
Future<void> _download(
  E5Model model,
  void Function(String status) onStatus,
) async {
  final wanted = {
    E5Model.modelFile: (E5Model.modelBytes, E5Model.modelSha256),
    E5Model.tokenizerFile: (E5Model.tokenizerBytes, E5Model.tokenizerSha256),
  };
  final client = HttpClient();
  try {
    for (final MapEntry(key: name, value: (bytes, hash)) in wanted.entries) {
      final file = File('${model.directory}/$name');
      if (file.existsSync()) continue;
      final part = File('${file.path}.part');
      final response = await (await client.getUrl(Uri.parse(modelUrls[name]!)))
          .close();
      if (response.statusCode != HttpStatus.ok) {
        throw MeaningUnavailable(
          'Downloading the model failed (HTTP ${response.statusCode}).',
        );
      }
      final sink = part.openWrite();
      var received = 0;
      try {
        await sink.addStream(
          response.map((chunk) {
            received += chunk.length;
            onStatus(
              'Downloading $name: ${received ~/ 1000000} of '
              '${bytes ~/ 1000000} MB',
            );
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      onStatus('Checking $name');
      if ('${await sha256.bind(part.openRead()).single}' != hash) {
        part.deleteSync();
        throw const MeaningUnavailable(
          'The downloaded model did not match its checksum. Try again.',
        );
      }
      part.renameSync(file.path);
    }
  } finally {
    client.close();
  }
}

/// The Mac's facts for [SemanticCapability]. Available memory is the
/// share of physical memory `kern.memorystatus_level` reports free, the
/// figure behind Activity Monitor's memory pressure.
DeviceFacts _macFacts() {
  final total = _sysctl('hw.memsize', 8) >> 20;
  return DeviceFacts(
    platform: DevicePlatform.macOS,
    architecture: Abi.current() == Abi.macosArm64
        ? CpuArchitecture.arm64
        : CpuArchitecture.x64,
    osVersion: int.parse(
      RegExp(r'\d+').firstMatch(Platform.operatingSystemVersion)![0]!,
    ),
    totalMemoryMb: total,
    availableMemoryMb: total * _sysctl('kern.memorystatus_level', 4) ~/ 100,
  );
}

final _sysctlbyname = DynamicLibrary.process()
    .lookupFunction<
      Int32 Function(
        Pointer<Utf8>,
        Pointer<Void>,
        Pointer<Size>,
        Pointer<Void>,
        Size,
      ),
      int Function(
        Pointer<Utf8>,
        Pointer<Void>,
        Pointer<Size>,
        Pointer<Void>,
        int,
      )
    >('sysctlbyname');

int _sysctl(String name, int bytes) {
  final key = name.toNativeUtf8();
  final value = calloc<Uint64>();
  final length = calloc<Size>()..value = bytes;
  try {
    if (_sysctlbyname(key, value.cast(), length, nullptr, 0) != 0) {
      throw StateError('sysctl $name failed');
    }
    return bytes == 4 ? value.cast<Uint32>().value : value.value;
  } finally {
    calloc
      ..free(key)
      ..free(value)
      ..free(length);
  }
}
