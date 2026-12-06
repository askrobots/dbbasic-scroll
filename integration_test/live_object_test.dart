// The live object screen against the REAL object server code (local
// sandbox): an object's source, state and logs side by side, updating while
// the screen is open. Creates a counter object, runs POST from the screen,
// and checks the state and a log line appear; then changes state and source
// from outside Scroll and checks both show up without any refresh.
//
//   SOURCE_WRITES=1 tool/desk_sandbox.sh start
//   tool/ui_test.sh live
//
// Screenshots go to <app temp>/scroll_live/live_object_*.png.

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

const _counter = '''
"""Demo counter for the live object screen (made-up data)."""

def GET(request):
    return {"count": int(_state_manager.get("count", 0))}

def POST(request):
    step = int(request.get("step", 1))
    count = _state_manager.increment("count", step)
    _state_manager.set("last_step", step)
    _logger.info("counted", count=count, step=step)
    return {"count": count}
''';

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

Finder stateValue(String key, String value) => find.descendant(
  of: find.byKey(Key('live-state-$key')),
  matching: find.text(value),
);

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

  testWidgets('source, state and logs side by side, live', (tester) async {
    if (_adminToken.isEmpty) return markTestSkipped('sandbox not configured');
    final id = 'demo_live_${DateTime.now().millisecondsSinceEpoch}';
    final created = await admin('POST', 'admin/objects', {
      'object_id': id,
      'code': _counter,
      'message': 'demo counter',
      'author': 'dan',
    });
    if (created['status'] == 403) {
      return markTestSkipped(
        'source writes off: SOURCE_WRITES=1 tool/desk_sandbox.sh start',
      );
    }
    expect(created['status'], anyOf(200, 201), reason: '${created['body']}');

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
    await tapNavItem(tester, 'Objects');
    await pumpUntilFound(tester, find.byKey(const Key('object-search')));
    await tester.enterText(find.byKey(const Key('object-search')), id);
    await pumpUntilFound(tester, find.text(id));
    await tester.tap(find.text(id).last);

    // Opens on Live: the source is there, no state yet, the first log line.
    await pumpUntilFound(tester, find.byKey(const Key('live-object-source')));
    await pumpUntilFound(tester, find.textContaining('Live ·'));
    expect(find.textContaining('No state yet'), findsOneWidget);

    // Run POST {"step": 3} from the screen.
    await tester.tap(find.byKey(const Key('live-object-method')));
    await pumpFor(tester, const Duration(milliseconds: 500));
    await tester.tap(find.text('POST').last);
    await pumpFor(tester, const Duration(milliseconds: 300));
    // The form has a field read from POST's source: step, an integer.
    await pumpUntilFound(tester, find.byKey(const Key('live-input-step')));
    expect(find.textContaining('a guess, not a contract'), findsOneWidget);
    await tester.tap(find.byKey(const Key('live-input-step')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('live-input-step')), '3');
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('live-object-payload')))
          .controller
          ?.text,
      '{"step":3}',
      reason: 'the form writes the JSON',
    );
    await tester.tap(find.byKey(const Key('live-object-run')));
    await pumpUntilFound(tester, stateValue('count', '3'));
    expect(stateValue('last_step', '3'), findsOneWidget);
    expect(find.byKey(const Key('live-object-result')), findsOneWidget);
    expect(find.textContaining('POST returned'), findsOneWidget);
    await pumpUntilFound(tester, find.text('counted'));
    await shot(tester, 'live_object_after_run');

    // Changed from outside Scroll: the screen picks it up by itself.
    final outside = await admin('POST', 'admin/objects/$id/execute', {
      'method': 'POST',
      'payload': {'step': 4},
    });
    expect(outside['status'], 200, reason: '${outside['body']}');
    await pumpUntilFound(tester, stateValue('count', '7'));
    expect(find.text('counted'), findsNWidgets(2));

    // A bad input is explained, not sent.
    await tester.tap(find.byKey(const Key('live-object-payload')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('live-object-payload')),
      'step 3',
    );
    await tester.tap(find.byKey(const Key('live-object-run')));
    await pumpUntilFound(tester, find.textContaining('must be a JSON object'));
    expect(stateValue('count', '7'), findsOneWidget, reason: 'nothing ran');

    // A source change from outside shows up too; its non-HTTP method is
    // listed as defined but not runnable here.
    final edited = await admin('PUT', 'admin/objects/$id?source=true', {
      'code':
          '$_counter\n\ndef reset(request):\n    '
          '_state_manager.set("count", 0)\n    return {"count": 0}\n',
      'message': 'add reset',
      'author': 'dan',
    });
    expect(edited['status'], 200, reason: '${edited['body']}');
    await pumpUntilFound(tester, find.textContaining('def reset(request)'));
    expect(
      find.byTooltip(
        'Also defines reset. The server runs only GET, POST, PUT and DELETE '
        'from here; other methods run from the daemon (scheduled tasks) or '
        'other objects.',
      ),
      findsOneWidget,
    );
    await pumpUntilFound(tester, find.text('source_update version 2'));
    await shot(tester, 'live_object_after_edit');
    // The Logs tab: newest first where the server has the tail read.
    await tester.tap(find.text('Logs').first);
    await pumpUntilFound(tester, find.byKey(const Key('logs-tab-note')));
    expect(
      find.textContaining('Newest'),
      findsWidgets,
      reason: 'sandbox c4aa8d8+ has ?tail=',
    );
    expect(tester.takeException(), isNull);
  });
}
