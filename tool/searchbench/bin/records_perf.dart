import 'dart:convert';
import 'dart:io';

import 'package:searchlight/searchlight.dart';

import '../src/corpus.dart';
import '../src/records.dart';

/// Times building the in-memory index of reader records, and the resident
/// memory the index adds. Usage: records_perf CORPUS_DIR COUNT.
///
/// It uses only the insert API, so a copy runs against an older
/// Searchlight for a baseline. Resident memory is read before and after the
/// build, after the corpus and records are already in memory. After the
/// build, `analyzeColdMs` and `analyzeWarmMs` time analyzing the same text
/// twice with a new tokenizer: the difference is the stemmer's share, since
/// the second pass reads every stem from the tokenizer's cache.
void main(List<String> args) {
  final [corpusDir, count] = args;
  final records = generateRecords(loadCorpus(corpusDir), int.parse(count));
  final rssBefore = ProcessInfo.currentRss;
  final watch = Stopwatch()..start();
  final db = buildRecordIndex(records);
  final buildMs = watch.elapsedMicroseconds / 1000;
  final rssAfter = ProcessInfo.currentRss;
  if (db.count != records.length) {
    throw StateError('indexed ${db.count} of ${records.length} records');
  }
  final tokenizer = Tokenizer(stemming: true, useDefaultStopWords: true);
  double analyzeMs() {
    final watch = Stopwatch()..start();
    for (final record in records) {
      for (final text in record.fields.values) {
        tokenizer.analyze(text, keepStopWords: true);
      }
    }
    return watch.elapsedMicroseconds / 1000;
  }

  final analyzeColdMs = analyzeMs();
  final analyzeWarmMs = analyzeMs();
  stdout.writeln(
    jsonEncode({
      'records': db.count,
      'buildMs': buildMs,
      'rssBeforeMb': _mb(rssBefore),
      'rssAfterMb': _mb(rssAfter),
      'addedMb': _mb(rssAfter - rssBefore),
      'maxRssMb': _mb(ProcessInfo.maxRss),
      'analyzeColdMs': analyzeColdMs,
      'analyzeWarmMs': analyzeWarmMs,
    }),
  );
}

double _mb(int bytes) => (bytes / (1 << 20) * 10).round() / 10;
