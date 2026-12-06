// Admin → Replication: GET /admin/replication, read-only. Promote, fence and
// rejoin are an operator's acts on the server (python -m object_replication);
// Scroll shows the state and the next step, and changes nothing.

import 'dart:convert';

import 'package:flutter/material.dart';

import 'api.dart';
import 'code_highlight.dart';
import 'data.dart';
import 'replication.dart';

class ReplicationView extends StatefulWidget {
  const ReplicationView({super.key});

  @override
  State<ReplicationView> createState() => _ReplicationViewState();
}

class _ReplicationViewState extends State<ReplicationView> {
  bool _loading = true;
  int? _status;
  String? _error;
  Map<String, dynamic>? _rep;
  Object? _body;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await ScrollAPI().getAdminReplication();
    if (!mounted) return;
    final status = res['status'] as int?;
    final rep = status == 200 ? replicationOf(res['body']) : null;
    // Keep the status bar in step with what this screen shows.
    if (status == 200 || status == 404) ScrollData().replication = rep;
    setState(() {
      _loading = false;
      _status = status;
      _body = res['body'];
      _rep = rep;
      _error = res['error']?.toString();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _status == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final rep = _rep;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _toolbar(rep),
        const Divider(height: 1, color: Colors.white10),
        Expanded(
          child: rep == null
              ? _unavailable()
              : ListView(
                  key: const Key('replication-details'),
                  padding: const EdgeInsets.all(16),
                  children: _details(rep),
                ),
        ),
      ],
    );
  }

  Widget _toolbar(Map<String, dynamic>? rep) {
    final role = rep?['role']?.toString();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const Icon(Icons.sync_alt, size: 18, color: Colors.white54),
          const SizedBox(width: 8),
          const Text(
            'Replication',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          if (role != null) ...[
            const SizedBox(width: 12),
            _chip(_roleLabel(rep!), _roleColor(rep)),
          ],
          if (rep?['epoch'] != null) ...[
            const SizedBox(width: 8),
            _chip('epoch ${rep!['epoch']}', Colors.white38),
          ],
          const Spacer(),
          const Flexible(
            child: Text(
              'Read-only here: promote, fence and rejoin run on the server',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: Colors.white38),
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, size: 18),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
    );
  }

  Widget _unavailable() {
    final (icon, title, detail) = switch (_status) {
      404 => (
        Icons.sync_disabled,
        'Replication is off on this server',
        'It answers /admin/replication only with replication turned on '
            '(DBBASIC_ENABLE_REPLICATION). Older servers don\'t have it at all.',
      ),
      401 || 403 => (
        Icons.lock_outline,
        'Locked: replication status needs the admin token',
        'Connect with the server\'s admin token to see it.',
      ),
      503 => (
        Icons.warning_amber_rounded,
        'Replication state can\'t be read right now',
        serverProblemMessage(_body) ?? 'The server answered 503; try again.',
      ),
      null => (
        Icons.cloud_off,
        'Couldn\'t reach the server',
        _error ?? 'No answer.',
      ),
      _ => (
        Icons.error_outline,
        'Unexpected answer (HTTP $_status)',
        _bodyText(_body),
      ),
    };
    return Center(
      key: const Key('replication-unavailable'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 36, color: Colors.white38),
            const SizedBox(height: 10),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.white38),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _details(Map<String, dynamic> rep) {
    final notice = replicationNotice(rep);
    final role = rep['role'];
    final follower = rep['follower'] == true;
    return [
      if (notice != null) _banner(notice),
      _section('This server', [
        _row('Role', _roleLabel(rep)),
        _row('Epoch', rep['epoch']),
        _row('Collections', _list(rep['collections'])),
        if (!follower) ...[
          _row('Journal', _journal(rep)),
          if (rep['epoch_started_after_seq'] != null)
            _row('Epoch started after entry', rep['epoch_started_after_seq']),
          if (rep.containsKey('row_reactions'))
            _row(
              'Mail, connectors, timed transitions',
              rep['row_reactions'] == 'held' ? 'held' : 'running',
            ),
          if (rep['no_peers_warning'] case final String warning)
            _row('Can\'t be fenced', warning),
        ],
      ]),
      if (rep['probe'] case final Map probe) _probeSection(probe),
      if (follower) _followerSection(rep),
      if (role == 'fenced') _fencedSection(rep),
      if (rep['split_primary'] case final split?
          when split != false && !(split is Map && split.isEmpty))
        _mapSection('Two primaries', split),
      if (rep['promotion'] case final Map<String, dynamic> promotion)
        _mapSection('Last promotion', promotion),
      _rawSection(rep),
    ];
  }

  /// The peer probe (object server 0710db3): whether this box asks its peers
  /// if one replaced it, and what they said.
  Widget _probeSection(Map probe) {
    if (probe['configured'] != true) {
      return _section('Peer check', [
        _row('Peers', 'none configured (DBBASIC_REPLICATION_PEERS)'),
        if (probe['problem'] case final String p) _row('Problem', p),
      ]);
    }
    final peers = probe['last_peers'] is Map
        ? probe['last_peers'] as Map
        : const {};
    return _section('Peer check', [
      _row('Peers', _list(probe['peers'])),
      _row('Every', '${probe['interval_seconds'] ?? '?'} s'),
      _row('Last run', probe['last_run_at'] ?? 'never'),
      _row(
        'Result',
        '${probe['last_result'] ?? 'none'}: '
            '${probeResultText(probe['last_result'])}',
      ),
      if (probe['problem'] case final String p when p.isNotEmpty)
        _row('Problem', p),
      for (final e in peers.entries)
        if (e.value is Map)
          _row(
            e.key.toString(),
            [
              (e.value as Map)['outcome'],
              if ((e.value as Map)['role'] != null) (e.value as Map)['role'],
              if ((e.value as Map)['epoch'] != null)
                'epoch ${(e.value as Map)['epoch']}',
              if ((e.value as Map)['detail'] != null)
                (e.value as Map)['detail'],
            ].join(' · '),
          ),
    ]);
  }

  Widget _followerSection(Map<String, dynamic> rep) {
    final state = rep['state'];
    return _section('Following', [
      _row('Primary', rep['primary'] ?? 'unknown'),
      _row('State', '${state ?? 'none'}: ${followerStateText(state)}'),
      _row('Position', _position(rep)),
      _row('Behind by', _lag(rep)),
      _row(
        'Last good pull',
        _ago(rep['last_ok_at'], rep['seconds_since_last_ok']),
      ),
      _row('Last entry stored', rep['last_applied_at']),
      if (rep['next_attempt_in'] != null)
        _row('Next try in', '${rep['next_attempt_in']} s'),
      _row('Failures', rep['failures']),
      _row('Reseeds', rep['reseeds']),
      if (rep['last_error'] != null) _row('Last error', rep['last_error']),
      if (rep['divergence'] case final Map<String, dynamic> d)
        _row('Divergence', _divergence(d)),
      if (rep['schema_mismatch'] case final Map<String, dynamic> d)
        _row('Schema mismatch', _divergence(d)),
      _row('Last digest check', rep['last_digest_at']),
    ]);
  }

  Widget _fencedSection(Map<String, dynamic> rep) {
    final by = rep['fenced_by'] is Map ? rep['fenced_by'] as Map : const {};
    final aside = rep['set_aside'] is Map ? rep['set_aside'] as Map : const {};
    final exact = aside['exact'] == true;
    return _section('Replaced as primary', [
      _row('New primary', by['primary'] ?? 'unknown'),
      _row('Its epoch', by['epoch']),
      _row('Fenced by', by['how']),
      _row(
        'Writes set aside',
        aside.isEmpty
            ? 'none recorded'
            : aside['count'] == 0
            ? 'none (no writes landed after the new primary took over)'
            : '${aside['count'] ?? '?'} '
                  '(entries ${aside['first_seq'] ?? '?'}–${aside['last_seq'] ?? '?'})'
                  '${exact ? ', exact copy' : ', NOT exact: compare by hand'}',
      ),
      if (aside['problems'] case final List problems when problems.isNotEmpty)
        _row('Set-aside problems', problems.join('\n')),
      _row(
        'Next step',
        'Read the set-aside (replication/set-aside/ on this server), re-enter '
            'what\'s needed on the new primary, then rejoin this server as its '
            'follower: python -m object_replication rejoin --base-dir <data dir> '
            '--primary ${by['primary'] ?? '<new primary URL>'}',
      ),
    ]);
  }

  Widget _mapSection(String title, Object? value) => _section(title, [
    if (value is Map)
      for (final e in value.entries) _row(e.key.toString(), e.value)
    else
      _row('Detail', value),
  ]);

  Widget _rawSection(Map<String, dynamic> rep) => Theme(
    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
    child: Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text(
          'Everything the server sent',
          style: TextStyle(fontSize: 12, color: Colors.white54),
        ),
        children: [
          CodeText(
            const JsonEncoder.withIndent('  ').convert(rep),
            style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
          ),
        ],
      ),
    ),
  );

  // --- pieces ---

  Widget _banner(ReplicationNotice notice) {
    final color = switch (notice.level) {
      ReplicationLevel.info => Colors.lightBlueAccent,
      ReplicationLevel.warning => Colors.orange,
      ReplicationLevel.problem => Colors.redAccent,
    };
    return Container(
      key: const Key('replication-banner'),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(notice.text, style: TextStyle(color: color)),
    );
  }

  Widget _section(String title, List<Widget> rows) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Colors.white70,
          ),
        ),
        const SizedBox(height: 6),
        ...rows,
      ],
    ),
  );

  Widget _row(String label, Object? value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 200,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: Colors.white38),
          ),
        ),
        Expanded(
          child: SelectableText(
            value == null || value == '' ? '—' : value.toString(),
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    ),
  );

  Widget _chip(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      border: Border.all(color: color.withValues(alpha: 0.6)),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(text, style: TextStyle(fontSize: 11, color: color)),
  );
}

