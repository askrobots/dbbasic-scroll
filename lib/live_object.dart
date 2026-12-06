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

/// One input a method reads from its request, found in its source.
class MethodInput {
  final String name;

  /// 'number', 'integer', 'boolean' or 'text' (from the default's literal).
  final String type;

  /// The default as written in the source (null when none).
  final Object? defaultValue;

  /// `request["name"]` (no default): the call fails without it.
  final bool required;

  const MethodInput(
    this.name, {
    this.type = 'text',
    this.defaultValue,
    this.required = false,
  });

  @override
  String toString() => 'MethodInput($name, $type, $defaultValue, $required)';
}

/// The body of top-level `def METHOD(...)`, up to the next top-level line.
String? methodBody(String source, String method) {
  final lines = source.split('\n');
  final start = lines.indexWhere(
    (l) => RegExp('^def\\s+${RegExp.escape(method)}\\s*\\(').hasMatch(l),
  );
  if (start < 0) return null;
  final body = <String>[];
  for (var i = start + 1; i < lines.length; i++) {
    final l = lines[i];
    if (l.isNotEmpty &&
        !l.startsWith(' ') &&
        !l.startsWith('\t') &&
        !l.startsWith('#')) {
      break;
    }
    body.add(l);
  }
  return body.join('\n');
}

/// Inputs a method reads, in order: `request.get("x", default)`,
/// `request.get("x")` and `request["x"]` (the parameter may be named
/// anything; it is the first one of the def). Not a declaration, a reading
/// of the code, so the JSON box stays available.
List<MethodInput> methodInputs(String? source, String method) {
  if (source == null) return const [];
  final def = RegExp(
    '^def\\s+${RegExp.escape(method)}\\s*\\(\\s*([A-Za-z_]\\w*)',
    multiLine: true,
  ).firstMatch(source);
  final body = methodBody(source, method);
  if (def == null || body == null) return const [];
  final req = RegExp.escape(def.group(1)!);
  final found = <String, MethodInput>{};
  final get = RegExp(
    '$req\\.get\\(\\s*([\'"])(\\w+)\\1\\s*(?:,\\s*([^)]*?))?\\s*\\)',
  );
  final index = RegExp('$req\\[\\s*([\'"])(\\w+)\\1\\s*\\]');
  final hits = <(int, MethodInput)>[];
  for (final m in get.allMatches(body)) {
    final literal = m.group(3);
    final (type, value) = _literal(literal);
    hits.add((
      m.start,
      MethodInput(m.group(2)!, type: type, defaultValue: value),
    ));
  }
  for (final m in index.allMatches(body)) {
    hits.add((m.start, MethodInput(m.group(2)!, required: true)));
  }
  hits.sort((a, b) => a.$1.compareTo(b.$1));
  for (final (_, input) in hits) {
    final seen = found[input.name];
    if (seen == null) {
      found[input.name] = input;
    } else if (input.required && !seen.required) {
      found[input.name] = MethodInput(
        seen.name,
        type: seen.type,
        defaultValue: seen.defaultValue,
        required: true,
      );
    }
  }
  return found.values.toList();
}

(String, Object?) _literal(String? text) {
  final t = text?.trim();
  if (t == null || t.isEmpty || t == 'None') return ('text', null);
  if (t == 'True') return ('boolean', true);
  if (t == 'False') return ('boolean', false);
  if (RegExp(r'^-?\d+$').hasMatch(t)) return ('integer', int.parse(t));
  if (RegExp(r'^-?\d*\.\d+$').hasMatch(t)) return ('number', double.parse(t));
  final quoted = RegExp('^([\'"])(.*)\\1\$').firstMatch(t);
  if (quoted != null) return ('text', quoted.group(2));
  return ('text', null); // an expression: no usable default
}

/// The JSON payload for a form: values typed per input; empty optional
/// fields are left out so the method's own default applies.
Map<String, dynamic> formPayload(
  List<MethodInput> inputs,
  Map<String, String> values,
) {
  final out = <String, dynamic>{};
  for (final input in inputs) {
    final raw = values[input.name]?.trim() ?? '';
    if (input.type == 'boolean') {
      if (raw.isNotEmpty) out[input.name] = raw == 'true';
      continue;
    }
    if (raw.isEmpty) continue;
    out[input.name] = switch (input.type) {
      'integer' => int.tryParse(raw) ?? raw,
      'number' => num.tryParse(raw) ?? raw,
      _ => raw,
    };
  }
  return out;
}
