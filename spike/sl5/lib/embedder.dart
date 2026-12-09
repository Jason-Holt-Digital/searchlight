import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:fonnx/onnx/ort.dart';
import 'package:fonnx/onnx/ort_ffi_bindings.dart' hide calloc, free, malloc;
import 'package:fonnx/tokenizers/bert_vocab.dart';
import 'package:fonnx/tokenizers/wordpiece_tokenizer.dart';

/// snowflake-arctic-embed-xs through fonnx's ONNX Runtime: CLS pooling,
/// L2-normalized, 384 dimensions.
final class ArcticEmbedder {
  ArcticEmbedder._(this._session);

  /// Creates the ONNX Runtime session for the model at [modelPath].
  factory ArcticEmbedder.load(String modelPath) =>
      ArcticEmbedder._(createOrtSession(modelPath));

  static const dimensions = 384;
  static const queryPrefix =
      'Represent this sentence for searching relevant passages: ';

  final OrtSessionObjects _session;

  static final _tokenizer = WordpieceTokenizer(
    encoder: bertEncoder,
    decoder: bertDecoder,
    unkString: '[UNK]',
    unkToken: 100,
    startToken: 101,
    endToken: 102,
    maxInputTokens: 512,
    maxInputCharsPerWord: 100,
  );

  // fonnx splits on whitespace only; BERT's basic tokenizer also splits off
  // every punctuation character, so `fireball,` becomes `fireball` `,`.
  static final _punctuation = RegExp(
    r'([!-/:-@\[-`{-~]|\p{P}|\p{S})',
    unicode: true,
  );

  /// Token ids for [text], truncated to the model's 512-token window, and
  /// how many tokens the whole text needed.
  static ({List<int> ids, int fullLength}) tokenize(String text) {
    final chunks = _tokenizer.tokenize(
      text.replaceAllMapped(_punctuation, (m) => ' ${m[0]} '),
    );
    final full = chunks.fold<int>(0, (sum, c) => sum + c.tokens.length - 2) + 2;
    return (ids: chunks.first.tokens, fullLength: full);
  }

  Float32List embedTokens(List<int> ids) {
    final api = _session.api;
    final memoryInfo = calloc<Pointer<OrtMemoryInfo>>();
    final values = [for (var i = 0; i < 3; i++) calloc<Pointer<OrtValue>>()];
    final names = calloc<Pointer<Char>>(3);
    final nameStrings = [
      'input_ids',
      'attention_mask',
      'token_type_ids',
      'last_hidden_state',
    ].map((n) => n.toNativeUtf8()).toList();
    final inputValues = calloc<Pointer<OrtValue>>(3);
    final outputNames = calloc<Pointer<Char>>(1);
    final outputValues = calloc<Pointer<OrtValue>>(1);
    final runOptions = calloc<Pointer<OrtRunOptions>>();
    final data = calloc<Pointer<Void>>();
    final buffers = <Pointer<Int64>>[];
    try {
      api.createCpuMemoryInfo(memoryInfo);
      final inputs = [
        ids,
        List.filled(ids.length, 1),
        List.filled(ids.length, 0),
      ];
      for (var i = 0; i < 3; i++) {
        buffers.add(
          api.createInt64Tensor(
            values[i],
            memoryInfo: memoryInfo.value,
            values: inputs[i],
          ),
        );
        names[i] = nameStrings[i].cast<Char>();
        inputValues[i] = values[i].value;
      }
      outputNames[0] = nameStrings[3].cast<Char>();
      api.createRunOptions(runOptions);
      final status = api.run(
        session: _session.sessionPtr.value,
        runOptions: runOptions.value,
        inputNames: names,
        inputValues: inputValues,
        inputCount: 3,
        outputNames: outputNames,
        outputCount: 1,
        outputValues: outputValues,
      );
      if (status.isError) throw StateError(api.consumeErrorMessage(status));
      api.getTensorMutableData(outputValues.value, data);
      // last_hidden_state is [1, tokens, 384]; the CLS vector is the first row.
      final cls = Float32List.fromList(
        data.value.cast<Float>().asTypedList(dimensions),
      );
      var norm = 0.0;
      for (final v in cls) {
        norm += v * v;
      }
      norm = math.sqrt(norm);
      for (var i = 0; i < cls.length; i++) {
        cls[i] /= norm;
      }
      return cls;
    } finally {
      if (outputValues.value.address != 0) api.releaseValue(outputValues.value);
      if (runOptions.value.address != 0)
        api.releaseRunOptions(runOptions.value);
      for (final v in values) {
        if (v.value.address != 0) api.releaseValue(v.value);
        calloc.free(v);
      }
      if (memoryInfo.value.address != 0)
        api.releaseMemoryInfo(memoryInfo.value);
      buffers.forEach(calloc.free);
      nameStrings.forEach(malloc.free);
      for (final p in [
        memoryInfo,
        names,
        inputValues,
        outputNames,
        outputValues,
        runOptions,
        data,
      ]) {
        calloc.free(p);
      }
    }
  }

  Float32List embedQuery(String question) =>
      embedTokens(tokenize('$queryPrefix$question').ids);

  void close() => _session.release();
}
