import 'dart:math' as math;

/// Sorts [ranges] by start and merges any that overlap, so no two returned
/// ranges share a character. Ranges that only touch stay separate.
List<({int start, int end})> sortedRanges(Iterable<(int, int)> ranges) {
  final sorted = ranges.toList()..sort((a, b) => a.$1.compareTo(b.$1));
  final merged = <({int start, int end})>[];
  for (final (start, end) in sorted) {
    if (merged.isNotEmpty && start < merged.last.end) {
      final last = merged.last;
      merged.last = (start: last.start, end: math.max(last.end, end));
    } else {
      merged.add((start: start, end: end));
    }
  }
  return List.unmodifiable(merged);
}
