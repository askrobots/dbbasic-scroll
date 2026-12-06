// The package map against the REAL object server code (local sandbox):
// System (packages as boxes, plus objects in no package) › a package (its
// objects and data) › an object (its live screen), and back up by the
// breadcrumb.
//
//   SOURCE_WRITES=1 tool/desk_sandbox.sh start
//   tool/ui_test.sh map
//
// Screenshots go to <app temp>/scroll_live/map_*.png.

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

  testWidgets('package map: System › package › object (live), and back', (
    tester,
  ) async {
    if (_adminToken.isEmpty) return markTestSkipped('sandbox not configured');
    // An object in no package, so the "Not in a package" box exists.
    final id = 'demo_loose_${DateTime.now().millisecondsSinceEpoch}';
    final created = await admin('POST', 'admin/objects', {
      'object_id': id,
      'code': _counter,
      'message': 'demo loose object',
      'author': 'dan',
    });
    if (created['status'] == 403) {
      return markTestSkipped(
        'source writes off: SOURCE_WRITES=1 tool/desk_sandbox.sh start',
      );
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
    await tapNavItem(tester, 'Map');

    // System level: installed packages as boxes, plus the loose objects.
    await pumpUntilFound(tester, find.byKey(const Key('map-system')));
    await pumpUntilFound(tester, find.byKey(const Key('map-package-app-nav')));
    expect(
      find.byKey(const Key('map-package-__unowned__')),
      findsOneWidget,
      reason: 'the hand-made object belongs to no package',
    );
    await shot(tester, 'map_system');

    // Package level: its objects and the data it defines.
    await tester.tap(find.byKey(const Key('map-package-app-nav')));
    await pumpUntilFound(
      tester,
      find.byKey(const Key('map-object-action_nav_entries')),
    );
    expect(find.text('nav_entries'), findsWidgets, reason: 'its schema');
    expect(find.byKey(const Key('map-crumb-package')), findsOneWidget);
    await shot(tester, 'map_package');

    // Object level: the live screen, with the breadcrumb.
    await tester.tap(find.byKey(const Key('map-object-action_nav_entries')));
    await pumpUntilFound(tester, find.byKey(const Key('live-object-source')));
    await pumpUntilFound(tester, find.textContaining('Live ·'));
    expect(find.byKey(const Key('map-crumb-object')), findsOneWidget);
    await shot(tester, 'map_object');

    // Back up: the package, then the system, then the loose object.
    await tester.tap(find.byKey(const Key('map-crumb-package')));
    await pumpUntilFound(tester, find.byKey(const Key('map-package')));
    await tester.tap(find.byKey(const Key('map-crumb-system')));
    await pumpUntilFound(tester, find.byKey(const Key('map-system')));
    await tester.ensureVisible(
      find.byKey(const Key('map-package-__unowned__')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('map-package-__unowned__')));
    await pumpUntilFound(tester, find.byKey(Key('map-object-$id')));
    expect(tester.takeException(), isNull);
  });
}
