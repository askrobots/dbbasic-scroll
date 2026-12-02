// Server-wide problems the object server reports as a 503 with a `code`
// (permission enforcement, object server 2046b8c+). The bodies below are
// what a real server sent from the local sandbox.

import 'package:flutter_test/flutter_test.dart';

import 'package:dbbasic_scroll/api.dart';

void main() {
  group('serverProblemMessage', () {
    test('broken permission policy: says who is refused and how to fix', () {
      final text = serverProblemMessage({
        'status': 'error',
        'error':
            'Permissions are temporarily unavailable; the operator has been '
            'alerted.',
        'code': 'permission_policy_unavailable',
      });
      expect(text, contains('permission policy'));
      expect(text, contains('admin token'));
      expect(text, contains('PUT /permissions/policy'));
    });

    test('identity store down: sign-ins, with the retry hint', () {
      final text = serverProblemMessage({
        'status': 'error',
        'error': 'Sign-in is temporarily unavailable. Try again shortly.',
        'code': 'identity_store_unavailable',
        'retry_after': 5,
      });
      expect(text, contains('sign-ins'));
      expect(text, contains('retry in 5s'));
    });

    test('identity store down without retry_after still reads cleanly', () {
      final text = serverProblemMessage({'code': 'identity_store_unavailable'});
      expect(text, isNotNull);
      expect(text, isNot(contains('retry in')));
    });

    test('anything else is not a server-wide problem', () {
      expect(serverProblemMessage(null), isNull);
      expect(serverProblemMessage('Service Unavailable'), isNull);
      expect(
        serverProblemMessage({'status': 'error', 'error': 'busy'}),
        isNull,
      );
      expect(serverProblemMessage({'code': 'something_else'}), isNull);
    });
  });

  test('httpFailure(503) explains instead of a bare status', () {
    final text = httpFailure(503);
    expect(text, contains('HTTP 503'));
    expect(text, contains('status bar'));
  });

  test('a 503 is never mistaken for an expired sign-in', () {
    for (final kind in CredentialKind.values) {
      expect(
        classifyAuthFailure(503, 'http://127.0.0.1/collections/x', kind),
        AuthSignal.none,
      );
    }
  });
}
