import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:searchlight/src/vectors/vector_collection_io.dart'
    if (dart.library.js_interop) 'package:searchlight/src/vectors/vector_collection_web.dart';

/// What produced the vectors in a [VectorCollection]. Vectors are only
/// comparable with query vectors from the same model, tokenizer, runtime
/// and settings, so a collection opened with a different spec opens empty.
@immutable
final class VectorSpec {
  /// Creates a spec. [dims] must be a positive multiple of 4, and
  /// [quantization] 1 (int8 with one float scale per vector); a collection
  /// throws [ArgumentError] for any other values.
  const VectorSpec({
    required this.model,
    required this.modelSha256,
    required this.tokenizerSha256,
    required this.runtime,
    required this.dims,
    required this.windows,
    this.quantization = 1,
  });

  /// The model name, such as `multilingual-e5-small`.
  final String model;

  /// The SHA-256 of the model file.
  final String modelSha256;

  /// The SHA-256 of the tokenizer file.
  final String tokenizerSha256;

  /// The inference runtime's version and build, such as `1.31.1+41d4d61`.
  final String runtime;

  /// The number of values in each vector.
  final int dims;

  /// Which part of a page each window covers, such as `first512`.
  final String windows;

  /// How vectors are stored: 1 is int8 with one float scale per vector.
  final int quantization;

  /// The spec as JSON, as stored in a collection's manifest.
  Map<String, Object> toJson() => {
    'model': model,
    'modelSha256': modelSha256,
    'tokenizerSha256': tokenizerSha256,
    'runtime': runtime,
    'dims': dims,
    'windows': windows,
    'quantization': quantization,
  };

  /// The spec in [json], or null when [json] is not one.
  static VectorSpec? fromJson(Object? json) => switch (json) {
    {
      'model': final String model,
      'modelSha256': final String modelSha256,
      'tokenizerSha256': final String tokenizerSha256,
      'runtime': final String runtime,
      'dims': final int dims,
      'windows': final String windows,
      'quantization': final int quantization,
    } =>
      VectorSpec(
        model: model,
        modelSha256: modelSha256,
        tokenizerSha256: tokenizerSha256,
        runtime: runtime,
        dims: dims,
        windows: windows,
        quantization: quantization,
      ),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is VectorSpec &&
      other.model == model &&
      other.modelSha256 == modelSha256 &&
      other.tokenizerSha256 == tokenizerSha256 &&
      other.runtime == runtime &&
      other.dims == dims &&
      other.windows == windows &&
      other.quantization == quantization;

  @override
  int get hashCode => Object.hash(
    model,
    modelSha256,
    tokenizerSha256,
    runtime,
    dims,
    windows,
    quantization,
  );

  @override
  String toString() => 'VectorSpec(${toJson()})';
}

/// One vector for a window of a page.
@immutable
final class PageVector {
  /// Creates a vector for window [window] of page [page]. [vector] should
  /// have unit length, so a search score is the cosine similarity.
  const PageVector(this.page, this.vector, {this.window = 0});

  /// The page number. Unique within its group, apart from its windows.
  final int page;

  /// Which window of the page: 0 for the first. At most 255.
  final int window;

  /// The vector, with [VectorSpec.dims] finite values.
  final Float32List vector;
}

/// What a [VectorCollection] holds for one group.
@immutable
final class VectorGroup {
  /// Creates a group summary; only a [VectorCollection] makes one.
  @internal
  const VectorGroup.internal({
    required this.complete,
    required this.batches,
    required this.pages,
  });

  /// Whether the group was written whole, by
  /// [VectorCollection.replaceGroup] or [VectorCollection.finishGroup], and
  /// has lost no damaged file since.
  final bool complete;

  /// The committed batch numbers, ascending, while the group is being added
  /// in batches. Empty once [complete].
  final List<int> batches;

  /// The number of pages with at least one vector.
  final int pages;
}

/// A page that is close to a query vector.
@immutable
final class VectorHit {
  /// Creates a hit; only a [VectorCollection] makes one.
  @internal
  const VectorHit.internal(this.group, this.page, this.score);

  /// The group the page belongs to.
  final String group;

  /// The page number.
  final int page;

  /// The best dot product of the query with any window of the page, which
  /// is the cosine similarity for unit vectors. Higher is closer.
  final double score;

