// Copyright 2024 Kingdom Seed. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

/// A zero-cost type-safe wrapper for document identifiers.
extension type const DocId(
  /// The internal document id the wrapper holds.
  int id,
) implements int {
  /// Wraps the internal document id [id].
  this;
}
