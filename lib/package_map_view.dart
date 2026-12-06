// The package map: the server's packages as boxes, drill into one to see
// its objects, then into an object to open its live screen. A breadcrumb
// (System › Package › Object) goes back up. Each level shows a handful of
// boxes, not the whole system at once.

import 'package:flutter/material.dart';

import 'api.dart';
import 'data.dart';
import 'live_object_view.dart';
import 'package_map.dart';

const _unownedId = '__unowned__';

class PackageMapView extends StatefulWidget {
  const PackageMapView({super.key});

  @override
  State<PackageMapView> createState() => _PackageMapViewState();
}

class _PackageMapViewState extends State<PackageMapView> {
  bool _loading = true;
  String? _problem;
  List<dynamic> _rawPackages = [];
  List<String> _serverObjects = [];
  final Map<String, List<String>> _owned = {};
  final Map<String, List<String>> _schemas = {};
  bool _showAvailable = false;

  MapPackage? _package;
  String? _object;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _problem = null;
    });
    final api = ScrollAPI();
    // Install state is in /admin/status's package list; plain GET /packages
    // reports every package as "available".
    final res = await api.rawRequest(
      'GET',
      '${api.objectServerUrl}admin/status',
    );
    final body = res['body'];
    final raw = body is Map && body['packages'] is List
        ? body['packages'] as List
        : (body is List ? body : null);
    if (raw == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _problem = res['status'] == 401 || res['status'] == 403
            ? 'Locked: listing packages needs an admin sign-in.'
            : "Couldn't read the server's packages "
                  '(${res['status'] ?? 'no answer'}).';
      });
      return;
    }
    final objects = serverObjectIds(await api.listObjects());
    final onServer = mapPackages(raw);
    // Which objects each package owns: one small read per package, a few at
    // a time.
    for (var i = 0; i < onServer.length; i += 6) {
      final batch = onServer.skip(i).take(6).toList();
      final details = await Future.wait(batch.map((p) => api.getPackage(p.id)));
      for (var j = 0; j < batch.length; j++) {
        _owned[batch[j].id] = packageObjectIds(details[j]);
        _schemas[batch[j].id] = _schemaNames(details[j]);
      }
    }
    if (!mounted) return;
    setState(() {
      _rawPackages = raw;
      _serverObjects = objects;
      _loading = false;
    });
  }

  List<String> _schemaNames(Map<String, dynamic>? detail) {
    final pkg = detail?['package'];
    final schemas = pkg is Map ? pkg['schemas'] : null;
    if (schemas is! List) return const [];
    return [
      for (final s in schemas)
        if (s is Map)
          '${s['collection'] ?? s['name'] ?? s['id'] ?? ''}'
        else
          '$s',
    ].where((s) => s.isNotEmpty).toList();
  }

  Future<void> _openPackage(MapPackage p) async {
    setState(() {
      _package = p;
      _object = null;
    });
    if (!_owned.containsKey(p.id) && p.id != _unownedId) {
      final detail = await ScrollAPI().getPackage(p.id);
      if (!mounted) return;
      setState(() {
        _owned[p.id] = packageObjectIds(detail);
        _schemas[p.id] = _schemaNames(detail);
      });
    }
  }

  MapPackage get _unownedPackage => MapPackage(
    id: _unownedId,
    name: 'Not in a package',
    version: '',
    status: 'installed',
    objectCount: unownedObjects(_serverObjects, _owned).length,
    schemaCount: 0,
    description:
        'Objects on this server that no installed package declares: made '
        'by hand, or by a package that is no longer listed.',
  );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _breadcrumb(context),
          const SizedBox(height: 12),
          Expanded(child: _body(context)),
        ],
      ),
    );
  }

  Widget _breadcrumb(BuildContext context) {
    final style = TextStyle(
      fontSize: 15,
      color: Theme.of(context).colorScheme.primary,
    );
    Widget crumb(String text, VoidCallback? onTap, {Key? key}) => onTap == null
        ? Text(
            text,
            key: key,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          )
        : InkWell(
            key: key,
            onTap: onTap,
            child: Text(text, style: style),
          );
    const sep = Padding(
      padding: EdgeInsets.symmetric(horizontal: 8),
      child: Icon(Icons.chevron_right, size: 18, color: Colors.white38),
    );
    final host = Uri.tryParse(ScrollAPI().objectServerUrl ?? '')?.authority;
    return Row(
      children: [
        const Icon(Icons.grid_view_outlined, size: 18, color: Colors.white54),
        const SizedBox(width: 8),
        crumb(
          host == null || host.isEmpty ? 'System' : 'System ($host)',
          _package == null
              ? null
              : () => setState(() {
                  _package = null;
                  _object = null;
                }),
          key: const Key('map-crumb-system'),
        ),
        if (_package case final p?) ...[
          sep,
          crumb(
            p.name,
            _object == null ? null : () => setState(() => _object = null),
            key: const Key('map-crumb-package'),
          ),
        ],
        if (_object case final o?) ...[
          sep,
          crumb(o, null, key: const Key('map-crumb-object')),
        ],
        const Spacer(),
        if (_package == null && !_loading)
          FilterChip(
            label: const Text('Show available packages'),
            selected: _showAvailable,
            onSelected: (v) => setState(() => _showAvailable = v),
          ),
        IconButton(
          tooltip: 'Refresh',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh, size: 18),
        ),
      ],
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_problem case final problem?) {
      return Center(
        child: Text(
          problem,
          key: const Key('map-problem'),
          style: const TextStyle(color: Colors.white54),
        ),
      );
    }
    if (_object case final id?) {
      return LiveObjectView(
        key: ValueKey('map-live-$id'),
        objectId: id,
        onEditSource: null,
      );
    }
    if (_package case final p?) return _packageLevel(context, p);
    return _systemLevel(context);
  }

  Widget _systemLevel(BuildContext context) {
    final present = _serverObjects.toSet();
    final packages = mapPackages(
      _rawPackages,
      includeAvailable: _showAvailable,
      owned: _owned,
      present: present,
    );
    final unowned = _unownedPackage;
    final onServer = mapPackages(
      _rawPackages,
      owned: _owned,
      present: present,
    ).length;
    return ListView(
      key: const Key('map-system'),
      children: [
        Text(
          onServer == 0 && unowned.objectCount == 0
              ? 'Nothing is installed on this server yet: no packages and no '
                    'objects. "Show available packages" lists what could be '
                    'installed (Admin › Packages installs them).'
              : '${onServer == 1 ? '1 package' : '$onServer packages'} on '
                    'this server'
                    '${unowned.objectCount > 0 ? ', and ${unowned.objectCount} '
                              '${unowned.objectCount == 1 ? 'object' : 'objects'} in no package' : ''}. '
                    'Open one to see its objects; open an object to watch it '
                    'live.',
          style: const TextStyle(fontSize: 12, color: Colors.white54),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            // Loose objects first: they are the ones a package won't explain.
            if (unowned.objectCount > 0) _packageBox(context, unowned),
            for (final p in packages) _packageBox(context, p),
          ],
        ),
      ],
    );
  }

  Widget _packageBox(BuildContext context, MapPackage p) {
    final color = switch (p.status) {
      'installed' => Colors.green,
      'partial' => Colors.amber,
      _ => Colors.white38,
    };
    final objects = p.id == _unownedId
        ? p.objectCount
        : (_owned[p.id]?.length ?? p.objectCount);
    return _box(
      context,
      key: Key('map-package-${p.id}'),
      width: 280,
      onTap: () => _openPackage(p),
      dimmed: !p.onServer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                p.id == _unownedId
                    ? Icons.help_outline
                    : Icons.extension_outlined,
                size: 16,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (p.version.isNotEmpty)
                Text(
                  'v${p.version}',
                  style: const TextStyle(fontSize: 11, color: Colors.white38),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            [
              '$objects object${objects == 1 ? '' : 's'}',
              if (p.schemaCount > 0)
                '${p.schemaCount} schema${p.schemaCount == 1 ? '' : 's'}',
              if (p.id != _unownedId) _statusWords(p.status),
            ].join(' · '),
            style: TextStyle(fontSize: 11, color: color),
          ),
          if (p.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              p.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ],
        ],
      ),
    );
  }

  String _statusWords(String status) => switch (status) {
    'installed' => 'installed',
    'partial' => 'partly installed',
    _ => 'not installed',
  };

  Widget _packageLevel(BuildContext context, MapPackage p) {
    final ids = p.id == _unownedId
        ? unownedObjects(_serverObjects, _owned)
        : (_owned[p.id] ?? const <String>[]);
    final present = _serverObjects.toSet();
    final schemas = _schemas[p.id] ?? const <String>[];
    return ListView(
      key: const Key('map-package'),
      children: [
        if (p.description.isNotEmpty)
          Text(
            p.description,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
        const SizedBox(height: 14),
        Text(
          ids.isEmpty
              ? 'This package has no objects (only data: schemas, seeds, '
                    'permissions).'
              : 'Objects',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final id in ids)
              _box(
                context,
                key: Key('map-object-$id'),
                width: 240,
                dimmed: !present.contains(id),
                onTap: present.contains(id)
                    ? () => setState(() => _object = id)
                    : null,
                child: Row(
                  children: [
                    const Icon(Icons.code, size: 16, color: Colors.white54),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            id,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Menlo',
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (!present.contains(id))
                            const Text(
                              'not on this server',
                              style: TextStyle(
                                fontSize: 10,
                                color: Colors.white38,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (schemas.isNotEmpty) ...[
          const SizedBox(height: 18),
          const Text(
            'Data it defines',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in schemas)
                Chip(
                  avatar: const Icon(Icons.storage_outlined, size: 14),
                  label: Text(
                    s,
                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 11),
                  ),
                ),
            ],
          ),
        ],
        if (ScrollData().sourceWritesEnabled == false && ids.isNotEmpty) ...[
          const SizedBox(height: 18),
          const Text(
            'Source editing is off on this server, so objects open read-only.',
            style: TextStyle(fontSize: 11, color: Colors.white38),
          ),
        ],
      ],
    );
  }

  Widget _box(
    BuildContext context, {
    required Key key,
    required double width,
    required Widget child,
    VoidCallback? onTap,
    bool dimmed = false,
  }) {
    return SizedBox(
      key: key,
      width: width,
      child: Material(
        color: Theme.of(
          context,
        ).colorScheme.surface.withValues(alpha: dimmed ? 0.15 : 0.5),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: Opacity(opacity: dimmed ? 0.55 : 1, child: child),
          ),
        ),
      ),
    );
  }
}
