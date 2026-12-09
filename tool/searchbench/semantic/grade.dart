import 'dart:convert';
import 'dart:io';

/// How a ranking compares with a baseline ranking for one question.
enum Verdict { better, same, worse }

/// The number of top hits a [grade] looks at.
const gradedDepth = 5;

/// Grades the top [gradedDepth] of [candidate] against those of [baseline]
/// for a question whose relevant pages are [relevant].
///
/// Better: the first relevant page moves up, or at least two more relevant
/// pages appear. Worse: the first relevant page moves down, or at least two
/// fewer appear. A ranking that is both, or neither, is the same.
Verdict grade(
  List<String> candidate,
  List<String> baseline,
  Set<String> relevant,
) {
  final (first: newFirst, count: newCount) = _stats(candidate, relevant);
  final (first: oldFirst, count: oldCount) = _stats(baseline, relevant);
  final better = newFirst < oldFirst || newCount - oldCount >= 2;
  final worse = newFirst > oldFirst || oldCount - newCount >= 2;
  if (better == worse) return Verdict.same;
  return better ? Verdict.better : Verdict.worse;
}

// The rank of the first relevant page in the top [gradedDepth]
// ([gradedDepth] when there is none) and the number of relevant pages there.
({int first, int count}) _stats(List<String> ranking, Set<String> relevant) {
  final top = ranking.take(gradedDepth).toList();
  final first = top.indexWhere(relevant.contains);
  return (
    first: first < 0 ? gradedDepth : first,
    count: top.where(relevant.contains).length,
  );
}

/// Reads `judgments.json`: question id to its relevant pages, as page ids
/// `<book>:<page>`.
Map<int, Set<String>> loadJudgments(String path) {
  final json =
      jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  return {
    for (final MapEntry(:key, :value) in json.entries)
      int.parse(key): {...(value! as List<Object?>).cast<String>()},
  };
}

/// The count of each verdict in [verdicts].
Map<Verdict, int> tally(Iterable<Verdict> verdicts) => {
  for (final v in Verdict.values) v: verdicts.where((x) => x == v).length,
};
