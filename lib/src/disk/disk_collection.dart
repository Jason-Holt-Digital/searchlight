import 'package:meta/meta.dart';
import 'package:searchlight/src/disk/disk_collection_io.dart'
    if (dart.library.js_interop) 'package:searchlight/src/disk/disk_collection_web.dart';
import 'package:searchlight/src/search/query.dart';
import 'package:searchlight/src/text/tokenizer.dart';

/// One page to index: its page number and its text by field, such as
/// `text` and `alt`.
@immutable
final class DiskPage {
  /// Creates a page with a copy of [fields].
  DiskPage(this.number, Map<String, String> fields)
    : fields = Map.unmodifiable(fields);

  /// The page number. Unique within its group.
  final int number;

  /// The page's text by field name. Unmodifiable.
  final Map<String, String> fields;
}

/// What a [DiskCollection] holds for one group.
@immutable
final class DiskGroup {
  /// Creates a group summary; only a [DiskCollection] makes one.
  @internal
  const DiskGroup.internal({
    required this.complete,
    required this.batches,
    required this.pages,
  });

  /// Whether the group was written whole, by [DiskCollection.replaceGroup]
  /// or [DiskCollection.finishGroup], and has lost no damaged file since.
  final bool complete;

  /// The committed batch numbers, ascending, while the group is being added
  /// in batches. Empty once [complete].
  final List<int> batches;

  /// The number of pages indexed.
  final int pages;
}

/// A page that matched a query.
@immutable
final class DiskHit {
  /// Creates a hit; only a [DiskCollection] makes one.
  @internal
  const DiskHit.internal(
    this.group,
    this.page,
    this.score,
    this.matches,
  );

  /// The group the page belongs to.
  final String group;

  /// The page number.
  final int page;

  /// BM25 relevance over the whole collection. Higher is better.
  final double score;

  /// The matched words by field name, as UTF-16 ranges into the text that
  /// was indexed for that field. Sorted by start, non-overlapping. Only
  /// fields that satisfy the whole query appear. Unmodifiable.
  final Map<String, List<({int start, int end})>> matches;

  @override
  String toString() => 'DiskHit($group, $page, $score, $matches)';
}

/// Where a [DiskSearchResult] page ended. Pass it to
/// [DiskCollection.search] as `after` for the next page.
///
/// A cursor holds for the collection state that produced it. Once a write,
/// [DiskCollection.refresh], or a dropped damaged file changes that state,
/// the collection throws [StateError] for it; search again from the first
/// page.
@immutable
final class DiskCursor {
  /// Creates a cursor after a hit; only a [DiskCollection] makes one.
  @internal
  const DiskCursor.internal(
    this.score,
    this.group,
    this.page,
    this.state,
  );

  /// The score of the hit the cursor follows.
  @internal
  final double score;

  /// The group of the hit the cursor follows.
  @internal
  final String group;

  /// The page of the hit the cursor follows.
  @internal
  final int page;

  /// The collection state the cursor holds for.
  @internal
  final String state;
}

/// One page of search results.
@immutable
final class DiskSearchResult {
  /// Creates a result page; only a [DiskCollection] makes one.
  @internal
  const DiskSearchResult.internal(
    this.hits,
    this.total,
    this.countsByGroup,
    this.next,
    this._state,
  );

  /// The hits on this page, best first: by score, then group, then page.
  /// Unmodifiable.
  final List<DiskHit> hits;

  /// The number of matching pages over every result page.
  final int total;

  /// The number of matching pages in each group, over every result page.
  /// Unmodifiable.
  final Map<String, int> countsByGroup;

  /// The cursor for the next page, or null on the last page.
  final DiskCursor? next;

  final String _state;

  /// A cursor that continues after [hit], which must be one of [hits], for
  /// a caller that uses only part of this page.
  DiskCursor cursorAfter(DiskHit hit) {
    if (!hits.any((h) => identical(h, hit))) {
      throw ArgumentError.value(hit, 'hit', 'is not on this page');
    }
    return DiskCursor.internal(
      hit.score,
      hit.group,
      hit.page,
      _state,
    );
  }
}

