enum SyncScheduleMode { interval, daily, weekly, monthly, customDate }

class SyncSchedule {
  final bool enabled;
  final SyncScheduleMode mode;
  final int intervalHours;
  final int intervalMinutes;
  final int hour;
  final int minute;
  final Set<int> weekdays; // 1 = Mon .. 7 = Sun
  final int dayOfMonth; // 1..31
  final DateTime? customDateTime;
  final String? accountId; // null = follow active account
  final DateTime? nextRunAt;
  final DateTime? lastRunAt;
  final String? lastRunResult;

  const SyncSchedule({
    this.enabled = false,
    this.mode = SyncScheduleMode.daily,
    this.intervalHours = 6,
    this.intervalMinutes = 0,
    this.hour = 8,
    this.minute = 0,
    this.weekdays = const {1},
    this.dayOfMonth = 1,
    this.customDateTime,
    this.accountId,
    this.nextRunAt,
    this.lastRunAt,
    this.lastRunResult,
  });

  static const Object _unset = Object();

  SyncSchedule copyWith({
    bool? enabled,
    SyncScheduleMode? mode,
    int? intervalHours,
    int? intervalMinutes,
    int? hour,
    int? minute,
    Set<int>? weekdays,
    int? dayOfMonth,
    Object? customDateTime = _unset,
    Object? accountId = _unset,
    Object? nextRunAt = _unset,
    Object? lastRunAt = _unset,
    Object? lastRunResult = _unset,
  }) {
    return SyncSchedule(
      enabled: enabled ?? this.enabled,
      mode: mode ?? this.mode,
      intervalHours: intervalHours ?? this.intervalHours,
      intervalMinutes: intervalMinutes ?? this.intervalMinutes,
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      weekdays: weekdays ?? this.weekdays,
      dayOfMonth: dayOfMonth ?? this.dayOfMonth,
      customDateTime: identical(customDateTime, _unset)
          ? this.customDateTime
          : customDateTime as DateTime?,
      accountId: identical(accountId, _unset)
          ? this.accountId
          : accountId as String?,
      nextRunAt: identical(nextRunAt, _unset)
          ? this.nextRunAt
          : nextRunAt as DateTime?,
      lastRunAt: identical(lastRunAt, _unset)
          ? this.lastRunAt
          : lastRunAt as DateTime?,
      lastRunResult: identical(lastRunResult, _unset)
          ? this.lastRunResult
          : lastRunResult as String?,
    );
  }

  /// Computes the next scheduled trigger strictly after [now].
  /// Returns `null` when [mode] is [SyncScheduleMode.customDate] and the target
  /// time is missing or already in the past.
  DateTime? computeNextRun(DateTime now) {
    switch (mode) {
      case SyncScheduleMode.interval:
        final totalMin = (intervalHours * 60 + intervalMinutes).clamp(
          15,
          168 * 60,
        );
        return now.add(Duration(minutes: totalMin));
      case SyncScheduleMode.daily:
        final today = DateTime(now.year, now.month, now.day, hour, minute);
        if (today.isAfter(now)) return today;
        return DateTime(now.year, now.month, now.day + 1, hour, minute);
      case SyncScheduleMode.weekly:
        final effectiveDays = weekdays.isEmpty ? {now.weekday} : weekdays;
        for (int offset = 0; offset <= 7; offset++) {
          final cand = DateTime(
            now.year,
            now.month,
            now.day + offset,
            hour,
            minute,
          );
          if (effectiveDays.contains(cand.weekday) && cand.isAfter(now)) {
            return cand;
          }
        }
        return now.add(const Duration(days: 7));
      case SyncScheduleMode.monthly:
        int daysInMonth(int y, int m) => DateTime(y, m + 1, 0).day;
        final thisDay = dayOfMonth.clamp(1, daysInMonth(now.year, now.month));
        final thisMonth = DateTime(now.year, now.month, thisDay, hour, minute);
        if (thisMonth.isAfter(now)) return thisMonth;
        final nextYear = now.month == 12 ? now.year + 1 : now.year;
        final nextMonth = now.month == 12 ? 1 : now.month + 1;
        final nextDay = dayOfMonth.clamp(1, daysInMonth(nextYear, nextMonth));
        return DateTime(nextYear, nextMonth, nextDay, hour, minute);
      case SyncScheduleMode.customDate:
        if (customDateTime == null || !customDateTime!.isAfter(now)) {
          return null;
        }
        return customDateTime;
    }
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'mode': mode.name,
    'intervalHours': intervalHours,
    'intervalMinutes': intervalMinutes,
    'hour': hour,
    'minute': minute,
    'weekdays': weekdays.toList()..sort(),
    'dayOfMonth': dayOfMonth,
    'customDateTime': customDateTime?.toIso8601String(),
    'accountId': accountId,
    'nextRunAt': nextRunAt?.toIso8601String(),
    'lastRunAt': lastRunAt?.toIso8601String(),
    'lastRunResult': lastRunResult,
  };

  factory SyncSchedule.fromJson(Map<String, dynamic> json) {
    final modeName = json['mode'] as String?;
    final mode = SyncScheduleMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => SyncScheduleMode.daily,
    );
    final rawWeekdays = json['weekdays'];
    final weekdays = rawWeekdays is List
        ? rawWeekdays
              .map((e) => int.tryParse(e.toString()) ?? 1)
              .where((d) => d >= 1 && d <= 7)
              .toSet()
        : const <int>{1};
    DateTime? parseDt(dynamic v) =>
        v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;
    return SyncSchedule(
      enabled: json['enabled'] as bool? ?? false,
      mode: mode,
      intervalHours: (json['intervalHours'] as num?)?.toInt() ?? 6,
      intervalMinutes: (json['intervalMinutes'] as num?)?.toInt() ?? 0,
      hour: ((json['hour'] as num?)?.toInt() ?? 8).clamp(0, 23),
      minute: ((json['minute'] as num?)?.toInt() ?? 0).clamp(0, 59),
      weekdays: weekdays.isEmpty ? const {1} : weekdays,
      dayOfMonth: ((json['dayOfMonth'] as num?)?.toInt() ?? 1).clamp(1, 31),
      customDateTime: parseDt(json['customDateTime']),
      accountId: json['accountId'] as String?,
      nextRunAt: parseDt(json['nextRunAt']),
      lastRunAt: parseDt(json['lastRunAt']),
      lastRunResult: json['lastRunResult'] as String?,
    );
  }
}
