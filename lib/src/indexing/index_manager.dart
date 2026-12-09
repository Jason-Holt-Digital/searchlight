// Copyright 2024 Kingdom Seed. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:typed_data';

import 'package:searchlight/src/core/exceptions.dart';
import 'package:searchlight/src/core/schema.dart';
import 'package:searchlight/src/core/search_algorithm.dart';
import 'package:searchlight/src/core/types.dart';
import 'package:searchlight/src/scoring/bm25.dart';
import 'package:searchlight/src/scoring/pt15.dart' as pt15;
import 'package:searchlight/src/scoring/qps.dart';
import 'package:searchlight/src/search/query.dart';
import 'package:searchlight/src/text/tokenizer.dart';
import 'package:searchlight/src/trees/avl_tree.dart';
import 'package:searchlight/src/trees/bkd_tree.dart';
import 'package:searchlight/src/trees/bool_node.dart';
import 'package:searchlight/src/trees/flat_tree.dart';
import 'package:searchlight/src/trees/radix_tree.dart';

/// A scored search result: (internalDocId, score).
///
/// Matches Orama's `TokenScore` type.
typedef TokenScore = (int docId, double score);

/// The type of tree backing an index for a field.
///
/// Matches Orama's `TreeType` from `index.ts`.
enum TreeType {
  /// Radix tree for string fields (full-text search).
  radix,

  /// AVL tree for number fields (range queries).
  avl,

  /// Bool node for boolean fields.
  bool,

  /// Flat tree for enum fields (equality/set queries).
  flat,

  /// BKD tree for geopoint fields (radius/polygon queries).
  bkd,

  /// Position buckets for PT15 string fields.
  position,
}

/// A tagged tree wrapper storing the tree type, node, and whether it is
/// an array field.
///
/// Matches Orama's `TTree` from `index.ts`.
final class IndexTree {
  /// Creates an [IndexTree].
  const IndexTree({
    required this.type,
    required this.node,
    required this.isArray,
  });

  /// The type of tree.
  final TreeType type;

  /// The underlying tree node.
  final Object node;

  /// Whether the field is an array type.
  final bool isArray;
}

/// Frequency map: property -> docId -> { token: tf }.
///
/// Matches Orama's `FrequencyMap` from `index.ts`.
typedef FrequencyMap = Map<String, Map<int, Map<String, double>>>;

/// Word positions of one string field: for each term, the documents that
/// hold it and the term's word positions in each, ascending.
final class FieldPositions {
  final Map<String, Map<int, Int32List>> _terms = {};

  // The terms in order, for prefix lookups. Rebuilt on the next lookup
  // after a term is added or removed.
  List<String>? _sorted;

  /// The documents that hold [term], with its positions in each.
  Map<int, Int32List>? operator [](String term) => _terms[term];

  /// Every term with its documents.
  Iterable<MapEntry<String, Map<int, Int32List>>> get entries => _terms.entries;

  /// Records that [term] sits at [positions] in document [doc].
  void add(String term, int doc, Int32List positions) {
    final docs = _terms[term];
    if (docs != null) {
      docs[doc] = positions;
      return;
    }
    _terms[term] = {doc: positions};
    _sorted = null;
  }

  /// Forgets [term] in document [doc].
  void remove(String term, int doc) {
    final docs = _terms[term];
    if (docs == null || docs.remove(doc) == null || docs.isNotEmpty) return;
    _terms.remove(term);
    _sorted = null;
  }

  /// The terms that begin with [prefix], in order, with their documents.
  List<MapEntry<String, Map<int, Int32List>>> withPrefix(String prefix) {
    final sorted = _sorted ??= (_terms.keys.toList()..sort());
    var low = 0;
    var high = sorted.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (sorted[mid].compareTo(prefix) < 0) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return [
      for (var i = low; i < sorted.length && sorted[i].startsWith(prefix); i++)
        MapEntry(sorted[i], _terms[sorted[i]]!),
    ];
  }
}

/// One analyzed word of a string field; see [fieldWords].
typedef FieldWord = ({int element, Token token, int position});

/// The analyzed words of string field [prop] in [value], a string or a list
/// of strings, with each word's element index and its position across the
/// whole field. Stop words are kept, flagged by [Token.stopWord].
///
/// Positions keep counting from one list element to the next, with one
/// unused position between them, so a phrase cannot span two elements.
List<FieldWord> fieldWords(Tokenizer tokenizer, String prop, Object value) {
  final elements = value is List ? value : [value];
  final words = <FieldWord>[];
  var offset = 0;
  for (final (element, text) in elements.indexed) {
    if (text is! String) continue;
    final List<Token> tokens;
    if (tokenizer.tokenizeSkipProperties.contains(prop)) {
      final term = tokenizer.normalizeToken(prop, text);
      tokens = term.isEmpty ? const [] : [Token(term, 0, text.length, 0)];
    } else {
      tokens = tokenizer.analyze(text, property: prop, keepStopWords: true);
    }
    for (final token in tokens) {
      words.add(
        (element: element, token: token, position: offset + token.position),
      );
    }
    if (tokens.isNotEmpty) offset += tokens.last.position + 2;
  }
  return words;
}

/// The search index managing per-field tree indexes and BM25 scoring data.
///
/// Matches Orama's `Index` interface from `index.ts`.
final class IndexManager {
  IndexManager._({
    required this.algorithm,
    required this.indexes,
    required this.searchableProperties,
    required this.searchablePropertiesWithTypes,
    required this.frequencies,
    required this.tokenOccurrences,
    required this.avgFieldLength,
    required this.fieldLengths,
    required this.qpsStats,
    required this.positions,
  });

