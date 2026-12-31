import 'package:autonitor/models/sync_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('interval clamps minimum duration to 15 minutes', () {
    const s = SyncSchedule(
      enabled: true,
      mode: SyncScheduleMode.interval,
      intervalHours: 0,
      intervalMinutes: 5,
    );
    final now = DateTime(2026, 12, 31, 10, 0);
    expect(s.computeNextRun(now), DateTime(2026, 12, 31, 10, 15));
  });

  test('daily schedules today when future and tomorrow when passed', () {
    const s = SyncSchedule(
      enabled: true,
      mode: SyncScheduleMode.daily,
      hour: 8,
      minute: 30,
    );
    expect(
      s.computeNextRun(DateTime(2026, 12, 31, 8, 0)),
      DateTime(2026, 12, 31, 8, 30),
    );
    expect(
      s.computeNextRun(DateTime(2026, 12, 31, 9, 0)),
      DateTime(2027, 1, 1, 8, 30),
    );
  });

  test('weekly picks next matching weekday across week boundary', () {
    // 2026-12-31 is Thursday (weekday 4)
    const s = SyncSchedule(
      enabled: true,
      mode: SyncScheduleMode.weekly,
      weekdays: {1, 3}, // Mon, Wed
      hour: 9,
      minute: 0,
    );
    expect(
      s.computeNextRun(DateTime(2026, 12, 31, 10, 0)),
      DateTime(2027, 1, 4, 9, 0), // Next Monday
    );
  });

  test('monthly clamps day 31 to February 28/29', () {
    const s = SyncSchedule(
      enabled: true,
      mode: SyncScheduleMode.monthly,
      dayOfMonth: 31,
      hour: 7,
      minute: 0,
    );
    expect(
      s.computeNextRun(DateTime(2027, 2, 1, 0, 0)),
      DateTime(2027, 2, 28, 7, 0),
    );
    expect(
      s.computeNextRun(DateTime(2028, 2, 1, 0, 0)),
      DateTime(2028, 2, 29, 7, 0),
    );
  });

  test('customDate returns target if future, null if past', () {
    final future = DateTime(2027, 1, 10, 12, 0);
    final s = SyncSchedule(
      enabled: true,
      mode: SyncScheduleMode.customDate,
      customDateTime: future,
    );
    expect(s.computeNextRun(DateTime(2026, 12, 31, 10, 0)), future);
    expect(s.computeNextRun(DateTime(2027, 1, 11, 0, 0)), isNull);
  });

  test('SyncSchedule round-trips through JSON', () {
    final original = SyncSchedule(
      enabled: true,
      mode: SyncScheduleMode.weekly,
      intervalHours: 12,
      intervalMinutes: 30,
      hour: 22,
      minute: 15,
      weekdays: const {2, 5},
      dayOfMonth: 15,
      customDateTime: DateTime(2027, 3, 1, 9, 0),
      accountId: '12345',
    );
    final parsed = SyncSchedule.fromJson(original.toJson());
    expect(parsed.enabled, isTrue);
    expect(parsed.mode, SyncScheduleMode.weekly);
    expect(parsed.intervalHours, 12);
    expect(parsed.intervalMinutes, 30);
    expect(parsed.hour, 22);
    expect(parsed.minute, 15);
    expect(parsed.weekdays, equals({2, 5}));
    expect(parsed.dayOfMonth, 15);
    expect(parsed.customDateTime, DateTime(2027, 3, 1, 9, 0));
    expect(parsed.accountId, '12345');
  });
}
