// Replication (object server 952d654). Bodies are the contract's examples
// (docs/http-api-contract.md, "Running a follower" and "Promotion and
// fencing") and the shapes object_replication.admin_status() builds.

import 'package:flutter_test/flutter_test.dart';

import 'package:dbbasic_scroll/api.dart';
import 'package:dbbasic_scroll/replication.dart';

Map<String, dynamic> follower({String state = 'ok'}) => {
  'role': 'follower',
  'epoch': 3,
  'primary': 'https://primary.example',
  'follower': true,
  'collections': ['customers', 'orders'],
  'state': state,
  'seq': 5120,
  'primary_head_seq': 5124,
  'lag_entries': 4,
  'lag_seconds': 40,
};

void main() {
  group('replicationNotice', () {
    test('a healthy primary says nothing', () {
      expect(
        replicationNotice({
          'role': 'primary',
          'epoch': 1,
          'primary': null,
          'follower': false,
          'collections': ['notes'],
          'head_seq': 12,
          'oldest_seq': 1,
          'journal_bytes': 4096,
          'split_primary': null,
          'row_reactions': 'running',
        }),
        isNull,
      );
    });

    test('replication off or not an admin: nothing', () {
      expect(replicationNotice(null), isNull);
      expect(replicationOf({'status': 'error', 'error': 'Not found'}), isNull);
    });

    test(
      'a follower in step is a calm read-only notice naming its primary',
      () {
        final n = replicationNotice(follower())!;
        expect(n.level, ReplicationLevel.info);
        expect(n.text, contains('Read-only copy of https://primary.example'));
      },
    );

    test('a stopped follower is a problem, with what to do', () {
      final n = replicationNotice(follower(state: 'diverged'))!;
      expect(n.level, ReplicationLevel.problem);
      expect(n.text, contains('reseed'));
      expect(
        replicationNotice(follower(state: 'schema_mismatch'))!.level,
        ReplicationLevel.problem,
      );
    });

    test('an unreachable primary is a warning, not a problem', () {
      final n = replicationNotice(follower(state: 'unreachable'))!;
      expect(n.level, ReplicationLevel.warning);
      expect(n.text, contains('can\'t reach the primary'));
    });

    test('a fenced old primary names the new primary', () {
      final n = replicationNotice({
        'role': 'fenced',
        'epoch': 3,
        'primary': null,
        'follower': false,
        'fenced_by': {
          'primary': 'https://new.example',
          'epoch': 4,
          'how': 'operator',
        },
        'set_aside': {
          'count': 10,
          'first_seq': 5121,
          'last_seq': 5130,
          'exact': true,
        },
      })!;
      expect(n.level, ReplicationLevel.problem);
      expect(n.text, contains('replaced as primary by https://new.example'));
    });

    test('two primaries of one epoch is a problem', () {
      final n = replicationNotice({
        'role': 'primary',
        'follower': false,
        'split_primary': {'peer': 'https://other.example', 'epoch': 4},
        'row_reactions': 'running',
      })!;
      expect(n.level, ReplicationLevel.problem);
      expect(n.text, contains('Two primaries'));
    });

    // object server 0710db3: the peer probe.
    Map<String, dynamic> primaryWithProbe(Map<String, dynamic> probe) => {
      'role': 'primary',
      'epoch': 3,
      'follower': false,
      'split_primary': null,
      'no_peers_warning': null,
      'row_reactions': 'running',
      'probe': probe,
    };

    test('a healthy probe says nothing', () {
      expect(
        replicationNotice(
          primaryWithProbe({
            'configured': true,
            'peers': ['https://b.example'],
            'interval_seconds': 15,
            'last_run_at': '2026-12-05T22:06:05Z',
            'last_result': 'answered',
            'last_peers': {
              'https://b.example': {
                'outcome': 'answered',
                'role': 'follower',
                'epoch': 3,
                'detail': null,
              },
            },
            'problem': null,
          }),
        ),
        isNull,
      );
    });

    test('a newer primary seen: writes held, naming the peer', () {
      final n = replicationNotice(
        primaryWithProbe({
          'configured': true,
          'last_result': 'newer_primary',
          'last_peers': {
            'https://b.example': {
              'outcome': 'newer_primary',
              'role': 'primary',
              'epoch': 4,
            },
          },
          'problem': 'https://b.example: newer primary',
        }),
      )!;
      expect(n.level, ReplicationLevel.problem);
      expect(n.text, contains('Writes held: https://b.example (epoch 4)'));
    });

    test('a failing probe is red, quoting the server', () {
      final n = replicationNotice(
        primaryWithProbe({
          'configured': true,
          'last_result': 'unreachable',
          'problem': 'https://b.example: unreachable (connection refused)',
        }),
      )!;
      expect(n.level, ReplicationLevel.problem);
      expect(n.text, contains('connection refused'));
    });

    test('followers but no peers: a warning, it still takes writes', () {
      final rep = primaryWithProbe({'configured': false, 'problem': null})
        ..['no_peers_warning'] = 'nothing can fence this box';
      final n = replicationNotice(rep)!;
      expect(n.level, ReplicationLevel.warning);
      expect(n.text, contains('DBBASIC_REPLICATION_PEERS'));
    });

    test('a promoted box holding reactions is a warning', () {
      final n = replicationNotice({
        'role': 'primary',
        'follower': false,
        'split_primary': null,
        'row_reactions': 'held',
      })!;
      expect(n.level, ReplicationLevel.warning);
      expect(n.text, contains('held'));
    });
  });

  group('replicationRefusalMessage (409 on a write)', () {
    test('follower: names the collection and where to write', () {
      final text = replicationRefusalMessage({
        'status': 'error',
        'error':
            'This box is a follower for orders; write to the primary at '
            'https://primary.example',
        'code': 'follower_read_only',
        'collection': 'orders',
        'primary': 'https://primary.example',
      })!;
      expect(
        text,
        contains('orders is replicated from https://primary.example'),
      );
    });

    test('fenced: names the new primary', () {
      final text = replicationRefusalMessage({
        'status': 'error',
        'error': 'this box was fenced',
        'code': 'not_primary',
        'role': 'fenced',
        'primary': 'https://new.example',
      })!;
      expect(text, contains('replaced as primary by https://new.example'));
    });

    test('not primary without a known primary still reads cleanly', () {
      final text = replicationRefusalMessage({
        'status': 'error',
        'error': 'x',
        'code': 'not_primary',
        'role': null,
        'primary': null,
      })!;
      expect(text, 'This server is not the primary, so it takes no writes.');
    });

    test('newer primary seen: names the peer and its epoch', () {
      final text = replicationRefusalMessage({
        'status': 'error',
        'error': 'held',
        'code': 'newer_primary_seen',
        'primary': 'https://b.example',
        'epoch': 4,
      })!;
      expect(text, contains('Writes held: https://b.example (epoch 4)'));
    });

    test('other 409s (a locked record) are not replication', () {
      expect(
        replicationRefusalMessage({
          'status': 'error',
          'error': 'locked',
          'code': 'record_locked',
          'fields': ['total'],
        }),
        isNull,
      );
    });
  });

  test('replication_unavailable 503 (code in `error`) gets plain words', () {
    expect(
      serverProblemMessage({
        'status': 'error',
        'error': 'replication_unavailable',
      }),
      contains('replication state can\'t be read'),
    );
  });

  test('real answers from a healthy pair (0710db3): the primary says '
      'nothing, the follower only that it is a read-only copy', () {
    const primary = {
      'status': 'ok',
      'replication': {
        'role': 'primary',
        'epoch': 1,
        'primary': null,
        'follower': false,
        'collections': ['@device_tokens', 'order_lines', 'orders'],
        'head_seq': 5,
        'oldest_seq': 1,
        'journal_bytes': 15376,
        'epoch_started_after_seq': 0,
        'split_primary': null,
        'no_peers_warning': null,
        'probe': {
          'configured': true,
          'peers': ['http://follower-server:8001'],
          'interval_seconds': 15,
          'last_run_at': '2026-12-06T22:51:55Z',
          'last_result': 'answered',
          'last_peers': {
            'http://follower-server:8001': {
              'detail': null,
              'epoch': 1,
              'outcome': 'answered',
              'role': 'follower',
            },
          },
          'problem': null,
        },
        'row_reactions': 'running',
      },
    };
    const follower = {
      'status': 'ok',
      'replication': {
        'role': 'follower',
        'epoch': 1,
        'primary': 'http://primary-server:8001',
        'follower': true,
        'collections': ['@device_tokens', 'order_lines', 'orders'],
        'state': 'ok',
        'seq': 5,
        'primary_head_seq': 5,
        'lag_entries': 0,
        'lag_seconds': 0,
        'seconds_since_last_ok': 1,
        'last_ok_at': '2026-12-06T22:52:02Z',
        'last_applied_at': '2026-12-06T00:42:55Z',
        'next_attempt_in': null,
        'failures': 0,
        'reseeds': 1,
        'last_error': null,
        'divergence': null,
        'schema_mismatch': null,
        'last_digest_at': '2026-12-06T22:49:02Z',
        'last_digest': {
          'compared': ['@device_tokens', 'order_lines', 'orders'],
          'diverged': null,
          'skipped': {},
        },
      },
    };
    expect(replicationNotice(replicationOf(primary)), isNull);
    final notice = replicationNotice(replicationOf(follower));
    expect(notice?.level, ReplicationLevel.info);
    expect(notice?.text, contains('Read-only copy of'));
  });

  test('a replicated collection on a follower is a read-only copy', () {
    const rep = {
      'role': 'follower',
      'primary': 'http://primary:8001',
      'collections': ['orders'],
    };
    expect(readOnlyCopyOf(rep, 'orders'), 'http://primary:8001');
    expect(readOnlyCopyOf(rep, 'notes'), isNull, reason: 'not replicated');
    expect(
      readOnlyCopyOf({...rep, 'role': 'primary'}, 'orders'),
      isNull,
      reason: 'the primary takes writes',
    );
    expect(readOnlyCopyOf(null, 'orders'), isNull);
  });
}
