// This runtime helper is internal-only and not exported as package API.
// ignore_for_file: public_member_api_docs

import 'package:searchlight/src/extensions/hook_types.dart';
import 'package:searchlight/src/extensions/hooks.dart';

/// Runtime hook registry with deterministic ordering.
final class SearchlightHookRuntime {
  SearchlightHookRuntime._({
    required this.afterCreate,
    required this.beforeInsert,
    required this.afterInsert,
    required this.beforeRemove,
    required this.afterRemove,
    required this.beforeUpdate,
    required this.afterUpdate,
    required this.beforeUpsert,
    required this.afterUpsert,
    required this.afterInsertMultiple,
    required this.beforeRemoveMultiple,
    required this.afterRemoveMultiple,
    required this.beforeUpdateMultiple,
    required this.afterUpdateMultiple,
    required this.beforeUpsertMultiple,
    required this.afterUpsertMultiple,
    required this.beforeSearch,
    required this.afterSearch,
  });

  factory SearchlightHookRuntime.fromHooks(Iterable<SearchlightHooks> hooks) {
    final afterCreate = <SearchlightAfterCreateHook>[];
    final beforeInsert = <SearchlightSingleHook>[];
    final afterInsert = <SearchlightSingleHook>[];
    final beforeRemove = <SearchlightSingleHook>[];
    final afterRemove = <SearchlightSingleHook>[];
    final beforeUpdate = <SearchlightSingleHook>[];
    final afterUpdate = <SearchlightSingleHook>[];
    final beforeUpsert = <SearchlightSingleHook>[];
    final afterUpsert = <SearchlightSingleHook>[];
    final afterInsertMultiple = <SearchlightMultipleDocsHook>[];
    final beforeRemoveMultiple = <SearchlightMultipleIdsHook>[];
    final afterRemoveMultiple = <SearchlightMultipleIdsHook>[];
    final beforeUpdateMultiple = <SearchlightMultipleIdsHook>[];
    final afterUpdateMultiple = <SearchlightMultipleIdsHook>[];
    final beforeUpsertMultiple = <SearchlightMultipleDocsHook>[];
    final afterUpsertMultiple = <SearchlightMultipleIdsHook>[];
    final beforeSearch = <SearchlightBeforeSearchHook>[];
    final afterSearch = <SearchlightAfterSearchHook>[];

    for (final hookSet in hooks) {
      _addIfPresent(afterCreate, hookSet.afterCreate);
      _addIfPresent(beforeInsert, hookSet.beforeInsert);
      _addIfPresent(afterInsert, hookSet.afterInsert);
      _addIfPresent(beforeRemove, hookSet.beforeRemove);
      _addIfPresent(afterRemove, hookSet.afterRemove);
      _addIfPresent(beforeUpdate, hookSet.beforeUpdate);
      _addIfPresent(afterUpdate, hookSet.afterUpdate);
      _addIfPresent(beforeUpsert, hookSet.beforeUpsert);
      _addIfPresent(afterUpsert, hookSet.afterUpsert);
      _addIfPresent(afterInsertMultiple, hookSet.afterInsertMultiple);
      _addIfPresent(beforeRemoveMultiple, hookSet.beforeRemoveMultiple);
      _addIfPresent(afterRemoveMultiple, hookSet.afterRemoveMultiple);
      _addIfPresent(beforeUpdateMultiple, hookSet.beforeUpdateMultiple);
      _addIfPresent(afterUpdateMultiple, hookSet.afterUpdateMultiple);
      _addIfPresent(beforeUpsertMultiple, hookSet.beforeUpsertMultiple);
      _addIfPresent(afterUpsertMultiple, hookSet.afterUpsertMultiple);
      _addIfPresent(beforeSearch, hookSet.beforeSearch);
      _addIfPresent(afterSearch, hookSet.afterSearch);
    }

    return SearchlightHookRuntime._(
      afterCreate: List.unmodifiable(afterCreate),
      beforeInsert: List.unmodifiable(beforeInsert),
      afterInsert: List.unmodifiable(afterInsert),
      beforeRemove: List.unmodifiable(beforeRemove),
      afterRemove: List.unmodifiable(afterRemove),
      beforeUpdate: List.unmodifiable(beforeUpdate),
      afterUpdate: List.unmodifiable(afterUpdate),
      beforeUpsert: List.unmodifiable(beforeUpsert),
      afterUpsert: List.unmodifiable(afterUpsert),
      afterInsertMultiple: List.unmodifiable(afterInsertMultiple),
      beforeRemoveMultiple: List.unmodifiable(beforeRemoveMultiple),
      afterRemoveMultiple: List.unmodifiable(afterRemoveMultiple),
      beforeUpdateMultiple: List.unmodifiable(beforeUpdateMultiple),
      afterUpdateMultiple: List.unmodifiable(afterUpdateMultiple),
      beforeUpsertMultiple: List.unmodifiable(beforeUpsertMultiple),
      afterUpsertMultiple: List.unmodifiable(afterUpsertMultiple),
      beforeSearch: List.unmodifiable(beforeSearch),
      afterSearch: List.unmodifiable(afterSearch),
    );
  }

  final List<SearchlightAfterCreateHook> afterCreate;
  final List<SearchlightSingleHook> beforeInsert;
  final List<SearchlightSingleHook> afterInsert;
  final List<SearchlightSingleHook> beforeRemove;
  final List<SearchlightSingleHook> afterRemove;
  final List<SearchlightSingleHook> beforeUpdate;
  final List<SearchlightSingleHook> afterUpdate;
  final List<SearchlightSingleHook> beforeUpsert;
  final List<SearchlightSingleHook> afterUpsert;
  final List<SearchlightMultipleDocsHook> afterInsertMultiple;
  final List<SearchlightMultipleIdsHook> beforeRemoveMultiple;
  final List<SearchlightMultipleIdsHook> afterRemoveMultiple;
  final List<SearchlightMultipleIdsHook> beforeUpdateMultiple;
  final List<SearchlightMultipleIdsHook> afterUpdateMultiple;
  final List<SearchlightMultipleDocsHook> beforeUpsertMultiple;
  final List<SearchlightMultipleIdsHook> afterUpsertMultiple;
  final List<SearchlightBeforeSearchHook> beforeSearch;
  final List<SearchlightAfterSearchHook> afterSearch;

  static void _addIfPresent<T>(List<T> target, T? candidate) {
    if (candidate != null) {
      target.add(candidate);
    }
  }
}
