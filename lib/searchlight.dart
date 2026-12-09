/// A full-text search engine for Dart.
library;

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
        ContextTier,
        Retriever,
        SearchContext,
        SearchIndex,
        SearchIndexCursor,
        SearchIndexHit,
        SearchIndexResult;
export 'src/storage/documents_store.dart';
export 'src/text/stop_words.dart';
export 'src/text/tokenizer.dart';
export 'src/trees/bkd_tree.dart' show DistanceUnit;
