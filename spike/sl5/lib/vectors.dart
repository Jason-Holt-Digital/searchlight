import 'dart:io';
import 'dart:typed_data';

/// One int8 vector per page, scaled by its own largest component.
///
/// File layout, little endian: magic `SLV1`, int32 dims, int32 count, then
/// per page: int32 group index, int32 page, float32 scale, dims x int8.
/// Group names follow as a newline-separated UTF-8 block, prefixed by its
/// int32 byte length.
final class VectorSection {
  VectorSection(this.dims);

  final int dims;
  final groups = <String>[];
  final _groupIndex = <String, int>{};
  final groupOf = <int>[];
  final pageOf = <int>[];
  final scales = <double>[];
  final codes = BytesBuilder(copy: false);
  Int8List? _codes;

  int get length => pageOf.length;

  void add(String group, int page, Float32List vector) {
    var max = 0.0;
    for (final v in vector) {
      if (v.abs() > max) max = v.abs();
    }
    final scale = max / 127;
    final q = Int8List(dims);
    for (var i = 0; i < dims; i++) {
      q[i] = (vector[i] / scale).round().clamp(-127, 127);
    }
    groupOf.add(
      _groupIndex.putIfAbsent(group, () {
        groups.add(group);
        return groups.length - 1;
      }),
    );
    pageOf.add(page);
    scales.add(scale);
    codes.add(Uint8List.sublistView(q));
  }

  void write(String path) {
    final body = ByteData(12 + length * (12 + dims));
    body
      ..setUint32(0, 0x31564c53, Endian.little)
      ..setInt32(4, dims, Endian.little)
      ..setInt32(8, length, Endian.little);
    final all = Int8List.sublistView(codes.toBytes());
    var o = 12;
    for (var i = 0; i < length; i++) {
      body
        ..setInt32(o, groupOf[i], Endian.little)
        ..setInt32(o + 4, pageOf[i], Endian.little)
        ..setFloat32(o + 8, scales[i], Endian.little);
      o += 12;
      for (var d = 0; d < dims; d++) {
        body.setInt8(o + d, all[i * dims + d]);
      }
      o += dims;
    }
    final names = Uint8List.fromList(groups.join('\n').codeUnits);
    final tail = ByteData(4)..setInt32(0, names.length, Endian.little);
    File(path).writeAsBytesSync([
      ...body.buffer.asUint8List(),
      ...tail.buffer.asUint8List(),
      ...names,
    ], flush: true);
  }

  static VectorSection read(String path) {
    final bytes = File(path).readAsBytesSync();
    final data = ByteData.sublistView(bytes);
    final dims = data.getInt32(4, Endian.little);
    final count = data.getInt32(8, Endian.little);
    final section = VectorSection(dims);
    final all = Int8List(count * dims);
    var o = 12;
    for (var i = 0; i < count; i++) {
      section.groupOf.add(data.getInt32(o, Endian.little));
      section.pageOf.add(data.getInt32(o + 4, Endian.little));
      section.scales.add(data.getFloat32(o + 8, Endian.little));
      all.setRange(
        i * dims,
        (i + 1) * dims,
        Int8List.sublistView(bytes, o + 12, o + 12 + dims),
      );
      o += 12 + dims;
    }
    final nameLength = data.getInt32(o, Endian.little);
    section.groups.addAll(
      String.fromCharCodes(bytes, o + 4, o + 4 + nameLength).split('\n'),
    );
    section._codes = all;
    return section;
  }

  /// Cosine similarity of [query] (unit length) against every page, best
  /// first. The page vectors were unit length before quantization.
  List<({String group, int page, double score})> scan(
    Float32List query, {
    int limit = 50,
  }) {
    final all = _codes ?? Int8List.sublistView(codes.toBytes());
    final scored = <({int i, double score})>[];
    for (var i = 0; i < length; i++) {
      var dot = 0.0;
      final base = i * dims;
      for (var d = 0; d < dims; d++) {
        dot += query[d] * all[base + d];
      }
      scored.add((i: i, score: dot * scales[i]));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return [
      for (final s in scored.take(limit))
        (group: groups[groupOf[s.i]], page: pageOf[s.i], score: s.score),
    ];
  }
}

/// Reciprocal rank fusion: each list adds 1 / (k + rank) to a page's score.
List<String> reciprocalRankFusion(List<List<String>> rankings, {int k = 60}) {
  final scores = <String, double>{};
  for (final ranking in rankings) {
    for (var r = 0; r < ranking.length; r++) {
      scores.update(
        ranking[r],
        (s) => s + 1 / (k + r + 1),
        ifAbsent: () => 1 / (k + r + 1),
      );
    }
  }
  return scores.keys.toList()..sort((a, b) => scores[b]!.compareTo(scores[a]!));
}
