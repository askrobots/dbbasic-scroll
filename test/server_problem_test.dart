// Server-wide problems the object server reports as a 503 with a `code`
// (permission enforcement, object server 2046b8c+). The bodies below are
// what a real server sent from the local sandbox.

import 'package:flutter_test/flutter_test.dart';

import 'package:dbbasic_scroll/api.dart';
import 'package:dbbasic_scroll/data.dart';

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

  // Shapes the admin token gets from object server 1ebd11f+ while the
  // policy file is broken (measured in the local sandbox).
  group('broken policy, admin view', () {
    final data = ScrollData();
    tearDown(() {
      data.permissionsPolicy = null;
      data.adminStatus = null;
    });

    test('GET /permissions/policy error + raw are surfaced, not a policy', () {
      data.permissionsPolicy = {
        'status': 'ok',
        'policy': null,
        'error': 'Permission policy file contains invalid JSON',
        'raw': '{ broken',
        'raw_truncated': false,
      };
      expect(data.permissionsPolicyError, contains('invalid JSON'));
      expect(data.permissionsPolicyRaw, '{ broken');
      expect(data.permissionsPolicyRawTruncated, isFalse);
      // The reply describes the file; it must not be read as the policy.
      expect(data.effectivePermissionsPolicy.containsKey('raw'), isFalse);
    });

    test('unreadable file: error without raw', () {
      data.permissionsPolicy = {
        'status': 'ok',
        'policy': null,
        'error': 'Permission policy file could not be read',
      };
      expect(data.permissionsPolicyError, contains('could not be read'));
      expect(data.permissionsPolicyRaw, isNull);
    });

    test('a healthy policy has no error', () {
      data.permissionsPolicy = {
        'status': 'ok',
        'policy': {'access_mode': 'role_based', 'rules': []},
      };
      expect(data.permissionsPolicyError, isNull);
      expect(data.permissionsPolicyRaw, isNull);
    });

    test('alerts and null inventory counts read as unavailable, not zero', () {
      data.adminStatus = {
        'alerts': [
          'Permission policy file is invalid: Permission policy file '
              'contains invalid JSON. Non-admin requests get 503 '
              'permission_policy_unavailable while enforcement is on',
        ],
        'inventory': {
          'collections': null,
          'schemas': null,
          'packages': 63,
          'objects': 19,
          'unavailable': ['collections', 'schemas'],
        },
      };
      expect(data.adminAlerts, hasLength(1));
      expect(data.adminAlerts.first, startsWith('Permission policy file'));
      final entries = {for (final e in data.inventoryEntries) e.key: e.value};
      expect(entries['collections'], 'unavailable');
      expect(entries['schemas'], 'unavailable');
      expect(entries['packages'], 63);
      expect(entries.containsKey('unavailable'), isFalse);
      expect(data.inventoryCount('collections'), isNull);
    });
  });
}
