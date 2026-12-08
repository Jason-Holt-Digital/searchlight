import 'package:meta/meta.dart';
import 'package:searchlight/src/text/tokenizer.dart';

/// Words that a match must hold at fixed distances from each other: a quoted
/// phrase, a hyphenated word, or a single word.
@immutable
final class QueryClause {
  /// Creates a clause.
  const QueryClause(this.tokens, {this.prefix = false});

  /// The analyzed words, in order. Each word must sit as far from the first
  /// as its [Token.position] says.
  final List<Token> tokens;

  /// Whether the last word also matches longer words that begin with it.
  final bool prefix;

  bool _matches(Map<int, List<String>> termsAt) {
    final first = tokens.first.position;
    final last = tokens.length - 1;
    bool same(int i, String term) => prefix && i == last
        ? term.startsWith(tokens[i].term)
        : term == tokens[i].term;
    bool hasAt(int position, int i) =>
        termsAt[position]?.any((term) => same(i, term)) ?? false;

    for (final start in termsAt.keys) {
      var all = true;
      for (var i = 0; i < tokens.length && all; i++) {
        all = hasAt(start + tokens[i].position - first, i);
      }
      if (all) return true;
    }
    return false;
  }
}

/// A search query, parsed once and matched the same way everywhere.
final class Query {
  Query._(this.input, this.clauses, this._tokenizer);

  /// Parses [input] with [tokenizer], by default English with stemming and
  /// the built-in English stop words.
  ///
  /// - Every word is required.
  /// - Quoted text (straight or curly quotes) is a phrase: its words must be
  ///   adjacent and in order. A hyphenated word such as `grid-based` is a
  ///   phrase of its parts.
  /// - The last word, when it is not quoted, also matches as a prefix.
  /// - Punctuation splits words and is otherwise ignored, so `d12+` searches
  ///   for `d12`. Input with no words gives an empty query.
  /// - Stop words drop out, unless the query has nothing else. Then they are
  ///   searched as plain words, with no prefix.
  factory Query.parse(String input, {Tokenizer? tokenizer}) {
    final analyzer = tokenizer ?? _english;
    var tokens = analyzer.analyze(input);
    final stopWordsOnly = tokens.isEmpty;
    if (stopWordsOnly) tokens = analyzer.analyze(input, keepStopWords: true);
    final segments = _segments(input);
    final clauses = <QueryClause>[];
    for (final (i, segment) in segments.indexed) {
      final inSegment = [
        for (final token in tokens)
          if (!token.joined &&
              token.start >= segment.start &&
              token.end <= segment.end)
            token,
      ];
      if (inSegment.isEmpty) continue;
      final last = i == segments.length - 1;
      clauses.add(
        QueryClause(
          inSegment,
          prefix: last && !segment.quoted && !stopWordsOnly,
        ),
      );
    }
    return Query._(input, clauses, analyzer);
  }

  static final _english = Tokenizer(stemming: true, useDefaultStopWords: true);
  static final _quote = RegExp('["\u201c\u201d]');
  static final _nonSpace = RegExp(r'\S+');

  /// The text that was parsed. Token offsets point into it.
  final String input;

  /// The clauses, all of which a match must satisfy.
  final List<QueryClause> clauses;

  final Tokenizer _tokenizer;

  /// Whether the input held no searchable words.
  bool get isEmpty => clauses.isEmpty;

  /// Whether [text] satisfies every clause. An empty query matches nothing.
  bool matches(String text) {
    if (clauses.isEmpty) return false;
    final termsAt = <int, List<String>>{};
    for (final token in _tokenizer.analyze(text, keepStopWords: true)) {
      (termsAt[token.position] ??= []).add(token.term);
    }
    return clauses.every((clause) => clause._matches(termsAt));
  }

  // Quoted runs, and whitespace-separated chunks outside quotes, in order.
  static List<({int start, int end, bool quoted})> _segments(String input) {
    final segments = <({int start, int end, bool quoted})>[];
    var quoted = false;
    var start = 0;
    void close(int end) {
      if (quoted) {
        segments.add((start: start, end: end, quoted: true));
        return;
      }
      for (final m in _nonSpace.allMatches(input.substring(start, end))) {
        final at = start + m.start;
        segments.add((start: at, end: at + m[0]!.length, quoted: false));
      }
    }

    for (final m in _quote.allMatches(input)) {
      close(m.start);
      quoted = !quoted;
      start = m.end;
    }
    close(input.length);
    return segments;
  }
}