  @override
  String toString() => 'VectorHit($group, $page, $score)';
}

/// One int8 vector per page window, in groups (for example, one group per
/// book) that are each replaced or removed whole, like `DiskCollection`.
///
/// A group is added in numbered batches with [putBatch] and merged with
/// [finishGroup], or written at once with [replaceGroup]. Every vector is
/// stored as int8 values with one float scale, and the whole collection is
/// held in memory: about 4 MB per 10,000 vectors of 384 values.
///
/// [VectorCollection.open] keeps the collection in a directory: one
/// immutable file per batch and a `manifest.json` that names the live files
/// and records the [VectorSpec]. Writes follow `DiskCollection`'s rules:
/// each takes the exclusive lock on `write.lock`, extends the latest state
/// on disk, and replaces the manifest by renaming a temporary file, so a
/// crash leaves the last committed state readable. Other collections'
/// writes appear after [refresh]. Writes and [refresh] block on file I/O
/// and throw `FileSystemException` when the file system fails; [search]
/// reads only memory.
///
/// A damaged or missing vector file does not throw: its batch is dropped
/// and [needsRebuild] turns true. A directory written with another spec or
/// file format opens empty, with [needsRebuild] true until
/// [finishRebuild].
abstract base class VectorCollection {
  /// Only this library's implementations extend this class.
  @internal
  VectorCollection.internal(this.spec) {
    if (spec.dims <= 0 || spec.dims % 4 != 0) {
      throw ArgumentError.value(spec, 'spec', 'dims must be a multiple of 4');
    }
    if (spec.quantization != 1) {
      throw ArgumentError.value(spec, 'spec', 'quantization must be 1');
    }
  }

  /// A collection held only in memory. Works on every platform. It never
  /// loses vectors, so its [needsRebuild] is always false.
  factory VectorCollection.memory({required VectorSpec spec}) =
      _MemoryVectorCollection;

  /// Opens the collection in [directory], creating it when missing, and
  /// reads every vector file. Native only: throws [UnsupportedError] on the
  /// web.
  static VectorCollection open(String directory, {required VectorSpec spec}) =>
      openVectorCollection(directory, spec);

  /// What produced the vectors.
  final VectorSpec spec;

  /// Whether the collection lacks vectors it was given, for one of two
  /// reasons:
  ///
  /// - The stored files had another [VectorSpec] or format, or the manifest
  ///   was unreadable, so the collection opened empty. Only the caller knows
  ///   which groups it must write again, so this stays true, across writes
  ///   and reopens, until the caller calls [finishRebuild].
  /// - A file turned out damaged or missing. A dropped file costs its group
  ///   that batch, or all its vectors when the group was complete. This
  ///   clears by itself once each such group is replaced, removed, or given
  ///   its dropped batches again; until then [finishGroup] leaves the group
  ///   incomplete.
  ///
  /// Always false for [VectorCollection.memory].
  bool get needsRebuild;

  /// Every group, by id. Unmodifiable.
  Map<String, VectorGroup> get groups;

  /// Changes whenever the vectors this collection searches change: on each
  /// write, on a [refresh] that finds new commits, and when a file is
  /// dropped as damaged.
  int get generation;

  /// Rereads the stored state to see writes made by other collections,
  /// reading only files it has not read before. Does nothing in memory.
  void refresh();

  /// Adds batch number [batch] of [group]'s vectors, replacing any batch
  /// committed under the same number. [vectors] may be empty. The vectors
  /// are searchable at once.
  ///
  /// Throws [StateError] when the group is complete, and [ArgumentError]
  /// when a vector has the wrong length or a value that is not finite, when
  /// a page and window repeat, or when a page is already in another batch.
  void putBatch(String group, int batch, List<PageVector> vectors);

  /// Merges [group]'s batches into one and marks it complete. Does nothing
  /// when it is already complete or lacks a batch dropped as damaged.
  ///
  /// Throws [StateError] when the collection has no such group.
  void finishGroup(String group);

  /// Records that every group has been written again after the collection
  /// opened empty (see [needsRebuild]). Call it once the indexer has
  /// replaced or finished every group it holds; it clears [needsRebuild]
  /// unless a damaged file still costs a group vectors. Does nothing when
  /// no such rebuild is pending.
  void finishRebuild();

  /// Replaces everything in [group] with [vectors], marked complete.
  ///
  /// Throws [ArgumentError] like [putBatch].
  void replaceGroup(String group, List<PageVector> vectors);

  /// Removes [group] and its vectors. Does nothing when it is absent.
  void removeGroup(String group);

  /// The [limit] pages closest to [query], best first: by score, then
  /// group, then page. A page's score is that of its best window.
  ///
  /// [groups], when given, keeps only pages in those groups. Throws
  /// [ArgumentError] when [query] does not have [VectorSpec.dims] values.
  List<VectorHit> search(
    Float32List query, {
    Set<String>? groups,
    int limit = 50,
  });
}

/// The vectors of one batch, in the batch file format: a 16-byte header
/// (magic, format version, dims, row count, little endian), then one
/// `12 + dims` byte row per vector: page (u32), scale (f32), window (u8),
/// 3 zero bytes, and dims int8 values. Rows are sorted by page, then
/// window.
@internal
final class VectorBlock {
  VectorBlock._(this.bytes, this.dims)
    : count = (bytes.length - headerBytes) ~/ (12 + dims),
      _data = ByteData.sublistView(bytes),
      _codes = Int8List.sublistView(bytes);