  /// Creates a [IndexManager] from a [Schema], mapping each field to the
  /// appropriate tree type.
  ///
  /// Matches Orama's `create` function from `index.ts:138-212`.
  factory IndexManager.create({
    required Schema schema,
    SearchAlgorithm algorithm = SearchAlgorithm.bm25,
  }) {
    final indexes = <String, IndexTree>{};
    final searchableProperties = <String>[];
    final searchablePropertiesWithTypes = <String, SchemaType>{};
    final frequencies = <String, Map<int, Map<String, double>>>{};
    final tokenOccurrences = <String, Map<String, int>>{};
    final avgFieldLength = <String, double>{};
    final fieldLengths = <String, Map<int, int>>{};
    final qpsStats = <String, QPSStats>{};

    _buildIndexes(
      schema.fields,
      '',
      indexes,
      searchableProperties,
      searchablePropertiesWithTypes,
      frequencies,
      tokenOccurrences,
      avgFieldLength,
      fieldLengths,
      algorithm: algorithm,
      qpsStats: qpsStats,
    );

    return IndexManager._(
      algorithm: algorithm,
      indexes: indexes,
      searchableProperties: searchableProperties,
      searchablePropertiesWithTypes: searchablePropertiesWithTypes,
      frequencies: frequencies,
      tokenOccurrences: tokenOccurrences,
      avgFieldLength: avgFieldLength,
      fieldLengths: fieldLengths,
      qpsStats: qpsStats,
      positions: _emptyPositions(searchablePropertiesWithTypes),
    );
  }

  /// Restores a [IndexManager] from serialized component state.
  factory IndexManager.fromJson(
    Map<String, Object?> json, {
    required SearchAlgorithm algorithm,
  }) {
    final rawIndexes = json['indexes'];
    if (rawIndexes is! Map) {
      throw const SerializationException(
        'Missing or invalid "index.indexes" in JSON',
      );
    }

    final rawSearchableProperties = json['searchableProperties'];
    if (rawSearchableProperties is! List) {
      throw const SerializationException(
        'Missing or invalid "index.searchableProperties" in JSON',
      );
    }

    final rawSearchablePropertiesWithTypes =
        json['searchablePropertiesWithTypes'];
    if (rawSearchablePropertiesWithTypes is! Map) {
      throw const SerializationException(
        'Missing or invalid "index.searchablePropertiesWithTypes" in JSON',
      );
    }

    final indexes = <String, IndexTree>{};
    for (final entry in rawIndexes.entries) {
      final prop = entry.key as String;
      final rawTree = entry.value;
      if (rawTree is! Map) {
        throw SerializationException('Invalid serialized index for "$prop"');
      }

      final treeJson = Map<String, Object?>.from(
        rawTree.cast<Object?, Object?>(),
      );
      final rawType = treeJson['type'];
      if (rawType is! String) {
        throw SerializationException(
          'Missing or invalid tree type for "$prop"',
        );
      }

      final treeType = _treeTypeFromJsonName(rawType);
      final rawNode = treeJson['node'];
      final isArray = treeJson['isArray'] as bool? ?? false;

      indexes[prop] = IndexTree(
        type: treeType,
        node: _deserializeTreeNode(treeType, rawNode, prop),
        isArray: isArray,
      );
    }

    final searchablePropertiesWithTypes = {
      for (final entry in rawSearchablePropertiesWithTypes.entries)
        entry.key as String: _schemaTypeFromJsonName(
          entry.value as String,
          property: entry.key as String,
        ),
    };
    return IndexManager._(
      algorithm: algorithm,
      indexes: indexes,
      searchableProperties: rawSearchableProperties.cast<String>(),
      searchablePropertiesWithTypes: searchablePropertiesWithTypes,
      frequencies: _deserializeFrequencyMap(json['frequencies']),
      tokenOccurrences: _deserializeTokenOccurrences(json['tokenOccurrences']),
      avgFieldLength: _deserializeAvgFieldLength(json['avgFieldLength']),
      fieldLengths: _deserializeFieldLengths(json['fieldLengths']),
      qpsStats: _deserializeQpsStats(json['qpsStats']),
      positions: {
        ..._emptyPositions(searchablePropertiesWithTypes),
        ..._deserializePositions(json['positions']),
      },
    );
  }

  static Map<String, FieldPositions> _emptyPositions(
    Map<String, SchemaType> types,
  ) =>
      {
        for (final MapEntry(key: prop, value: type) in types.entries)
          if (type == SchemaType.string || type == SchemaType.stringArray)
            prop: FieldPositions(),
      };

  /// The scoring algorithm used for string field indexing and search.
  final SearchAlgorithm algorithm;

  /// Per-field tree indexes.
  final Map<String, IndexTree> indexes;

  /// All indexed field paths.
  final List<String> searchableProperties;

  /// Field path -> SchemaType mapping.
  final Map<String, SchemaType> searchablePropertiesWithTypes;

  /// prop -> docId -> { token: tf }.
  final FrequencyMap frequencies;

  /// prop -> token -> document count.
  final Map<String, Map<String, int>> tokenOccurrences;

  /// prop -> average token count across all documents.
  final Map<String, double> avgFieldLength;

  /// prop -> docId -> token count.
  final Map<String, Map<int, int>> fieldLengths;

  /// Per-property QPS statistics (only populated when algorithm is QPS).
  final Map<String, QPSStats> qpsStats;

  /// Word positions of every string and string array field, whatever the
  /// [algorithm], for [Query] matching and match ranges.
  final Map<String, FieldPositions> positions;

  /// The number of documents currently indexed.
  int _docsCount = 0;

  /// The number of documents currently indexed.
  int get docsCount => _docsCount;

  /// Restores the indexed document count after loading a serialized snapshot.
  // ignore: use_setters_to_change_properties
  void restoreDocsCount(int count) {
    _docsCount = count;
  }

