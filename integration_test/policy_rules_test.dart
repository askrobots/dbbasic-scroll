// Permissions against the REAL object server code (local sandbox): the
// policy's rules in words, with a require rule (DRON 0.3) shown as a fence.
// Adds a made-up require rule on notes to the sandbox policy if none exists.
//
//   tool/desk_sandbox.sh start     (server 39fe774 or later)
//   tool/ui_test.sh rules
//
// Screenshot: <app temp>/scroll_live/permissions_rules.png.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dbbasic_scroll/main.dart';
import 'package:dbbasic_scroll/server_profiles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/harness.dart';

const _url = String.fromEnvironment(
  'SANDBOX_URL',
  defaultValue: 'http://127.0.0.1:18101/',
);
const _adminToken = String.fromEnvironment('SANDBOX_ADMIN_TOKEN');

Future<Map<String, dynamic>> admin(
  String method,
  String path, [
  Object? body,
]) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse('$_url$path'));
    req.headers.set('Authorization', 'Bearer $_adminToken');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    return {
      'status': res.statusCode,
      'body': text.isEmpty ? null : jsonDecode(text),
    };
  } finally {
    client.close();
  }
}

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

  testWidgets('permissions: the rules, with a require rule as a fence', (
    tester,
  ) async {
    if (_adminToken.isEmpty) return markTestSkipped('sandbox not configured');
    // A require rule on notes (made-up), added once; needs DRON 0.3.
    final got = await admin('GET', 'permissions/policy');
    final policy = Map<String, dynamic>.from(
      (got['body'] as Map)['policy'] as Map,
    );
    final rules = List<dynamic>.from(policy['rules'] as List);
    if (!rules.any((r) => r is Map && r['effect'] == 'require')) {
      rules.add({
        'effect': 'require',
        'principal': 'registered',
        'actions': ['read', 'create', 'update', 'delete'],
        'collection': 'notes',
        'row_filter': {'owner_id': r'$user_id'},
        'reason':
            'made-up sandbox fence: signed-in users stay inside their own notes',
      });
      final put = await admin('PUT', 'permissions/policy', {
        ...policy,
        'rules': rules,
      });
      if (put['status'] != 200) {
        return markTestSkipped('server has no require rules (DRON 0.3)');
      }
    }

    useLaptopSurface(tester);
    await ServerProfileStore().upsert(
      ServerProfile(
        id: ServerProfile.idForUrl(_url),
        name: 'Sandbox admin',
        objectServerUrl: _url,
        token: _adminToken,
      ),
    );
    await tester.pumpWidget(
      RepaintBoundary(key: shotKey, child: const ScrollApp()),
    );
    await pumpUntilFound(tester, find.text('Sandbox admin'));
    await tester.tap(find.text('Sandbox admin'));
    await pumpUntilFound(tester, find.text('APPS'));
    await tester.tap(find.text('Admin'));
    await pumpFor(tester, const Duration(seconds: 1));
    await tapNavItem(tester, 'Permissions');

    await pumpUntilFound(tester, find.byKey(const Key('policy-rules')));
    expect(find.text('Require Rules'), findsOneWidget);
    expect(find.text('Combining'), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const Key('policy-rules-filter-require')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('policy-rules-filter-require')));
    await pumpFor(tester, const Duration(milliseconds: 500));
    final fence = find.textContaining('Fence on collection notes');
    await pumpUntilFound(tester, fence);
    expect(find.textContaining('owner_id = your user id'), findsOneWidget);
    await tester.ensureVisible(fence);
    await tester.pump();
    await shot(tester, 'permissions_rules');
    expect(tester.takeException(), isNull);
  });
}
