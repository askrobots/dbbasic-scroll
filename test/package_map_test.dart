import 'package:flutter_test/flutter_test.dart';

import 'package:dbbasic_scroll/package_map.dart';

void main() {
  final raw = [
    {'id': 'app-zed', 'name': 'Zed', 'status': 'partial', 'object_count': 2},
    {'id': 'app-notes', 'name': 'Notes', 'status': 'installed'},
    {'id': 'app-shop', 'name': 'Shop', 'status': 'available'},
    {'name': 'no id'},
  ];

  test('packages on the server: installed first, then partial, by name', () {
    expect(mapPackages(raw).map((p) => p.id), ['app-notes', 'app-zed']);
    expect(mapPackages(raw, includeAvailable: true).map((p) => p.id), [
      'app-notes',
      'app-zed',
      'app-shop',
    ]);
  });

  test('object ids from a package detail and from GET /objects', () {
    expect(
      packageObjectIds({
        'package': {
          'objects': [
            {'id': 'site_home', 'path': 'objects/site/home.py'},
            'action_x',
          ],
        },
      }),
      ['site_home', 'action_x'],
    );
    expect(packageObjectIds(null), isEmpty);
    expect(
      serverObjectIds({
        'objects': [
          {'object_id': 'a'},
          {'id': 'b'},
          'c',
        ],
      }),
      ['a', 'b', 'c'],
    );
  });

  test('objects no package declares', () {
    expect(
      unownedObjects(
        ['site_home', 'demo_counter', 'action_x', 'adhoc'],
        {
          'app-nav': ['site_home', 'action_x'],
        },
      ),
      ['adhoc', 'demo_counter'],
    );
  });

  test('a partly installed package shows only if its objects are here', () {
    final owned = {
      'app-zed': ['zed_obj'],
    };
    expect(
      mapPackages(raw, owned: owned, present: {'other'}).map((p) => p.id),
      ['app-notes'],
    );
    expect(
      mapPackages(raw, owned: owned, present: {'zed_obj'}).map((p) => p.id),
      ['app-notes', 'app-zed'],
    );
  });
}
