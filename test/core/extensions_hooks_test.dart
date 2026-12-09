import 'package:searchlight/searchlight.dart';
import 'package:test/test.dart';

void main() {
  test('every hook runs, in plugin order, from a database operation', () {
    final calls = <String>[];
    SearchlightPlugin<Object?> plugin(String name) {
      void add(String hook) => calls.add('$name:$hook');
      return SearchlightPlugin(
        name: name,
        afterCreate: (_) => add('afterCreate'),
        beforeInsert: (_, __, ___) => add('beforeInsert'),
        afterInsert: (_, __, ___) => add('afterInsert'),
        beforeRemove: (_, __, ___) => add('beforeRemove'),
        afterRemove: (_, __, ___) => add('afterRemove'),
        beforeUpdate: (_, __, ___) => add('beforeUpdate'),
        afterUpdate: (_, __, ___) => add('afterUpdate'),
        beforeUpsert: (_, __, ___) => add('beforeUpsert'),
        afterUpsert: (_, __, ___) => add('afterUpsert'),
        afterInsertMultiple: (_, __) => add('afterInsertMultiple'),
        beforeRemoveMultiple: (_, __) => add('beforeRemoveMultiple'),
        afterRemoveMultiple: (_, __) => add('afterRemoveMultiple'),
        beforeUpdateMultiple: (_, __) => add('beforeUpdateMultiple'),
        afterUpdateMultiple: (_, __) => add('afterUpdateMultiple'),
        beforeUpsertMultiple: (_, __) => add('beforeUpsertMultiple'),
        afterUpsertMultiple: (_, __) => add('afterUpsertMultiple'),
        beforeSearch: (_, __, ___) => add('beforeSearch'),
        afterSearch: (_, __, ___, ____) => add('afterSearch'),
      );
    }

    Searchlight.create(
      schema: Schema({'title': const TypedField(SchemaType.string)}),
      plugins: [plugin('a'), plugin('b')],
    )
      ..insert({'id': '1', 'title': 'one'})
      ..update('1', {'id': '1', 'title': 'uno'})
      ..upsert({'id': '1', 'title': 'one'})
      ..remove('1')
      ..insertMultiple([
        {'id': '2', 'title': 'two'},
      ])
      ..updateMultiple(
        ['2'],
        [
          {'id': '2', 'title': 'dos'},
        ],
      )
      ..upsertMultiple([
        {'id': '2', 'title': 'two'},
      ])
      ..removeMultiple(['2'])
      ..search(query: Query.parse('two'));

    final hooks = {for (final call in calls) call.substring(2)};
    expect(hooks, hasLength(18));
    for (final hook in hooks) {
      final a = calls.indexOf('a:$hook');
      expect(a, isNonNegative, reason: 'a:$hook');
      expect(a, lessThan(calls.indexOf('b:$hook')), reason: hook);
    }
  });
}
