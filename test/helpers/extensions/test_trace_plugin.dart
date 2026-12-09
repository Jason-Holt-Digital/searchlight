import 'package:searchlight/searchlight.dart';

String? _input(SearchlightSearchParams params) =>
    (params['query'] as Query?)?.input;

final class TestTracePlugin {
  TestTracePlugin({
    required this.name,
    required this.trace,
  }) : plugin = SearchlightPlugin(
         name: name,
         afterCreate: (_) {
           trace.add('$name:afterCreate');
         },
         beforeInsert: (_, id, _) {
           trace.add('$name:beforeInsert:$id');
         },
         afterInsert: (_, id, _) {
           trace.add('$name:afterInsert:$id');
         },
         beforeSearch: (_, params, _) {
           trace.add('$name:beforeSearch:${_input(params)}');
         },
         afterSearch: (_, params, _, _) {
           trace.add('$name:afterSearch:${_input(params)}');
         },
       );

  final String name;
  final List<String> trace;
  final SearchlightPlugin<Object?> plugin;
}
