import 'dart:io';

import 'package:snowball_stemmer/snowball_stemmer.dart';
import 'package:yaml/yaml.dart';

import 'corpus.dart';
import 'engines.dart';

/// One golden query and what a reader expects it to find.
///
/// The expectation comes from [scan], which knows nothing about either
/// engine. [pages] or [count] freezes the scan result, so an edit to the
/// corpus or the file shows up as a failure.
final class GoldenCase {
  GoldenCase({
    required this.id,
    required this.query,
    required this.corpus,
    required this.knownFail,
    this.pages,
    this.count,
    this.reason,
  });

  factory GoldenCase.fromYaml(YamlMap y) {
    final pages = y['pages'] as YamlMap?;
    final status = y['status'] as String;
    if (status != 'pass' && status != 'known-fail') {
      throw FormatException('${y['id']}: status must be pass or known-fail');
    }
    if ((pages == null) == (y['count'] == null)) {
      throw FormatException('${y['id']}: give exactly one of pages or count');
    }
    return GoldenCase(
      id: y['id'] as String,
      query: y['query'] as String,
      corpus: y['corpus'] as String,
      knownFail: status == 'known-fail',
      reason: y['reason'] as String?,
      count: y['count'] as int?,
      pages: pages == null
          ? null
          : {
              for (final MapEntry(:key, :value) in pages.entries)
                for (final n in value as YamlList) '$key#$n',
            },
    );
  }

  final String id;
  final String query;
  final String corpus;
  final bool knownFail;
  final String? reason;
  final Set<String>? pages;
  final int? count;
}

List<GoldenCase> loadGolden(String path) {
  final doc = loadYaml(File(path).readAsStringSync()) as YamlMap;
  return [
    for (final c in doc['cases'] as YamlList) GoldenCase.fromYaml(c as YamlMap),
  ];
}

/// The query as a reader means it: groups of words that must sit next to
/// each other. A plain word is a group of one; quoted text and a word
/// joined by punctuation (`grid-based`) are longer groups.
List<List<String>> readerGroups(String query) {
  final parts = query.split('"');
  return [
    for (var i = 0; i < parts.length; i++)
      if (i.isOdd)
        readerWords(parts[i])
      else
        for (final token in parts[i].split(RegExp(r'\s+'))) readerWords(token),
  ]..removeWhere((group) => group.isEmpty);
}

/// The [readerWords] of every page, by page id.
Map<String, List<String>> pageWords(List<Book> books) => {
      for (final book in books)
        for (final page in book.pages) page.id: readerWords(page.text),
    };

/// Pages on which every group of [query] appears as whole words, compared
/// case-insensitively with diacritics removed.
Set<String> scan(Map<String, List<String>> pageWords, String query) {
  final groups = readerGroups(query);
  return {
    for (final MapEntry(key: id, value: words) in pageWords.entries)
      if (_hasAll(words, groups, (w, q) => w == q)) id,
  };
}

final _stemmer = SnowballStemmer(Algorithm.english);
final _stems = <String, String>{};
final _finalEOrY = RegExp(r'[ey]$');
const _inflections = {'s', 'es', 'd', 'ed', 'ing', 'er', 'ers'};

/// Whether [word] on a page can stand for query word [q].
///
/// The shorter of the two, less a final `e` or `y`, must begin the longer,
/// and either the rest is an inflection suffix ([_inflections]) or the two
/// share an English Snowball stem. So `spells` accepts `spell`, `d12`
/// accepts `d12s`, `travel` accepts `travelled` and `use` accepts `using`,
/// while `stress` rejects `street`, `the` rejects `there`, and `initiative`
/// rejects `initial` although both stem to `initi`. A longer word that only
/// starts with [q] (`spellbook`) is the engine's last-word prefix pass,
/// which golden.yaml records as a known-fail reason, so it does not count.
bool _loose(String word, String q) {
  if (word == q) return true;
  final (short, long) = word.length <= q.length ? (word, q) : (q, word);
  if (!long.startsWith(short.replaceFirst(_finalEOrY, ''))) return false;
  if (long.startsWith(short) &&
      _inflections.contains(long.substring(short.length))) {
    return true;
  }
  String stem(String w) => _stems[w] ??= _stemmer.stem(w);
  return stem(word) == stem(q);
}