  /// Serializes the search index to a JSON-compatible map.
  Map<String, Object?> toJson() {
    return {
      'indexes': {
        for (final entry in indexes.entries)
          entry.key: {
            'type': _treeTypeToJsonName(entry.value.type),
            'node': _serializeTreeNode(entry.value),
            'isArray': entry.value.isArray,
          },
      },
      'searchableProperties': List<String>.from(searchableProperties),
      'searchablePropertiesWithTypes': {
        for (final entry in searchablePropertiesWithTypes.entries)
          entry.key: entry.value.name,
      },
      'frequencies': {
        for (final propEntry in frequencies.entries)
          propEntry.key: {
            for (final docEntry in propEntry.value.entries)
              docEntry.key.toString(): {
                for (final tokenEntry in docEntry.value.entries)
                  tokenEntry.key: tokenEntry.value,
              },
          },
      },
      'tokenOccurrences': {
        for (final propEntry in tokenOccurrences.entries)
          propEntry.key: Map<String, int>.from(propEntry.value),
      },
      'avgFieldLength': {
        for (final entry in avgFieldLength.entries) entry.key: entry.value,
      },
      'fieldLengths': {
        for (final propEntry in fieldLengths.entries)
          propEntry.key: {
            for (final docEntry in propEntry.value.entries)
              docEntry.key.toString(): docEntry.value,
          },
      },
      if (qpsStats.isNotEmpty)
        'qpsStats': {
          for (final entry in qpsStats.entries) entry.key: entry.value.toJson(),
        },
      'positions': {
        for (final MapEntry(key: prop, value: terms) in positions.entries)
          prop: {
            for (final MapEntry(key: term, value: docs) in terms.entries)
              term: {
                for (final MapEntry(key: doc, value: at) in docs.entries)
                  doc.toString(): List<int>.of(at),
              },
          },
      },
    };
  }

  /// Returns the [TreeType] for the given field [path].
  TreeType treeTypeAt(String path) => indexes[path]!.type;

  /// Inserts a document into all applicable indexes.
  ///
  /// [docId] is the internal numeric document ID.
  /// [data] is a flat map of field values (may contain nested maps).
  /// [tokenizer] is used for string field tokenization.
  ///
  /// Matches Orama's `insert` function from `index.ts:260-297`.
  void insertDocument({
    required int docId,
    required Map<String, Object?> data,
    required Tokenizer tokenizer,
    Map<String, Object?>? resolvedProperties,
    String? language,
  }) {
    _docsCount++;

    for (final prop in searchableProperties) {
      final value = resolvedProperties != null
          ? resolvedProperties[prop]
          : resolveValue(data, prop);
      if (value == null) continue;

      final indexTree = indexes[prop];
      if (indexTree == null) continue;
      final words = positions.containsKey(prop)
          ? fieldWords(tokenizer, prop, value)
          : const <FieldWord>[];
      _insertPositions(prop, docId, words);
      if (algorithm == SearchAlgorithm.bm25 &&
          indexTree.type == TreeType.radix) {
        _insertBm25(prop, docId, words, indexTree, tokenizer);
        continue;
      }

      final isArray = indexTree.isArray;
      final isQpsStringArray = algorithm == SearchAlgorithm.qps &&
          isArray &&
          indexTree.type == TreeType.radix &&
          value is List;

      if (isQpsStringArray) {
        _insertQpsStringArray(
          prop,
          docId,
          value.cast<Object>(),
          indexTree,
          tokenizer,
          language,
        );
        continue;
      }

      if (isArray && value is List) {
        for (final element in value) {
          _insertScalar(
            prop,
            docId,
            element as Object,
            indexTree,
            tokenizer,
            language,
          );
        }
      } else {
        _insertScalar(prop, docId, value, indexTree, tokenizer, language);
      }
    }
  }

  void _insertPositions(String prop, int docId, List<FieldWord> words) {
    final terms = positions[prop];
    if (terms == null) return;
    final byTerm = <String, List<int>>{};
    for (final word in words) {
      (byTerm[word.token.term] ??= []).add(word.position);
    }
    byTerm
        .forEach((term, at) => terms.add(term, docId, Int32List.fromList(at)));
  }

  void _removePositions(
    String prop,
    int docId,
    Object value,
    Tokenizer tokenizer,
  ) {
    final terms = positions[prop];
    if (terms == null) return;
    for (final word in fieldWords(tokenizer, prop, value)) {
      terms.remove(word.token.term, docId);
    }
  }

  // BM25 indexes the terms [Tokenizer.tokenize] gives for each element:
  // stop words dropped, and repeats within an element too unless the
  // tokenizer allows duplicates. They come from the words already analyzed
  // for positions, so each string is analyzed once.
  void _insertBm25(
    String prop,
    int docId,
    List<FieldWord> words,
    IndexTree indexTree,
    Tokenizer tokenizer,
  ) {
    final node = indexTree.node as RadixTree;
    final tokens = <String>[];
    var element = -1;
    var seen = <String>{};
    for (final word in words) {
      if (word.token.stopWord) continue;
      if (word.element != element) {
        element = word.element;
        seen = {};
      }
      if (seen.add(word.token.term) || tokenizer.allowDuplicates) {
        tokens.add(word.token.term);
      }
    }
    _insertDocumentScoreParameters(prop, docId, tokens);
    final counts = <String, int>{};
    for (final token in tokens) {
      node.insert(token, docId);
      counts.update(token, (n) => n + 1, ifAbsent: () => 1);
    }
    counts.forEach((token, count) {
      frequencies[prop]![docId]![token] = count / tokens.length;
      tokenOccurrences[prop]![token] =
          (tokenOccurrences[prop]![token] ?? 0) + 1;
    });
  }

  void _insertQpsStringArray(
    String prop,
    int docId,
    List<Object> values,
    IndexTree indexTree,
    Tokenizer tokenizer,
    String? language,
  ) {
    final node = indexTree.node as RadixTree;
    final stats = qpsStats[prop]!;
    stats.tokenQuantums[docId] = {};

    for (final value in values) {
      qpsInsertString(
        value: value as String,
        radixTree: node,
        stats: stats,
        prop: prop,
        internalId: docId,
        tokenizer: tokenizer,
        language: language,
      );
    }
  }

