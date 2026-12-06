import 'package:flutter_test/flutter_test.dart';

import 'package:dbbasic_scroll/daemon_format.dart';

void main() {
  // Rows as GET /daemon/scheduler/tasks returned them (made-up ids).
  final interval = <String, dynamic>{
    'id': 'obj.demo.tick',
    'type': 'interval',
    'schedule': '5',
    'interval_seconds': 5,
    'next_run': 1796582726,
    'status': 'active',
  };
  final brokenCron = <String, dynamic>{
    'id': 'demo_daily',
    'type': 'cron',
    'schedule': '55 6 * * *',
    'status': 'active',
    'error': "croniter is not installed, so this cron schedule can never run",
  };

  test('epoch seconds read as a local date; other values are left alone', () {
    final text = epochText(1796582726)!;
    expect(text, matches(RegExp(r'^2026-12-0\d \d\d:\d\d:\d\d$')));
    expect(epochText('1796582726'), text);
    expect(epochText(5), isNull);
    expect(epochText('tick'), isNull);
    expect(epochText(1796582726000), isNull); // milliseconds: not guessed
  });

  test('schedule text', () {
    // Every few seconds: no next-run time.
    expect(scheduleText(interval), 'every 5 s');
    final hourly = {'interval_seconds': 3600, 'next_run': 1796582726};
    final nextLocal = DateTime.fromMillisecondsSinceEpoch(1796582726000);
    final hhmm =
        '${nextLocal.hour.toString().padLeft(2, '0')}:'
        '${nextLocal.minute.toString().padLeft(2, '0')}';
    expect(scheduleText(hourly, now: nextLocal), 'every 60 min · next $hhmm');
    expect(
      scheduleText(hourly, now: nextLocal.add(const Duration(days: 2))),
      matches(RegExp(r'^every 60 min · next 2026-12-0\d \d\d:\d\d$')),
    );
    expect(scheduleText(brokenCron), 'cron 55 6 * * *');
    expect(scheduleText({'interval_seconds': 3600}), 'every 60 min');
    expect(scheduleText({'id': 'x'}), isNull);
  });

  test('a task the scheduler says can never run', () {
    expect(taskError(brokenCron), startsWith('croniter is not installed'));
    expect(taskError(interval), isNull);
    expect(taskError({'error': '  '}), isNull);
  });
}
