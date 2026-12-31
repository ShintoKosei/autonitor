part of 'native_core_test.dart';

// Hold the real analysis service before its first network operation.
class _ScheduledRunIds extends Fake implements RunIdService {
  final entered = Completer<void>();
  final release = Completer<String>();

  @override
  Future<String> generateUniqueRunId() {
    entered.complete();
    return release.future;
  }
}

void _scheduleCases() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> due({String? accountId, bool once = false}) async {
    final past = DateTime.now().subtract(const Duration(hours: 1));
    await ScheduledSyncService.persistSchedule(
      SyncSchedule(
        enabled: true,
        accountId: accountId,
        mode: once ? SyncScheduleMode.customDate : SyncScheduleMode.interval,
        intervalHours: 1,
        intervalMinutes: 7,
        customDateTime: once ? past : null,
        nextRunAt: past,
      ),
    );
  }

  test(
    'all five frequencies use sync_schedule_v1 and core-owned dates',
    () async {
      final f = _Fixture();
      final previous = DateTime(2025, 3, 2, 9, 30);
      final original = SyncSchedule(
        lastRunAt: previous,
        lastRunResult: 'success',
        accountId: '101',
      );
      SharedPreferences.setMockInitialValues({
        'sync_schedule_v1': jsonEncode(original.toJson()),
      });
      final draft = await f.core.loadSchedule();
      expect(draft.accountId, '101');
      expect(draft.intervalMinutes, 360);
      final custom = DateTime.now().add(const Duration(days: 10));
      for (final frequency in ScheduleFrequency.values) {
        draft
          ..frequency = frequency
          ..enabled = true
          ..accountId = frequency == ScheduleFrequency.daily ? null : '202'
          ..intervalMinutes = 67
          ..weekdays = [7, 1, 4, 4, 0, 9]
          ..hour = 15
          ..minute = 27
          ..dayOfMonth = 31
          ..customDateMs = custom.millisecondsSinceEpoch
          ..lastRunMs = 1
          ..lastResult = 'failed'
          ..nextRunMs = 2;
        final start = DateTime.now();
        final saved = await f.core.saveSchedule(draft);
        final end = DateTime.now();
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        final stored = await ScheduledSyncService.loadSchedule();
        expect(stored.mode.name, frequency.name);
        expect(stored.intervalHours, 1);
        expect(stored.intervalMinutes, 7);
        expect(saved.weekdays, [1, 4, 7]);
        expect(saved.hour, 15);
        expect(saved.minute, 27);
        expect(saved.dayOfMonth, 31);
        expect(saved.accountId, draft.accountId);
        expect(saved.lastRunMs, previous.millisecondsSinceEpoch);
        expect(saved.lastResult, 'success');
        expect(
          saved.nextRunMs,
          inInclusiveRange(
            stored.computeNextRun(start)!.millisecondsSinceEpoch,
            stored.computeNextRun(end)!.millisecondsSinceEpoch,
          ),
        );
        expect(await f.core.loadSchedule(), saved);
      }
      draft
        ..enabled = false
        ..accountId = null
        ..customDateMs = null;
      final off = await f.core.saveSchedule(draft);
      expect(off.enabled, isFalse);
      expect(off.nextRunMs, isNull);
      expect(off.customDateMs, isNull);
      expect(off.accountId, isNull);
      expect(f.accounts.reads, 0);
      expect(f.events.schedules, isEmpty);
    },
  );

  test(
    'normalizes bounds and rejects an elapsed one-shot without replacing the saved schedule',
    () async {
      final f = _Fixture();
      final draft = await f.core.loadSchedule()
        ..enabled = true
        ..frequency = ScheduleFrequency.interval
        ..intervalMinutes = 1
        ..weekdays = []
        ..hour = -1
        ..minute = 61
        ..dayOfMonth = 40;
      final minimum = await f.core.saveSchedule(draft);
      expect(minimum.intervalMinutes, 15);
      expect(minimum.weekdays, [1]);
      expect(minimum.hour, 0);
      expect(minimum.minute, 59);
      expect(minimum.dayOfMonth, 31);
      draft.intervalMinutes = 10081;
      final maximum = await f.core.saveSchedule(draft);
      expect(maximum.intervalMinutes, 10080);
      draft.frequency = ScheduleFrequency.customDate;
      await expectLater(
        f.core.saveSchedule(draft),
        _failure('invalid_request'),
      );
      draft.customDateMs = 1;
      await expectLater(
        f.core.saveSchedule(draft),
        _failure('invalid_request'),
      );
      expect(await f.core.loadSchedule(), maximum);
    },
  );

  test(
    'disabled and not-yet-due schedules do not initialize accounts or claim a run',
    () async {
      final f = _Fixture();
      final off = await f.core.loadSchedule();
      expect(await f.core.runScheduledSync('off'), off);
      final future = await f.core.saveSchedule(off..enabled = true);
      expect(await f.core.runScheduledSync('early'), future);
      expect(await f.core.loadSchedule(), future);
      expect(f.accounts.reads, 0);
      expect(f.sync.starts, isEmpty);
      expect(f.events.schedules, isEmpty);
    },
  );

  test(
    'persists the next interval before notifying Swift, awaits the requested owner and never switches accounts',
    () async {
      await due(accountId: '202');
      final f = _Fixture();
      f.settings.value = AppSettings(
        apiRequestMode: 'native',
        syncFetchMode: SyncFetchMode.expert,
      );
      f.accounts.accounts[1] = f.accounts.accounts[1].copyWith(
        cookie: _cookie('202'),
      );
      f.storage.cookies['202'] = _cookie('202');
      final notified = Completer<NativeSchedule>();
      final release = Completer<void>();
      f.events.onClaim = (schedule) {
        notified.complete(schedule);
        return release.future;
      };
      final started = f.events.nextSession;
      final result = f.core.runScheduledSync('due');
      await expectLater(
        f.core.runScheduledSync('duplicate'),
        _failure('sync_busy'),
      );
      final claimed = await notified.future.timeout(const Duration(seconds: 2));
      expect(claimed.lastResult, 'interrupted');
      expect(
        claimed.nextRunMs! - claimed.lastRunMs!,
        const Duration(minutes: 67).inMilliseconds,
      );
      expect(await f.core.loadSchedule(), claimed);
      expect(f.accounts.reads, 0);
      expect(f.sync.starts, isEmpty);
      release.complete();
      await started;
      f.sync.appendLog('scheduled progress');
      expect((await f.core.syncLogs('202', 0)).lines, ['scheduled progress']);
      await expectLater(f.core.syncLogs('101', 0), _failure('account_changed'));
      expect(f.sync.starts, [('202', SyncFetchMode.expert)]);
      expect(f.sync.scheduledStarts, [true]);
      final snapshot = await f.core.snapshot();
      expect(snapshot.activeId, '101');
      expect(snapshot.session.scheduledOwnerId, '202');
      expect(snapshot.session.status, SessionStatus.running);
      expect(f.events.sessions.single.scheduledOwnerId, '202');
      expect(f.storage.selected, '101');
      await expectLater(f.core.selectAccount('202'), _failure('sync_busy'));
      await expectLater(f.core.saveSchedule(claimed), _failure('sync_busy'));
      await expectLater(
        f.core.startSync('101', SyncPlan.fast),
        _failure('sync_busy'),
      );
      await f.core.expireScheduledSync('other');
      expect(f.sync.done.isCompleted, isFalse);
      f.sync.emit(AnalysisStatus.completed, SyncStage.completed);
      f.sync.appendLog('scheduled completion');
      expect(await f.core.loadSchedule(), claimed);
      f.sync.done.complete();
      final finished = await result;
      expect(finished.lastResult, 'success');
      expect(finished.nextRunMs, claimed.nextRunMs);
      expect(finished.lastRunMs, claimed.lastRunMs);
      expect(await f.core.runScheduledSync('replay'), finished);
      await pumpEventQueue();
      expect(f.events.sessions.last.status, SessionStatus.completed);
      expect(f.events.sessions.last.scheduledOwnerId, '202');
      expect((await f.core.syncLogs('202', 0)).lines, ['scheduled completion']);
      await expectLater(f.core.syncLogs('101', 0), _failure('account_changed'));
      expect(f.events.schedules, hasLength(1));
      expect(f.sync.starts, hasLength(1));
      expect(f.storage.selected, '101');
      expect((await f.core.snapshot()).activeId, '101');
    },
  );

  test(
    'acknowledging a scheduled result before cleanup preserves the outcome and logs',
    () async {
      await due(accountId: '202');
      final f = _Fixture();
      f.accounts.accounts[1] = f.accounts.accounts[1].copyWith(
        cookie: _cookie('202'),
      );
      f.storage.cookies['202'] = _cookie('202');
      final started = f.events.nextSession;
      final pending = f.core.runScheduledSync('dismiss');
      await started;
      final initial = f.events.sessions.single;
      expect(initial.overall, 0);
      expect(initial.scheduledOwnerId, '202');
      f.sync.emit(AnalysisStatus.completed, SyncStage.completed);
      final result = (await f.core.snapshot()).session;
      expect(result.generation, initial.generation);
      expect(result.status, SessionStatus.completed);
      expect(result.overall, 1);
      await f.core.acknowledgeSync(result.generation!);
      expect((await f.core.snapshot()).session.status, SessionStatus.idle);
      expect((await f.core.loadSchedule()).lastResult, 'interrupted');
      f.sync.appendLog('scheduled tail');
      f.sync.done.complete();
      expect((await pending).lastResult, 'success');
      expect((await f.core.loadSchedule()).lastResult, 'success');
      f.sync.appendLog('cleanup finished');
      expect((await f.core.syncLogs('202', 0)).lines, [
        'scheduled tail',
        'cleanup finished',
      ]);
      await expectLater(f.core.syncLogs('101', 0), _failure('account_changed'));
      expect((await f.core.snapshot()).session.status, SessionStatus.idle);
      await pumpEventQueue();
      expect(f.events.sessions.last.status, SessionStatus.idle);
      expect(f.storage.selected, '101');
    },
  );

  test(
    'one-shot follows the current owner, respects transport restrictions and stays disabled after a user stop',
    () async {
      await due(once: true);
      final f = _Fixture();
      f.settings.value = AppSettings(syncFetchMode: SyncFetchMode.expert);
      f.storage.cookies['101'] = _cookie('101');
      // SettingsNotifier normalizes unsupported plans when it loads them.
      expect((await f.core.snapshot()).plan, SyncPlan.fast);
      final normalized = f.settings.value;
      final started = f.events.nextSession;
      final pending = f.core.runScheduledSync('once');
      await started;
      final claim = f.events.schedules.single;
      expect(claim.enabled, isFalse);
      expect(claim.nextRunMs, isNull);
      expect(claim.lastResult, 'interrupted');
      expect(f.sync.starts, [('101', SyncFetchMode.fast)]);
      expect(f.settings.value, same(normalized));
      await f.core.stopSync();
      final finished = await pending;
      expect(finished.lastResult, 'stopped');
      expect(finished.enabled, isFalse);
      expect(finished.nextRunMs, isNull);
      expect(await f.core.runScheduledSync('again'), finished);
      expect(f.events.schedules, hasLength(1));
    },
  );

  test(
    'an absent explicit owner never falls back to an available account',
    () async {
      final f = _Fixture();
      f.storage.cookies['101'] = _cookie('101');
      await due(accountId: '999');
      final result = await f.core.runScheduledSync('deleted');
      expect(result.accountId, '999');
      expect(result.lastResult, 'skipped_no_account');
      expect(result.nextRunMs, f.events.schedules.single.nextRunMs);
      expect(f.sync.starts, isEmpty);
      expect(f.storage.selected, '101');
      expect(await f.core.loadSchedule(), result);
    },
  );

  test('no current account skips the occurrence', () async {
    final f = _Fixture();
    f.accounts.accounts.clear();
    await due();
    final result = await f.core.runScheduledSync('empty');
    expect(result.lastResult, 'skipped_no_account');
    expect(f.sync.starts, isEmpty);
  });

  test(
    'a cached cookie cannot override missing, malformed or cross-owner credentials',
    () async {
      final f = _Fixture();
      expect((await f.core.snapshot()).activeId, '101');
      for (final header in [
        null,
        '',
        _cookie('202'),
        'twid=u%3D101',
        '${_cookie('101')}; ct0=dup',
      ]) {
        if (header != null) f.storage.cookies['101'] = header;
        await due();
        final result = await f.core.runScheduledSync('missing');
        expect(result.lastResult, 'skipped_no_cookie');
        expect(result.toString(), isNot(contains('fake-session')));
        expect(f.sync.starts, isEmpty);
      }
    },
  );

  test(
    'read-only and wrong-owner profiles stay offline even if a credential appears later',
    () async {
      final api = _Api();
      final f = _Fixture(loginApi: api);
      for (final id in ['101', '202', '303']) {
        await f.db
            .into(f.db.loggedAccounts)
            .insert(LoggedAccountsCompanion.insert(id: id));
      }
      f.storage.cookies['101'] = _cookie('101');
      f.storage.cookies['303'] = _cookie('101');
      expect((await f.core.snapshot()).activeId, '101');
      for (final id in ['202', '303']) {
        f.storage.cookies[id] = _cookie(id);
        await due(accountId: id);
        final result = await f.core.runScheduledSync('readonly-$id');
        expect(result.lastResult, 'skipped_no_cookie');
        expect(f.sync.starts, isEmpty);
        expect(api.called, isFalse);
        expect(f.storage.selected, '101');
      }
    },
  );

  test(
    'checks the specified owner’s historical view and sanitizes errors',
    () async {
      final owners = <String>[];
      final f = _Fixture(
        lookupHistory: (owner) async {
          owners.add(owner);
          if (owners.length == 1) return 'R2';
          throw PlatformException(code: 'unsafe', message: _cookie(owner));
        },
      );
      f.accounts.accounts[1] = f.accounts.accounts[1].copyWith(
        cookie: _cookie('202'),
      );
      f.storage.cookies['202'] = _cookie('202');
      await due(accountId: '202');
      final blocked = await f.core.runScheduledSync('past');
      expect(blocked.lastResult, 'skipped_viewing_snapshot');
      await due(accountId: '202');
      final failure = await f.core.runScheduledSync('error');
      expect(failure.lastResult, 'failed');
      expect(owners, ['202', '202']);
      expect(f.storage.selected, '101');
      expect(f.sync.starts, isEmpty);
      expect(await f.core.loadSchedule(), failure);
      expect(failure.toString(), isNot(contains('fake-session')));
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('sync_schedule_v1'),
        isNot(contains('fake-session')),
      );
    },
  );

  test(
    'expiry immediately after dispatch does not get lost to the first await',
    () async {
      final f = _Fixture();
      f.storage.cookies['101'] = _cookie('101');
      await due();
      final pending = f.core.runScheduledSync('instant');
      await f.core.expireScheduledSync('instant');
      final result = await pending.timeout(const Duration(seconds: 2));
      expect(result.lastResult, 'expired');
      expect(result.nextRunMs, f.events.schedules.single.nextRunMs);
      expect(f.sync.starts, isEmpty);
      expect(f.accounts.reads, 0);
    },
  );

  test(
    'expiry cancels cold-start preparation without stopping a later manual sync',
    () async {
      await due();
      final f = _Fixture();
      f.storage.cookies['101'] = _cookie('101');
      final gate = f.accounts.loadGate = Completer<void>();
      final pending = f.core.runScheduledSync('cold');
      await pumpEventQueue();
      expect(f.accounts.reads, 1);
      expect((await f.core.loadSchedule()).lastResult, 'interrupted');
      await f.core.expireScheduledSync('unrelated');
      expect((await f.core.loadSchedule()).lastResult, 'interrupted');
      await f.core.expireScheduledSync('cold');
      final expired = await pending.timeout(const Duration(seconds: 1));
      expect(expired.lastResult, 'expired');
      expect(f.sync.starts, isEmpty);
      gate.complete();
      await f.core.startSync('101', SyncPlan.fast);
      await f.core.expireScheduledSync('cold');
      await expectLater(f.core.runScheduledSync('busy'), _failure('sync_busy'));
      await f.core.expireScheduledSync('busy');
      expect(f.sync.done.isCompleted, isFalse);
      expect(f.sync.scheduledStarts, [false]);
      expect((await f.core.snapshot()).session.scheduledOwnerId, isNull);
      expect(await f.core.loadSchedule(), expired);
      await f.core.stopSync();
    },
  );

  test(
    'a manual run wins the lock without consuming the due occurrence',
    () async {
      final f = _Fixture();
      await due();
      final original = await f.core.loadSchedule();
      final manual = f.core.startSync('101', SyncPlan.fast);
      await expectLater(
        f.core.runScheduledSync('blocked'),
        _failure('sync_busy'),
      );
      await manual;
      await f.core.expireScheduledSync('blocked');
      expect(f.sync.done.isCompleted, isFalse);
      expect(f.events.schedules, isEmpty);
      expect(await f.core.loadSchedule(), original);
      await f.core.stopSync();
    },
  );

  for (final expire in [true, false]) {
    test(
      'scheduled analysis skips Live Activity and notification permission on ${expire ? 'expiration' : 'failure'}',
      () async {
        final ids = _ScheduledRunIds();
        final ios = _IosSession()..gate.complete();
        final f = _Fixture(
          ios: ios,
          extraOverrides: [runIdProvider.overrideWithValue(ids)],
        );
        f.storage.cookies['101'] = _cookie('101');
        await due();
        final pending = f.core.runScheduledSync('scheduled');
        await ids.entered.future.timeout(const Duration(seconds: 2));
        expect(ios.started.isCompleted, isFalse);
        expect(ios.permissionRequests, 0);
        final active = (await f.core.snapshot()).session;
        expect(active.scheduledOwnerId, '101');
        expect(active.step, SyncStep.generatingRunId.name);
        expect(active.completedStages, 0);
        expect(active.generation, isNotNull);
        await f.core.expireScheduledSync('other');
        expect(
          f.providers.read(analysisServiceProvider).status,
          AnalysisStatus.running,
        );
        if (expire) {
          await f.core.expireScheduledSync('scheduled');
          await f.core.expireScheduledSync('scheduled');
          expect(
            f.providers.read(analysisServiceProvider).status,
            AnalysisStatus.stopped,
          );
          await expectLater(
            f.core.startSync('101', SyncPlan.fast),
            _failure('sync_busy'),
          );
          expect((await f.core.loadSchedule()).lastResult, 'interrupted');
        }
        // Never let the processor advance into its network phase.
        ids.release.completeError(
          StateError('fixture error: ${_cookie('101')}'),
        );
        final result = await pending;
        expect(result.lastResult, expire ? 'expired' : 'failed');
        final terminal = (await f.core.snapshot()).session;
        expect(terminal.overall, lessThan(1));
        expect(terminal.completedStages, 0);
        expect(terminal.generation, active.generation);
        expect(result.nextRunMs, f.events.schedules.single.nextRunMs);
        expect(result.toString(), isNot(contains('fake-session')));
        expect(await f.core.loadSchedule(), result);
        expect(ios.started.isCompleted, isFalse);
        expect(ios.permissionRequests, 0);
        expect((await f.core.selectAccount('202')).activeId, '202');
      },
    );
  }
}