  /// Quantizes [vectors]. Throws [ArgumentError] for a vector of the wrong
  /// length or with a value that is not finite, a repeated page and window,
  /// or a window over 255.
  factory VectorBlock.encode(List<PageVector> vectors, int dims) {
    final sorted = [...vectors]
      ..sort((a, b) {
        final byPage = a.page.compareTo(b.page);
        return byPage != 0 ? byPage : a.window.compareTo(b.window);
      });
    final row = 12 + dims;
    final bytes = Uint8List(headerBytes + sorted.length * row);
    final data = ByteData.sublistView(bytes);
    _header(data, dims, sorted.length);
    for (final (i, v) in sorted.indexed) {
      RangeError.checkValueInInterval(v.page, 0, 0xffffffff, 'page');
      RangeError.checkValueInInterval(v.window, 0, 255, 'window');
      if (v.vector.length != dims) {
        throw ArgumentError.value(v.vector.length, 'vector', 'needs $dims');
      }
      if (i > 0 &&
          sorted[i - 1].page == v.page &&
          sorted[i - 1].window == v.window) {
        throw ArgumentError.value(
          v.page,
          'vectors',
          'page and window appear twice',
        );
      }
      var max = 0.0;
      for (final x in v.vector) {
        if (!x.isFinite) {
          throw ArgumentError.value(x, 'vector', 'is not finite');
        }
        max = math.max(max, x.abs());
      }
      final scale = max / 127;
      final o = headerBytes + i * row;
      data
        ..setUint32(o, v.page, Endian.little)
        ..setFloat32(o + 4, scale, Endian.little)
        ..setUint8(o + 8, v.window);
      for (var d = 0; d < dims; d++) {
        final q = scale == 0 ? 0 : (v.vector[d] / scale).round();
        data.setInt8(o + 12 + d, q.clamp(-127, 127));
      }
    }
    return VectorBlock._(bytes, dims);
  }

