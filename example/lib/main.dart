import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:searchlight/searchlight.dart';

import 'src/book_pages.dart';
import 'src/books.dart';
import 'src/library.dart';
import 'src/meaning.dart';
import 'src/page_marks.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Searchlight',
    theme: ThemeData(colorSchemeSeed: const Color(0xFF0F5B3A)),
    home: const SearchScreen(),
  ),
);

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

typedef _Shown = ({SearchIndexHit hit, List<PdfRect> marks});

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();
  final _documents = <Book, PdfDocument>{};
  Library? _library;
  String _status = 'Opening books';
  bool _failed = false;
  Place _place = Place.library;
  SearchIndexResult? _result;
  List<SearchIndexHit> _hits = const [];
  Duration? _elapsed;
  bool _searched = false;
  _Shown? _shown;
  int _selection = 0;
  int _searches = 0;
  bool _meaningStarting = false;
  bool _loadingMore = false;
  String _fingerprint = '';
  String? _meaningStatus;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _query.dispose();
    _library?.meaning?.close();
    for (final document in _documents.values) {
      document.dispose();
    }
    super.dispose();
  }

  Future<void> _open() async {
    try {
      await pdfrxFlutterInitialize();
      final digests = <String>[];
      for (final book in Book.values) {
        final data = await rootBundle.load(book.asset);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        digests.add('${book.id} ${sha256.convert(bytes)}');
        final document = await PdfDocument.openData(
          bytes,
          sourceName: 'asset:${book.asset}',
        );
        // dispose() already ran if the screen closed while this opened.
        if (!mounted) {
          await document.dispose();
          return;
        }
        _documents[book] = document;
      }
      final pages = await openBookPages(
        {
          for (final MapEntry(:key, :value) in _documents.entries)
            key.id: PdfrxTextSource(value),
        },
        (status) {
          if (mounted) setState(() => _status = status);
        },
        fingerprint: _fingerprint = digests.join('\n'),
      );
      if (!mounted) return;
      setState(() => _library = Library(pages, sampleNotes));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _status = 'Could not open the books: $error';
        _failed = true;
      });
    }
  }

  Future<void> _search() async {
    final library = _library;
    if (library == null) return;
    final input = _query.text;
    final search = ++_searches;
    if (input.trim().isEmpty) {
      setState(() {
        _result = null;
        _hits = const [];
      });
      return;
    }
    final SearchIndexResult result;
    final Duration elapsed;
    try {
      (result, elapsed) = await library.search(input, _place.groups);
    } on Object catch (error) {
      if (library.meaning == null) rethrow;
      return _dropMeaning(library, error);
    }
    // Embedding a query is asynchronous, so a later keystroke's search can
    // finish first.
    if (!mounted || search != _searches) return;
    if (!_searched) {
      _searched = true;
      debugPrint('first search: ${elapsed.inMicroseconds / 1000} ms "$input"');
    }
    setState(() {
      _result = result;
      _hits = result.hits;
      _elapsed = elapsed;
    });
  }

  Future<void> _loadMore() async {
    final library = _library!;
    final search = _searches;
    final SearchIndexResult result;
    setState(() => _loadingMore = true);
    try {
      (result, _) = await library.search(
        _query.text,
        _place.groups,
        after: _result!.next,
      );
    } on StateError {
      // The index changed since the first page, so its cursor no longer
      // applies; start the results over.
      return _search();
    } on Object catch (error) {
      if (library.meaning == null) rethrow;
      return _dropMeaning(library, error);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
    if (!mounted || search != _searches) return;
    setState(() {
      _result = result;
      _hits = [..._hits, ...result.hits];
    });
  }

  /// Goes back to text search when embedding a query fails, for example
  /// because the worker isolate died.
  Future<void> _dropMeaning(Library failed, Object error) async {
    if (!mounted || _library != failed) return;
    setState(() {
      _library = Library(failed.pages, sampleNotes);
      _meaningStatus = 'Search by meaning stopped: $error';
    });
    await failed.meaning!.close();
    await _search();
  }

  Future<void> _startMeaning() async {
    final library = _library!;
    setState(() => _meaningStarting = true);
    try {
      final meaning = await startMeaning(
        library.pages,
        [for (final book in Book.values) book.id],
        (status) {
          if (mounted) setState(() => _meaningStatus = status);
        },
        fingerprint: _fingerprint,
      );
      if (!mounted) {
        await meaning.close();
        return;
      }
      setState(() {
        _library = Library(library.pages, sampleNotes, meaning: meaning);
        _meaningStatus =
            'Search by meaning is on. Pages found only by meaning are '
            'marked.';
      });
      await _search();
    } on Object catch (error) {
      if (!mounted) return;
      setState(
        () => _meaningStatus = error is MeaningUnavailable
            ? error.reason
            : 'Search by meaning failed: $error',
      );
    } finally {
      if (mounted) setState(() => _meaningStarting = false);
    }
  }

  Future<void> _show(SearchIndexHit hit) async {
    final selection = ++_selection;
    final book = Book.byId(hit.group);
    final page = hit.page;
    final marks = book != null && page != null && hit.kind == 'page'
        ? await pageMarks(_documents[book]!.pages[page - 1], hit.matches)
        : const <PdfRect>[];
    // A page's marks can arrive after a later selection.
    if (!mounted || selection != _selection) return;
    setState(() => _shown = (hit: hit, marks: marks));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 420, child: _searchPane(context)),
            const VerticalDivider(width: 1),
            Expanded(child: _pagePane(context)),
          ],
        ),
      ),
    );
  }

  Widget _searchPane(BuildContext context) {
    final library = _library;
    final result = _result;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _query,
            enabled: library != null,
            autofocus: true,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _query.clear();
                  _search();
                },
              ),
              hintText: 'Search books and notes',
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => _search(),
          ),
          const SizedBox(height: 12),
          Text('Searching from', style: theme.textTheme.labelMedium),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final place in Place.values)
                ChoiceChip(
                  label: Text(place.label),
                  selected: _place == place,
                  onSelected: (_) {
                    setState(() => _place = place);
                    _search();
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          _meaningRow(context, library),
          const SizedBox(height: 12),
          Text(
            library == null
                ? _status
                : result == null
                ? 'Pages and notes ready'
                : '${result.total} hits in '
                      '${(_elapsed!.inMicroseconds / 1000).toStringAsFixed(1)} ms'
                      '${_groupCounts(result)}',
            style: theme.textTheme.bodySmall,
          ),
          if (library == null && !_failed) const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Expanded(
            child: result == null || library == null
                ? const SizedBox.shrink()
                : ListView.separated(
                    itemCount: _hits.length + (result.next == null ? 0 : 1),
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      if (i == _hits.length) {
                        return TextButton(
                          onPressed: _loadingMore ? null : _loadMore,
                          child: Text(
                            'Load more (${_hits.length} of ${result.total})',
                          ),
                        );
                      }
                      final hit = _hits[i];
                      return _HitTile(
                        hit: hit,
                        fields: library.fieldsOf(hit),
                        selected: _shown?.hit.id == hit.id,
                        onTap: () => _show(hit),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            icon: const Icon(Icons.info_outline, size: 16),
            label: const Text('Book licenses'),
            onPressed: () => showAboutDialog(
              context: context,
              applicationName: 'Searchlight example',
              children: const [Text(_attribution)],
            ),
          ),
        ],
      ),
    );
  }

  Widget _meaningRow(BuildContext context, Library? library) {
    final style = Theme.of(context).textTheme.bodySmall;
    if (!meaningSupported) {
      return Text(
        'Search by meaning runs on macOS; the web build searches text only.',
        style: style,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (library?.meaning == null)
          OutlinedButton.icon(
            icon: const Icon(Icons.auto_awesome, size: 16),
            label: const Text('Search by meaning too'),
            onPressed: library == null || _meaningStarting
                ? null
                : _startMeaning,
          ),
        if (library?.meaning == null && _meaningStatus == null)
          Text(
            'Downloads a 126 MB model once, then adds a vector for each '
            'page on this Mac.',
            style: style,
          ),
        if (_meaningStatus case final status?) Text(status, style: style),
        if (_meaningStarting) const LinearProgressIndicator(),
      ],
    );
  }

  Widget _pagePane(BuildContext context) {
    final shown = _shown;
    if (shown == null) {
      return const Center(child: Text('Open a result to see it marked.'));
    }
    final hit = shown.hit;
    final book = Book.byId(hit.group);
    final page = hit.page;
    final marks = shown.marks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hit.kind != 'page')
          Card(
            margin: const EdgeInsets.all(16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _HitText(fields: _library!.fieldsOf(hit), hit: hit),
            ),
          ),
        if (book != null && page != null)
          Expanded(
            child: PdfViewer(
              PdfDocumentRefDirect(_documents[book]!, autoDispose: false),
              key: ValueKey(shown),
              initialPageNumber: page,
              params: PdfViewerParams(
                onViewerReady: (document, controller) {
                  if (marks.isEmpty) return;
                  // A band across the page, so the viewer scrolls to the
                  // first mark without zooming in on it.
                  final size = document.pages[page - 1];
                  final mark = marks.first;
                  controller.goToRectInsidePage(
                    pageNumber: page,
                    rect: PdfRect(
                      0,
                      math.min(size.height, mark.top + 200),
                      size.width,
                      math.max(0, mark.bottom - 200),
                    ),
                    anchor: PdfPageAnchor.center,
                    duration: Duration.zero,
                  );
                },
                pagePaintCallbacks: [
                  (canvas, pageRect, pdfPage) {
                    if (pdfPage.pageNumber != page) return;
                    final paint = Paint()
                      ..color = const Color(0x66FFC400)
                      ..style = PaintingStyle.fill;
                    for (final mark in marks) {
                      canvas.drawRect(
                        mark.toRectInDocument(
                          page: pdfPage,
                          pageRect: pageRect,
                        ),
                        paint,
                      );
                    }
                  },
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// How many hits each book has, as " · 12 Fate Core SRD · 3 SRD 5.1", then
/// how many pages only meaning found, as " · 40 by meaning only".
String _groupCounts(SearchIndexResult result) {
  final byMeaning = result.vectorOnlyByGroup.values.fold(0, (a, n) => a + n);
  return [
    for (final book in Book.values)
      if (result.countsByGroup[book.id] case final n?) ' · $n ${book.title}',
    if (byMeaning > 0) ' · $byMeaning by meaning only',
  ].join();
}

class _HitTile extends StatelessWidget {
  const _HitTile({
    required this.hit,
    required this.fields,
    required this.selected,
    required this.onTap,
  });

  final SearchIndexHit hit;
  final Map<String, String> fields;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final where = [
      Book.byId(hit.group)?.title ?? 'No book',
      if (hit.page case final page?) 'p. $page',
    ].join(', ');
    return ListTile(
      selected: selected,
      onTap: onTap,
      title: Text(
        '${hit.kind == 'page' ? 'Page' : 'Note'} · $where'
        '${hit.vectorOnly ? ' · found by meaning' : ''}',
        style: theme.textTheme.titleSmall,
      ),
      subtitle: _HitText(fields: fields, hit: hit, maxLines: 3),
    );
  }
}

/// A hit's text around its first match, with the matched words marked.
class _HitText extends StatelessWidget {
  const _HitText({required this.fields, required this.hit, this.maxLines});

  final Map<String, String> fields;
  final SearchIndexHit hit;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final maxLines = this.maxLines;
    if (maxLines == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final field in const ['title', 'body'])
            if (fields[field] case final text?)
              Text.rich(
                TextSpan(children: _marked(text, hit.matches[field], 0)),
                style: field == 'title'
                    ? Theme.of(context).textTheme.titleMedium
                    : null,
              ),
        ],
      );
    }
    final field = ['title', 'body', 'text', 'alt'].firstWhere(
      (f) => hit.matches[f]?.isNotEmpty ?? false,
      orElse: () => fields.containsKey('body') ? 'body' : 'text',
    );
    final text = fields[field] ?? '';
    final ranges = hit.matches[field] ?? const [];
    final from = ranges.isEmpty
        ? 0
        : (ranges.first.start - 60).clamp(0, text.length);
    return Text.rich(
      TextSpan(
        children: [
          // `alt` holds only the halves of words split across lines.
          if (field == 'alt')
            const TextSpan(text: 'Split across a line: ')
          else if (from > 0)
            const TextSpan(text: '…'),
          ..._marked(text, ranges, from),
        ],
      ),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// [text] from [from] on, with [ranges] marked.
List<TextSpan> _marked(
  String text,
  List<({int start, int end})>? ranges,
  int from,
) {
  const mark = TextStyle(
    backgroundColor: Color(0x66FFC400),
    fontWeight: FontWeight.bold,
  );
  final spans = <TextSpan>[];
  var at = from;
  for (final r in ranges ?? const <({int start, int end})>[]) {
    if (r.start < at) continue;
    spans
      ..add(TextSpan(text: text.substring(at, r.start)))
      ..add(TextSpan(text: text.substring(r.start, r.end), style: mark));
    at = r.end;
  }
  return spans..add(TextSpan(text: text.substring(at)));
}

const _attribution =
    'This work includes material taken from the System Reference Document 5.1 '
    '("SRD 5.1") by Wizards of the Coast LLC and available at '
    'https://dnd.wizards.com/resources/systems-reference-document. The SRD '
    '5.1 is licensed under the Creative Commons Attribution 4.0 International '
    'License available at '
    'https://creativecommons.org/licenses/by/4.0/legalcode.\n\n'
    'This work is based on Fate Core System and Fate Accelerated Edition '
    '(found at http://www.faterpg.com/), products of Evil Hat Productions, '
    'LLC, developed, authored, and edited by Leonard Balsera, Brian Engard, '
    'Jeremy Keller, Ryan Macklin, Mike Olson, Clark Valentine, Amanda '
    'Valentine, Fred Hicks, and Rob Donoghue, and licensed for our use under '
    'the Creative Commons Attribution 3.0 Unported license '
    '(http://creativecommons.org/licenses/by/3.0/). Searchlight typeset the '
    'Fate Core SRD PDF from the CC BY HTML SRD; the text is unchanged.';
