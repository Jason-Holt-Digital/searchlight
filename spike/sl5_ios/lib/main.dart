import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fonnx/onnx/ort.dart';
import 'package:fonnx/onnx/ort_ffi_bindings.dart' hide calloc, free, malloc;
import 'package:sl5_spike/embedder.dart';
import 'package:sl5_spike/vectors.dart';

const _device = MethodChannel('sl5/device');

void main() => runApp(const MaterialApp(home: Bench()));

class Bench extends StatefulWidget {
  const Bench({super.key});

  @override
  State<Bench> createState() => _BenchState();
}

class _BenchState extends State<Bench> {
  final _log = <String>[];

  void _say(String line) {
    debugPrint('SL5 $line');
    setState(() => _log.add(line));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    await _device.invokeMethod<void>('keepAwake', true);
    final assets = '${File(Platform.resolvedExecutable).parent.path}/Frameworks/App.framework/flutter_assets/assets/bench';
    final manifest = (jsonDecode(File('$assets/manifest.json').readAsStringSync()) as List).cast<Map<String, Object?>>();
    final results = <String, Object?>{'start': await _device.invokeMethod<Object?>('state'), 'models': <Object?>[]};
    for (final m in manifest) {
      _say('model ${m['name']}');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      (results['models']! as List).add(_benchModel('$assets/${m['name']}', m));
      _say('done ${m['name']}');
    }
    results['end'] = await _device.invokeMethod<Object?>('state');
    final out = File('${Directory.systemTemp.path}/sl5_results.json')..writeAsStringSync(jsonEncode(results));
    await _device.invokeMethod<void>('keepAwake', false);
    _say('SL5 DONE ${out.path}');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('SL5 Spike Test')),
    body: ListView(children: [for (final l in _log) Text(l)]),
  );
}

Map<String, Object?> _benchModel(String dir, Map<String, Object?> m) {
  final modelPath = '$dir/${m['file']}';
  final inputs = (m['inputs']! as List).cast<String>();
  final output = m['output']! as String;
  final pool = m['pool']! as String;
  final dims = m['dims']! as int;
  final rssBefore = ProcessInfo.currentRss;
  final loads = <double>[];
  late OrtSessionObjects session;
  for (var i = 0; i < 3; i++) {
    final w = Stopwatch()..start();
    session = createOrtSession(modelPath);
    loads.add(w.elapsedMicroseconds / 1000);
    if (i < 2) session.release();
  }
  final rssLoaded = ProcessInfo.currentRss;
  final tokens = jsonDecode(File('$dir/tokens.json').readAsStringSync()) as Map<String, Object?>;
  final pages = [for (final p in tokens['pages']! as List) (p as List).cast<int>()];
  final queries = [for (final q in tokens['queries']! as List) (q as List).cast<int>()];
  Float32List embed(List<int> ids) => _embed(session, ids, inputs, output, pool, dims);
  embed(pages.first);
  final pageMs = <double>[];
  for (final ids in pages) {
    final w = Stopwatch()..start();
    embed(ids);
    pageMs.add(w.elapsedMicroseconds / 1000);
  }
  final rssAfterPages = ProcessInfo.currentRss;
  var w = Stopwatch()..start();
  final section = VectorSection.read('$dir/vectors.slv');
  final vectorLoadMs = w.elapsedMicroseconds / 1000;
  final queryMs = <double>[];
  final scanMs = <double>[];
  final top = <List<String>>[];
  for (final ids in queries) {
    w = Stopwatch()..start();
    final v = embed(ids);
    queryMs.add(w.elapsedMicroseconds / 1000);
    w = Stopwatch()..start();
    final hits = section.scan(v);
    scanMs.add(w.elapsedMicroseconds / 1000);
    top.add([for (final h in hits.take(5)) '${h.group}:${h.page}']);
  }
  session.release();
  final tokenizeMs = <double>[];
  if (File('$dir/texts.json').existsSync()) {
    final texts = (jsonDecode(File('$dir/texts.json').readAsStringSync()) as List).cast<String>();
    ArcticEmbedder.tokenize(texts.first);
    for (final t in texts) {
      final w = Stopwatch()..start();
      ArcticEmbedder.tokenize(t);
      tokenizeMs.add(w.elapsedMicroseconds / 1000);
    }
  }
  return {
    'name': m['name'],
    'loadMs': loads,
    'rssBeforeMb': rssBefore >> 20,
    'rssLoadedMb': rssLoaded >> 20,
    'rssAfterPagesMb': rssAfterPages >> 20,
    'maxRssMb': ProcessInfo.maxRss >> 20,
    'pages': pageMs.length,
    'tokensP50': _pct(pages.map((p) => p.length.toDouble()).toList(), .5),
    'pageMs': {'p50': _pct(pageMs, .5), 'p90': _pct(pageMs, .9), 'max': _pct(pageMs, 1)},
    'tokenizeMs': tokenizeMs.isEmpty ? null : {'p50': _pct(tokenizeMs, .5), 'p90': _pct(tokenizeMs, .9)},
    'vectors': section.length,
    'vectorLoadMs': vectorLoadMs,
    'queryEmbedMs': {'p50': _pct(queryMs, .5), 'p90': _pct(queryMs, .9)},
    'scanMs': {'p50': _pct(scanMs, .5), 'p90': _pct(scanMs, .9)},
    'top5': top,
  };
}

