import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:searchlight/src/disk/disk_collection_io.dart';
import 'package:searchlight/src/disk/file_in_use.dart';
import 'package:searchlight/src/disk/file_lock.dart';
import 'package:searchlight/src/vectors/vector_collection.dart';

/// Opens a collection that writes through [files].
VectorCollection openVectorCollection(
  String directory,
  VectorSpec spec, {
  DiskFiles files = realDiskFiles,
}) => _VectorCollectionIo(directory, spec, files)..refresh();

final class _VectorCollectionIo extends VectorCollection {
  _VectorCollectionIo(this.directory, VectorSpec spec, this._files)
    : super.internal(spec);

  final String directory;
  final DiskFiles _files;

  _Manifest _manifest = _Manifest.empty;
  var _groups = <String, VectorGroupState>{};
  var _needsRebuild = false;
  // Set while a reset (another spec or an unreadable manifest) waits for
  // finishRebuild; stored in the manifest so it survives a reopen.
  var _rebuild = false;
  var _generation = 0;
  var _state = '';
  var _writing = false;
  int? _next;

  // Every file read so far, by name. Names are never reused.
  final _blocks = <String, VectorBlock>{};
  final _nameOf = Expando<String>();

  // Files found damaged or missing that the manifest on disk may still
  // name. The collection reads as if they were dropped, and the next write
  // drops them on disk.
  final _damaged = <String>{};

  String get _manifestPath => '$directory/manifest.json';
  String get _vectorDir => '$directory/vectors';

  @override
  bool get needsRebuild => _needsRebuild;

  @override
  Map<String, VectorGroup> get groups => Map.unmodifiable({
    for (final MapEntry(:key, :value) in _groups.entries) key: value.summary,
  });

  @override
  int get generation => _generation;

  @override
  void refresh() {
    Directory(_vectorDir).createSync(recursive: true);
    // A writer deletes the files its new manifest drops, so a file missing
    // under an older manifest is reread under the newer one. One still
    // missing after many rereads is lost.
    for (var attempt = 1; ; attempt++) {
      final file = File(_manifestPath);
      final manifest = file.existsSync()
          ? _Manifest.parse(retryWhileInUse(file.readAsStringSync), spec)
          : _Manifest.empty;
      if (manifest == null) {
        _damaged.clear();
        return _apply(_Manifest.empty, unreadable: true);
      }
      final missing = <String>{};
      for (final name in manifest.files) {
        if (_blocks.containsKey(name) || _damaged.contains(name)) continue;
        final Uint8List bytes;
        try {
          bytes = retryWhileInUse(File('$_vectorDir/$name').readAsBytesSync);
        } on PathNotFoundException {
          missing.add(name);
          continue;
        }
        final block = VectorBlock.decode(bytes, spec.dims);
        if (block == null) {
          _damaged.add(name);
        } else {
          _blocks[name] = block;
          _nameOf[block] = name;
        }
      }
      if (missing.isNotEmpty && attempt < 10) continue;
      _damaged
        ..addAll(missing)
        ..retainWhere(manifest.files.contains);
      _apply(manifest, unreadable: false);
      break;
    }
    if (_damaged.isNotEmpty && !_writing) {
      try {
        _write((groups) => null);
      } on FileSystemException {
        // A directory that cannot be written: read without the dropped
        // files, and let a later write record the loss.
      }
    }
  }

  void _apply(_Manifest manifest, {required bool unreadable}) {
    _manifest = manifest;
    _rebuild = unreadable || manifest.rebuild;
    _blocks.removeWhere((name, _) => !manifest.files.contains(name));
    _groups = {
      for (final MapEntry(key: id, value: group) in manifest.groups.entries)
        id: _withoutDamaged(group),
    };
    _needsRebuild = _rebuild || _groups.values.any((g) => g.lost.isNotEmpty);
    final damaged = (_damaged.toList()..sort()).join(' ');
    final state = '${manifest.generation} $unreadable $damaged';
    if (state != _state) {
      _state = state;
      _generation++;
    }
  }

  VectorGroupState _withoutDamaged(_Group group) {
    final dropped = {
      for (final MapEntry(key: batch, value: name) in group.files.entries)
        if (_damaged.contains(name)) batch,
    };
    return VectorGroupState(
      complete: group.complete && dropped.isEmpty,
      blocks: SplayTreeMap.of({
        for (final MapEntry(key: batch, value: name) in group.files.entries)
          if (!dropped.contains(batch)) batch: _blocks[name]!,
      }),
      lost: {...group.lost, ...dropped},
    );
  }

  @override
  void putBatch(String group, int batch, List<PageVector> vectors) {
    final block = VectorBlock.encode(vectors, spec.dims);
    _write((groups) => VectorRules.putBatch(groups, group, batch, block));
  }

  @override
  void finishGroup(String group) =>
      _write((groups) => VectorRules.finishGroup(groups, group, spec.dims));

  @override
  void replaceGroup(String group, List<PageVector> vectors) {
    final block = VectorBlock.encode(vectors, spec.dims);
    _write((groups) => VectorRules.replaceGroup(groups, group, block));
  }

  @override
  void finishRebuild() => _write((groups) {
    if (!_rebuild) return null;
    _rebuild = false;
    return groups;
  });

  @override
  void removeGroup(String group) => _write(
    (groups) => groups.containsKey(group) ? ({...groups}..remove(group)) : null,
  );

