// Copyright 2024 Kingdom Seed. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:typed_data';

import 'package:searchlight/src/persistence/file_bytes.dart'
    if (dart.library.js_interop) 'package:searchlight/src/persistence/file_bytes_web.dart';

/// Abstract interface for persisting serialized Searchlight data.
///
/// Implementations handle the actual I/O — file system, in-memory buffer,
/// network, etc.
abstract class SearchlightStorage {
  /// Creates a storage. Subclasses call this; implementations that use
  /// `implements` do not need it.
  const SearchlightStorage();

  /// Saves [data] to the backing store.
  Future<void> save(Uint8List data);

  /// Loads data from the backing store.
  ///
  /// Returns `null` if no data has been saved yet.
  Future<Uint8List?> load();
}

/// A [SearchlightStorage] backed by a single file on disk.
///
/// Native only: on the web, [save] and [load] throw [UnsupportedError].
final class FileStorage implements SearchlightStorage {
  /// Creates a [FileStorage] that reads/writes to the file at [path].
  FileStorage({required this.path});

  /// The file system path to the storage file.
  final String path;

  @override
  Future<void> save(Uint8List data) => writeFileBytes(path, data);

  @override
  Future<Uint8List?> load() => readFileBytes(path);
}
