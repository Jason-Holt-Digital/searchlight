// Copyright 2024 Kingdom Seed. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// The current serialization format version.
///
/// Increment this when the serialized structure or the indexed terms change
/// in a backwards-incompatible way. `Searchlight.fromJson` throws
/// `SerializationException` for any other version.
///
/// Version 2: the analyzer splits apostrophes, indexes hyphenated words as
/// parts plus the joined word, and folds diacritics before stemming. Version
/// 1 snapshots hold terms from the old analyzer and must be rebuilt from the
/// source records.
///
/// Version 3: the index stores the word positions of every string field,
/// which `Query` matching needs. Version 2 snapshots have none and must be
/// rebuilt.
const int currentFormatVersion = 3;

/// The encoding format used for `Searchlight.persist` and
/// `Searchlight.restore`.
///
/// H4 fix: allows callers to choose between compact binary (CBOR) and
/// human-readable JSON for persistence.
enum PersistenceFormat {
  /// JSON encoding. Useful for debugging, interoperability, and human
  /// readability. Produces larger output than [cbor].
  json,

  /// CBOR (Concise Binary Object Representation) encoding. The default.
  /// Produces compact binary output.
  cbor,
}
