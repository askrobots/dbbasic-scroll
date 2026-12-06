import 'package:dbbasic_scroll/policy_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final policy = {
    'status': 'ok',
    'policy': {
      'rules': [
        {
          'effect': 'allow',
          'principal': 'registered',
          'actions': ['read'],
          'collection': 'notes',
          'row_filter': {'owner_id': r'$user_id'},
          'package': 'app-notes',
        },
        {
          'effect': 'require',
          'principal': 'registered',
          'actions': ['create', 'read', 'update', 'delete'],
          'collection': 'invoices',
          'row_filter': {'account_id': r'$account_id'},
          'reason': 'every signed-in user works inside their own account',
        },
        {
          'effect': 'deny',
          'principal': 'public',
          'actions': ['delete'],
          'collection': 'invoices',
          'row_filter': {
            'status': {
              'op': 'in',
              'value': ['paid', 'void'],
            },
          },
        },
        {
          'effect': 'allow',
          'principal': 'public',
          'actions': ['execute'],
          'object_id': 'site_home',
        },
      ],
    },
  };

  test('rules are read from {policy: {rules}}', () {
    expect(policyRules(policy).length, 4);
    expect(policyRules(null), isEmpty);
    expect(policyRules({'policy': null}), isEmpty);
  });

  test('a require reads as a fence that grants nothing', () {
    final r = policyRules(policy)[1];
    expect(
      ruleSentence(r),
      'Fence on collection invoices for every signed-in user (read and '
      'write): every row must have account_id = your account. Grants '
      'nothing; a row outside it is refused.',
    );
  });

  test('allow, deny and object rules in words', () {
    final rules = policyRules(policy);
    expect(
      ruleSentence(rules[0]),
      'Allow every signed-in user to read collection notes, only rows where '
      'owner_id = your user id.',
    );
    expect(
      ruleSentence(rules[2]),
      'Deny anyone, signed in or not to delete collection invoices for rows '
      'where status is "paid" or "void".',
    );
    expect(
      ruleSentence(rules[3]),
      'Allow anyone, signed in or not to execute object site_home.',
    );
  });

  test('groups by target; deny, then require, then allow', () {
    final groups = rulesByGroup(policyRules(policy));
    expect(groups.keys, ['invoices', 'notes', 'site_home']);
    expect(groups['invoices']!.map((r) => r.effect), ['deny', 'require']);
  });

  test('a misspelt variable is called out', () {
    expect(
      filterWords({'account_id': r'$acount_id'}),
      r'account_id = $acount_id (unknown variable)',
    );
    expect(principalWords('role:manager'), 'users with role manager');
  });

  test('a collection permission summary in words', () {
    expect(
      permissionSummaryWords({
        'access_mode': 'role_based',
        'rule_count': 4,
        'allow_count': 3,
        'deny_count': 0,
        'require_count': 1,
      }),
      '3 allow · 1 fence · role_based',
    );
    expect(
      permissionSummaryWords({'allow_count': 2, 'deny_count': 1}),
      '2 allow · 1 deny',
    );
    expect(permissionSummaryWords('x'), isNull);
  });
}
