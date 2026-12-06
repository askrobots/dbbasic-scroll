import 'package:flutter_test/flutter_test.dart';

import 'package:dbbasic_scroll/ops_groups.dart';

void main() {
  Map<String, dynamic> err(String object, String corr, String at) => {
    'kind': 'execution_error',
    'object_id': object,
    'method': 'GET',
    'user_id': 'admin',
    'error_type': 'ObjectNotFoundError',
    'message': 'Object not found: $object',
    'correlation_id': corr,
    'at': at,
  };

  test('the same error repeated becomes one line with a count', () {
    final groups = groupOpsEvents([
      err('nav', 'c1', '2026-12-06T18:43'),
      err('hello', 'c2', '2026-12-06T18:40'),
      err('nav', 'c3', '2026-12-02T12:59'),
      err('nav', 'c4', '2026-12-01T10:00'),
    ]);
    expect(groups.length, 2);
    expect(groups[0].newest['correlation_id'], 'c1');
    expect(groups[0].count, 3);
    expect(groups[0].oldestAt, '2026-12-01T10:00');
    expect(groups[1].newest['object_id'], 'hello');
    expect(groups[1].count, 1);
  });

  test('different users or messages stay apart', () {
    final a = err('nav', 'c1', 't1');
    final b = {...err('nav', 'c2', 't2'), 'user_id': '1'};
    expect(groupOpsEvents([a, b]).length, 2);
  });
}