double _pct(List<double> xs, double q) {
  final s = [...xs]..sort();
  return s[((s.length - 1) * q).round()];
}

/// One ONNX Runtime run; pools the output the way the model expects and
/// L2-normalizes it.
Float32List _embed(OrtSessionObjects session, List<int> ids, List<String> inputs, String output, String pool, int dims) {
  final api = session.api;
  final memoryInfo = calloc<Pointer<OrtMemoryInfo>>();
  final values = [for (var i = 0; i < inputs.length; i++) calloc<Pointer<OrtValue>>()];
  final names = calloc<Pointer<Char>>(inputs.length);
  final nameStrings = [...inputs, output].map((n) => n.toNativeUtf8()).toList();
  final inputValues = calloc<Pointer<OrtValue>>(inputs.length);
  final outputNames = calloc<Pointer<Char>>(1);
  final outputValues = calloc<Pointer<OrtValue>>(1);
  final runOptions = calloc<Pointer<OrtRunOptions>>();
  final data = calloc<Pointer<Void>>();
  final buffers = <Pointer<Int64>>[];
  try {
    api.createCpuMemoryInfo(memoryInfo);
    for (var i = 0; i < inputs.length; i++) {
      final v = switch (inputs[i]) {
        'input_ids' => ids,
        'attention_mask' => List.filled(ids.length, 1),
        _ => List.filled(ids.length, 0),
      };
      buffers.add(api.createInt64Tensor(values[i], memoryInfo: memoryInfo.value, values: v));
      names[i] = nameStrings[i].cast<Char>();
      inputValues[i] = values[i].value;
    }
    outputNames[0] = nameStrings.last.cast<Char>();
    api.createRunOptions(runOptions);
    final status = api.run(
      session: session.sessionPtr.value,
      runOptions: runOptions.value,
      inputNames: names,
      inputValues: inputValues,
      inputCount: inputs.length,
      outputNames: outputNames,
      outputCount: 1,
      outputValues: outputValues,
    );
    if (status.isError) throw StateError(api.consumeErrorMessage(status));
    api.getTensorMutableData(outputValues.value, data);
    final floats = data.value.cast<Float>();
    final v = Float32List(dims);
    if (pool == 'mean') {
      final all = floats.asTypedList(ids.length * dims);
      for (var t = 0; t < ids.length; t++) {
        for (var d = 0; d < dims; d++) {
          v[d] += all[t * dims + d];
        }
      }
    } else {
      v.setAll(0, floats.asTypedList(dims));
    }
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    norm = math.sqrt(norm);
    for (var i = 0; i < dims; i++) {
      v[i] /= norm;
    }
    return v;
  } finally {
    if (outputValues.value.address != 0) api.releaseValue(outputValues.value);
    if (runOptions.value.address != 0) api.releaseRunOptions(runOptions.value);
    for (final v in values) {
      if (v.value.address != 0) api.releaseValue(v.value);
      calloc.free(v);
    }
    if (memoryInfo.value.address != 0) api.releaseMemoryInfo(memoryInfo.value);
    buffers.forEach(calloc.free);
    nameStrings.forEach(malloc.free);
    for (final p in [memoryInfo, names, inputValues, outputNames, outputValues, runOptions, data]) {
      calloc.free(p);
    }
  }
}
