// The scroll-lab "broken" box (:8222) in one state, as one credential.
// tool/lab_broken.sh switches the box's state and runs this once per
// state and credential.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:dbbasic_scroll/main.dart';
import 'package:dbbasic_scroll/server_profiles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/harness.dart';

const _broken = 'http://127.0.0.1:8222/';
const _as = String.fromEnvironment('LAB_BROKEN_AS'); // admin | ann
const _state = String.fromEnvironment('LAB_BROKEN_STATE'); // for file names
const _adminToken = String.fromEnvironment('LAB_BROKEN_ADMIN_TOKEN');
const _annToken = String.fromEnvironment('LAB_BROKEN_ANN_TOKEN');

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

  List<String> texts() => find
      .byType(Text)
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .whereType<String>()
      .toSet()
      .toList();

  testWidgets('broken box: what Scroll shows', (tester) async {
    if (_as.isEmpty) return markTestSkipped('run via the broken box script');
    final admin = _as == 'admin';
    await connect(
      tester,
      _broken,
      admin ? 'Lab broken admin' : 'Lab broken ann',
      admin ? _adminToken : _annToken,
    );
    await shot(tester, 'broken_${_state}_${_as}_home');
    // Home names the server's problem instead of blaming the credential,
    // except for the admin when only sign-ins are down (it still reads).
    if (!(admin && _state == 'identity')) {
      await pumpUntilFound(
        tester,
        find.byKey(const Key('collections-server-problem')),
      );
      expect(
        find.textContaining('lists its collections only to'),
        findsNothing,
      );
    }
    if (admin && _state == 'policy') {
      expect(find.textContaining('Admin status: '), findsOneWidget);
      expect(find.text('Admin status healthy'), findsNothing);
    }
    debugPrint('HOME: ${texts().join(' | ')}');
    if (admin) {
      await tester.tap(find.text('Admin'));
      await pumpFor(tester, const Duration(seconds: 1));
      for (final screen in ['Collections', 'Permissions']) {
        await tapNavItem(tester, screen);
        await pumpFor(tester, const Duration(seconds: 3));
        await shot(tester, 'broken_${_state}_${_as}_${screen.toLowerCase()}');
        debugPrint('${screen.toUpperCase()}: ${texts().join(' | ')}');
      }
    } else {
      final box = find.byKey(const Key('open-collection-name'));
      if (box.evaluate().isNotEmpty) {
        await tester.tap(box);
        await tester.pump();
        await tester.enterText(box, 'tickets');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await pumpFor(tester, const Duration(seconds: 3));
        await shot(tester, 'broken_${_state}_${_as}_tickets');
        debugPrint('TICKETS: ${texts().join(' | ')}');
      }
    }
  });
}
