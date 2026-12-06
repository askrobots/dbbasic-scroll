import 'package:flutter/material.dart';

import 'policy_rules.dart';

/// The policy's rules, read-only, grouped by collection or object, each said
/// in one sentence. Require rules (DRON 0.3) are marked as fences.
class PolicyRulesCard extends StatefulWidget {
  final List<PolicyRule> rules;
  const PolicyRulesCard({super.key, required this.rules});

  @override
  State<PolicyRulesCard> createState() => _PolicyRulesCardState();
}

class _PolicyRulesCardState extends State<PolicyRulesCard> {
  String _filter = 'all'; // all | require | deny | allow
  String _search = '';

  static Color effectColor(String effect) => switch (effect) {
    'require' => Colors.amber,
    'deny' => Colors.redAccent,
    _ => Colors.green,
  };

  static IconData effectIcon(String effect) => switch (effect) {
    'require' => Icons.fence_outlined,
    'deny' => Icons.block_outlined,
    _ => Icons.check_circle_outline,
  };

  @override
  Widget build(BuildContext context) {
    final rules = widget.rules;
    int count(String e) => rules.where((r) => r.effect == e).length;
    final requires = count('require');
    final q = _search.toLowerCase();
    final shown = rules.where((r) {
      if (_filter != 'all' && r.effect != _filter) return false;
      if (q.isEmpty) return true;
      return ruleSentence(r).toLowerCase().contains(q) ||
          (r.reason ?? '').toLowerCase().contains(q) ||
          (r.package ?? '').toLowerCase().contains(q) ||
          r.group.toLowerCase().contains(q);
    });
    final groups = rulesByGroup(shown);

    return Container(
      key: const Key('policy-rules'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.rule_outlined, size: 18, color: Colors.purple),
              const SizedBox(width: 8),
              Text('Rules', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(width: 8),
              Text(
                'GET /permissions/policy · read-only',
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.white38,
                  fontFamily: 'Menlo',
                ),
              ),
              const Spacer(),
              SizedBox(
                width: 220,
                height: 32,
                child: TextField(
                  key: const Key('policy-rules-search'),
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 16),
                    hintText: 'Find a collection, package…',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) => setState(() => _search = v.trim()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            children: [
              for (final (key, label) in [
                ('all', 'All ${rules.length}'),
                ('require', 'Fences $requires'),
                ('deny', 'Deny ${count('deny')}'),
                ('allow', 'Allow ${count('allow')}'),
              ])
                ChoiceChip(
                  key: Key('policy-rules-filter-$key'),
                  label: Text(label, style: const TextStyle(fontSize: 12)),
                  selected: _filter == key,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _filter = key),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            requires == 0
                ? 'Order the server checks: deny, then the access mode and '
                      'allow rules, then the owner fallback. Admin roles skip '
                      'all of it.'
                : 'Order the server checks: deny, then fences (require: every '
                      'row must be inside, whoever allows it), then the access '
                      'mode and allow rules, then the owner fallback. Admin '
                      'roles skip all of it.',
            style: const TextStyle(fontSize: 11, color: Colors.white54),
          ),
          const SizedBox(height: 8),
          if (groups.isEmpty)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                'No rules match.',
                style: TextStyle(fontSize: 12, color: Colors.white38),
              ),
            ),
          for (final entry in groups.entries)
            Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                key: Key('policy-rules-group-${entry.key}'),
                dense: true,
                tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                initiallyExpanded:
                    q.isNotEmpty ||
                    entry.value.any((r) => r.effect == 'require'),
                title: Row(
                  children: [
                    Text(
                      entry.key,
                      style: const TextStyle(fontSize: 13, fontFamily: 'Menlo'),
                    ),
                    const SizedBox(width: 8),
                    for (final e in const ['require', 'deny', 'allow'])
                      if (entry.value.where((r) => r.effect == e).length
                          case final n when n > 0)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                effectIcon(e),
                                size: 13,
                                color: effectColor(e),
                              ),
                              const SizedBox(width: 2),
                              Text(
                                '$n',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: effectColor(e),
                                ),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
                children: [
                  for (final (i, r) in entry.value.indexed) _ruleRow(r, i),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _ruleRow(PolicyRule r, int index) {
    final color = effectColor(r.effect);
    return Container(
      key: Key('policy-rule-${r.group}-$index'),
      margin: const EdgeInsets.fromLTRB(8, 0, 4, 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: r.effect == 'require' ? 0.10 : 0.05),
        borderRadius: BorderRadius.circular(6),
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(effectIcon(r.effect), size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  ruleSentence(r),
                  style: const TextStyle(fontSize: 12.5),
                ),
                if (r.reason != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      'Why: ${r.reason}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Colors.white60,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    [
                      r.effect,
                      r.principal,
                      if (r.package != null)
                        'from ${r.package}'
                      else
                        'written by an operator',
                    ].join(' · '),
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: Colors.white38,
                      fontFamily: 'Menlo',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
