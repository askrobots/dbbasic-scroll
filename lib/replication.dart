// Replication (object server 952d654+): what this box is (primary, follower,
// fenced old primary) and whether anything needs a person. Pure functions
// over the server's answers, so they are unit-tested with real bodies.
//
// Sources: GET /admin/replication (admin only; 404 when replication is off),
// and the 409 a write gets on a box that doesn't take it.

/// How loudly to show a replication notice.
enum ReplicationLevel { info, warning, problem }

class ReplicationNotice {
  final ReplicationLevel level;
  final String text;
  const ReplicationNotice(this.level, this.text);

  @override
  String toString() => '${level.name}: $text';
}

/// The `replication` object out of a GET /admin/replication answer, or null.
Map<String, dynamic>? replicationOf(Object? body) {
  if (body is! Map) return null;
  final rep = body['replication'];
  return rep is Map<String, dynamic> ? rep : null;
}

String _primaryName(Object? url) =>
    url is String && url.isNotEmpty ? url : 'an unknown primary';

/// Plain words for a follower's pull `state` (see the contract's table).
String followerStateText(Object? state) => switch (state) {
  'ok' => 'up to date',
  'reseeding' => 'copying everything from the primary again',
  'diverged' =>
    'stopped: a record here differs from the primary; a person must look, '
        'then ask for a reseed',
  'schema_mismatch' =>
    'stopped: this server\'s schema differs from the primary\'s; install the '
        'same packages, then ask for a reseed',
  'unauthorized' =>
    'the primary refused this server\'s replication key; retrying every minute',
  'unreachable' => 'can\'t reach the primary; retrying',
  'not_primary' =>
    'the server it follows says it is no longer the primary; it was probably '
        'replaced, so rejoin this one to the new primary',
  'rejected' => 'the primary\'s answer didn\'t check out; retrying',
  'misconfigured' =>
    'not set up correctly (key file, existing data or state file); an '
        'operator must fix it',
  'local_error' => 'a write on this server\'s own disk failed; retrying',
  null => 'no pull yet',
  _ => state.toString(),
};

const _stoppedStates = {'diverged', 'schema_mismatch', 'misconfigured'};
const _troubledStates = {
  'unauthorized',
  'unreachable',
  'not_primary',
  'rejected',
  'local_error',
};

/// The primary a collection is a read-only copy of on this server (a
/// follower, or a fenced old primary, that replicates it), or null when
/// this server takes writes for it. The value is the primary's URL, or ''
/// when the server doesn't know it.
String? readOnlyCopyOf(Map<String, dynamic>? rep, String collection) {
  if (rep == null) return null;
  final role = rep['role'];
  if (role != 'follower' && role != 'fenced') return null;
  final collections = rep['collections'];
  if (collections is! List || !collections.contains(collection)) return null;
  return '${rep['primary'] ?? rep['fenced_by'] ?? ''}';
}

