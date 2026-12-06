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

  group('method inputs read from the source', () {
    const src = '''
def GET(request):
    return {}

def POST(req, ctx=None):
    step = int(req.get("step", 1))
    label = req.get('label', "hello")
    ratio = req.get("ratio", 0.5)
    dry = req.get("dry_run", False)
    who = req.get("who")
    order = req["order_id"]
    again = req.get("step", 2)
    return {}

def helper(request):
    return request.get("not_post", 9)
''';

    test('names, types, defaults and required, in order', () {
      final inputs = methodInputs(src, 'POST');
      expect(inputs.map((i) => i.name), [
        'step',
        'label',
        'ratio',
        'dry_run',
        'who',
        'order_id',
      ]);
      expect(inputs[0].type, 'integer');
      expect(inputs[0].defaultValue, 1);
      expect(inputs[1].defaultValue, 'hello');
      expect(inputs[2].type, 'number');
      expect(inputs[3].type, 'boolean');
      expect(inputs[4].type, 'text');
      expect(inputs[4].required, isFalse);
      expect(inputs[5].required, isTrue);
      expect(methodInputs(src, 'GET'), isEmpty);
      expect(methodInputs(null, 'POST'), isEmpty);
    });

    test(
      'form values become a typed payload; empty optionals are left out',
      () {
        final inputs = methodInputs(src, 'POST');
        expect(
          formPayload(inputs, {
            'step': '3',
            'label': '',
            'ratio': '1.5',
            'dry_run': 'true',
            'order_id': 'o-1',
          }),
          {'step': 3, 'ratio': 1.5, 'dry_run': true, 'order_id': 'o-1'},
        );
      },
    );
  });
}
