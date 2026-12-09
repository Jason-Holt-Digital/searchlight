import 'package:meta/meta.dart';
import 'package:searchlight/src/search/match_ranges.dart';
import 'package:searchlight/src/text/tokenizer.dart';

/// Words that a match must hold at fixed distances from each other: a quoted
/// phrase, a hyphenated word, or a single word.
@immutable
final class QueryClause {
  /// Creates a clause.
  QueryClause(List<Token> tokens, {this.prefix = false})
    : tokens = List.unmodifiable(tokens);

  /// The analyzed words, in order. Each word must sit as far from the first
  /// as its [Token.position] says.
  final List<Token> tokens;

  /// Whether the last word also matches longer words that begin with it.
  final bool prefix;

  @override
  bool operator ==(Object other) =>
      other is QueryClause &&
      other.prefix == prefix &&
      _sameItems(other.tokens, tokens);

  @override
  int get hashCode => Object.hash(prefix, Object.hashAll(tokens));

  @override
  String toString() => 'QueryClause($tokens${prefix ? ', prefix' : ''})';

  // Each place [tokensAt] holds this clause, as the tokens that matched
  // its words there.
  Iterable<List<Token>> _occurrences(Map<int, List<Token>> tokensAt) sync* {
    final first = tokens.first.position;
    final last = tokens.length - 1;
    bool same(int i, Token token) => prefix && i == last
        ? token.term.startsWith(tokens[i].term)
        : token.term == tokens[i].term;

    for (final start in tokensAt.keys) {
      final found = <Token>[];
      var all = true;
      for (var i = 0; i < tokens.length && all; i++) {
        final before = found.length;
        for (final token
            in tokensAt[start + tokens[i].position - first] ??
                const <Token>[]) {
          if (same(i, token)) found.add(token);
        }
        all = found.length > before;
      }
      if (all) yield found;
    }
  }
}

bool _sameItems(List<Object> a, List<Object> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A search query, parsed once and matched the same way everywhere.
///
/// Two queries are equal when they have the same input, the same clauses,
/// and the same [Tokenizer] instance, since the tokenizer decides how
/// [matches] reads text.
@immutable
final class Query {
  Query._(this.input, List<QueryClause> clauses, this._tokenizer)
    : clauses = List.unmodifiable(clauses);

  /// Parses [input] with [tokenizer], by default English with stemming and
  /// the built-in English stop words.
  ///
  /// - Every word is required. Words split where the tokenizer splits them,
  ///   so `str/dex` and `owlbear's` are two words each.
  /// - Quoted text (straight or curly quotes) is a phrase: its words must be
  ///   adjacent and in order. A quote with no closing quote runs to the end
  ///   of the input. A hyphenated word such as `grid-based` is a phrase of
  ///   its parts.
  /// - The last word, when it is not quoted, also matches as a prefix.
  ///   Punctuation and stop words after it do not move the prefix, so
  ///   `fireb ?` and `bag of` keep it on `fireb` and `bag`.
  /// - Punctuation splits words and is otherwise ignored, so `d12+` searches
  ///   for `d12`. Input with no words gives an empty query.
  /// - Stop words drop out, unless the query has nothing else. Then they are
  ///   searched as plain words, with no prefix.
  factory Query.parse(String input, {Tokenizer? tokenizer}) {
    final analyzer = tokenizer ?? _english;
    var tokens = analyzer.analyze(input);
    final stopWordsOnly = tokens.isEmpty;
    if (stopWordsOnly) tokens = analyzer.analyze(input, keepStopWords: true);
    final groups = <({List<Token> words, bool quoted})>[];
    for (final segment in _segments(input)) {
      final inSegment = tokens.where(
        (t) => t.start >= segment.start && t.end <= segment.end,
      );
      if (segment.quoted) {
        final words = [...inSegment.where((t) => !t.joined)];
        groups.add((words: words, quoted: true));
        continue;
      }
      // A joined token comes just before its parts and spans all of them.
      var hyphenatedEnd = -1;
      for (final token in inSegment) {
        if (token.joined) {
          hyphenatedEnd = token.end;
          groups.add((words: [], quoted: false));
        } else if (token.end <= hyphenatedEnd) {
          groups.last.words.add(token);
        } else {
          groups.add((words: [token], quoted: false));
        }
      }
    }
    groups.removeWhere((group) => group.words.isEmpty);
    return Query._(
      input,
      [
        for (final (i, group) in groups.indexed)
          QueryClause(
            group.words,
            prefix: i == groups.length - 1 && !group.quoted && !stopWordsOnly,
          ),
      ],
      analyzer,
    );
  }

  static final _english = Tokenizer(stemming: true, useDefaultStopWords: true);
  static final _quote = RegExp('["\u201c\u201d]');

  /// The text that was parsed. Token offsets point into it.
  final String input;

  /// The clauses, all of which a match must satisfy.
  final List<QueryClause> clauses;

  final Tokenizer _tokenizer;

  /// The tokenizer that parsed the input.
  @internal
  Tokenizer get tokenizer => _tokenizer;

  /// The input without its quote marks, trimmed.
  @internal
  String get unquotedInput => input.replaceAll(_quote, '').trim();

  /// Whether the input held no searchable words.
  bool get isEmpty => clauses.isEmpty;

  /// Whether [text] satisfies every clause. An empty query matches nothing.
  bool matches(String text) {
    if (clauses.isEmpty) return false;
    final tokensAt = _tokensAt(text);
    return clauses.every((c) => c._occurrences(tokensAt).isNotEmpty);
  }

  /// The UTF-16 ranges of [text] that any clause matches, sorted by start,
  /// with overlapping ranges merged.
  ///
  /// Unlike [matches], a clause's ranges count even when another clause
  /// has no match in [text], so an excerpt keeps the matches it holds.
  /// Words are read with the tokenizer that parsed the query.
  List<({int start, int end})> ranges(String text) {
    if (clauses.isEmpty) return const [];
    final tokensAt = _tokensAt(text);
    return sortedRanges([
      for (final clause in clauses)
        for (final occurrence in clause._occurrences(tokensAt))
          for (final token in occurrence) (token.start, token.end),
    ]);
  }

  Map<int, List<Token>> _tokensAt(String text) {
    final tokensAt = <int, List<Token>>{};
    for (final token in _tokenizer.analyze(text, keepStopWords: true)) {
      (tokensAt[token.position] ??= []).add(token);
    }
    return tokensAt;
  }

  @override
  bool operator ==(Object other) =>
      other is Query &&
      other.input == input &&
      identical(other._tokenizer, _tokenizer) &&
      _sameItems(other.clauses, clauses);

  @override
  int get hashCode => Object.hash(input, Object.hashAll(clauses));

  @override
  String toString() => 'Query($input, $clauses)';

  // Quoted and unquoted runs of the input, in order.
  static List<({int start, int end, bool quoted})> _segments(String input) {
    final segments = <({int start, int end, bool quoted})>[];
    var quoted = false;
    var start = 0;
    for (final m in _quote.allMatches(input)) {
      segments.add((start: start, end: m.start, quoted: quoted));
      quoted = !quoted;
      start = m.end;
    }
    segments.add((start: start, end: input.length, quoted: quoted));
    return segments;
  }
}
