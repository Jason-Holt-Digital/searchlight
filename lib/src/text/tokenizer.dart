import 'package:meta/meta.dart';
import 'package:searchlight/src/text/diacritics.dart';
import 'package:searchlight/src/text/languages.dart';
import 'package:searchlight/src/text/stemmer.dart';
import 'package:searchlight/src/text/stop_words.dart';

/// One word of analyzed text, with where it came from.
@immutable
final class Token {
  /// Creates a token.
  const Token(
    this.term,
    this.start,
    this.end,
    this.position, {
    this.joined = false,
    this.stopWord = false,
  });

  /// The normalized word: lowercased, diacritics removed, and stemmed when
  /// the tokenizer stems.
  final String term;

  /// UTF-16 offset of the word's first code unit in the analyzed text.
  final int start;

  /// UTF-16 offset just past the word's last code unit.
  final int end;

  /// The word's ordinal in the text. Dropped stop words still count, so the
  /// distance between two positions is the distance between the words.
  final int position;

  /// Whether this token is a hyphenated word with its parts rejoined, such
  /// as `gridbased` for `grid-based`. It spans the whole hyphenated word and
  /// shares its position with the first part.
  final bool joined;

  /// Whether this word is one of the tokenizer's stop words. Only
  /// [Tokenizer.analyze] with `keepStopWords` returns stop words.
  final bool stopWord;

  @override
  bool operator ==(Object other) =>
      other is Token &&
      other.term == term &&
      other.start == start &&
      other.end == end &&
      other.position == position &&
      other.joined == joined &&
      other.stopWord == stopWord;

  @override
  int get hashCode => Object.hash(term, start, end, position, joined, stopWord);

  @override
  String toString() => 'Token($term, $start, $end, $position'
      '${joined ? ', joined' : ''}${stopWord ? ', stop word' : ''})';
}

// A word is a run of letters, combining marks, and digits. A hyphen between
// two letters joins two runs into one hyphenated word.
final _word = RegExp(
  r'[\p{L}\p{N}][\p{L}\p{M}\p{N}]*'
  r'(?:(?<=\p{L})[\-\u2010\u2011](?=\p{L})[\p{L}\p{M}\p{N}]+)*',
  unicode: true,
);
final _hyphen = RegExp('[\\-\u2010\u2011]');

/// The analyzer every Searchlight index and `Query` shares.
///
/// [analyze] splits text into words with their offsets and positions, folds
/// case and diacritics, drops stop words, and stems. [tokenize] returns only
/// the terms, for indexing.
///
/// A word is a run of Unicode letters, combining marks, and digits, in every
/// language. Apostrophes and other punctuation split words. A hyphenated word
/// such as `grid-based` yields its parts (`grid`, `based`) and the joined
/// word (`gridbased`).
///
/// **Stop words:** By default, NO stop word filtering is applied (matching
/// Orama's tokenizer default). To opt in:
///
/// ```dart
/// // Convenience — use the built-in list for the language:
/// Tokenizer(language: 'english', useDefaultStopWords: true)
///
/// // Explicit — pass your own list:
/// Tokenizer(stopWords: ['the', 'is', 'a'])
///
/// // Or use the built-in helper directly:
/// Tokenizer(stopWords: stopWordsForLanguage('english').toList())
/// ```
///
/// Built-in stop word lists for 28 languages are available via
/// [stopWordsForLanguage]. Japanese and Chinese lists are available as
/// [japaneseStopWords] and [chineseStopWords] constants (not auto-resolved
/// because the tokenizer does not segment those languages).
///
/// **Stemming:** Searchlight provides Snowball stemmers for 29 languages
/// through the `snowball_stemmer` package, where Orama ships only English.
final class Tokenizer {
  /// Creates a tokenizer with the given configuration.
  ///
  /// When [stemming] is `true` and no custom [stemmer] is provided, a
  /// snowball stemmer for [language] is used automatically.
  ///
  /// Stop words are NOT applied by default (matching Orama). To enable:
  /// - Pass [useDefaultStopWords] as `true` to use the built-in list for
  ///   [language].
  /// - Pass an explicit [stopWords] list.
  /// - Pass an empty list to explicitly disable stop word filtering.
  Tokenizer({
    String language = 'english',
    bool stemming = false,
    String Function(String)? stemmer,
    List<String>? stopWords,
    bool? useDefaultStopWords,
    this.allowDuplicates = false,
    Set<String> tokenizeSkipProperties = const {},
    Set<String> stemmerSkipProperties = const {},
  })  : language = _validateLanguage(language),
        // Copies, so a caller's later change cannot drift from the index.
        tokenizeSkipProperties = Set.unmodifiable(tokenizeSkipProperties),
        stemmerSkipProperties = Set.unmodifiable(stemmerSkipProperties),
        hasCustomStemmer = stemmer != null,
        _stemmer = stemmer ??
            (stemming ? createStemmer(_validateLanguage(language)) : null),
        _usesDefaultStopWords =
            stopWords == null && useDefaultStopWords == true,
        _stopWords = _resolveStopWords(
          stopWords,
          useDefaultStopWords,
          _validateLanguage(language),
        );

  /// The version of [analyze]'s word splitting and normalization. Bump it
  /// whenever a change makes the same text produce different terms, offsets,
  /// or positions, so indexes stored on disk know to rebuild.
  static const analyzerVersion = 1;

  /// The language of the stemmer and the built-in stop words.
  final String language;

  /// The resolved stemmer function (null if stemming is disabled).
  final String Function(String)? _stemmer;

  /// The resolved stop words set (null if stop words are disabled).
  final Set<String>? _stopWords;

  final bool _usesDefaultStopWords;

