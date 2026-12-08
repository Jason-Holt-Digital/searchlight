import 'package:searchlight/searchlight.dart';

String? _input(SearchlightSearchParams params) =>
    (params['query'] as Query?)?.input;

final class TestTracePlugin {
  TestTracePlugin({
    required this.name,
    required this.trace,
    this.includeLoadHooks = false,
  }) : plugin = SearchlightPlugin(
          name: name,
          afterCreate: (_) {
            trace.add('$name:afterCreate');
          },
          beforeInsert: (_, id, __) {
            trace.add('$name:beforeInsert:$id');
          },
          afterInsert: (_, id, __) {
            trace.add('$name:afterInsert:$id');
          },
          beforeSearch: (_, params, __) {
            trace.add('$name:beforeSearch:${_input(params)}');
          },
          afterSearch: (_, params, __, ___) {
            trace.add('$name:afterSearch:${_input(params)}');
          },
          beforeLoad: includeLoadHooks
              ? (_, __) {
                  trace.add('$name:beforeLoad');
                }
              : null,
          afterLoad: includeLoadHooks
              ? (_, __) {
                  trace.add('$name:afterLoad');
                }
              : null,
        );

  final String name;
  final List<String> trace;
  final bool includeLoadHooks;
  final SearchlightPlugin<Object?> plugin;
}