  /// [blocks] as one block, rows sorted by page, then window. The blocks
  /// must not share a page.
  factory VectorBlock.merge(List<VectorBlock> blocks, int dims) {
    final row = 12 + dims;
    final rows = <(int, int, Uint8List)>[
      for (final b in blocks)
        for (var i = 0; i < b.count; i++)
          (
            b.pageAt(i),
            b.bytes[headerBytes + i * row + 8],
            Uint8List.sublistView(
              b.bytes,
              headerBytes + i * row,
              headerBytes + (i + 1) * row,
            ),
          ),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    final bytes = Uint8List(headerBytes + rows.length * row);
    _header(ByteData.sublistView(bytes), dims, rows.length);
    for (final (i, (_, _, r)) in rows.indexed) {
      bytes.setAll(headerBytes + i * row, r);
    }
    return VectorBlock._(bytes, dims);
  }

  /// `SLVB`, little endian.
  static const magic = 0x42564c53;

  /// The batch file format. A file of another version is damaged.
  static const formatVersion = 1;

  static const headerBytes = 16;

  final Uint8List bytes;
  final int dims;
  final int count;
  final ByteData _data;
  final Int8List _codes;

  int get _row => 12 + dims;

  int pageAt(int i) => _data.getUint32(headerBytes + i * _row, Endian.little);

  /// The distinct page numbers.
  Iterable<int> get pages sync* {
    for (var i = 0; i < count; i++) {
      final page = pageAt(i);
      if (i == 0 || page != pageAt(i - 1)) yield page;
    }
  }

  static void _header(ByteData data, int dims, int count) => data
    ..setUint32(0, magic, Endian.little)
    ..setUint32(4, formatVersion, Endian.little)
    ..setUint32(8, dims, Endian.little)
    ..setUint32(12, count, Endian.little);

  /// The block stored in [bytes], or null when they are not a valid batch
  /// file with [dims] values per vector.
  static VectorBlock? decode(Uint8List bytes, int dims) {
    if (bytes.length < headerBytes) return null;
    final data = ByteData.sublistView(bytes);
    final count = data.getUint32(12, Endian.little);
    if (data.getUint32(0, Endian.little) != magic ||
        data.getUint32(4, Endian.little) != formatVersion ||
        data.getUint32(8, Endian.little) != dims ||
        bytes.length != headerBytes + count * (12 + dims)) {
      return null;
    }
    final block = VectorBlock._(bytes, dims);
    for (var i = 0; i < count; i++) {
      final o = headerBytes + i * block._row;
      final scale = data.getFloat32(o + 4, Endian.little);
      if (!scale.isFinite || scale < 0) return null;
      if (i > 0) {
        final page = block.pageAt(i);
        final previous = block.pageAt(i - 1);
        if (page < previous ||
            (page == previous &&
                data.getUint8(o + 8) <= data.getUint8(o + 8 - block._row))) {
          return null;
        }
      }
    }
    return block;
  }

  /// Calls [offer] with each page's best score against [query].
  void scan(Float32List query, void Function(double score, int page) offer) {
    final row = _row;
    final codes = _codes;
    final data = _data;
    final n = dims;
    var page = -1;
    var best = double.negativeInfinity;
    for (var i = 0; i < count; i++) {
      final o = headerBytes + i * row;
      final p = data.getUint32(o, Endian.little);
      if (p != page) {
        if (page >= 0) offer(best, page);
        page = p;
        best = double.negativeInfinity;
      }
      final c = o + 12;
      var s0 = 0.0;
      var s1 = 0.0;
      var s2 = 0.0;
      var s3 = 0.0;
      for (var d = 0; d < n; d += 4) {
        s0 += query[d] * codes[c + d];
        s1 += query[d + 1] * codes[c + d + 1];
        s2 += query[d + 2] * codes[c + d + 2];
        s3 += query[d + 3] * codes[c + d + 3];
      }
      final score = (s0 + s1 + s2 + s3) * data.getFloat32(o + 4, Endian.little);
      if (score > best) best = score;
    }
    if (page >= 0) offer(best, page);
  }
}

// The best [limit] hits seen, best first.
final class _Top {
  _Top(this.limit);

  final int limit;
  final hits = <VectorHit>[];

  void offer(double score, String group, int page) {
    if (hits.length == limit && _compare(score, group, page, hits.last) >= 0) {
      return;
    }
    var at = hits.length;
    while (at > 0 && _compare(score, group, page, hits[at - 1]) < 0) {
      at--;
    }
    if (hits.length == limit) hits.removeLast();
    hits.insert(at, VectorHit.internal(group, page, score));
  }

  static int _compare(double score, String group, int page, VectorHit h) {
    if (score != h.score) return score > h.score ? -1 : 1;
    final byGroup = group.compareTo(h.group);
    return byGroup != 0 ? byGroup : page.compareTo(h.page);
  }
}

/// One group's committed batches.
@internal
final class VectorGroupState {
  VectorGroupState({
    required this.complete,
    required this.blocks,
    this.lost = const {},
  });

  final bool complete;

  /// Batch number to block. A complete group has batch 0 only.
  final SplayTreeMap<int, VectorBlock> blocks;

  /// Batches dropped as damaged and not put again.
  final Set<int> lost;

