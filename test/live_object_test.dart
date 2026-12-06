import 'package:flutter_test/flutter_test.dart';

import 'package:dbbasic_scroll/live_object.dart';

void main() {
  const source = '''
"""Demo counter (made-up)."""

def GET(request):
    return {"count": 0}

def tick(request):
    pass

def _helper():
    pass

def POST(request):
    def inner(x):
        return x
    return {}
''';

  test('runnable methods are the HTTP verbs the source defines', () {
    expect(objectMethods(source), ['GET', 'POST']);
    expect(otherMethods(source), ['tick']);
    expect(objectMethods(null), ['GET', 'POST']);
    expect(objectMethods('x = 1'), ['GET']);
  });

  test('changed state keys: new, different and removed', () {
    expect(changedStateKeys(null, {'a': 1}), isEmpty); // first read
    expect(
      changedStateKeys(
        {'count': 2, 'same': 'x', 'gone': 1},
        {'count': 3, 'same': 'x', 'new': true},
      ),
      {'count', 'gone', 'new'},
    );
  });

  test('new log lines by entry id', () {
    final a = {'entry_id': 'a', 'message': 'one'};
    final b = {'entry_id': 'b', 'message': 'two'};
    expect(newLogIds([a], [a, b]), {'b'});
    expect(newLogIds([a, b], [a, b]), isEmpty);
  });

  test('log extras skip the fixed and empty columns', () {
    expect(
      logExtraFields({
        'entry_id': 'x',
        'correlation_id': 'c',
        'timestamp': 't',
        'level': 'INFO',
        'message': 'counted',
        'method': '',
        'count': '3',
        'step': '1',
      }),
      {'count': '3', 'step': '1'},
    );
  });

  test('polls fast while things change, slower when quiet or unfocused', () {
    expect(pollInterval(quietPolls: 0, focused: true).inSeconds, 2);
    expect(pollInterval(quietPolls: 20, focused: true).inSeconds, 6);
    expect(pollInterval(quietPolls: 0, focused: false).inSeconds, 10);
  });

  test('log times in local time', () {
    final local = DateTime.utc(2026, 12, 6, 19, 43, 21).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    expect(
      logTimeText('2026-12-06T19:43:21.598Z'),
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}',
    );
    expect(logTimeText('soon'), 'soon');
  });
}
