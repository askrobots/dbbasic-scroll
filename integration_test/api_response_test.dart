// The API screen against the sandbox: send a request, the answer shows as
// coloured JSON.
//
//   tool/ui_test.sh api
//
// Screenshot: <app temp>/scroll_live/api_response.png.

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

  testWidgets('API screen: a response is coloured JSON', (tester) async {
    if (_adminToken.isEmpty) return markTestSkipped('sandbox not configured');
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
    await tapNavItem(tester, 'API');
    await pumpUntilFound(tester, find.text('GET /admin/status').first);
    await tester.tap(find.textContaining('/admin/status').first);
    await tester.pump();
    await tester.tap(find.text('Send'));
    await pumpUntilFound(tester, find.textContaining('"status": 200'));
    // The JSON is coloured: the response text has styled runs.
    final text = tester.widget<SelectableText>(
      find.descendant(
        of: find.byKey(const Key('api-response')),
        matching: find.byType(SelectableText),
      ),
    );
    expect(text.textSpan?.children, isNotEmpty);
    await shot(tester, 'api_response');
    expect(tester.takeException(), isNull);
  });
}
