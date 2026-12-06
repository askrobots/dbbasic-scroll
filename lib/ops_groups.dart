// Grouping repeated ops events (logic only, no widgets).

/// One line on the Ops screen: an event and how many times the same thing
/// happened (same kind, object, method, user, error type and message;
/// correlation ids and times differ).
class OpsGroup {
  final Map<String, dynamic> newest;
  int count = 1;
  Object? oldestAt;

  OpsGroup(this.newest) : oldestAt = opsEventTime(newest);
}

Object? opsEventTime(Map<String, dynamic> event) =>
    event['at'] ?? event['timestamp'] ?? event['created_at'];

String _key(Map<String, dynamic> e) => [
  e['kind'],
  e['event'],
  e['object_id'],
  e['method'],
  e['identifier'],
  e['user_id'],
  e['auth_method'],
  e['label'],
  e['error_type'],
  e['message'],
].map((v) => v?.toString() ?? '').join('\u0000');

/// Groups [events] (newest first, as the server lists them), keeping the
/// order of each group's newest event.
List<OpsGroup> groupOpsEvents(List<Map<String, dynamic>> events) {
  final groups = <String, OpsGroup>{};
  for (final e in events) {
    final existing = groups[_key(e)];
    if (existing == null) {
      groups[_key(e)] = OpsGroup(e);
    } else {
      existing.count++;
      existing.oldestAt = opsEventTime(e);
    }
  }
  return groups.values.toList();
}
