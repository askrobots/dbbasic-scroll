// The scroll-lab boxes (made-up data, may be written; reset by the server
// session's setup scripts):
//   users  :8221  real non-admin users and a require fence
//   broken :8222  switchable unreadable policy / identity store
//   older  :8223  a server from before replication and DRON 0.3
//
//   tool/ui_test.sh lab
//
// Screenshots go to <app temp>/scroll_live/lab_*.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:dbbasic_scroll/main.dart';
import 'package:dbbasic_scroll/server_profiles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/harness.dart';

const _users = 'http://127.0.0.1:8221/';
const _annToken = String.fromEnvironment('LAB_ANN_TOKEN');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(resetAppState);
  tearDown(resetAppState);
  final shotKey = GlobalKey();
  final outDir = Directory('${Directory.systemTemp.path}/scroll_live');

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pump(const Duration(milliseconds: 200));
    await tester.runAsync(() async {
      final boundary =
          shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await outDir.create(recursive: true);
      await File(
        '${outDir.path}/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  Future<void> connect(
    WidgetTester tester,
    String url,
    String name,
    String token,
  ) async {
    useLaptopSurface(tester);
    await ServerProfileStore().upsert(
      ServerProfile(
        id: ServerProfile.idForUrl(url),
        name: name,
        objectServerUrl: url,
        token: token,
      ),
    );
    await tester.pumpWidget(
      RepaintBoundary(key: shotKey, child: const ScrollApp()),
    );
    await pumpUntilFound(tester, find.text(name));
    await tester.tap(find.text(name));
    await pumpFor(tester, const Duration(seconds: 4));
  }

  Finder dialogField(String label) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    ),
  );

  testWidgets('users box: ann (support) opens tickets by name; closing one '
      'is refused with the fence reason', (tester) async {
    if (_annToken.isEmpty) return markTestSkipped('lab not configured');
    await connect(tester, _users, 'Lab ann (support)', _annToken);

    // A user can't list collections: Home says what it checked and offers
    // the name box instead of "cannot read any collections".
    await pumpUntilFound(
      tester,
      find.byKey(const Key('open-collection-by-name')),
    );
    expect(find.textContaining('lists its collections only to'), findsOne);
    await shot(tester, 'lab_ann_home');

    // A name she can't read says why, from the server.
    await tester.tap(find.byKey(const Key('open-collection-name')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('open-collection-name')),
      'invoices',
    );
    await tester.tap(find.byKey(const Key('open-collection-go')));
    await pumpUntilFound(
      tester,
      find.byKey(const Key('open-collection-problem')),
    );
    await shot(tester, 'lab_ann_not_readable');
    expect(
      find.textContaining('Refused by the permission policy (403)'),
      findsOne,
    );

    await tester.tap(find.byKey(const Key('open-collection-name')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('open-collection-name')),
      'tickets',
    );
    // Enter opens it too.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntilFound(tester, find.text('Printer jams'));
    await shot(tester, 'lab_ann_tickets');

    // Closing a ticket would move it out of her fence (status = open).
    await tester.tap(find.text('Printer jams').first);
    await pumpUntilFound(tester, find.text('Edit'));
    await tester.tap(find.text('Edit'));
    await pumpUntilFound(tester, dialogField('Status'));
    await tester.tap(dialogField('Status'));
    await tester.pump();
    await tester.enterText(dialogField('Status'), 'closed');
    await tester.pump();
    await tester.tap(find.text('Save Record'));
    final refusal = find.textContaining('support works open tickets only');
    await pumpUntilFound(tester, refusal);
    expect(
      find.textContaining('Refused by the permission policy (403)'),
      findsWidgets,
    );
    await shot(tester, 'lab_ann_refused');
    expect(tester.takeException(), isNull);
  });
}