/// Page text indexed on disk, in groups (for example, one group per book)
/// that are each replaced or removed whole.
///
/// Each group is one immutable segment file, or one file per batch while it
/// is added in batches. `manifest.json` names the live files. Every write
/// creates a new file under a new name and then replaces the manifest by
/// renaming a temporary file over it, so a crash at any point leaves the
/// last committed state readable.
///
/// Any number of collections, in any isolates or processes, may read and
/// write one directory. A write holds an exclusive lock on `write.lock` in
/// the directory from start to end, and blocks while another write holds
/// it. It rereads the manifest under the lock, so it extends the latest
/// state. A reader sees other collections' writes after [refresh].
///
/// Every method that touches files does so synchronously: opening,
/// [refresh], [search], [pageText], and the writes block the calling
/// isolate on file I/O, and writes also on the lock. Run them off the UI
/// isolate. They throw `FileSystemException` when the file system fails,
/// for example when the directory cannot be created or the disk is full.
/// A damaged index or one written by another format or analyzer does not
/// throw; [needsRebuild] turns true instead, so check it after a result
/// that lacks pages you expected.
///
/// Matching follows [Query.matches]: a page matches when one of its fields
/// satisfies the whole query. [search] reads the query's text with this
/// collection's tokenizer, whatever tokenizer parsed it.
abstract base class DiskCollection {
  /// Only the file-backed implementation extends this class.
  @internal
  DiskCollection.internal();

  /// Opens the collection in [directory], creating it when missing. Text is
  /// analyzed with [tokenizer], by default English with stemming.
  ///
  /// When the files on disk have another format version or were analyzed
  /// differently, the collection opens empty and [needsRebuild] is true.
  /// Reads the manifest synchronously.
  ///
  /// The files record the tokenizer's language and whether it stems, so a
  /// tokenizer with a custom stemmer or with skip properties throws
  /// [ArgumentError]: a later open could not tell it had changed.
  static DiskCollection open(String directory, {Tokenizer? tokenizer}) {
    if (tokenizer != null &&
        (tokenizer.hasCustomStemmer ||
            tokenizer.tokenizeSkipProperties.isNotEmpty ||
            tokenizer.stemmerSkipProperties.isNotEmpty)) {
      throw ArgumentError.value(
        tokenizer,
        'tokenizer',
        'DiskCollection cannot record a custom stemmer or skip properties',
      );
    }
    return openDiskCollection(directory, tokenizer: tokenizer);
  }

  /// The folder that holds `manifest.json` and `segments/`.
  String get directory;

  /// Whether the collection lacks pages it was given.
  ///
  /// When the stored index was written in another format or with another
  /// analyzer, the collection opens empty; add every group again. Any write
  /// starts a new index and turns this false.
  ///
  /// When a segment file turns out damaged or missing, only that file is
  /// dropped: its group loses that batch, or all its pages when it was
  /// complete, and is no longer complete. Every other file stays. The loss
  /// is recorded on disk at once, so later opens see it too; in a directory
  /// that cannot be written, the collection reads without the file and the
  /// loss is recorded by the first read or write that can. This stays
  /// true until each such group is replaced, removed, or given its dropped
  /// batches again with [putBatch]. Until then [finishGroup] leaves the
  /// group incomplete. A complete group is stored as batch 0, so putting
  /// batch 0 starts it over as a group added in batches, which still needs
  /// its other batches and [finishGroup].
  bool get needsRebuild;

  /// Every group, by id. Unmodifiable.
  Map<String, DiskGroup> get groups;

  /// Rereads the manifest to see writes made by other collections. Blocks
  /// on file I/O.
  void refresh();

  /// Adds batch number [batch] of [group]'s pages, replacing any batch
  /// committed under the same number. The pages are searchable at once.
  ///
  /// When another batch of [group] turns out damaged or missing, that batch
  /// is dropped and [needsRebuild] turns true; see there.
  ///
  /// Throws [StateError] when the group is complete, and [ArgumentError]
  /// when a page number repeats within the group.
  void putBatch(String group, int batch, List<DiskPage> pages);

  /// Merges [group]'s batches into one segment and marks it complete. Does
  /// nothing when it is already complete, or while it lacks a batch dropped
  /// as damaged (see [needsRebuild]); a batch found damaged here is dropped.
  ///
  /// Throws [StateError] when the collection has no such group.
  void finishGroup(String group);

  /// Replaces everything in [group] with [pages], as one complete segment.
  ///
  /// Throws [ArgumentError] when a page number repeats.
  void replaceGroup(String group, List<DiskPage> pages);

  /// Removes [group] and its pages. Does nothing when it is absent.
  void removeGroup(String group);

  /// The stored text of [page] in [group] by field name, unmodifiable, or
  /// null when the collection does not hold that page. Blocks on file I/O.
  Map<String, String>? pageText(String group, int page);

  // The public constructor lets a class outside the package extend this
  // one, so members added after 0.4.0 have bodies to keep it compiling.

  /// The page numbers stored in [group], ascending; empty when the
  /// collection has no such group. Blocks on file I/O.
  ///
  /// Throws [UnsupportedError] in a subclass from outside this package that
  /// does not override it.
  List<int> pageNumbers(String group) =>
      throw UnsupportedError('$runtimeType does not list page numbers');

  /// The stored text of each of [pages] in [group] by field name, keyed by
  /// page number in ascending order. Pages the collection does not hold
  /// are left out. Opens each of the group's segment files at most once,
  /// so it suits reading many pages, where [pageText] opens a file per
  /// call. Blocks on file I/O.
  Map<int, Map<String, String>> readPages(String group, Iterable<int> pages) =>
      {
        for (final page in pages.toSet().toList()..sort())
          page: ?pageText(group, page),
      };

  /// The pages that match [query], ranked by BM25 over the whole
  /// collection.
  ///
  /// [groups] limits the hits to those groups without changing scores.
  /// [limit] caps the hits on this page; pass the previous result's
  /// [DiskSearchResult.next] as [after], with the same query and [groups],
  /// for the following page.
  ///
  /// Blocks on file I/O. Throws [StateError] when [after] came from another
  /// state of the collection. A segment file found damaged or missing is
  /// dropped and [needsRebuild] set; the result holds the other files'
  /// pages. Recording the drop takes the write lock; when the directory
  /// cannot be written, the search goes on without recording it.
  DiskSearchResult search(
    Query query, {
    Set<String>? groups,
    int limit = 50,
    DiskCursor? after,
  });
}
