// AI Chat against the sandbox: pick a model and an effort level, send.
// The sandbox has no provider keys, so the server checks the request
// (model, effort) and stops at "No anthropic key stored" before calling
// any provider: nothing is billed. A bad effort would be a different 400.
//
//   tool/ui_test.sh ai
//
// Screenshot: <app temp>/scroll_live/ai_chat.png.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dbbasic_scroll/ai_models.dart';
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
const _password = String.fromEnvironment('SANDBOX_PASSWORD');

Future<Map<String, dynamic>> _call(
  String method,
  String path,
  String? bearer, [
  Object? body,
]) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse('$_url$path'));
    if (bearer != null) req.headers.set('Authorization', 'Bearer $bearer');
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

  Future<void> pick(WidgetTester tester, String key, String label) async {
    await tester.tap(find.byKey(Key(key)));
    await pumpFor(tester, const Duration(milliseconds: 500));
    await tester.tap(find.text(label).last);
    await pumpFor(tester, const Duration(milliseconds: 800));
  }

  testWidgets('AI Chat: model and effort reach the server', (tester) async {
    if (_adminToken.isEmpty || _password.isEmpty) {
      return markTestSkipped('sandbox not configured');
    }
    final login = await tester.runAsync(
      () => _call('POST', 'identity/session', null, {
        'user_id': 'dan',
        'password': _password,
        'ttl_seconds': 600,
      }),
    );
    final lb = login!['body'] as Map;
    final session = lb['session'] is Map ? lb['session'] as Map : lb;
    final token = (lb['token'] ?? session['token']) as String;

    useLaptopSurface(tester);
    await ServerProfileStore().upsert(
      ServerProfile(
        id: ServerProfile.idForUrl(_url),
        name: 'Sandbox dan',
        objectServerUrl: _url,
        token: token,
        sessionUserId: 'dan',
      ),
    );
    await tester.pumpWidget(
      RepaintBoundary(key: shotKey, child: const ScrollApp()),
    );
    await pumpUntilFound(tester, find.text('Sandbox dan'));
    await tester.tap(find.text('Sandbox dan'));
    await pumpUntilFound(tester, find.text('APPS'));
    await tester.tap(find.text('Admin'));
    await pumpFor(tester, const Duration(seconds: 1));
    await tapNavItem(tester, 'Chat');
    await pumpUntilFound(tester, find.byKey(const Key('ai-model')));
    await pumpFor(tester, const Duration(seconds: 2));

    // OpenAI: the server doesn't pass effort on, so the picker is off.
    await pick(tester, 'ai-model', 'OpenAI gpt-5-mini');
    final effort = tester.widget<DropdownButton<String>>(
      find.byKey(const Key('ai-effort')),
    );
    expect(effort.onChanged, isNull);

    await pick(tester, 'ai-model', 'Claude Opus 5.5');
    await pick(tester, 'ai-effort', 'Effort: xhigh');
    final prefs = await tester.runAsync(AiPrefs.load);
    expect(prefs!.model, 'anthropic:claude-opus-5-5');
    expect(prefs.effort, 'xhigh');

    await tester.tap(find.byKey(const Key('ai-chat-message')));
    await tester.enterText(find.byKey(const Key('ai-chat-message')), 'hello');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntilFound(
      tester,
      find.textContaining('No anthropic key stored'),
      timeout: const Duration(seconds: 20),
    );
    expect(find.textContaining('effort must be'), findsNothing);
    await shot(tester, 'ai_chat');

    // The model went to the record the web shell reads (ai_model).
    final rec = await tester.runAsync(
      () => _call(
        'GET',
        'collections/shell_preferences/records/dan',
        _adminToken,
      ),
    );
    final body = rec!['body'];
    final record = body is Map && body['record'] is Map ? body['record'] : body;
    expect((record as Map)['ai_model'], 'anthropic:claude-opus-5-5');
    expect(tester.takeException(), isNull);
  });
}
