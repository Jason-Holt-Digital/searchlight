/// Generic document payload shape used by the extension API.
typedef SearchlightRecord = Map<String, Object?>;

/// Unstructured search parameter payload passed through lifecycle hooks.
typedef SearchlightSearchParams = Map<String, Object?>;

/// Callback signature for create-time lifecycle hooks.
typedef SearchlightAfterCreateHook = void Function(Object db);

/// Callback signature for single-document lifecycle hooks.
typedef SearchlightSingleHook = void Function(
  Object db,
  String id,
  SearchlightRecord? doc,
);

/// Callback signature for batch lifecycle hooks that receive documents.
typedef SearchlightMultipleDocsHook = void Function(
  Object db,
  List<SearchlightRecord> docs,
);

/// Callback signature for batch lifecycle hooks that receive document IDs.
typedef SearchlightMultipleIdsHook = void Function(
  Object db,
  List<String> ids,
);

/// Callback signature for the pre-search hook.
typedef SearchlightBeforeSearchHook = void Function(
  Object db,
  SearchlightSearchParams params,
  String language,
);

/// Callback signature for the post-search hook.
typedef SearchlightAfterSearchHook = void Function(
  Object db,
  SearchlightSearchParams params,
  String language,
  Object results,
);