String _roleLabel(Map<String, dynamic> rep) {
  if (rep['role'] == 'fenced') return 'fenced (old primary)';
  if (rep['follower'] == true) return 'follower';
  return rep['role']?.toString() ?? 'primary';
}

Color _roleColor(Map<String, dynamic> rep) {
  final notice = replicationNotice(rep);
  if (notice != null && notice.level != ReplicationLevel.info) {
    return notice.level == ReplicationLevel.problem
        ? Colors.redAccent
        : Colors.orange;
  }
  return rep['follower'] == true ? Colors.lightBlueAccent : Colors.green;
}

String _list(Object? v) =>
    v is List ? (v.isEmpty ? 'none' : v.join(', ')) : (v?.toString() ?? '—');

String _journal(Map<String, dynamic> rep) {
  final bytes = rep['journal_bytes'];
  return 'entries ${rep['oldest_seq'] ?? '?'}–${rep['head_seq'] ?? '?'}'
      '${bytes is num ? ', ${_size(bytes)}' : ''}';
}

String _position(Map<String, dynamic> rep) =>
    'entry ${rep['seq'] ?? '?'} of the primary\'s ${rep['primary_head_seq'] ?? '?'}';

String _lag(Map<String, dynamic> rep) {
  final entries = rep['lag_entries'];
  final seconds = rep['lag_seconds'];
  if (entries == 0 && seconds == 0) return 'nothing (caught up)';
  final parts = [
    if (entries != null) '$entries entries',
    if (seconds != null) '${seconds}s since last caught up',
  ];
  return parts.isEmpty ? 'unknown' : parts.join(', ');
}

String _ago(Object? at, Object? seconds) {
  if (at == null) return 'never';
  return seconds is num ? '$at (${seconds}s ago)' : at.toString();
}

String _divergence(Map<String, dynamic> d) =>
    '${d['kind'] ?? '?'} at entry ${d['seq'] ?? '?'}'
    '${d['stream'] != null ? ' in ${d['stream']}' : ''}'
    '${d['id'] != null ? ', record ${d['id']}' : ''}'
    '${d['at'] != null ? ' (${d['at']})' : ''}';

String _size(num bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

String _bodyText(Object? body) {
  if (body is Map && body['error'] != null) return body['error'].toString();
  return body?.toString() ?? '';
}
