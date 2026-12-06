import 'package:dbbasic_scroll/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a fence refusal quotes the rule reason', () {
    final text = requestFailure({
      'status': 403,
      'body': {
        'status': 'error',
        'error': 'signed-in users stay inside their own notes',
        'code': 'forbidden',
      },
    });
    expect(
      text,
      startsWith(
        'Refused by the permission policy (403): signed-in users stay '
        'inside their own notes',
      ),
    );
    expect(text, contains('Permissions › Rules'));
  });

  test('refused fields are named', () {
    final text = requestFailure({
      'status': 403,
      'body': {
        'error': "Record field 'margin' is not editable for this subject",
        'code': 'forbidden',
        'denied_fields': ['margin'],
      },
    });
    expect(text, contains('Fields: margin.'));
  });

  test('a 403 without the forbidden code keeps the old wording', () {
    expect(
      requestFailure({'status': 403, 'body': null}),
      startsWith('Not enabled or not permitted'),
    );
  });

  test('a 503 with a documented code says what is down', () {
    expect(
      requestFailure({
        'status': 503,
        'body': {'code': 'permission_policy_unavailable', 'error': 'x'},
      }),
      startsWith("Server's permission policy can't be read"),
    );
  });

  test('404 explains that unreadable records look missing', () {
    expect(
      requestFailure({
        'status': 404,
        'body': {'error': 'Record not found: notes/abc'},
      }),
      contains('may not read also answers 404'),
    );
  });

  test('other failures add what the server said; no answer at all', () {
    expect(
      requestFailure({
        'status': 400,
        'body': {'error': "Record field 'content' is required"},
      }),
      "HTTP 400: Record field 'content' is required.",
    );
    expect(
      requestFailure({'error': 'Connection refused'}),
      "Couldn't reach the server: Connection refused",
    );
  });
}
