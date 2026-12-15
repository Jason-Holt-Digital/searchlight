import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

final String _agents = File('AGENTS.md').readAsStringSync();

/// The commands in the first fenced block under `## Checks`, one per line.
List<String> _checkCommands() {
  final checks = _agents
      .split(RegExp('^## ', multiLine: true))
      .firstWhere(
        (section) => section.startsWith('Checks\n'),
        orElse: () => fail('AGENTS.md has no "## Checks" section'),
      );
  final block = RegExp(r'```\w*\n([\s\S]*?)```').firstMatch(checks);
  if (block == null) fail('"## Checks" in AGENTS.md has no code block');
  return [
    for (final line in block[1]!.split('\n'))
      if (line.trim().isNotEmpty) _squash(line),
  ];
}

/// The `dart` commands CI runs, from every `run:` step.
List<String> _ciDartCommands() {
  final workflow =
      loadYaml(File('.github/workflows/ci.yml').readAsStringSync()) as YamlMap;
  final jobs = workflow['jobs'] as YamlMap;
  return [
    for (final job in jobs.values.cast<YamlMap>())
      for (final step in (job['steps'] as YamlList).cast<YamlMap>())
        if (step['run'] case final String run)
          for (final command in run.split(RegExp(r'\n|&&')))
            if (_squash(command).startsWith('dart ')) _squash(command),
  ];
}

String _squash(String command) =>
    command.trim().replaceAll(RegExp(r'\s+'), ' ');

/// Inline code spans in AGENTS.md that name a file or folder in this
/// repository: no spaces or placeholders, and a slash or a file extension.
List<String> _pathSpans() => [
  for (final match in RegExp('`([^`\n]+)`').allMatches(_agents))
    if (match[1]! case final span
        when !span.contains(RegExp(r'[\s<>*:]')) &&
            !span.startsWith('-') &&
            (span.contains('/') ||
                RegExp(r'\.(md|ya?ml|dart|sh|json)$').hasMatch(span)))
      span,
];

/// Whether git ignores [path], as it does build output such as `doc/api/`
/// that exists only after a command has run.
bool _isBuildOutput(String path) =>
    Process.runSync('git', ['check-ignore', '-q', path]).exitCode == 0;

void main() {
  test('the AGENTS.md checks are exactly the dart commands CI runs', () {
    final documented = _checkCommands();
    final ci = _ciDartCommands();
    expect(ci, isNotEmpty, reason: 'found no dart command in ci.yml');
    expect(
      ci.where((c) => !documented.contains(c)),
      isEmpty,
      reason: 'CI runs these, but "## Checks" in AGENTS.md does not list them',
    );
    expect(
      documented.where((c) => !ci.contains(c)),
      isEmpty,
      reason: '"## Checks" in AGENTS.md lists these, but CI does not run them',
    );
  });

  test('every path AGENTS.md names exists', () {
    final paths = _pathSpans();
    expect(paths, contains('.github/workflows/ci.yml'));
    expect(
      paths.where(
        (p) =>
            FileSystemEntity.typeSync(p.replaceFirst(RegExp(r'/$'), '')) ==
                FileSystemEntityType.notFound &&
            !_isBuildOutput(p),
      ),
      isEmpty,
      reason: 'AGENTS.md names these paths, which do not exist',
    );
  });

  test('every dart run target in AGENTS.md exists', () {
    final targets = [
      for (final match in RegExp(r'dart run (\S+\.dart)').allMatches(_agents))
        match[1]!,
    ];
    expect(targets, isNotEmpty);
    expect(
      targets.where((t) => !File(t).existsSync()),
      isEmpty,
      reason: 'AGENTS.md runs these scripts, which do not exist',
    );
  });
}
