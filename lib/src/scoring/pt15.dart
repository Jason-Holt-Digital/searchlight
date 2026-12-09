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

/// Scores each of [docs] by the bucket of every one of [terms] it holds
/// as a whole word: a word in bucket `i` adds `i * boostPerProp`.
/// Bucket 14 (first word) scores highest; bucket 0 (last word) scores 0.
///
/// A bucket stores every prefix of its words, so `fire` is also stored for
/// `fireball`. [longer] returns the indexed terms longer than a term that
/// begin with it. A document holds the term itself in a bucket when it is
/// stored there under the term more often than under the one-letter-longer
/// prefixes of those terms.
///
/// Orama's `searchString` (`plugin-pt15/algorithm.ts:165-199`) scores the
/// query's words as prefixes instead, which also counts longer words.
Map<int, double> searchTerms({
  required Iterable<String> terms,
  required Iterable<String> Function(String term) longer,
  required PositionsStorage positionsStorage,
  required double boostPerProp,
  required Set<int> docs,
}) {
  final ret = <int, double>{};
  for (final term in terms) {
    final next = {
      for (final word in longer(term)) word.substring(0, term.length + 1),
    };
    for (var i = 0; i < maxPosition; i++) {
      final bucket = positionsStorage[i];
      final held = <int, int>{};
      for (final id in bucket[term] ?? const <int>[]) {
        if (docs.contains(id)) held[id] = (held[id] ?? 0) + 1;
      }
      if (held.isEmpty) continue;
      for (final prefix in next) {
        for (final id in bucket[prefix] ?? const <int>[]) {
          if (held[id] case final count?) held[id] = count - 1;
        }
      }
      held.forEach((id, count) {
        if (count > 0) ret[id] = (ret[id] ?? 0) + count * i * boostPerProp;
      });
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