  // Runs [change] under the write lock on the latest state on disk, and
  // commits its result, or only pending drops when it returns null.
  void _write(
    Map<String, VectorGroupState>? Function(Map<String, VectorGroupState>)
    change,
  ) => withFileLock('$directory/write.lock', () {
    _writing = true;
    try {
      refresh();
      _next = null;
      final Map<String, VectorGroupState>? changed;
      try {
        changed = change(_groups);
      } on Object {
        if (_damaged.isNotEmpty) _tryCommit(_groups);
        rethrow;
      }
      if (changed != null || _damaged.isNotEmpty) _commit(changed ?? _groups);
    } finally {
      _writing = false;
    }
  });

  void _tryCommit(Map<String, VectorGroupState> groups) {
    try {
      _commit(groups);
    } on FileSystemException {
      // The write's own error is the one to report.
    }
  }

  void _commit(Map<String, VectorGroupState> groups) {
    final files = <String, _Group>{};
    for (final MapEntry(key: id, value: group) in groups.entries) {
      final names = SplayTreeMap<int, String>();
      for (final MapEntry(key: batch, value: block) in group.blocks.entries) {
        names[batch] = _nameOf[block] ?? _store(block);
      }
      files[id] = _Group(group.complete, names, group.lost);
    }
    final manifest = _Manifest(
      _next ?? _manifest.next,
      _manifest.generation + 1,
      files,
      rebuild: _rebuild,
    );
    _files
      ..write('$_manifestPath.tmp', [
        utf8.encode(jsonEncode(manifest.toJson(spec))),
      ])
      ..rename('$_manifestPath.tmp', _manifestPath);
    _damaged.clear();
    _apply(manifest, unreadable: false);
    _sweep();
  }

  String _store(VectorBlock block) {
    final next = _next ??= math.max(_manifest.next, _largestFileNumber() + 1);
    _next = next + 1;
    final name = '$next.vec';
    final path = '$_vectorDir/$name';
    _files
      ..write('$path.tmp', [block.bytes])
      ..rename('$path.tmp', path);
    _blocks[name] = block;
    _nameOf[block] = name;
    return name;
  }

  int _largestFileNumber() {
    var largest = -1;
    for (final entity in Directory(_vectorDir).listSync()) {
      final n = int.tryParse(entity.uri.pathSegments.last.split('.').first);
      if (n != null && n > largest) largest = n;
    }
    return largest;
  }

  // Deletes files the manifest no longer names, including leftovers of a
  // write that crashed before its manifest was replaced.
  void _sweep() {
    for (final entity in Directory(_vectorDir).listSync()) {
      if (_manifest.files.contains(entity.uri.pathSegments.last)) continue;
      try {
        _files.delete(entity.path);
      } on FileSystemException {
        // Windows refuses to delete a file a reader has open; a later write
        // retries.
      }
    }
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

final class _Group {
  _Group(this.complete, this.files, this.lost);

  final bool complete;

  // Batch number to file name. A complete group has batch 0 only.
  final SplayTreeMap<int, String> files;

  // Batches dropped as damaged and not put again.
  final Set<int> lost;
}

final class _Manifest {
  _Manifest(this.next, this.generation, this.groups, {this.rebuild = false})
    : files = {
        for (final group in groups.values) ...group.files.values,
      };

  static final empty = _Manifest(0, 0, const {});

  /// The manifest format.
  static const format = 1;

  // The next file number.
  final int next;

  // Counts commits.
  final int generation;
  final Map<String, _Group> groups;

  // Whether a reset is waiting for finishRebuild.
  final bool rebuild;

  // Every live file name.
  final Set<String> files;

  Map<String, Object?> toJson(VectorSpec spec) => {
    'format': format,
    'spec': spec.toJson(),
    'next': next,
    'generation': generation,
    if (rebuild) 'rebuild': true,
    'groups': {
      for (final MapEntry(key: id, value: group) in groups.entries)
        id: {
          'complete': group.complete,
          'files': {
            for (final MapEntry(key: batch, value: name) in group.files.entries)
              '$batch': name,
          },
          if (group.lost.isNotEmpty) 'lost': group.lost.toList()..sort(),
        },
    },
  };

  /// The manifest in [source], or null when it has another format or spec
  /// or holds a value a writer would not write.
  static _Manifest? parse(String source, VectorSpec spec) {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      return null;
    }
    if (json
        case {
          'format': format,
          'spec': final Object? stored,
          'next': final int next,
          'generation': final int generation,
          'groups': final Map<String, Object?> groups,
        }
        when VectorSpec.fromJson(stored) == spec &&
            next >= 0 &&
            generation >= 0) {
      final parsed = <String, _Group>{};
      for (final MapEntry(key: id, value: group) in groups.entries) {
        if (group case {
          'complete': final bool complete,
          'files': final Map<String, Object?> files,
        }) {
          final byBatch = SplayTreeMap<int, String>();
          for (final MapEntry(key: batch, value: name) in files.entries) {
            final n = int.tryParse(batch);
            if (n == null || n < 0) return null;
            if (name is! String || !_fileName.hasMatch(name)) return null;
            byBatch[n] = name;
          }
          final lost = switch ((group as Map<String, Object?>)['lost']) {
            null => const <int>{},
            final List<Object?> batches
                when batches.every((b) => b is int && b >= 0) =>
              batches.cast<int>().toSet(),
            _ => null,
          };
          if (lost == null) return null;
          parsed[id] = _Group(complete, byBatch, lost);
        } else {
          return null;
        }
      }
      final rebuild = (json as Map<String, Object?>)['rebuild'];
      if (rebuild is! bool?) return null;
      return _Manifest(next, generation, parsed, rebuild: rebuild ?? false);
    }
    return null;
  }

  static final _fileName = RegExp(r'^\d+\.vec$');
}
