@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the web import graph of the barrel has no native libraries', () {
    final directive = RegExp(
      r"""^(?:import|export)\s+'([^']+)'((?:\s+if\s*\([^)]*\)\s*'[^']+')*)""",
      multiLine: true,
    );
    final webBranch = RegExp(
      r"""if\s*\(dart\.library\.js_interop\)\s*'([^']+)'""",
    );
    final seen = <String>{};
    final native = <String>[];

    void visit(File file) {
      if (!seen.add(file.absolute.path)) return;
      for (final match in directive.allMatches(file.readAsStringSync())) {
        final uri = webBranch.firstMatch(match[2]!)?[1] ?? match[1]!;
        if (const {'dart:io', 'dart:ffi', 'dart:isolate'}.contains(uri)) {
          native.add('${file.path} imports $uri');
        } else if (uri.startsWith('package:searchlight/')) {
          visit(File('lib/${uri.substring('package:searchlight/'.length)}'));
        } else if (!uri.contains(':')) {
          visit(File.fromUri(file.uri.resolve(uri)));
        }
      }
    }

    visit(File('lib/searchlight.dart'));
    expect(seen.length, greaterThan(10));
    expect(native, isEmpty);
  });
}
