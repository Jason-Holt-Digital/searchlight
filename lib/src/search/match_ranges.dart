import 'dart:collection';
import 'dart:math' as math;

/// Sorts [ranges] by start and keeps the furthest end for each start.
List<({int start, int end})> sortedRanges(Iterable<(int, int)> ranges) {
  final ends = SplayTreeMap<int, int>();
  for (final (start, end) in ranges) {
    ends.update(start, (e) => math.max(e, end), ifAbsent: () => end);
  }
  return List.unmodifiable([
    for (final MapEntry(key: start, value: end) in ends.entries)
      (start: start, end: end),
  ]);
}
