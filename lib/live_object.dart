// Logic for the live object screen (no widgets): which methods an object
// has, what changed in its state, which log lines are new, and how often to
// look again.

/// HTTP methods an admin can run on the object: the verbs among its
/// top-level `def NAME(request...)`. The server's execute route takes only
/// these (other methods, like a scheduler's `tick`, run from the daemon).
const callableVerbs = ['GET', 'POST', 'PUT', 'DELETE'];

List<String> _topLevelDefs(String source) => [
  for (final m in RegExp(
    r'^def\s+([A-Za-z]\w*)\s*\(',
    multiLine: true,
  ).allMatches(source))
    m.group(1)!,
];

List<String> objectMethods(String? source) {
  if (source == null) return const ['GET', 'POST'];
  final defs = _topLevelDefs(source);
  final verbs = callableVerbs.where(defs.contains).toList();
  return verbs.isEmpty ? const ['GET'] : verbs;
}

/// The object's other public methods (not runnable from Scroll).
List<String> otherMethods(String? source) {
  if (source == null) return const [];
  final seen = <String>{};
  return [
    for (final d in _topLevelDefs(source))
      if (!callableVerbs.contains(d) && d != 'PATCH' && seen.add(d)) d,
  ];
}

/// Keys whose value is new or different between two state reads (a removed
/// key counts as changed too).
Set<String> changedStateKeys(
  Map<String, dynamic>? before,
  Map<String, dynamic> after,
) {
  if (before == null) return {};
  final changed = <String>{};
  for (final e in after.entries) {
    if (!before.containsKey(e.key) || '${before[e.key]}' != '${e.value}') {
      changed.add(e.key);
    }
  }
  for (final k in before.keys) {
    if (!after.containsKey(k)) changed.add(k);
  }
  return changed;
}

/// Entry ids in [after] that weren't in [before] (to highlight new lines).
Set<String> newLogIds(
  List<Map<String, dynamic>> before,
  List<Map<String, dynamic>> after,
) {
  final seen = before.map(logId).toSet();
  return after.map(logId).where((id) => !seen.contains(id)).toSet();
}

String logId(Map<String, dynamic> entry) =>
    '${entry['entry_id'] ?? '${entry['timestamp']}|${entry['message']}'}';

/// The fields of a log entry worth showing beside its message: non-empty
/// ones that aren't the fixed columns.
Map<String, String> logExtraFields(Map<String, dynamic> entry) {
  const fixed = {'entry_id', 'correlation_id', 'timestamp', 'level', 'message'};
  final out = <String, String>{};
  for (final e in entry.entries) {
    if (fixed.contains(e.key)) continue;
    final v = e.value;
    if (v == null || '$v'.isEmpty) continue;
    out[e.key] = '$v';
  }
  return out;
}

/// How long to wait before the next look: 2 s while things change, slower
/// when nothing has changed for a while or the window is in the background.
Duration pollInterval({required int quietPolls, required bool focused}) {
  if (!focused) return const Duration(seconds: 10);
  if (quietPolls >= 15) return const Duration(seconds: 6); // ~30 s quiet
  return const Duration(seconds: 2);
}

/// The largest page the server's ?logs read allows. It returns the oldest
/// entries first, so past this the newest ones can't be read.
const maxLogRead = 1000;

/// A log timestamp (UTC ISO, e.g. "2026-12-06T19:43:21.598Z") as local
/// "hh:mm:ss", to match the screen's own clock. Unparseable text is kept.
String logTimeText(Object? timestamp) {
  final raw = '${timestamp ?? ''}';
  final t = DateTime.tryParse(raw);
  if (t == null) return raw;
  final l = t.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(l.hour)}:${two(l.minute)}:${two(l.second)}';
}
