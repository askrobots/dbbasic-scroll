// Permission rules in plain words (logic only, no widgets). The policy is
// DRON: allow and deny rules, and (DRON 0.3) require rules, a fence every
// row must be inside. See the object server's docs/permissions-model.md.

/// One rule of GET /permissions/policy.
class PolicyRule {
  final Map<String, dynamic> raw;
  const PolicyRule(this.raw);

  String get effect => '${raw['effect'] ?? 'allow'}'.toLowerCase();
  String get principal => '${raw['principal'] ?? ''}';
  List<String> get actions => _strings(raw['actions'] ?? raw['action']);
  String? get collection => _text(raw['collection']);
  String? get objectId => _text(raw['object_id']);
  String? get package => _text(raw['package']);
  String? get reason => _text(raw['reason']);
  Map<String, dynamic> get rowFilter => raw['row_filter'] is Map
      ? Map<String, dynamic>.from(raw['row_filter'] as Map)
      : const {};
  List<String> get fields => _strings(raw['fields']);
  List<String> get deniedFields => _strings(raw['denied_fields']);

  /// "collection notes", "object site_home", or "everything".
  String get target => collection != null
      ? 'collection $collection'
      : (objectId != null ? 'object $objectId' : 'everything');

  /// What the rule is about, for grouping: a collection or object name.
  String get group => collection ?? objectId ?? '(all)';
}

String? _text(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

List<String> _strings(Object? v) {
  if (v is List) return [for (final x in v) '$x'];
  if (v is String && v.isNotEmpty) return [v];
  return const [];
}

/// The rules of a policy answer ({policy: {rules: [...]}} or {rules}).
List<PolicyRule> policyRules(Map<String, dynamic>? policy) {
  final inner = policy?['policy'] is Map ? policy!['policy'] as Map : policy;
  final rules = inner?['rules'];
  if (rules is! List) return const [];
  return [
    for (final r in rules)
      if (r is Map) PolicyRule(Map<String, dynamic>.from(r)),
  ];
}

/// Who a principal is, in words.
String principalWords(String principal) {
  if (principal == 'public') return 'anyone, signed in or not';
  if (principal == 'registered') return 'every signed-in user';
  if (principal == 'owner') return "the row's owner";
  if (principal == 'owner_fallback') return 'owners (the owner fallback)';
  for (final (prefix, words) in const [
    ('role:', 'users with role'),
    ('user:', 'user'),
    ('account:', 'members of account'),
    ('subscription:', 'subscribers to'),
  ]) {
    if (principal.startsWith(prefix)) {
      return '$words ${principal.substring(prefix.length)}';
    }
  }
  return principal.isEmpty ? 'nobody named' : principal;
}

String _actionsWords(List<String> actions) {
  if (actions.isEmpty) return 'do anything';
  const all = {'create', 'read', 'update', 'delete'};
  if (all.every(actions.contains) && actions.length == 4) {
    return 'read and write';
  }
  if (actions.length == 1) return actions.single;
  return '${actions.sublist(0, actions.length - 1).join(', ')} and '
      '${actions.last}';
}

const _variables = {
  r'$user_id': 'your user id',
  r'$account_id': 'your account',
  r'$accessible_projects': 'a project you can see',
  r'$owned_projects': 'a project you own',
  r'$writable_projects': 'a project you can write',
  r'$shared_records': 'a record shared with you',
  r'$writable_shared_records': 'a record shared with you to write',
};

String _value(Object? v) {
  if (v is String && _variables.containsKey(v)) return _variables[v]!;
  if (v is String && v.startsWith(r'$')) return '$v (unknown variable)';
  if (v is List) return v.map(_value).join(' or ');
  if (v is String) return '"$v"';
  return '$v';
}

String _condition(String field, Object? test) {
  if (test is List) {
    return test.map((t) => _condition(field, t)).join(' and ');
  }
  if (test is Map) {
    final op = '${test['op'] ?? 'eq'}'.toLowerCase();
    final value = test['value'];
    return switch (op) {
      'eq' => '$field = ${_value(value)}',
      'ne' => '$field ≠ ${_value(value)}',
      'in' => '$field is ${_value(value)}',
      'gt' => '$field > ${_value(value)}',
      'gte' => '$field ≥ ${_value(value)}',
      'lt' => '$field < ${_value(value)}',
      'lte' => '$field ≤ ${_value(value)}',
      _ => '$field $op ${_value(value)}',
    };
  }
  return '$field = ${_value(test)}';
}

/// A row filter in words: "account_id = your account and status = "open"".
String filterWords(Map<String, dynamic> filter) =>
    [for (final e in filter.entries) _condition(e.key, e.value)].join(' and ');

/// The rule as one sentence a person can check.
String ruleSentence(PolicyRule r) {
  final who = principalWords(r.principal);
  final what = _actionsWords(r.actions);
  final filter = filterWords(r.rowFilter);
  final window = [
    if (_text(r.raw['valid_from']) case final from?) 'from $from',
    if (_text(r.raw['expires_at']) case final until?) 'until $until',
  ].join(' ');
  final tail = window.isEmpty ? '' : ' ($window)';
  switch (r.effect) {
    case 'require':
      final rows = filter.isEmpty
          ? 'a filter (none written, so no row meets it)'
          : filter;
      return 'Fence on ${r.target} for $who ($what): every row must have '
          '$rows. Grants nothing; a row outside it is refused$tail.';
    case 'deny':
      return 'Deny $who to $what ${r.target}'
          '${filter.isEmpty ? '' : ' for rows where $filter'}$tail.';
    default:
      final only = [
        if (filter.isNotEmpty) 'only rows where $filter',
        if (r.fields.isNotEmpty) 'only fields ${r.fields.join(', ')}',
        if (r.deniedFields.isNotEmpty) 'hiding ${r.deniedFields.join(', ')}',
      ];
      return 'Allow $who to $what ${r.target}'
          '${only.isEmpty ? '' : ', ${only.join(', ')}'}$tail.';
  }
}

/// Rules grouped by what they are about, groups by name; within a group
/// denies, then requires, then allows (the order the engine judges them).
Map<String, List<PolicyRule>> rulesByGroup(Iterable<PolicyRule> rules) {
  int rank(PolicyRule r) => switch (r.effect) {
    'deny' => 0,
    'require' => 1,
    _ => 2,
  };
  final out = <String, List<PolicyRule>>{};
  for (final r in rules) {
    out.putIfAbsent(r.group, () => []).add(r);
  }
  for (final list in out.values) {
    list.sort((a, b) => rank(a).compareTo(rank(b)));
  }
  final keys = out.keys.toList()..sort();
  return {for (final k in keys) k: out[k]!};
}

/// A collection's `permission` summary (GET /collections) in a few words:
/// "3 allow · 1 fence · role_based". Null when it isn't a summary.
String? permissionSummaryWords(Object? summary) {
  if (summary is! Map) return null;
  int? n(String k) => summary[k] is num ? (summary[k] as num).toInt() : null;
  final allow = n('allow_count');
  final deny = n('deny_count');
  final require = n('require_count');
  if (allow == null && deny == null && n('rule_count') == null) return null;
  return [
    '${allow ?? 0} allow',
    if ((deny ?? 0) > 0) '$deny deny',
    if ((require ?? 0) > 0) '$require ${require == 1 ? 'fence' : 'fences'}',
    if (summary['access_mode'] case final String mode) mode,
  ].join(' · ');
}