/// One line for the status bar, or null when there is nothing to say (a
/// primary with replication running normally, or replication off).
ReplicationNotice? replicationNotice(Map<String, dynamic>? rep) {
  if (rep == null) return null;
  final role = rep['role'];
  if (role == 'fenced') {
    final by = rep['fenced_by'];
    final primary = by is Map ? by['primary'] : null;
    return ReplicationNotice(
      ReplicationLevel.problem,
      'Read-only: this server was replaced as primary by '
      '${_primaryName(primary)}. Make changes there.',
    );
  }
  if (rep['follower'] == true || role == 'follower') {
    final state = rep['state'];
    final primary = _primaryName(rep['primary']);
    if (_stoppedStates.contains(state)) {
      return ReplicationNotice(
        ReplicationLevel.problem,
        'Copy of $primary has ${followerStateText(state)}',
      );
    }
    if (_troubledStates.contains(state)) {
      return ReplicationNotice(
        ReplicationLevel.warning,
        'Copy of $primary: ${followerStateText(state)}',
      );
    }
    return ReplicationNotice(
      ReplicationLevel.info,
      'Read-only copy of $primary (replicated collections)',
    );
  }
  final probe = rep['probe'] is Map ? rep['probe'] as Map : const {};
  if (probe['last_result'] == 'newer_primary') {
    final newer = _newerPeer(probe);
    return ReplicationNotice(
      ReplicationLevel.problem,
      'Writes held: ${newer ?? 'a peer'} answered as a newer primary. Fence '
      'this server if that is right; otherwise fix DBBASIC_REPLICATION_PEERS.',
    );
  }
  final split = rep['split_primary'];
  if (split != null && split != false && !(split is Map && split.isEmpty)) {
    return const ReplicationNotice(
      ReplicationLevel.problem,
      'Two primaries: another server says it is primary of the same epoch. '
      'Stop one, fence it and rejoin it.',
    );
  }
  // A probe that can't run, or has stopped (daemon down?), means nothing can
  // fence this box if it was replaced.
  final probeProblem = probe['problem'];
  if (probeProblem is String && probeProblem.isNotEmpty) {
    return ReplicationNotice(
      ReplicationLevel.problem,
      'Peer check failing: $probeProblem',
    );
  }
  final noPeers = rep['no_peers_warning'];
  if (noPeers is String && noPeers.isNotEmpty) {
    return ReplicationNotice(
      ReplicationLevel.warning,
      'Can\'t be fenced: it has followers but no peers to check '
      '(DBBASIC_REPLICATION_PEERS). $noPeers',
    );
  }
  if (rep['row_reactions'] == 'held') {
    return const ReplicationNotice(
      ReplicationLevel.warning,
      'Promoted: mail, connectors and timed transitions are held until an '
      'operator checks the old primary\'s set-aside and releases them.',
    );
  }
  return null;
}

/// "URL (epoch N)" of the peer that answered as a newer primary, if named.
String? _newerPeer(Map probe) {
  final peers = probe['last_peers'];
  if (peers is! Map) return null;
  for (final e in peers.entries) {
    final v = e.value;
    if (v is Map && v['outcome'] == 'newer_primary') {
      return v['epoch'] is int ? '${e.key} (epoch ${v['epoch']})' : '${e.key}';
    }
  }
  return null;
}

/// Plain words for a probe's `last_result`.
String probeResultText(Object? result) => switch (result) {
  'answered' => 'peers answered; none is a newer primary',
  'fenced' => 'a peer is a newer primary; this server was fenced',
  'newer_primary' =>
    'a peer answered as a newer primary but couldn\'t fence this server; '
        'writes are held',
  'key_unreadable' => 'the peer key file can\'t be read (owner-only?)',
  'auth_refused' => 'a peer refused this server\'s key',
  'unreachable' => 'a peer can\'t be reached',
  'refused' => 'a peer\'s answer wasn\'t a replication status',
  'split_primary' => 'a peer is primary of the same epoch: two primaries',
  null => 'not run yet',
  _ => result.toString(),
};

/// Status-bar wording for a write refused because this box doesn't take
/// writes (409 with a replication code), or null for any other body.
String? replicationRefusalMessage(Object? body) {
  if (body is! Map) return null;
  final primary = body['primary'];
  switch (body['code']) {
    case 'follower_read_only':
      final what = body['collection'];
      return 'Read-only copy: '
          '${what is String ? '$what is' : 'this data is'} replicated from '
          '${_primaryName(primary)}. Make changes there.';
    case 'not_primary':
      return body['role'] == 'fenced'
          ? 'Read-only: this server was replaced as primary by '
                '${_primaryName(primary)}. Make changes there.'
          : 'This server is not the primary, so it takes no writes'
                '${primary is String ? '. Make changes on $primary' : ''}.';
    case 'newer_primary_seen':
      // object server 0710db3: `primary` and `epoch` name the peer.
      final epoch = body['epoch'];
      return 'Writes held: ${primary is String ? primary : 'a peer'}'
          '${epoch is int ? ' (epoch $epoch)' : ''} answered as a newer '
          'primary. An operator must fence this server or confirm it.';
  }
  return null;
}
