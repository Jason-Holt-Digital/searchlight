import 'dart:convert';
import 'dart:io';

import 'package:sl5_spike/embedder.dart';

/// Prints embeddings for each line of stdin-like args as JSON, for checking
/// against a reference implementation.
///
///     dart run bin/dump.dart MODEL.onnx TEXTS.json
void main(List<String> args) {
  final embedder = ArcticEmbedder.load(args[0]);
  final texts = (jsonDecode(File(args[1]).readAsStringSync()) as List)
      .cast<String>();
  print(
    jsonEncode([
      for (final t in texts)
        {
          'ids': ArcticEmbedder.tokenize(t).ids,
          'vector': embedder.embedTokens(ArcticEmbedder.tokenize(t).ids),
        },
    ]),
  );
  embedder.close();
}
