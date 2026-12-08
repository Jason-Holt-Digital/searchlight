// Copyright 2024 Kingdom Seed. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:searchlight/src/text/tokenizer.dart';

/// Maximum number of position buckets in the PT15 algorithm.
///
/// Matches Orama's `MAX_POSITION` constant from `plugin-pt15/algorithm.ts`.
const maxPosition = 15;

/// A single position bucket mapping token prefixes to lists of document IDs.
///
/// Matches Orama's `PositionStorage` type: `Record<string, number[]>`.
typedef PositionStorage = Map<String, List<int>>;

/// An array of 15 [PositionStorage] buckets.
///
/// Matches Orama's `PositionsStorage` type from `plugin-pt15/algorithm.ts`.
typedef PositionsStorage = List<PositionStorage>;

/// Creates an empty [PositionsStorage] with 15 empty buckets.
PositionsStorage createPositionsStorage() {
  return List.generate(maxPosition, (_) => <String, List<int>>{});
}

/// Calculates which position bucket a token at index [n] occupies within a
/// document of [totalLength] tokens.
///
/// For short documents (< 15 tokens), returns [n] directly.
/// For longer documents, scales to fit within 0..14 range.
///
/// Matches Orama's `get_position` from `plugin-pt15/algorithm.ts:157-163`.
int getPosition(int n, int totalLength) {
  if (totalLength < maxPosition) {
    return n;
  }
  return (n * maxPosition) ~/ totalLength;
}

/// Inserts a string value into positional storage, storing all prefixes of
/// each token in the appropriate position bucket.
///
/// Matches Orama's `insertString` from `plugin-pt15/algorithm.ts:132-155`.
void insertString({
  required String value,
  required PositionsStorage positionsStorage,
  required String prop,
  required int internalId,
  required String? language,
  required Tokenizer tokenizer,
}) {
  final tokens = tokenizer.tokenize(value, property: prop);
  final tokensLength = tokens.length;

  for (var i = 0; i < tokensLength; i++) {
    final token = tokens[i];
    final position = maxPosition - getPosition(i, tokensLength) - 1;
    final positionStorage = positionsStorage[position];

    final tokenLength = token.length;
    for (var j = tokenLength; j > 0; j--) {
      final tokenPart = token.substring(0, j);
      (positionStorage[tokenPart] ??= []).add(internalId);
    }
  }
}

/// Searches positional storage for [tokens] and returns a map of
/// document IDs to positional scores.
///
/// Score accumulation: for each token found in bucket `i`, the score
/// contribution is `i * boostPerProp`. Bucket 14 (first token position)
/// yields the highest score; bucket 0 (last token position) yields 0.
///
/// Matches Orama's `searchString` from `plugin-pt15/algorithm.ts:165-199`.
Map<int, double> searchString({
  required List<String> tokens,
  required PositionsStorage positionsStorage,
  required double boostPerProp,
  Set<int>? whereFiltersIDs,
}) {
  final ret = <int, double>{};

  for (final token in tokens) {
    for (var i = 0; i < maxPosition; i++) {
      final positionStorage = positionsStorage[i];
      final docIds = positionStorage[token];
      if (docIds != null) {
        for (final id in docIds) {
          if (whereFiltersIDs != null && !whereFiltersIDs.contains(id)) {
            continue;
          }
          ret[id] = (ret[id] ?? 0) + i * boostPerProp;
        }
      }
    }
  }

  return ret;
}

/// Removes a document from positional storage by splicing its ID out of
/// every prefix entry in the appropriate position buckets.
///
/// Matches Orama's `removeString` from `plugin-pt15/algorithm.ts:201-229`.
void removeString({
  required String value,
  required PositionsStorage positionsStorage,
  required String prop,
  required int internalId,
  required Tokenizer tokenizer,
  required String? language,
}) {
  final tokens = tokenizer.tokenize(value, property: prop);
  final tokensLength = tokens.length;

  for (var i = 0; i < tokensLength; i++) {
    final token = tokens[i];
    final position = maxPosition - getPosition(i, tokensLength) - 1;
    final positionStorage = positionsStorage[position];

    final tokenLength = token.length;
    for (var j = tokenLength; j > 0; j--) {
      final tokenPart = token.substring(0, j);
      final docIds = positionStorage[tokenPart];
      if (docIds != null) {
        final index = docIds.indexOf(internalId);
        if (index != -1) {
          docIds.removeAt(index);
        }
      }
    }
  }
}