  void _insertScalar(
    String prop,
    int docId,
    Object value,
    IndexTree indexTree,
    Tokenizer tokenizer,
    String? language,
  ) {
    switch (indexTree.type) {
      case TreeType.bool:
        (indexTree.node as BoolNode<int>).insert(docId, flag: value as bool);
      case TreeType.avl:
        (indexTree.node as AVLTree<num, int>).insert(value as num, docId);
      case TreeType.radix:
        switch (algorithm) {
          case SearchAlgorithm.bm25:
            // insertDocument indexes BM25 strings with _insertBm25.
            break;
          case SearchAlgorithm.qps:
            final node = indexTree.node as RadixTree;
            final stats = qpsStats[prop]!;
            stats.tokenQuantums[docId] = {};
            qpsInsertString(
              value: value as String,
              radixTree: node,
              stats: stats,
              prop: prop,
              internalId: docId,
              tokenizer: tokenizer,
              language: language,
            );
          case SearchAlgorithm.pt15:
            // PT15 uses position tree type, not radix — should not reach here
            break;
        }
      case TreeType.flat:
        (indexTree.node as FlatTree).insert(value, docId);
      case TreeType.bkd:
        final node = indexTree.node as BKDTree;
        final point = value as GeoPoint;
        node.insert(point, [docId]);
      case TreeType.position:
        final storage = indexTree.node as pt15.PositionsStorage;
        pt15.insertString(
          value: value as String,
          positionsStorage: storage,
          prop: prop,
          internalId: docId,
          language: language,
          tokenizer: tokenizer,
        );
    }
  }

  /// Updates avgFieldLength, fieldLengths, and initializes frequencies for a
  /// document.
  ///
  /// Matches Orama's `insertDocumentScoreParameters` from `index.ts:79-91`.
  void _insertDocumentScoreParameters(
    String prop,
    int docId,
    List<String> tokens,
  ) {
    final currentAvg = avgFieldLength[prop];
    final safeAvg = currentAvg == null || currentAvg.isNaN ? 0.0 : currentAvg;
    avgFieldLength[prop] =
        (safeAvg * (_docsCount - 1) + tokens.length) / _docsCount;
    fieldLengths[prop]![docId] = tokens.length;
    frequencies[prop]![docId] = {};
  }

  /// Removes a document from all applicable indexes.
  ///
  /// Matches Orama's `remove` function from `index.ts:359-406`.
  void removeDocument({
    required int docId,
    required Map<String, Object?> data,
    required Tokenizer tokenizer,
    Map<String, Object?>? resolvedProperties,
    String? language,
  }) {
    for (final prop in searchableProperties) {
      final value = resolvedProperties != null
          ? resolvedProperties[prop]
          : resolveValue(data, prop);
      if (value == null) continue;

      final indexTree = indexes[prop];
      if (indexTree == null) continue;
      _removePositions(prop, docId, value, tokenizer);

      final isBm25StringArray = algorithm == SearchAlgorithm.bm25 &&
          indexTree.isArray &&
          indexTree.type == TreeType.radix &&
          value is List;

      if (isBm25StringArray) {
        _removeBm25StringArray(
          prop,
          docId,
          value.cast<Object>(),
          indexTree,
          tokenizer,
        );
        continue;
      }

      if (indexTree.isArray && value is List) {
        for (final element in value) {
          _removeScalar(
            prop,
            docId,
            element as Object,
            indexTree,
            tokenizer,
            language,
          );
        }
      } else {
        _removeScalar(prop, docId, value, indexTree, tokenizer, language);
      }
    }

    _docsCount--;
  }

  void _removeBm25StringArray(
    String prop,
    int docId,
    List<Object> values,
    IndexTree indexTree,
    Tokenizer tokenizer,
  ) {
    final node = indexTree.node as RadixTree;
    final allTokens = <String>[];

    for (final value in values) {
      final tokens = tokenizer.tokenize(
        value as String,
        property: prop,
      );
      allTokens.addAll(tokens);
    }

    _removeDocumentScoreParameters(prop, docId);
    for (final token in allTokens.toSet()) {
      _removeTokenScoreParameters(prop, token);
    }
    for (final token in allTokens) {
      node.removeDocumentByWord(token, docId);
    }
  }

  void _removeScalar(
    String prop,
    int docId,
    Object value,
    IndexTree indexTree,
    Tokenizer tokenizer,
    String? language,
  ) {
    switch (indexTree.type) {
      case TreeType.bool:
        (indexTree.node as BoolNode<int>).delete(docId, flag: value as bool);
      case TreeType.avl:
        (indexTree.node as AVLTree<num, int>)
            .removeDocument(value as num, docId);
      case TreeType.radix:
        switch (algorithm) {
          case SearchAlgorithm.bm25:
            final node = indexTree.node as RadixTree;
            final tokens = tokenizer.tokenize(
              value as String,
              property: prop,
            );
            _removeDocumentScoreParameters(prop, docId);
            for (final token in tokens.toSet()) {
              _removeTokenScoreParameters(prop, token);
            }
            for (final token in tokens) {
              node.removeDocumentByWord(token, docId);
            }
          case SearchAlgorithm.qps:
            final node = indexTree.node as RadixTree;
            final stats = qpsStats[prop]!;
            qpsRemoveString(
              value: value as String,
              radixTree: node,
              stats: stats,
              prop: prop,
              internalId: docId,
              tokenizer: tokenizer,
              language: language,
            );
          case SearchAlgorithm.pt15:
            // PT15 uses position tree type, not radix — should not reach here
            break;
        }
      case TreeType.flat:
        (indexTree.node as FlatTree).removeDocument(docId, value);
      case TreeType.bkd:
        final node = indexTree.node as BKDTree;
        final point = value as GeoPoint;
        node.removeDocByID(point, docId);
      case TreeType.position:
        final storage = indexTree.node as pt15.PositionsStorage;
        pt15.removeString(
          value: value as String,
          positionsStorage: storage,
          prop: prop,
          internalId: docId,
          tokenizer: tokenizer,
          language: language,
        );
    }
  }

