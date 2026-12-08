import 'dart:math';

import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

// Spans are checked against these, not against the analyzer itself, so a
// span that is too wide or too narrow fails.
final _word = RegExp(r'^[\p{L}\p{M}\p{N}]+$', unicode: true);
final _hyphenated = RegExp(
  r'^[\p{L}\p{M}\p{N}]+(?:[\-\u2010\u2011][\p{L}\p{M}\p{N}]+)+$',
  unicode: true,
);
final _hyphens = RegExp('[\\-\u2010\u2011]');
final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _wordChar = RegExp(r'[\p{L}\p{M}\p{N}]', unicode: true);

// Lowercase, then drop the combining accents left by canonical
// decomposition, and spell `ß` as `ss` as German does.
String _fold(String word) => unorm.nfc(
      unorm
          .nfd(word.toLowerCase())
          .replaceAll(RegExp('[\u0300-\u036f]'), '')
          .replaceAll('ß', 'ss'),
    );

void main() {
  group('Tokenizer.analyze', () {
    test('a hyphenated word yields its parts and the joined word', () {
      expect(Tokenizer().analyze('A grid-based map'), [
        const Token('a', 0, 1, 0),
        const Token('gridbased', 2, 12, 1, joined: true),
        const Token('grid', 2, 6, 1),
        const Token('based', 7, 12, 2),
        const Token('map', 13, 16, 3),
      ]);
    });

    test('Straße and strasse fold to the same word', () {
      expect(Tokenizer().analyze('Straße').single.term, 'strasse');
      expect(Tokenizer().analyze('strasse').single.term, 'strasse');
    });

    test('a hyphen between digits separates words without joining them', () {
      expect(Tokenizer().analyze('pages 34-36'), [
        const Token('pages', 0, 5, 0),
        const Token('34', 6, 8, 1),
        const Token('36', 9, 11, 2),
      ]);
    });

    test('folds precomposed and combining diacritics', () {
      expect(Tokenizer().analyze('Jérémie fête Je\u0301re\u0301mie'), [
        const Token('jeremie', 0, 7, 0),
        const Token('fete', 8, 12, 1),
        const Token('jeremie', 13, 22, 2),
      ]);
    });

    test('apostrophes and punctuation split words', () {
      expect(Tokenizer().analyze("Éowyn's d12+2").map((t) => t.term), [
        'eowyn',
        's',
        'd12',
        '2',
      ]);
    });

    test('dropped stop words keep their positions', () {
      final tokenizer = Tokenizer(stopWords: ['of']);
      expect(tokenizer.analyze('ball of fire'), [
        const Token('ball', 0, 4, 0),
        const Token('fire', 8, 12, 2),
      ]);
      expect(tokenizer.analyze('ball of fire', keepStopWords: true), [
        const Token('ball', 0, 4, 0),
        const Token('of', 5, 7, 1, stopWord: true),
        const Token('fire', 8, 12, 2),
      ]);
    });

    test('stems after folding', () {
      expect(
        Tokenizer(stemming: true).analyze('Spells résumés').map((t) => t.term),
        ['spell', 'resum'],
      );
    });

    test('offsets round-trip on 100,000 fuzzed strings', () {
      final random = Random(8);
      const alphabet = [
        'a',
        'B',
        'z',
        'é',
        'Ö',
        'ß',
        'İ',
        'ﬁ',
        '\u0301',
        '\u0308',
        'ж',
        'Ω',
        '1',
        '9',
        '-',
        '\u2010',
        '\u2011',
        "'",
        '"',
        '+',
        '.',
        ' ',
        ' ',
        '\n',
        '\u00a0',
        '\u{1D538}',
        '\u{1F600}',
        '\uD800',
        '_',
        '/',
      ];
      final tokenizer = Tokenizer(stemming: true, useDefaultStopWords: true);
      final plain = Tokenizer();
      for (var n = 0; n < 100000; n++) {
        final input = [
          for (var i = random.nextInt(24); i > 0; i--)
            alphabet[random.nextInt(alphabet.length)],
        ].join();
        var lastPosition = -1;
        for (final token in tokenizer.analyze(input)) {
          final reason = 'input ${input.codeUnits}, token $token';
          expect(
            token.start,
            inInclusiveRange(0, token.end - 1),
            reason: reason,
          );
          expect(token.end, lessThanOrEqualTo(input.length), reason: reason);
          expect(
            token.position,
            greaterThanOrEqualTo(lastPosition),
            reason: reason,
          );
          lastPosition = token.position;
          final span = input.substring(token.start, token.end);
          expect(
            tokenizer.analyze(span, keepStopWords: true).map((t) => t.term),
            contains(token.term),
            reason: reason,
          );
        }
        for (final token in plain.analyze(input)) {
          final reason = 'input ${input.codeUnits}, token $token';
          final span = input.substring(token.start, token.end);
          expect(
            span,
            matches(token.joined ? _hyphenated : _word),
            reason: reason,
          );
          expect(
            token.term,
            _fold(span.replaceAll(_hyphens, '')),
            reason: reason,
          );
          final before = input.substring(0, token.start).runes;
          final after = input.substring(token.end).runes;
          if (before.isNotEmpty) {
            final char = String.fromCharCode(before.last);
            expect(char, isNot(matches(_letterOrDigit)), reason: reason);
          }
          if (after.isNotEmpty) {
            final char = String.fromCharCode(after.first);
            expect(char, isNot(matches(_wordChar)), reason: reason);
          }
        }
      }
    });
  });
}
