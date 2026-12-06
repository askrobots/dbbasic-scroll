// Smoke sweep: open every admin screen and report any that throw (build
// errors, layout overflows, bad casts on unexpected response shapes).
// This finds crashes, NOT logic bugs: the fake server returns minimal bodies.
//
// Run:  tool/ui_test.sh integration_test/screen_sweep_test.dart

import 'package:dbbasic_scroll/main.dart';
import 'package:flutter/widgets.dart' show Key, Size, Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/fake_object_server.dart';
import 'support/harness.dart';

const _screens = [
  'Search',
  'Chat',
  'Collections',
  'Objects',
  'Map',
  'Stations',
  'Users',
  'Permissions',
  'API',
  'SQL',
  'Query',
  'Daemon',
  'Changes',
  'Ops',
  'Files',
  'Schema',
  'Diagram',
  'Packages',
  'Backup',
  'Replication',
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<Map<String, String>> sweep(
    WidgetTester tester,
    FakeObjectServer server, {
    Size size = const Size(1440, 900),
  }) async {
    useLaptopSurface(tester, size: size);
    await tester.pumpWidget(const ScrollApp());
    // ignore: avoid_print
    print('SWEEP connecting');
    await pumpUntilFound(tester, find.text('Connect to your object server'));
    await tester.enterText(
      textFieldLabelled('Object Server URL (required)'),
      server.url,
    );
    await tester.enterText(textFieldLabelled('Bearer Token'), 'dbk_sweep-key');
    await tester.tap(find.text('Connect'));
    await pumpUntilFound(tester, find.text('What would you like to do?'));
    await pumpFor(tester, const Duration(seconds: 2));
    final failures = <String, String>{};
    // Home (and the app bar) count too: a narrow-window app-bar overflow
    // was once hidden by discarding this exception.
    final homeError = tester.takeException();
    if (homeError != null) {
      failures['Home'] = homeError.toString().split('\n').first;
    }

    await tester.tap(find.text('Admin'));
    await pumpFor(tester, const Duration(milliseconds: 500));

    for (final label in _screens) {
      // One line per screen, so a hang shows where it stopped.
      // ignore: avoid_print
      print('SWEEP [$label] opening');
      try {
        await tapNavItem(tester, label);
      } catch (_) {
        failures[label] = 'nav item not found';
        continue;
      }
      await pumpFor(tester, const Duration(milliseconds: 1500));
      final error = tester.takeException();
      if (error != null) {
        failures[label] = error.toString().split('\n').first;
        // ignore: avoid_print
        print('SWEEP   DETAIL $label:\n$error');
      }
    }
    return failures;
  }

  void report(String title, Map<String, String> failures) {
    // ignore: avoid_print
    print(
      'SWEEP $title: ${_screens.length - failures.length}/${_screens.length} '
      'screens opened cleanly',
    );
    failures.forEach(
      (k, v) => print('SWEEP   FAIL $k: $v'),
    ); // ignore: avoid_print
  }

  testWidgets('every admin screen opens in a small 720x600 window', (
    tester,
  ) async {
    await resetAppState();
    final server = FakeObjectServer(adminGated: false)..aiUsageRows = [];
    await server.start();
    addTearDown(() async {
      await resetAppState();
      await server.stop();
    });
    final failures = await sweep(tester, server, size: const Size(720, 600));
    report('720x600', failures);
    expect(failures, isEmpty);
  });

  testWidgets('a fenced old primary says so and names the new primary', (
    tester,
  ) async {
    await resetAppState();
    // The contract's fenced answer (object server 952d654).
    final server = FakeObjectServer(adminGated: false)
      ..aiUsageRows = []
      ..replication = {
        'role': 'fenced',
        'epoch': 3,
        'primary': null,
        'follower': false,
        'collections': ['notes', 'tasks'],
        'head_seq': 5130,
        'oldest_seq': 1,
        'journal_bytes': 81920,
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
      };
    await server.start();
    addTearDown(() async {
      await resetAppState();
      await server.stop();
    });
    final failures = await sweep(tester, server);
    report('fenced', failures);
    expect(failures, isEmpty);

    final notice = tester.widget<Text>(
      find.byKey(const Key('replication-notice')),
    );
    expect(notice.data, contains('replaced as primary by https://new.example'));

    await tapNavItem(tester, 'Replication');
    await pumpFor(tester, const Duration(milliseconds: 1500));
    expect(find.byKey(const Key('replication-banner')), findsOneWidget);
    expect(find.text('Replaced as primary'), findsOneWidget);
    expect(
      find.textContaining('10 (entries 5121–5130), exact copy'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('replication off: no notice, and the screen says it is off', (
    tester,
  ) async {
    await resetAppState();
    final server = FakeObjectServer(adminGated: false)..aiUsageRows = [];
    await server.start();
    addTearDown(() async {
      await resetAppState();
      await server.stop();
    });
    await sweep(tester, server);
    expect(find.byKey(const Key('replication-notice')), findsNothing);
    await tapNavItem(tester, 'Replication');
    await pumpFor(tester, const Duration(milliseconds: 1500));
    expect(find.text('Replication is off on this server'), findsOneWidget);
  });

  testWidgets('a broken policy reads as unavailable, not empty', (
    tester,
  ) async {
    await resetAppState();
    final server = FakeObjectServer(adminGated: false, policyBroken: true)
      ..aiUsageRows = [];
    await server.start();
    addTearDown(() async {
      await resetAppState();
      await server.stop();
    });
    final failures = await sweep(tester, server);
    report('broken policy', failures);
    expect(failures, isEmpty);

    final wrong = <String>[];
    // Each screen's own wording: the status bar also says "unavailable".
    for (final (label, empty, unavailable) in const [
      ('Collections', 'No collections', 'can\'t list collections right now'),
      ('Schema', 'No schemas', 'can\'t list schemas right now'),
      ('Query', 'No collections on this server.', 'Collections unavailable.'),
      ('Diagram', 'No schemas on this server.', 'Schemas unavailable.'),
    ]) {
      await tapNavItem(tester, label);
      await pumpFor(tester, const Duration(milliseconds: 1500));
      final saysEmpty = find.text(empty).evaluate().isNotEmpty;
      final saysUnavailable = find
          .textContaining(unavailable)
          .evaluate()
          .isNotEmpty;
      // ignore: avoid_print
      print('SWEEP [$label] empty=$saysEmpty unavailable=$saysUnavailable');
      if (saysEmpty || !saysUnavailable) wrong.add(label);
    }
    expect(wrong, isEmpty, reason: 'screens claiming "no data": $wrong');
  });

  for (final locked in [true, false]) {
    testWidgets(
      locked
          ? 'every admin screen opens when admin routes answer 401 (locked)'
          : 'every admin screen opens when admin routes answer 200 {status: ok}',
      (tester) async {
        await resetAppState();
        final server = FakeObjectServer(adminGated: locked)..aiUsageRows = [];
        await server.start();
        addTearDown(() async {
          await resetAppState();
          await server.stop();
        });

        final failures = await sweep(tester, server);
        report(locked ? 'locked' : 'allowed', failures);
        expect(failures, isEmpty);
      },
    );
  }
}