  /// Recalculates avgFieldLength, clears fieldLengths and frequencies for doc.
  ///
  /// Matches Orama's `removeDocumentScoreParameters` from `index.ts:121-132`.
  void _removeDocumentScoreParameters(String prop, int docId) {
    if (_docsCount > 1) {
      avgFieldLength[prop] = (avgFieldLength[prop]! * _docsCount -
              (fieldLengths[prop]![docId] ?? 0)) /
          (_docsCount - 1);
    } else {
      // Dart's closest equivalent to Orama's `undefined` is an absent key.
      // Leaving a stored NaN here poisons subsequent inserts because NaN
      // does not trigger the `?? 0`-style fallback used for fresh averages.
      avgFieldLength.remove(prop);
    }
    fieldLengths[prop]!.remove(docId);
    frequencies[prop]!.remove(docId);
  }

  /// Decrements tokenOccurrences for a token.
  ///
  /// Matches Orama's `removeTokenScoreParameters` from `index.ts:134-136`.
  void _removeTokenScoreParameters(String prop, String token) {
    final count = tokenOccurrences[prop]![token];
    if (count != null) {
      tokenOccurrences[prop]![token] = count - 1;
    }
  }

  /// The documents that match [query] in at least one of
  /// [propertiesToSearch], with their scores, best first.
  ///
  /// A document matches in a field when that field satisfies every clause
  /// of [query]; see [Query.parse]. Only the fields it matches in add to its
  /// score, each multiplied by its [boost]. [whereFiltersIDs] limits the
  /// documents considered. An empty query matches nothing.
  List<TokenScore> search({
    required Query query,
    required List<String> propertiesToSearch,
    BM25Params relevance = const BM25Params(),
    Map<String, double> boost = const {},
    Set<int>? whereFiltersIDs,
  }) {
    final scores = <int, double>{};
    // For QPS and PT15, which score whole terms after matching.
    final matchedDocs = <String, Set<int>>{};
    final matchedTerms = <String, Set<String>>{};
    for (final prop in propertiesToSearch) {
      final tree = indexes[prop];
      if (tree == null) continue;
      if (tree.type != TreeType.radix && tree.type != TreeType.position) {
        throw QueryException(
          "Property '$prop' is not a searchable string field "
          '(type: ${tree.type})',
        );
      }
      final boostPerProperty = boost[prop] ?? 1.0;
      if (boostPerProperty <= 0) {
        throw QueryException(
          'Invalid boost value: $boostPerProperty. '
          'Boost must be greater than 0.',
        );
      }
      final field = _resolve(query, prop);
      if (field == null) continue;
      for (final doc in field.candidates()) {
        if (whereFiltersIDs != null && !whereFiltersIDs.contains(doc)) {
          continue;
        }
        if (!field.matches(doc)) continue;
        final terms = field.termsIn(doc);
        if (algorithm == SearchAlgorithm.bm25) {
          var score = 0.0;
          for (final term in terms) {
            score += _bm25(prop, term, doc, relevance);
          }
          scores[doc] = (scores[doc] ?? 0) + score * boostPerProperty;
        } else {
          scores[doc] ??= 0;
          (matchedDocs[prop] ??= {}).add(doc);
          (matchedTerms[prop] ??= {}).addAll(terms);
        }
      }
    }
    final queryTerms = [
      for (final clause in query.clauses)
        for (final token in clause.tokens) token.term,
    ];
    switch (algorithm) {
      case SearchAlgorithm.bm25:
        break;
      case SearchAlgorithm.qps:
        final resultMap = <int, (double, int)>{};
        matchedDocs.forEach((prop, docs) {
          qpsSearchString(
            tokens: matchedTerms[prop]!.toList(),
            exactTerms: [
              ...queryTerms,
              if (query.tokenizer.tokenizeSkipProperties.contains(prop))
                query.tokenizer.normalizeToken(prop, query.unquotedInput),
            ],
            radixNode: indexes[prop]!.node as RadixTree,
            stats: qpsStats[prop]!,
            boostPerProp: boost[prop] ?? 1.0,
            resultMap: resultMap,
            whereFiltersIDs: docs,
          );
        });
        resultMap.forEach((doc, score) => scores[doc] = score.$1);
      case SearchAlgorithm.pt15:
        matchedDocs.forEach((prop, docs) {
          pt15
              .searchTerms(
                terms: matchedTerms[prop]!,
                longer: (term) => [
                  for (final entry in positions[prop]!.withPrefix(term))
                    if (entry.key != term) entry.key,
                ],
                positionsStorage: indexes[prop]!.node as pt15.PositionsStorage,
                boostPerProp: boost[prop] ?? 1.0,
                docs: docs,
              )
              .forEach((doc, score) => scores[doc] = scores[doc]! + score);
        });
    }
    final byDoc = scores.entries.map<TokenScore>((e) => (e.key, e.value));
    return byDoc.toList()
      ..sort((a, b) {
        final byScore = b.$2.compareTo(a.$2);
        return byScore != 0 ? byScore : a.$1.compareTo(b.$1);
      });
  }

  /// The words of document [docId] that [query] matched, by field, as
  /// (position, term) pairs; see [fieldWords] for positions. Fields of
  /// [propertiesToSearch] that do not satisfy the whole query are left out.
  Map<String, Set<(int, String)>> matchedWords(
    Query query,
    int docId,
    List<String> propertiesToSearch,
  ) {
    final matched = <String, Set<(int, String)>>{};
    for (final prop in propertiesToSearch) {
      final field = _resolve(query, prop);
      final words = <(int, String)>{};
      if (field != null && field.matches(docId, words)) matched[prop] = words;
    }
    return matched;
  }

  _FieldQuery? _resolve(Query query, String prop) {
    if (query.isEmpty ||
        !query.tokenizer.tokenizeSkipProperties.contains(prop)) {
      return _FieldQuery.resolve(query, positions[prop]);
    }
    return _FieldQuery.whole(
      query.tokenizer.normalizeToken(prop, query.unquotedInput),
      positions[prop],
      prefix: query.clauses.last.prefix,
    );
  }

  double _bm25(String prop, String term, int doc, BM25Params relevance) {
    final tf = frequencies[prop]?[doc]?[term] ?? 0;
    // Stop words match through positions but are not counted for BM25.
    if (tf == 0) return 0;
    return bm25(
      tf: tf,
      matchingCount: tokenOccurrences[prop]?[term] ?? 0,
      docsCount: _docsCount,
      fieldLength: fieldLengths[prop]?[doc] ?? 0,
      averageFieldLength: avgFieldLength[prop] ?? 0,
      params: relevance,
    );
  }

