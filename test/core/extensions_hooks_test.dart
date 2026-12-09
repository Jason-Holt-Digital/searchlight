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
        beforeInsert: (_, _, _) => add('beforeInsert'),
        afterInsert: (_, _, _) => add('afterInsert'),
        beforeRemove: (_, _, _) => add('beforeRemove'),
        afterRemove: (_, _, _) => add('afterRemove'),
        beforeUpdate: (_, _, _) => add('beforeUpdate'),
        afterUpdate: (_, _, _) => add('afterUpdate'),
        beforeUpsert: (_, _, _) => add('beforeUpsert'),
        afterUpsert: (_, _, _) => add('afterUpsert'),
        afterInsertMultiple: (_, _) => add('afterInsertMultiple'),
        beforeRemoveMultiple: (_, _) => add('beforeRemoveMultiple'),
        afterRemoveMultiple: (_, _) => add('afterRemoveMultiple'),
        beforeUpdateMultiple: (_, _) => add('beforeUpdateMultiple'),
        afterUpdateMultiple: (_, _) => add('afterUpdateMultiple'),
        beforeUpsertMultiple: (_, _) => add('beforeUpsertMultiple'),
        afterUpsertMultiple: (_, _) => add('afterUpsertMultiple'),
        beforeSearch: (_, _, _) => add('beforeSearch'),
        afterSearch: (_, _, _, _) => add('afterSearch'),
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
