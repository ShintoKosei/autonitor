part of 'native_core_test.dart';

void _accountCases() {
  Future<_Fixture> seeded({
    _Api? api,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final f = _Fixture(loginApi: api ?? _Api(), timeout: timeout);
    for (final id in ['101', '202']) {
      await f.db
          .into(f.db.loggedAccounts)
          .insert(
            LoggedAccountsCompanion.insert(id: id, name: Value('Original $id')),
          );
      f.storage.cookies[id] = _cookie(id);
    }
    return f;
  }

  Map<String, dynamic> profile(String id) => {
    'data': {
      'user': {
        'result': {
          'rest_id': id,
          'core': {'name': 'Updated $id', 'screen_name': 'user$id'},
        },
      },
    },
  };

  test('failed cold start retries without losing the saved owner', () async {
    final f = _Fixture();
    f.storage.selected = '202';
    final gate = f.accounts.loadGate = Completer<void>();
    final first = expectLater(f.core.snapshot(), _failure('core_error'));
    await pumpEventQueue();
    gate.completeError(StateError('Temporary storage failure'));
    await first;
    f.accounts.loadGate = null;
    final snapshot = await f.core.snapshot();
    expect(snapshot.accounts, hasLength(2));
    expect(snapshot.activeId, '202');
    expect(f.storage.selected, '202');
    expect(f.accounts.reads, 2);
  });

  test(
    'a genuinely empty account list does not trigger another load',
    () async {
      final f = _Fixture();
      f.accounts.accounts.clear();
      expect((await f.core.snapshot()).accounts, isEmpty);
      expect((await f.core.snapshot()).activeId, isNull);
      expect(f.accounts.reads, 1);
    },
  );

  test('refresh keeps successful profiles and reports only failed IDs', () async {
    final api = _Api();
    final f = await seeded(api: api);
    // Both calls see the same response. The second must reject its wrong owner.
    api.response.complete(profile('101'));
    await f.db
        .into(f.db.loggedAccounts)
        .insert(LoggedAccountsCompanion.insert(id: '303'));
    final result = await f.core.refreshAccounts();
    expect(result.failedIds, ['202', '303']);
    expect(result.snapshot.activeId, '101');
    final names = {for (final a in result.snapshot.accounts) a.id: a.name};
    expect(names['101'], 'Updated 101');
    expect(names['202'], 'Original 202');
    expect(f.storage.cookies, {'101': _cookie('101'), '202': _cookie('202')});
    expect(result.toString(), isNot(contains('fake-session')));
  });

  test(
    'refresh redacts profile errors and returns only affected IDs',
    () async {
      final api = _Api();
      final f = await seeded(api: api);
      api.response.future.ignore();
      api.response.completeError(
        PlatformException(
          code: 'unsafe',
          message: 'private response ${_cookie('101')} fake-csrf-202',
        ),
      );
      final logs = <String>[];
      final result = await runZoned(
        f.core.refreshAccounts,
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => logs.add(line),
        ),
      );
      expect(result.failedIds, ['101', '202']);
      expect(result.toString(), isNot(contains('private response')));
      expect(logs.join(), isNot(contains('fake-session')));
      expect(logs.join(), isNot(contains('fake-csrf')));
    },
  );

  test('refresh skips missing and cross-account credentials', () async {
    final api = _Api();
    final f = await seeded(api: api);
    f.storage.cookies
      ..remove('101')
      ..['202'] = _cookie('101');
    final result = await f.core.refreshAccounts();
    expect(result.failedIds, ['101', '202']);
    expect(api.called, isFalse);
    expect(await f.core.accountCookie('202'), isEmpty);
    await f.core.replaceCookie('202', _cookie('202'));
    expect(await f.core.accountCookie('202'), _cookie('202'));
  });

  test('refresh expires before a late profile can be saved', () async {
    final api = _Api();
    final f = await seeded(
      api: api,
      timeout: const Duration(milliseconds: 300),
    );
    final result = await f.core.refreshAccounts().timeout(
      const Duration(seconds: 2),
    );
    expect(api.called, isTrue);
    expect(result.failedIds, ['101', '202']);
    api.response.complete(profile('101'));
    await pumpEventQueue();
    final rows = await f.db.select(f.db.loggedAccounts).get();
    expect(rows.map((a) => a.name), ['Original 101', 'Original 202']);
    expect((await f.core.snapshot()).activeId, '101');
  });

  test(
    'editing or reading a credential targets only the named account',
    () async {
      final f = await seeded();
      f.storage.cookies.remove('202');
      expect(await f.core.accountCookie('202'), isEmpty);
      expect(await f.core.accountCookie('101'), _cookie('101'));
      await expectLater(
        f.core.accountCookie('404'),
        _failure('account_not_found'),
      );
      await expectLater(
        f.core.replaceCookie('404', _cookie('404')),
        _failure('account_not_found'),
      );
      final edited = await f.core.replaceCookie('202', ' ${_cookie('202')} ');
      expect(edited.activeId, '101');
      expect(edited.toString(), isNot(contains('fake-session')));
      expect(await f.core.accountCookie('202'), _cookie('202'));
      expect(f.storage.cookies['101'], _cookie('101'));
      expect(f.storage.selected, '101');
      f.storage.cookies['202'] = '${_cookie('202')}; fresh=1';
      expect(await f.core.accountCookie('202'), f.storage.cookies['202']);
    },
  );

  test(
    'invalid headers and failed writes preserve the old credential',
    () async {
      final f = await seeded();
      for (final header in [
        _cookie('202'),
        'twid=u%3D101; ct0=value',
        '${_cookie('101')}; ct0=again',
        '${_cookie('101')}\r\nextra=value',
      ]) {
        await expectLater(
          f.core.replaceCookie('101', header),
          _failure('invalid_cookie'),
        );
      }
      f.storage.ignoreWrites = true;
      await expectLater(
        f.core.replaceCookie('101', '${_cookie('101')}; changed=1'),
        _failure('login_failed'),
      );
      expect(await f.core.accountCookie('101'), _cookie('101'));
      expect(f.storage.cookies['202'], _cookie('202'));
      expect((await f.core.snapshot()).activeId, '101');
    },
  );

  test(
    'removal clears only the targeted history and switches or clears selection',
    () async {
      final f = await seeded();
      final db = f.db;
      await f.core.snapshot();
      for (final id in ['101', '202']) {
        await db.customStatement(
          'INSERT INTO follow_users_view_backup (owner_id, user_id) VALUES (?, ?)',
          [id, '999'],
        );
        await db
            .into(db.screenNameHistory)
            .insert(
              ScreenNameHistoryCompanion.insert(
                ownerId: id,
                userId: '999',
                screenName: 'old',
                changedAt: DateTime.utc(2025),
              ),
            );
        await db
            .into(db.accountProfileHistory)
            .insert(
              AccountProfileHistoryCompanion.insert(
                ownerId: id,
                reverseDiffJson: '{}',
                timestamp: DateTime.utc(2025),
              ),
            );
      }
      await f.logRun(1);
      final switched = await f.core.removeAccount('101');
      expect(switched.activeId, '202');
      expect(switched.accounts.single.id, '202');
      expect(f.storage.selected, '202');
      expect(f.storage.cookies, {'202': _cookie('202')});
      expect(await db.select(db.syncLogs).get(), isEmpty);
      expect(
        (await db.select(db.accountProfileHistory).get()).single.ownerId,
        '202',
      );
      expect(
        (await db.select(db.screenNameHistory).get()).single.ownerId,
        '202',
      );
      expect(
        (await db
                .customSelect('SELECT owner_id FROM follow_users_view_backup')
                .getSingle())
            .read<String>('owner_id'),
        '202',
      );
      final empty = await f.core.removeAccount('202');
      expect(empty.activeId, isNull);
      expect(empty.accounts, isEmpty);
      expect(f.storage.selected, isNull);
      expect(f.storage.cookies, isEmpty);
      expect((await f.core.snapshot()).activeId, isNull);
    },
  );

  test('historical views block removal even for an inactive account', () async {
    final f = await seeded();
    await f.core.snapshot();
    await f.db.customStatement(
      'INSERT INTO history_view_state (owner_id, run_id) VALUES (?, ?)',
      ['202', 'R2'],
    );
    await expectLater(f.core.removeAccount('202'), _failure('history_active'));
    expect(await f.db.viewingRunId('202'), 'R2');
    expect(f.storage.cookies['202'], _cookie('202'));
    await f.db.switchBackToLatest('202');
    final snapshot = await f.core.removeAccount('202');
    expect(snapshot.activeId, '101');
    expect(f.storage.selected, '101');
    expect(await f.db.viewingRunId('202'), isNull);
    await expectLater(
      f.core.removeAccount('202'),
      _failure('account_not_found'),
    );
  });

  test('a failed credential deletion rolls back database changes', () async {
    final f = await seeded();
    f.storage.ignoreWrites = true;
    await expectLater(f.core.removeAccount('202'), _failure('core_error'));
    expect((await f.core.snapshot()).accounts, hasLength(2));
    expect(f.storage.selected, '101');
    expect(f.storage.cookies['202'], _cookie('202'));
    expect(await f.db.select(f.db.loggedAccounts).get(), hasLength(2));
  });

  test('a failed selection prevents destructive account removal', () async {
    final f = await seeded();
    f.storage.ignoreWrites = true;
    await expectLater(f.core.removeAccount('101'), _failure('core_error'));
    expect((await f.core.snapshot()).activeId, '101');
    expect(f.storage.selected, '101');
    expect(f.storage.cookies.length, 2);
    expect(await f.db.select(f.db.loggedAccounts).get(), hasLength(2));
  });
}