  /// Resolves a dot-separated path in a nested map.
  static Object? resolveValue(Map<String, Object?> data, String path) {
    final segments = path.split('.');
    Object? current = data;
    for (final segment in segments) {
      if (current is Map<String, Object?>) {
        current = current[segment];
      } else {
        return null;
      }
    }
    return current;
  }

  static void _buildIndexes(
    Map<String, SchemaField> fields,
    String prefix,
    Map<String, IndexTree> indexes,
    List<String> searchableProperties,
    Map<String, SchemaType> searchablePropertiesWithTypes,
    FrequencyMap frequencies,
    Map<String, Map<String, int>> tokenOccurrences,
    Map<String, double> avgFieldLength,
    Map<String, Map<int, int>> fieldLengths, {
    SearchAlgorithm algorithm = SearchAlgorithm.bm25,
    Map<String, QPSStats>? qpsStats,
  }) {
    for (final entry in fields.entries) {
      final path = prefix.isEmpty ? entry.key : '$prefix.${entry.key}';

      switch (entry.value) {
        case NestedField(:final children):
          _buildIndexes(
            children,
            path,
            indexes,
            searchableProperties,
            searchablePropertiesWithTypes,
            frequencies,
            tokenOccurrences,
            avgFieldLength,
            fieldLengths,
            algorithm: algorithm,
            qpsStats: qpsStats,
          );
        case TypedField(:final type):
          final isArray = switch (type) {
            SchemaType.stringArray ||
            SchemaType.numberArray ||
            SchemaType.booleanArray ||
            SchemaType.enumArray =>
              true,
            _ => false,
          };

          switch (type) {
            case SchemaType.string || SchemaType.stringArray:
              switch (algorithm) {
                case SearchAlgorithm.bm25:
                  indexes[path] = IndexTree(
                    type: TreeType.radix,
                    node: RadixTree(),
                    isArray: isArray,
                  );
                  avgFieldLength[path] = 0;
                  frequencies[path] = {};
                  tokenOccurrences[path] = {};
                  fieldLengths[path] = {};
                case SearchAlgorithm.qps:
                  indexes[path] = IndexTree(
                    type: TreeType.radix,
                    node: RadixTree(),
                    isArray: isArray,
                  );
                  qpsStats![path] = QPSStats();
                case SearchAlgorithm.pt15:
                  indexes[path] = IndexTree(
                    type: TreeType.position,
                    node: pt15.createPositionsStorage(),
                    isArray: isArray,
                  );
              }
            case SchemaType.number || SchemaType.numberArray:
              // Orama: new AVLTree<number, InternalDocumentID>(0, [])
              indexes[path] = IndexTree(
                type: TreeType.avl,
                node: AVLTree<num, int>(key: 0, values: []),
                isArray: isArray,
              );
            case SchemaType.boolean || SchemaType.booleanArray:
              indexes[path] = IndexTree(
                type: TreeType.bool,
                node: BoolNode<int>(),
                isArray: isArray,
              );
            case SchemaType.enumType || SchemaType.enumArray:
              indexes[path] = IndexTree(
                type: TreeType.flat,
                node: FlatTree(),
                isArray: isArray,
              );
            case SchemaType.geopoint:
              indexes[path] = IndexTree(
                type: TreeType.bkd,
                node: BKDTree(),
                isArray: false,
              );
          }

          searchableProperties.add(path);
          searchablePropertiesWithTypes[path] = type;
      }
    }
  }

  static Object _serializeTreeNode(IndexTree tree) {
    return switch (tree.type) {
      TreeType.radix => (tree.node as RadixTree).toJson(),
      TreeType.avl => (tree.node as AVLTree<num, int>).toJson(),
      TreeType.bool => (tree.node as BoolNode<int>).toJson(),
      TreeType.flat => (tree.node as FlatTree).toJson(),
      TreeType.bkd => (tree.node as BKDTree).toJson(),
      TreeType.position => _serializePositionsStorage(
          tree.node as pt15.PositionsStorage,
        ),
    };
  }

  static Object _deserializeTreeNode(
    TreeType type,
    Object? rawNode,
    String property,
  ) {
    return switch (type) {
      TreeType.radix => RadixTree.fromJson(
          _asObjectMap(rawNode, 'Invalid Radix tree for "$property"'),
        ),
      TreeType.avl => AVLTree<num, int>.fromJson(
          _asDynamicMap(rawNode, 'Invalid AVL tree for "$property"'),
          keyFromJson: (value) => value as num,
          valueFromJson: (value) => value as int,
        ),
      TreeType.bool => BoolNode.fromJson<int>(
          _asObjectMap(rawNode, 'Invalid Bool tree for "$property"'),
        ),
      TreeType.flat => FlatTree.fromJson(
          Map<String, Object>.from(
            _asObjectMap(rawNode, 'Invalid Flat tree for "$property"'),
          ),
        ),
      TreeType.bkd => BKDTree.fromJson(
          _asDynamicMap(rawNode, 'Invalid BKD tree for "$property"'),
        ),
      TreeType.position => _deserializePositionsStorage(rawNode, property),
    };
  }

  static List<Object?> _serializePositionsStorage(
    pt15.PositionsStorage storage,
  ) {
    return [
      for (final bucket in storage)
        {
          for (final entry in bucket.entries)
            entry.key: List<int>.from(entry.value),
        },
    ];
  }

  static pt15.PositionsStorage _deserializePositionsStorage(
    Object? raw,
    String property,
  ) {
    if (raw is! List || raw.length != pt15.maxPosition) {
      throw SerializationException(
        'Invalid position storage for "$property"',
      );
    }

    return [
      for (final bucket in raw)
        {
          for (final entry in _asMap(
            bucket,
            'Invalid position bucket for "$property"',
          ).entries)
            _asString(
              entry.key,
              'Invalid position token for "$property"',
            ): _asList(
              entry.value,
              'Invalid position token list for "$property"',
            ).cast<int>(),
        },
    ];
  }

