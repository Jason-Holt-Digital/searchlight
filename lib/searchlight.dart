/// A pure Dart full-text search engine.
///
/// Four entry points share one query parser, [Query], and one text
/// analyzer, [Tokenizer], so a query matches the same words everywhere:
///
/// * [Query.parse] with [Query.matches] and [Query.ranges] matches plain
///   strings without an index.
/// * [Searchlight] searches structured records in memory, with filters,
///   facets, sorting, grouping, pinning and snapshots.
/// * [DiskCollection] searches page text stored in crash-safe segment files.
///   It needs `dart:io` and `dart:ffi`, so it is native only.
/// * [SearchIndex] searches several stores at once, filtered by group and
///   kind.
/// * [VectorCollection] stores one int8 vector per page for meaning-based
///   search, in memory everywhere or on disk natively.
///
/// Match ranges on hits are UTF-16 offsets with an exclusive end.
///
/// ```dart
/// final db = Searchlight.create(
///   tokenizer: Tokenizer(stemming: true, useDefaultStopWords: true),
///   schema: Schema({'title': const TypedField(SchemaType.string)}),
/// )..insert({'id': 'a', 'title': 'Ember Lance'});
/// final result = db.search(query: Query.parse('embe'));
/// print(result.hits.single.matches['title']); // [(end: 5, start: 0)]
/// ```
library;

import 'package:searchlight/src/core/database.dart' show Searchlight;
import 'package:searchlight/src/disk/disk_collection.dart' show DiskCollection;
import 'package:searchlight/src/search/query.dart' show Query;
import 'package:searchlight/src/search_index.dart' show SearchIndex;
import 'package:searchlight/src/text/tokenizer.dart' show Tokenizer;
import 'package:searchlight/src/vectors/vector_collection.dart'
    show VectorCollection;

export 'src/core/database.dart' show Searchlight;
export 'src/core/doc_id.dart';
export 'src/core/document.dart';
export 'src/core/exceptions.dart';
export 'src/core/schema.dart';
export 'src/core/search_algorithm.dart';
export 'src/core/types.dart';
export 'src/disk/disk_collection.dart'
    show
        DiskCollection,
        DiskCursor,
        DiskGroup,
        DiskHit,
        DiskPage,
        DiskSearchResult;
export 'src/extensions/components.dart';
export 'src/extensions/hook_types.dart';
export 'src/extensions/plugin.dart';
export 'src/indexing/index_manager.dart' show IndexManager;
export 'src/indexing/sort_index.dart' show SortIndex;
export 'src/persistence/format.dart'
    show PersistenceFormat, currentFormatVersion;
export 'src/persistence/storage.dart';
export 'src/pinning/pinning_store.dart';
export 'src/search/filters.dart';
export 'src/search/query.dart';
export 'src/search_index.dart'
    show
        HybridMerge,
        Retriever,
        SearchIndex,
        SearchIndexCursor,
        SearchIndexHit,
        SearchIndexResult;
export 'src/storage/documents_store.dart';
export 'src/text/stop_words.dart';
export 'src/text/tokenizer.dart';
export 'src/trees/bkd_tree.dart' show DistanceUnit;
export 'src/vectors/vector_collection.dart'
    show PageVector, VectorCollection, VectorGroup, VectorHit, VectorSpec;