  /// Returns the stop words in use (for inspection/testing).
  List<String>? get stopWords => _stopWords?.toList();

  /// Whether stemming is enabled for this tokenizer.
  bool get stemmingEnabled => _stemmer != null;

  /// Whether the tokenizer uses the built-in stop-word list for its language.
  bool get usesDefaultStopWords => _usesDefaultStopWords;

  /// Whether the stemmer is a function passed to the constructor, which a
  /// snapshot or a disk index cannot record.
  @internal
  final bool hasCustomStemmer;

  static String _validateLanguage(String code) {
    final language = languageCodes[code] ?? code;
    if (!supportedLanguages.contains(language)) {
      throw ArgumentError.value(
        code,
        'language',
        'Unsupported language',
      );
    }
    return language;
  }

  static Set<String>? _resolveStopWords(
    List<String>? explicit,
    bool? useDefault,
    String language,
  ) {
    // If explicit stop words provided, use them
    if (explicit != null) {
      if (explicit.isEmpty) return null; // empty list = disabled
      return explicit.toSet();
    }
    // Only auto-resolve built-in stop words if explicitly opted in.
    // Matches Orama's default: NO stop word filtering unless configured.
    if (useDefault == true) {
      final builtIn = stopWordsForLanguage(language);
      return builtIn.isNotEmpty ? builtIn : null;
    }
    return null;
  }

  /// Whether to allow duplicate tokens in the output.
  final bool allowDuplicates;

  /// Property names to skip tokenization for.
  ///
  /// When a property is listed here, [tokenize] bypasses the normal
  /// lowercasing and splitting and instead forwards the raw input through
  /// [normalizeToken] as a single token. This matches Orama's current
  /// behavior for `tokenizeSkipProperties`.
  final Set<String> tokenizeSkipProperties;

  /// Property names to skip stemming for.
  final Set<String> stemmerSkipProperties;

  // Query.matches analyzes whole pages through one long-lived tokenizer, so
  // the caches are cleared at this size instead of growing with every new
  // word.
  static const _maxCacheEntries = 50000;
  final Map<String, String> _foldCache = {};
  final Map<String, String> _stemCache = {};

  /// Splits [input] into words and normalizes each one.
  ///
  /// Each [Token] records its offsets in [input] and its word position.
  /// Stop words are dropped unless [keepStopWords] is true; their positions
  /// stay counted. Stemming is skipped when [property] is in
  /// [stemmerSkipProperties].
  List<Token> analyze(
    String input, {
    String? property,
    bool keepStopWords = false,
    bool withCache = true,
  }) {
    final stem = property == null || !stemmerSkipProperties.contains(property);
    final tokens = <Token>[];
    var position = 0;

    void add(String word, int start, int end, int at, {bool joined = false}) {
      final lower = word.toLowerCase();
      final stopWord = _stopWords?.contains(lower) ?? false;
      if (stopWord && !keepStopWords) return;
      final term = _normalize(lower, stem: stem, withCache: withCache);
      tokens.add(
        Token(term, start, end, at, joined: joined, stopWord: stopWord),
      );
    }

    for (final match in _word.allMatches(input)) {
      final word = match[0]!;
      if (!word.contains(_hyphen)) {
        add(word, match.start, match.end, position++);
        continue;
      }
      add(
        word.replaceAll(_hyphen, ''),
        match.start,
        match.end,
        position,
        joined: true,
      );
      var partStart = match.start;
      for (final part in word.split(_hyphen)) {
        add(part, partStart, partStart + part.length, position++);
        partStart += part.length + 1;
      }
    }
    return tokens;
  }

  /// Tokenizes [input] into a list of normalized terms: the terms of
  /// [analyze], deduplicated unless [allowDuplicates] is set.
  ///
  /// When [property] is in [tokenizeSkipProperties], returns the raw input as
  /// a single normalized token instead of splitting and lowercasing first.
  List<String> tokenize(
    String input, {
    String? property,
    bool withCache = true,
    String? language,
  }) {
    // Item 7: Orama validates language && language !== this.language
    if (language != null &&
        (languageCodes[language] ?? language) != this.language) {
      throw ArgumentError(
        'Language mismatch: tokenizer language is "${this.language}", '
        'but tokenize was called with "$language".',
      );
    }

    final List<String> tokens;
    if (property != null && tokenizeSkipProperties.contains(property)) {
      final token = normalizeToken(property, input, withCache: withCache);
      tokens = token.isEmpty ? [] : [token];
    } else {
      tokens = [
        for (final token in analyze(
          input,
          property: property,
          withCache: withCache,
        ))
          token.term,
      ];
    }

    return allowDuplicates ? tokens : tokens.toSet().toList();
  }

  /// Normalizes a single token: stop word check, diacritics removal, then
  /// stemming unless [property] is in [stemmerSkipProperties]. Returns an
  /// empty string for a stop word.
  String normalizeToken(
    String property,
    String token, {
    bool withCache = true,
  }) {
    if (_stopWords != null && _stopWords.contains(token)) return '';
    return _normalize(
      token,
      stem: !stemmerSkipProperties.contains(property),
      withCache: withCache,
    );
  }

  // Folding comes first, so `Jérémie` and `jeremie` always stem alike.
  String _normalize(
    String word, {
    required bool stem,
    required bool withCache,
  }) {
    final stemmer = stem ? _stemmer : null;
    String apply() {
      final folded = replaceDiacritics(word);
      return stemmer == null ? folded : stemmer(folded);
    }

    if (!withCache) return apply();
    final cache = stemmer == null ? _foldCache : _stemCache;
    final cached = cache[word];
    if (cached != null) return cached;
    if (cache.length >= _maxCacheEntries) cache.clear();
    return cache[word] = apply();
  }
}
