// Plain-language text for daemon scheduler rows (logic only, no widgets).

/// A Unix time in seconds (as the scheduler reports created_at, last_run,
/// next_run) as local "yyyy-mm-dd hh:mm:ss"; null when [value] isn't one.
String? epochText(Object? value) {
  final seconds = value is num
      ? value
      : (value is String ? num.tryParse(value) : null);
  // Seconds since 1970 for any date from 2001 on: 10 digits.
  if (seconds == null || seconds < 1e9 || seconds >= 1e10) return null;
  final t = DateTime.fromMillisecondsSinceEpoch(
    (seconds * 1000).round(),
  ).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// "every 5 s · next 2026-12-06 12:45:26", "cron 55 6 * * *", or null when
/// the row has no schedule fields.
String? scheduleText(Map<String, dynamic> row, {DateTime? now}) {
  final type = row['type'];
  final schedule = row['schedule'];
  final interval = row['interval_seconds'];
  final parts = <String>[];
  if (type == 'cron' && schedule is String && schedule.isNotEmpty) {
    parts.add('cron $schedule');
  } else if (interval is num) {
    parts.add('every ${_duration(interval)}');
  } else if (schedule is String && schedule.isNotEmpty) {
    parts.add('$type $schedule'.trim());
  }
  // For a task that runs every few seconds the next run is noise.
  if (!(interval is num && interval < 60)) {
    final next = epochText(row['next_run'] ?? row['next_run_at']);
    if (next != null) parts.add('next ${_shortWhen(next, now)}');
  }
  return parts.isEmpty ? null : parts.join(' · ');
}

/// "12:45" for a time today, the full date otherwise.
String _shortWhen(String full, DateTime? now) {
  final t = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final today = '${t.year}-${two(t.month)}-${two(t.day)} ';
  return full.startsWith(today)
      ? full.substring(today.length, today.length + 5)
      : full.substring(0, 16);
}

String _duration(num seconds) {
  if (seconds < 120) return '${seconds.round()} s';
  if (seconds < 7200) return '${(seconds / 60).round()} min';
  if (seconds < 172800) return '${(seconds / 3600).round()} h';
  return '${(seconds / 86400).round()} days';
}

/// The scheduler's reason a task can't run (e.g. a missing cron library), or
/// null. The server keeps status "active" for such a task, so this is the
/// only sign it never fires.
String? taskError(Map<String, dynamic> row) {
  final error = row['error'];
  if (error is String && error.trim().isNotEmpty) return error.trim();
  return null;
}
