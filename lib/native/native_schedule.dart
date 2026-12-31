part of 'native_core.dart';

/// The ID is reserved before the first await, including cold-start account
/// loading. Only preparation can be abandoned early. Once analysis starts we
/// keep the write lock until its workers have actually returned.
class _ScheduledRequest {
  _ScheduledRequest(this.id);

  final String id;
  final expired = Completer<void>();
  String? ownerId;

  Future<T> prepare<T>(Future<T> operation) => Future.any([
    operation,
    expired.future.then<T>((_) => throw const _Rejected('expired')),
  ]);
}

const _scheduleResults = {
  'success',
  'failed',
  'expired',
  'stopped',
  'skipped_no_account',
  'skipped_no_cookie',
  'skipped_viewing_snapshot',
  'interrupted',
};

NativeSchedule _nativeSchedule(SyncSchedule schedule) => NativeSchedule(
  enabled: schedule.enabled,
  frequency: ScheduleFrequency.values.byName(schedule.mode.name),
  intervalMinutes: (schedule.intervalHours * 60 + schedule.intervalMinutes)
      .clamp(15, 10080),
  hour: schedule.hour,
  minute: schedule.minute,
  weekdays: schedule.weekdays.toList()..sort(),
  dayOfMonth: schedule.dayOfMonth,
  customDateMs: schedule.customDateTime?.millisecondsSinceEpoch,
  accountId: schedule.accountId,
  nextRunMs: schedule.nextRunAt?.millisecondsSinceEpoch,
  lastRunMs: schedule.lastRunAt?.millisecondsSinceEpoch,
  lastResult: _scheduleResults.contains(schedule.lastRunResult)
      ? schedule.lastRunResult
      : null,
);

extension _NativeScheduling on NativeCoreAdapter {
  Future<SyncSchedule> _loadSchedule() =>
      ScheduledSyncService.loadSchedule().timeout(timeout);

  Future<NativeSchedule> _persistSchedule(SyncSchedule schedule) async {
    if (!await ScheduledSyncService.persistSchedule(
      schedule,
    ).timeout(timeout)) {
      throw const _Rejected('core_error');
    }
    return _nativeSchedule(schedule);
  }

  Future<NativeSchedule> _saveSchedule(NativeSchedule draft) async {
    final previous = await _loadSchedule();
    final now = DateTime.now();
    final minutes = draft.intervalMinutes.clamp(15, 10080);
    final weekdays = draft.weekdays.where((d) => d >= 1 && d <= 7).toSet();
    final custom = draft.customDateMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(draft.customDateMs!);
    if (draft.enabled &&
        draft.frequency == ScheduleFrequency.customDate &&
        (custom == null || !custom.isAfter(now))) {
      throw const _Rejected('invalid_request');
    }
    // Dates and outcomes belong to the core. A stale editor cannot forge
    // a trigger or overwrite the result of an occurrence that just finished.
    final edited = previous.copyWith(
      enabled: draft.enabled,
      mode: SyncScheduleMode.values.byName(draft.frequency.name),
      intervalHours: minutes ~/ 60,
      intervalMinutes: minutes % 60,
      hour: draft.hour.clamp(0, 23),
      minute: draft.minute.clamp(0, 59),
      weekdays: weekdays.isEmpty ? const {1} : weekdays,
      dayOfMonth: draft.dayOfMonth.clamp(1, 31),
      customDateTime: custom,
      accountId: draft.accountId,
    );
    return _persistSchedule(ScheduledSyncService.withNextRun(edited, now));
  }

  Future<NativeSchedule> _runScheduledSync(String requestId) async {
    if (requestId.trim().isEmpty) throw const _Rejected('invalid_request');
    final request = _scheduledRequest = _ScheduledRequest(requestId);
    try {
      final schedule = await _loadSchedule();
      final now = DateTime.now();
      final due = schedule.nextRunAt;
      if (!schedule.enabled || due == null || due.isAfter(now)) {
        return _nativeSchedule(schedule);
      }

      // Claim this occurrence first. A killed process leaves an interrupted
      // result and cannot replay the same one-shot or shift the next interval.
      final armed = ScheduledSyncService.withNextRun(
        schedule.copyWith(
          enabled: schedule.mode != SyncScheduleMode.customDate,
          lastRunAt: now,
          lastRunResult: 'interrupted',
        ),
        now,
      );
      final claimed = await _persistSchedule(armed);
      final result = await _executeScheduledSync(request, claimed);
      return await _persistSchedule(armed.copyWith(lastRunResult: result));
    } finally {
      _scheduledRequest = null;
    }
  }

  Future<String> _executeScheduledSync(
    _ScheduledRequest request,
    NativeSchedule claimed,
  ) async {
    try {
      try {
        await request.prepare(
          _events.scheduleChanged(claimed).timeout(timeout),
        );
      } catch (_) {
        // A detached host can reconcile from the already persisted schedule.
      }
      if (request.expired.isCompleted) return 'expired';
      await request.prepare(_initialize());
      final id =
          claimed.accountId ?? _providers.read(activeAccountProvider)?.id;
      final account = _providers
          .read(accountsProvider)
          .where((candidate) => candidate.id == id)
          .firstOrNull;
      if (account == null) return 'skipped_no_account';

      // A restored, read-only profile cannot authorize a sync. A long-lived
      // engine may also have cached a credential that was since removed.
      if (_cookieOwner(account.cookie) != account.id) {
        return 'skipped_no_cookie';
      }
      final cookie = await request.prepare(
        _providers
            .read(secureStorageServiceProvider)
            .getCookie(account.id)
            .timeout(timeout),
      );
      if (cookie == null || _cookieOwner(cookie) != account.id) {
        return 'skipped_no_cookie';
      }
      final viewing = viewingRunProvider(account.id);
      _providers.invalidate(viewing);
      final run = await request.prepare(
        _providers.read(viewing.future).timeout(timeout),
      );
      if (run != null) return 'skipped_viewing_snapshot';
      if (request.expired.isCompleted || _disposed) return 'expired';

      request.ownerId = account.id;
      await _run(
        account.copyWith(cookie: cookie),
        _settings.effectiveSyncFetchMode,
        scheduled: true,
      );
      if (request.expired.isCompleted) return 'expired';
      return switch (_session.status) {
        SessionStatus.completed => 'success',
        SessionStatus.stopped => 'stopped',
        _ => 'failed',
      };
    } catch (_) {
      return request.expired.isCompleted ? 'expired' : 'failed';
    }
  }

  void _expireScheduledSync(String requestId) {
    final request = _scheduledRequest;
    if (request == null ||
        request.id != requestId ||
        request.expired.isCompleted) {
      return;
    }
    if (request.ownerId != null && !_analysis.read().isProcessing) return;
    request.expired.complete();
    if (request.ownerId != null) {
      _providers.read(analysisServiceProvider.notifier).stopAnalysis();
    }
  }
}
