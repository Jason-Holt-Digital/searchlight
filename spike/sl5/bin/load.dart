import 'dart:convert';
import 'dart:io';

import 'package:sl5_spike/embedder.dart';

/// Times creating the ONNX Runtime session and the first embedding in a
/// fresh process.
///
///     dart run bin/load.dart MODEL.onnx
void main(List<String> args) {
  final rssBeforeMb = ProcessInfo.currentRss >> 20;
  final w = Stopwatch()..start();
  final embedder = ArcticEmbedder.load(args[0]);
  final loadMs = w.elapsedMicroseconds / 1000;
  w
    ..reset()
    ..start();
  embedder.embedQuery('how do I run a chase scene');
  final firstMs = w.elapsedMicroseconds / 1000;
  embedder.close();
  print(
    jsonEncode({
      'loadMs': loadMs,
      'firstQueryMs': firstMs,
      'rssBeforeMb': rssBeforeMb,
      'rssMb': ProcessInfo.currentRss >> 20,
    }),
  );
}