  static FrequencyMap _deserializeFrequencyMap(Object? raw) {
    if (raw == null) return <String, Map<int, Map<String, double>>>{};
    final rawMap = _asMap(raw, 'Invalid "index.frequencies" payload');

    return {
      for (final propEntry in rawMap.entries)
        _asString(
          propEntry.key,
          'Invalid indexed property name in frequencies',
        ): {
          for (final docEntry in _asMap(
            propEntry.value,
            'Invalid frequency map for "${propEntry.key}"',
          ).entries)
            int.parse(
              _asString(
                docEntry.key,
                'Invalid frequency document ID for "${propEntry.key}"',
              ),
            ): {
              for (final tokenEntry in _asMap(
                docEntry.value,
                'Invalid token frequency map for "${propEntry.key}"',
              ).entries)
                _asString(
                  tokenEntry.key,
                  'Invalid token key for "${propEntry.key}"',
                ): _asNum(
                  tokenEntry.value,
                  'Invalid token frequency for "${propEntry.key}"',
                ).toDouble(),
            },
        },
    };
  }

  static Map<String, FieldPositions> _deserializePositions(Object? raw) {
    if (raw == null) {
      throw const SerializationException(
        'Missing "index.positions". Rebuild the index from the source records.',
      );
    }
    final rawMap = _asMap(raw, 'Invalid "index.positions" payload');
    final positions = <String, FieldPositions>{};
    for (final MapEntry(key: prop, value: terms) in rawMap.entries) {
      final field =
          positions[_asString(prop, 'Invalid property in positions')] =
              FieldPositions();
      for (final MapEntry(key: term, value: docs)
          in _asMap(terms, 'Invalid positions for "$prop"').entries) {
        for (final MapEntry(key: doc, value: at)
            in _asMap(docs, 'Invalid postings for "$prop"').entries) {
          field.add(
            _asString(term, 'Invalid term in positions for "$prop"'),
            int.parse(_asString(doc, 'Invalid document in "$prop" positions')),
            Int32List.fromList(
              _asList(at, 'Invalid positions in "$prop"').cast<int>(),
            ),
          );
        }
      }
    }
    return positions;
  }

  static Map<String, Map<String, int>> _deserializeTokenOccurrences(
    Object? raw,
  ) {
    if (raw == null) return <String, Map<String, int>>{};
    final rawMap = _asMap(raw, 'Invalid "index.tokenOccurrences" payload');

    return {
      for (final propEntry in rawMap.entries)
        _asString(
          propEntry.key,
          'Invalid indexed property name in token occurrences',
        ): {
          for (final tokenEntry in _asMap(
            propEntry.value,
            'Invalid token occurrences for "${propEntry.key}"',
          ).entries)
            _asString(
              tokenEntry.key,
              'Invalid token key for "${propEntry.key}"',
            ): _asInt(
              tokenEntry.value,
              'Invalid token occurrence count for "${propEntry.key}"',
            ),
        },
    };
  }

  static Map<String, double> _deserializeAvgFieldLength(Object? raw) {
    if (raw == null) return <String, double>{};
    final rawMap = _asMap(raw, 'Invalid "index.avgFieldLength" payload');

    return {
      for (final entry in rawMap.entries)
        _asString(entry.key, 'Invalid property name in avgFieldLength'): _asNum(
          entry.value,
          'Invalid avgFieldLength value for "${entry.key}"',
        ).toDouble(),
    };
  }

  static Map<String, Map<int, int>> _deserializeFieldLengths(Object? raw) {
    if (raw == null) return <String, Map<int, int>>{};
    final rawMap = _asMap(raw, 'Invalid "index.fieldLengths" payload');

    return {
      for (final propEntry in rawMap.entries)
        _asString(
          propEntry.key,
          'Invalid indexed property name in field lengths',
        ): {
          for (final docEntry in _asMap(
            propEntry.value,
            'Invalid field lengths for "${propEntry.key}"',
          ).entries)
            int.parse(
              _asString(
                docEntry.key,
                'Invalid field length document ID for "${propEntry.key}"',
              ),
            ): _asInt(
              docEntry.value,
              'Invalid field length value for "${propEntry.key}"',
            ),
        },
    };
  }

  static Map<String, QPSStats> _deserializeQpsStats(Object? raw) {
    if (raw == null) return <String, QPSStats>{};
    final rawMap = _asMap(raw, 'Invalid "index.qpsStats" payload');

    return {
      for (final entry in rawMap.entries)
        _asString(entry.key, 'Invalid indexed property name in qpsStats'):
            QPSStats.fromJson(
          _asObjectMap(entry.value, 'Invalid QPS stats for "${entry.key}"'),
        ),
    };
  }

  static TreeType _treeTypeFromJsonName(String name) {
    return switch (name) {
      'Radix' => TreeType.radix,
      'AVL' => TreeType.avl,
      'Bool' => TreeType.bool,
      'Flat' => TreeType.flat,
      'BKD' => TreeType.bkd,
      'Position' => TreeType.position,
      _ => throw SerializationException('Unknown index tree type: $name'),
    };
  }

  static String _treeTypeToJsonName(TreeType type) {
    return switch (type) {
      TreeType.radix => 'Radix',
      TreeType.avl => 'AVL',
      TreeType.bool => 'Bool',
      TreeType.flat => 'Flat',
      TreeType.bkd => 'BKD',
      TreeType.position => 'Position',
    };
  }

  static SchemaType _schemaTypeFromJsonName(
    String name, {
    required String property,
  }) {
    for (final type in SchemaType.values) {
      if (type.name == name) {
        return type;
      }
    }
    throw SerializationException(
      'Unknown schema type "$name" for indexed property "$property"',
    );
  }

  static Map<Object?, Object?> _asMap(Object? raw, String message) {
    if (raw is! Map) {
      throw SerializationException(message);
    }
    return raw.cast<Object?, Object?>();
  }