bool _hasAll(
  List<String> words,
  List<List<String>> groups,
  bool Function(String word, String q) same,
) {
  bool at(int i, List<String> group) {
    for (var k = 0; k < group.length; k++) {
      if (!same(words[i + k], group[k])) return false;
    }
    return true;
  }

  return groups.every((group) {
    for (var i = 0; i + group.length <= words.length; i++) {
      if (at(i, group)) return true;
    }
    return false;
  });
}

/// Why the hit on [page] does not show what [query] matched, or null.
///
/// Every query word, or a form of it, must be on the page.
String? hitTextFailure(Page page, List<String> words, String query) {
  if (!_hasAll(words, readerGroups(query), _loose)) {
    return 'query words not on page';
  }
  return hitOffsetFailure(page, query);
}

/// Offset round-trip check for a hit's match ranges. Searchlight 0.2.3 hits
/// carry no ranges, so there is nothing to check until hits do.
String? hitOffsetFailure(Page page, String query) => null;

/// One engine's result for one case.
final class EngineOutcome {
  EngineOutcome(this.returned, this.missed, this.wrong);

  final int returned;
  final List<String> missed;
  final List<String> wrong;

  bool get ok => missed.isEmpty && wrong.isEmpty;

  Map<String, Object?> toJson() => {
        'returned': returned,
        'missed': missed.length,
        'wrong': wrong.length,
        if (missed.isNotEmpty) 'missedSample': missed.take(5).toList(),
        if (wrong.isNotEmpty) 'wrongSample': wrong.take(5).toList(),
      };
}

/// The current engine whose status the golden file records.
const statusEngine = 'searchlight+query';

final class CaseResult {
  CaseResult(this.golden, this.expected, this.outcomes, this.failure);

  final GoldenCase golden;
  final int expected;
  final Map<String, EngineOutcome> outcomes;

  /// Why the case fails the check, or null.
  final String? failure;

  Map<String, Object?> toJson() => {
        'id': golden.id,
        'query': golden.query,
        'status': golden.knownFail ? 'known-fail' : 'pass',
        if (golden.reason != null) 'reason': golden.reason,
        'expected': expected,
        for (final MapEntry(:key, :value) in outcomes.entries)
          key: value.toJson(),
        'result': failure == null ? 'ok' : 'FAIL',
        if (failure != null) 'failure': failure,
      };
}

/// Runs every case for [corpusName] through [engines] and judges the
/// [statusEngine] against each case's status.
List<CaseResult> check({
  required List<Book> books,
  required List<GoldenCase> cases,
  required String corpusName,
  required List<Engine> engines,
}) {
  final pages = {
    for (final book in books)
      for (final page in book.pages) page.id: page,
  };
  final words = pageWords(books);
  final results = <CaseResult>[];
  for (final golden in cases.where((c) => c.corpus == corpusName)) {
    final expected = scan(words, golden.query);
    final outcomes = <String, EngineOutcome>{};
    for (final engine in engines) {
      final returned = engine.matches(golden.query);
      final returnedSet = returned.toSet();
      final wrong = <String>[];
      for (final id in returned) {
        final page = pages[id];
        final why = page == null
            ? 'not in corpus'
            : hitTextFailure(page, words[id]!, golden.query);
        if (why != null) wrong.add('$id: $why');
      }
      outcomes[engine.name] = EngineOutcome(
        returned.length,
        [
          for (final id in expected)
            if (!returnedSet.contains(id)) id,
        ],
        wrong,
      );
    }
    results.add(
      CaseResult(
        golden,
        expected.length,
        outcomes,
        _failure(golden, expected, outcomes[statusEngine]!),
      ),
    );
  }
  return results;
}

String? _failure(GoldenCase golden, Set<String> expected, EngineOutcome o) {
  if (golden.pages case final pages?) {
    final added = pages.difference(expected);
    final dropped = expected.difference(pages);
    if (added.isNotEmpty || dropped.isNotEmpty) {
      return 'golden pages differ from the corpus scan: '
          'not on scan ${added.take(5).toList()}, '
          'missing from file ${dropped.take(5).toList()}';
    }
  }
  if (golden.count case final count? when count != expected.length) {
    return 'golden count $count, corpus scan ${expected.length}';
  }
  if (!golden.knownFail && !o.ok) {
    return '$statusEngine missed ${o.missed.length} and returned '
        '${o.wrong.length} wrong pages';
  }
  if (golden.knownFail && o.ok) {
    return '$statusEngine now passes; set status: pass';
  }
  return null;
}