  VectorGroup get summary => VectorGroup.internal(
    complete: complete,
    batches: complete ? const [] : List.unmodifiable(blocks.keys),
    pages: blocks.values.fold(0, (n, b) => n + b.pages.length),
  );
}

/// The rules every implementation shares: what a write turns the groups
/// into, and how a search reads them.
@internal
abstract final class VectorRules {
  /// [groups] with batch [batch] of [group] set to [block].
  static Map<String, VectorGroupState> putBatch(
    Map<String, VectorGroupState> groups,
    String group,
    int batch,
    VectorBlock block,
  ) {
    RangeError.checkNotNegative(batch, 'batch');
    final current = groups[group];
    if (current != null && current.complete) {
      throw StateError('Group $group is complete; remove or replace it first');
    }
    final taken = {
      for (final MapEntry(key: b, value: other)
          in current?.blocks.entries ?? const <MapEntry<int, VectorBlock>>[])
        if (b != batch) ...other.pages,
    };
    for (final page in block.pages) {
      if (taken.contains(page)) {
        throw ArgumentError.value(
          page,
          'vectors',
          'page is already in another batch of the group',
        );
      }
    }
    return {
      ...groups,
      group: VectorGroupState(
        complete: false,
        blocks: SplayTreeMap.of({...?current?.blocks, batch: block}),
        lost: {...?current?.lost}..remove(batch),
      ),
    };
  }

  /// [groups] with [group] merged into one complete block, or null when
  /// nothing changes.
  static Map<String, VectorGroupState>? finishGroup(
    Map<String, VectorGroupState> groups,
    String group,
    int dims,
  ) {
    final current = groups[group] ?? (throw StateError('No group $group'));
    if (current.complete || current.lost.isNotEmpty) return null;
    final blocks = current.blocks.values.toList();
    return {
      ...groups,
      group: VectorGroupState(
        complete: true,
        blocks: SplayTreeMap.of({
          0: blocks.length == 1
              ? blocks.single
              : VectorBlock.merge(blocks, dims),
        }),
      ),
    };
  }

  /// [groups] with [group] holding only [block], complete.
  static Map<String, VectorGroupState> replaceGroup(
    Map<String, VectorGroupState> groups,
    String group,
    VectorBlock block,
  ) => {
    ...groups,
    group: VectorGroupState(
      complete: true,
      blocks: SplayTreeMap.of({0: block}),
    ),
  };

  /// Searches [groups]; see [VectorCollection.search].
  static List<VectorHit> search(
    Map<String, VectorGroupState> groups,
    int dims,
    Float32List query, {
    required Set<String>? only,
    required int limit,
  }) {
    RangeError.checkNotNegative(limit, 'limit');
    if (query.length != dims) {
      throw ArgumentError.value(query.length, 'query', 'needs $dims values');
    }
    final top = _Top(limit);
    if (limit == 0) return const [];
    for (final MapEntry(key: id, value: group) in groups.entries) {
      if (only != null && !only.contains(id)) continue;
      for (final block in group.blocks.values) {
        block.scan(query, (score, page) => top.offer(score, id, page));
      }
    }
    return List.unmodifiable(top.hits);
  }
}

final class _MemoryVectorCollection extends VectorCollection {
  _MemoryVectorCollection({required VectorSpec spec}) : super.internal(spec);

  var _groups = <String, VectorGroupState>{};
  var _generation = 0;

  void _set(Map<String, VectorGroupState> groups) {
    _groups = groups;
    _generation++;
  }

  @override
  bool get needsRebuild => false;

  @override
  Map<String, VectorGroup> get groups => Map.unmodifiable({
    for (final MapEntry(:key, :value) in _groups.entries) key: value.summary,
  });

  @override
  int get generation => _generation;

  @override
  void refresh() {}

  @override
  void putBatch(String group, int batch, List<PageVector> vectors) => _set(
    VectorRules.putBatch(
      _groups,
      group,
      batch,
      VectorBlock.encode(vectors, spec.dims),
    ),
  );

  @override
  void finishGroup(String group) {
    if (VectorRules.finishGroup(_groups, group, spec.dims) case final g?) {
      _set(g);
    }
  }

  @override
  void finishRebuild() {}

  @override
  void replaceGroup(String group, List<PageVector> vectors) => _set(
    VectorRules.replaceGroup(
      _groups,
      group,
      VectorBlock.encode(vectors, spec.dims),
    ),
  );

  @override
  void removeGroup(String group) {
    if (!_groups.containsKey(group)) return;
    _set({..._groups}..remove(group));
  }

  @override
  List<VectorHit> search(
    Float32List query, {
    Set<String>? groups,
    int limit = 50,
  }) => VectorRules.search(
    _groups,
    spec.dims,
    query,
    only: groups,
    limit: limit,
  );
}
