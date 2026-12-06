// Logic for the package map (no widgets): which packages to show at the top
// level, which objects each one owns, and which objects belong to none.

/// A package as the map shows it.
class MapPackage {
  final String id;
  final String name;
  final String version;
  final String status; // installed | partial | available
  final int objectCount;
  final int schemaCount;
  final String description;

  const MapPackage({
    required this.id,
    required this.name,
    required this.version,
    required this.status,
    required this.objectCount,
    required this.schemaCount,
    required this.description,
  });

  static MapPackage? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    int count(Object? v) => v is num ? v.toInt() : 0;
    return MapPackage(
      id: id,
      name: '${json['name'] ?? id}',
      version: '${json['version'] ?? ''}',
      status: '${json['status'] ?? 'available'}',
      objectCount: count(json['object_count']),
      schemaCount: count(json['schema_count']),
      description: '${json['description'] ?? ''}',
    );
  }

  bool get onServer => status == 'installed' || status == 'partial';
}

/// The top level: packages that are on the server (installed first, then
/// partly installed), by name. Available-only packages are left out unless
/// [includeAvailable].
///
/// A "partial" package often has only shared data on the server and none of
/// its objects; with [owned] and [present] it is shown only when at least
/// one of its objects is really there.
List<MapPackage> mapPackages(
  List<dynamic> raw, {
  bool includeAvailable = false,
  Map<String, List<String>>? owned,
  Set<String>? present,
}) {
  bool shown(MapPackage p) {
    if (includeAvailable || p.status == 'installed') return true;
    if (p.status != 'partial') return false;
    if (owned == null || present == null) return true;
    return (owned[p.id] ?? const []).any(present.contains);
  }

  final out = raw
      .map(MapPackage.fromJson)
      .whereType<MapPackage>()
      .where(shown)
      .toList();
  int rank(MapPackage p) => switch (p.status) {
    'installed' => 0,
    'partial' => 1,
    _ => 2,
  };
  out.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return out;
}

/// Object ids a package detail (GET /packages/{id}) declares.
List<String> packageObjectIds(Object? detail) {
  final pkg = detail is Map ? (detail['package'] ?? detail) : null;
  final objects = pkg is Map ? pkg['objects'] : null;
  if (objects is! List) return const [];
  return [
    for (final o in objects)
      if (o is Map && o['id'] is String)
        o['id'] as String
      else if (o is String)
        o,
  ];
}

/// Object ids from GET /objects ({objects: [{object_id}]} or a list).
List<String> serverObjectIds(Object? listing) {
  final list = listing is Map ? listing['objects'] : listing;
  if (list is! List) return const [];
  return [
    for (final o in list)
      if (o is String)
        o
      else if (o is Map && (o['object_id'] ?? o['id'] ?? o['name']) is String)
        (o['object_id'] ?? o['id'] ?? o['name']) as String,
  ];
}

/// Objects on the server that no listed package declares (made by hand,
/// or by a package that isn't on the list), sorted.
List<String> unownedObjects(
  Iterable<String> serverIds,
  Map<String, List<String>> owned,
) {
  final claimed = owned.values.expand((ids) => ids).toSet();
  return serverIds.where((id) => !claimed.contains(id)).toList()..sort();
}