  static Map<String, Object?> _asObjectMap(Object? raw, String message) {
    return Map<String, Object?>.from(_asMap(raw, message));
  }

  static Map<String, dynamic> _asDynamicMap(Object? raw, String message) {
    return Map<String, dynamic>.from(_asMap(raw, message));
  }

  static List<Object?> _asList(Object? raw, String message) {
    if (raw is! List) {
      throw SerializationException(message);
    }
    return List<Object?>.from(raw);
  }

  static String _asString(Object? raw, String message) {
    if (raw is! String) {
      throw SerializationException(message);
    }
    return raw;
  }

  static int _asInt(Object? raw, String message) {
    if (raw is! int) {
      throw SerializationException(message);
    }
    return raw;
  }

  static num _asNum(Object? raw, String message) {
    if (raw is! num) {
      throw SerializationException(message);
    }
    return raw;
  }
}

// A query word in one field: its distance in words from its clause's first
// word, and the terms it accepts with their postings, read by document.
final class _Word {
  _Word(this.offset, List<MapEntry<String, Map<int, Int32List>>> terms)
      : _term = terms.length == 1 ? terms.single.key : null,
        _postings = terms.length == 1 ? terms.single.value : null,
        _grouped = terms.length == 1 ? null : _group(terms);

  final int offset;

  // A word with one term reads that term's postings directly.
  final String? _term;
  final Map<int, Int32List>? _postings;

  // A word with several terms groups them by document once, so a short
  // prefix costs one pass over its postings instead of one per candidate.
  final Map<int, List<_Posting>>? _grouped;

  static Map<int, List<_Posting>> _group(
    List<MapEntry<String, Map<int, Int32List>>> terms,
  ) {
    final grouped = <int, List<_Posting>>{};
    for (final MapEntry(key: term, value: postings) in terms) {
      postings.forEach((doc, at) => (grouped[doc] ??= []).add((term, at)));
    }
    return grouped;
  }

  Iterable<int> get docs => _postings?.keys ?? _grouped!.keys;

  int get docCount => _postings?.length ?? _grouped!.length;

  bool holds(int doc) =>
      _postings?.containsKey(doc) ?? _grouped!.containsKey(doc);

  // The word's terms in [doc], with their positions there.
  List<_Posting> postingsIn(int doc) {
    if (_postings case final postings?) {
      final at = postings[doc];
      return at == null ? const [] : [(_term!, at)];
    }
    return _grouped![doc] ?? const [];
  }
}

// A term and its word positions in one document.
typedef _Posting = (String term, Int32List at);

// A query resolved against one string field's positions.
final class _FieldQuery {
  _FieldQuery(this._clauses);

  // Null when the query is empty or some word has no term in the field.
  static _FieldQuery? resolve(Query query, FieldPositions? positions) {
    if (positions == null || query.isEmpty) return null;
    final clauses = <List<_Word>>[];
    for (final clause in query.clauses) {
      final first = clause.tokens.first.position;
      final last = clause.tokens.length - 1;
      final words = <_Word>[];
      for (final (i, token) in clause.tokens.indexed) {
        final word = _word(
          positions,
          token.term,
          prefix: clause.prefix && i == last,
          offset: token.position - first,
        );
        if (word == null) return null;
        words.add(word);
      }
      clauses.add(words);
    }
    return _FieldQuery(clauses);
  }

  // A field that holds each value as one term: [term] must equal a value's
  // term, or begin it when [prefix] is set.
  static _FieldQuery? whole(
    String term,
    FieldPositions? positions, {
    required bool prefix,
  }) {
    if (positions == null || term.isEmpty) return null;
    final word = _word(positions, term, prefix: prefix, offset: 0);
    return word == null
        ? null
        : _FieldQuery([
            [word],
          ]);
  }

  static _Word? _word(
    FieldPositions positions,
    String term, {
    required bool prefix,
    required int offset,
  }) {
    final terms = prefix
        ? positions.withPrefix(term)
        : [
            if (positions[term] case final docs?) MapEntry(term, docs),
          ];
    return terms.isEmpty ? null : _Word(offset, terms);
  }

  final List<List<_Word>> _clauses;

  // Documents that hold a term of every word, in no particular order.
  Iterable<int> candidates() {
    final words = [for (final clause in _clauses) ...clause]
      ..sort((a, b) => a.docCount - b.docCount);
    final rest = words.skip(1).toList();
    return words.first.docs.where((doc) => rest.every((w) => w.holds(doc)));
  }

  /// Whether [doc] satisfies every clause, adding each matched
  /// (position, term) to [collect] when given.
  bool matches(int doc, [Set<(int, String)>? collect]) =>
      _clauses.every((clause) => _clause(clause, doc, collect));

  // The terms of every word that [doc] holds.
  Set<String> termsIn(int doc) => {
        for (final clause in _clauses)
          for (final word in clause)
            for (final (term, _) in word.postingsIn(doc)) term,
      };

  static bool _clause(
    List<_Word> words,
    int doc,
    Set<(int, String)>? collect,
  ) {
    var found = false;
    for (final (term, at) in words.first.postingsIn(doc)) {
      for (final start in at) {
        if (!words.skip(1).every((w) => _at(w, doc, start + w.offset))) {
          continue;
        }
        if (collect == null) return true;
        found = true;
        collect.add((start, term));
        for (final w in words.skip(1)) {
          _at(w, doc, start + w.offset, collect);
        }
      }
    }
    return found;
  }

  // Whether a term of [word] sits at [position] in [doc], adding each such
  // (position, term) to [collect] when given.
  static bool _at(
    _Word word,
    int doc,
    int position, [
    Set<(int, String)>? collect,
  ]) {
    var found = false;
    for (final (term, at) in word.postingsIn(doc)) {
      if (!_contains(at, position)) continue;
      if (collect == null) return true;
      found = true;
      collect.add((position, term));
    }
    return found;
  }

  static bool _contains(Int32List sorted, int value) {
    var low = 0;
    var high = sorted.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (sorted[mid] < value) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low < sorted.length && sorted[low] == value;
  }
}
