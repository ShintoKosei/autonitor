part of 'native_core_test.dart';

Future<_Fixture> _runFixture({int runs = 3, bool useRepository = false}) async {
  final f = _Fixture(
    loginApi: useRepository ? _Api() : null,
    storedReports: true,
  );
  for (final id in ['101', '202']) {
    if (useRepository) f.storage.cookies[id] = _cookie(id);
    await f.db
        .into(f.db.loggedAccounts)
        .insert(LoggedAccountsCompanion.insert(id: id));
  }
  for (var n = 1; n <= runs; n++) {
    await f.logRun(n);
  }
  return f;
}

Future<void> _runUser(
  _Fixture f,
  String id,
  String run, {
  String owner = '101',
  bool follower = false,
  bool following = false,
  int? followerSort,
  int? followingSort,
  Map<String, dynamic> fields = const {},
}) async {
  final raw = {
    'rest_id': 'untrusted',
    'name': 'Name $id',
    'screen_name': 'user$id',
    'is_follower': follower,
    'is_following': following,
    ...fields,
  };
  await f.db
      .into(f.db.followUsers)
      .insert(
        FollowUsersCompanion.insert(
          ownerId: owner,
          userId: id,
          runId: Value(run),
          name: Value(raw['name'] as String?),
          screenName: Value(raw['screen_name'] as String?),
          latestRawJson: Value(jsonEncode(raw)),
          isFollower: Value(follower),
          isFollowing: Value(following),
          followerSort: Value(followerSort),
          followingSort: Value(followingSort),
        ),
      );
}

Future<void> _runPatch(
  _Fixture f,
  String id,
  String prior,
  int day,
  Map<String, dynamic> fields, {
  String owner = '101',
}) async {
  await f.db
      .into(f.db.followUsersHistory)
      .insert(
        FollowUsersHistoryCompanion.insert(
          ownerId: owner,
          userId: id,
          runId: Value(prior),
          reverseDiffJson: jsonEncode(fields),
          timestamp: DateTime.utc(2025, 1, day),
        ),
      );
}

Future<PeoplePage> _runPage(
  _Fixture f,
  NativeComparison comparison,
  String key, {
  int page = 1,
}) =>
    f.core.people(_request(category: key, page: page)..comparison = comparison);

Future<void> _runLog(_Fixture f, String owner, String id, int day) async {
  await f.db
      .into(f.db.syncLogs)
      .insert(
        SyncLogsCompanion.insert(
          ownerId: Value(owner),
          runId: id,
          status: 1,
          timestamp: DateTime.utc(2025, 1, day),
        ),
      );
}

void _runCases() {
  test('ambiguous IDs in one owner fail closed for reads and writes', () async {
    final f = await _runFixture();
    await _runLog(f, '101', 'R1', 1);
    await expectLater(f.core.runs('101'), _failure('stale_runs'));
    await expectLater(f.core.compareRuns('101', 'R1'), _failure('stale_runs'));
    await expectLater(
      f.core.changeRuns('101', RunOperation.delete, ['R1'], 'R3'),
      _failure('stale_runs'),
    );
    expect(await f.db.getSyncLogs('101'), hasLength(4));
  });

  test(
    'history restores missing ranks after known positions for both full lists',
    () async {
      final f = await _runFixture();
      await _runUser(
        f,
        '99',
        'R1',
        follower: true,
        following: true,
        followerSort: 3,
        followingSort: 7,
        fields: {'rest_id': '99'},
      );
      for (final id in ['32', '31', '30']) {
        await _runUser(f, id, 'R3', fields: {'rest_id': id});
        await _runPatch(f, id, 'R1', 3, {
          'is_follower': true,
          'is_following': true,
          if (id == '30') 'status': 'deactivated',
        });
      }
      // An account that recovered in R3 has current positions in both
      // lists, but must still be hidden when replaying its prior state.
      await _runUser(
        f,
        '98',
        'R3',
        follower: true,
        following: true,
        followerSort: 5,
        followingSort: 8,
        fields: {'rest_id': '98'},
      );
      await _runPatch(f, '98', 'R1', 3, {'status': 'suspended'});
      Future<void> checkLists(List<String> expected) async {
        for (final key in ['followers', 'following']) {
          final page = await f.core.people(_request(category: key));
          expect(page.totalCount, expected.length, reason: key);
          expect(page.people.map((user) => user.id), expected, reason: key);
        }
      }

      await checkLists(['99', '98']);
      await f.core.changeRuns('101', RunOperation.view, ['R2'], 'R3');
      await checkLists(['99', '31', '32']);
      await f.core.returnToLatest('101');
      await checkLists(['99', '98']);
      await f.core.changeRuns('101', RunOperation.rollback, ['R2'], 'R3');
      await checkLists(['99', '31', '32']);
    },
  );

  test(
    'all 15 categories and 5 totals agree before and after viewing the source',
    () async {
      final f = await _runFixture();
      final relationships = {
        // Prior and latest flags in follower, following order.
        'new_followers_following': (false, false, false, true),
        'be_followed_back': (false, true, true, true),
        'followed_back': (true, false, true, true),
        'normal_unfollowed': (true, false, false, false),
        'self_unfollowed': (false, true, false, false),
        'mutual_unfollowed': (true, true, false, false),
        'oneway_unfollowed': (true, true, false, true),
      };
      final ids = <String, String>{};
      for (final entry in relationships.entries) {
        final id = ids[entry.key] = (100 + ids.length).toString();
        final (wasF, wasG, nowF, nowG) = entry.value;
        await _runUser(f, id, 'R3', follower: nowF, following: nowG);
        await _runPatch(f, id, 'R2', 3, {
          'is_follower': wasF,
          'is_following': wasG,
        });
      }
      final states = <String, (Map<String, dynamic>, Map<String, dynamic>)>{
        'profile_update': ({'name': 'old'}, {'name': 'new'}),
        'locked': ({'is_protected': false}, {'is_protected': true}),
        'unlocked': ({'is_protected': true}, {'is_protected': false}),
        'temporarily_restricted': (
          {'kept_ids_status': 'normal'},
          {'kept_ids_status': 'temporarily_restricted'},
        ),
        'suspended': ({'status': 'normal'}, {'status': 'suspended'}),
        'deactivated': ({'status': 'normal'}, {'status': 'deactivated'}),
        'recovered': ({'status': 'suspended'}, {'status': 'normal'}),
        'other_reasons': ({'status': 'normal'}, {'status': 'unknown_error'}),
      };
      for (final entry in states.entries) {
        final id = ids[entry.key] = (100 + ids.length).toString();
        await _runUser(f, id, 'R3', follower: true, fields: entry.value.$2);
        await _runPatch(f, id, 'R2', 3, entry.value.$1);
      }
      for (final (owner, day) in [('101', 1), ('202', 3)]) {
        await f.db
            .into(f.db.changeReports)
            .insert(
              ChangeReportsCompanion.insert(
                ownerId: owner,
                userId: ids['normal_unfollowed']!,
                changeType: 'suspended',
                timestamp: DateTime.utc(2025, 1, day),
              ),
            );
      }
      final expected = {
        for (final key in ids.keys) key: 1,
        'gained_followers': 1,
        'lost_followers': 3,
        'gained_following': 2,
        'lost_following': 2,
        'profile_changed': 1,
      };
      final comparison = await f.core.compareRuns('101', null);
      expect(comparison.counts, expected);
      for (final entry in ids.entries) {
        final page = await _runPage(f, comparison, entry.key);
        expect(page.people.single.id, entry.value, reason: entry.key);
      }
      await f.core.changeRuns('101', RunOperation.view, ['R2'], 'R3');
      expect((await f.core.compareRuns('101', null)).counts, expected);
    },
  );

  test(
    'runs are owner-scoped, newest first and stable on timestamp ties',
    () async {
      final f = await _runFixture(runs: 0);
      expect(await f.core.runs('101'), isEmpty);
      await expectLater(
        f.core.compareRuns('101', null),
        _failure('comparison_unavailable'),
      );
      await f.logRun(1);
      await _runLog(f, '202', 'foreign', 3);
      await expectLater(
        f.core.compareRuns('101', null),
        _failure('comparison_unavailable'),
      );
      await _runLog(f, '101', 'R2', 1);
      final runs = await f.core.runs('101');
      expect(runs.map((run) => run.id), ['R2', 'R1']);
      expect(
        runs.first.timestampMs,
        DateTime.utc(2025, 1, 1).millisecondsSinceEpoch,
      );
      expect(runs.first.status, 1);
      await expectLater(f.core.runs('202'), _failure('account_changed'));
      await expectLater(
        f.core.compareRuns('202', null),
        _failure('account_changed'),
      );
      await expectLater(
        f.core.compareRuns('101', 'foreign'),
        _failure('run_not_found'),
      );
      await expectLater(
        f.core.compareRuns('101', 'R2'),
        _failure('run_protected'),
      );
      await expectLater(
        f.core.compareRuns('101', ''),
        _failure('invalid_request'),
      );
      await _runUser(f, '11', 'R2', follower: true);
      expect(
        (await f.core.compareRuns('101', null)).counts['gained_followers'],
        1,
      );
      await f.core.changeRuns('101', RunOperation.rollback, ['R1'], 'R2');
      expect((await f.core.runs('101')).single.id, 'R1');
      expect(await f.db.getNetworkRelationships('101'), isEmpty);
    },
  );

  test(
    'comparison excludes stale reports but includes intermediate additions',
    () async {
      final f = await _runFixture();
      // Only this user's name changed. A cumulative, in-range report alone
      // must not imply suspension. The second user really lost a follower.
      for (final id in ['11', '12']) {
        await _runUser(f, id, 'R3', follower: id == '11');
        await _runPatch(f, id, 'R2', 3, {
          'name': 'Before',
          'is_follower': true,
        });
        await f.db
            .into(f.db.changeReports)
            .insert(
              ChangeReportsCompanion.insert(
                ownerId: '101',
                userId: id,
                changeType: 'suspended',
                timestamp: DateTime.utc(2025, 1, 3),
              ),
            );
      }
      await _runUser(f, '13', 'R2', following: true);
      await _runUser(f, '14', 'R1', following: true);
      // Only this row has a suspension in the ending snapshot.
      await _runUser(f, '15', 'R3', fields: {'status': 'suspended'});
      await _runPatch(f, '15', 'R2', 3, {
        'status': 'normal',
        'is_follower': true,
      });
      final recent = await f.core.compareRuns('101', null);
      expect(recent.counts['suspended'], 1);
      expect(recent.counts['normal_unfollowed'], 1);
      expect(recent.counts['gained_following'], 0);
      expect((await _runPage(f, recent, 'suspended')).people.single.id, '15');
      expect(
        (await _runPage(f, recent, 'normal_unfollowed')).people.single.id,
        '12',
      );
      final earlier = await f.core.compareRuns('101', 'R1');
      expect(
        (await _runPage(f, earlier, 'gained_following')).people.single.id,
        '13',
      );
      // 11 was already present in R2 but not R1. Its unrelated cumulative
      // suspension report must not suppress that addition in the longer range.
      expect(
        (await _runPage(f, earlier, 'new_followers_following')).people
            .map((person) => person.id),
        unorderedEquals(['11', '13']),
      );
    },
  );

  test(
    'arbitrary comparisons replay intermediate changes without writing or switching',
    () async {
      final f = await _runFixture();
      await _runUser(
        f,
        '11',
        'R2',
        follower: true,
        fields: {'name': 'after', 'location': 'new'},
      );
      await _runPatch(f, '11', 'R1', 2, {
        'name': 'before',
        'location': 'old',
        'is_follower': false,
      });
      await _runUser(f, '12', 'R3', following: true);
      await _runPatch(f, '12', 'R2', 3, {'name': 'introduced in R2'});
      final db = f.db;
      final original = await db.getNetworkRelationships('101');
      final patches = await db.select(db.followUsersHistory).get();
      final logs = await db.getSyncLogs('101');
      final recent = await f.core.compareRuns('101', null);
      expect((recent.fromId, recent.toId), ('R2', 'R3'));
      expect(recent.counts['gained_followers'], 0);
      expect(recent.counts['profile_changed'], 1);
      final baseline = await f.core.compareRuns('101', 'R1');
      expect((baseline.fromId, baseline.toId), ('R1', 'R3'));
      expect(baseline.counts['gained_followers'], 1);
      expect(baseline.counts['gained_following'], 1);
      expect(baseline.counts['profile_update'], 1);
      expect(baseline.counts['new_followers_following'], 2);
      for (final category in ['profile_changed', 'profile_update']) {
        final page = await _runPage(f, baseline, category);
        final person = page.people.single;
        expect(page.snapshots![0]!.location, 'new');
        expect(page.snapshots![0]!.person.change, person.change);
        expect(person.id, '11');
        expect(person.name, 'after');
        expect(
          person.change!.timestampMs,
          DateTime.utc(2025, 1, 3).millisecondsSinceEpoch,
        );
        expect(person.change!.edits.map((e) => (e.field, e.before, e.after)), [
          ('name', 'before', 'after'),
          ('location', 'old', 'new'),
        ]);
      }
      await expectLater(
        _runPage(f, recent, 'profile_changed'),
        _failure('stale_runs'),
      );
      expect(await db.getNetworkRelationships('101'), original);
      expect(await db.select(db.followUsersHistory).get(), patches);
      expect(await db.getSyncLogs('101'), logs);
      expect(await db.viewingRunId('101', readOnly: true), isNull);
      expect(
        await db
            .customSelect(
              "SELECT name FROM sqlite_master WHERE name IN ('history_view_state','follow_users_view_backup')",
            )
            .get(),
        isEmpty,
      );
    },
  );

  test(
    'all comparison categories use a 20-row manual page and fixed snapshot source',
    () async {
      final f = await _runFixture();
      for (var i = 100; i < 141; i++) {
        await _runUser(f, '$i', 'R3', following: true);
      }
      final token = await f.core.compareRuns('101', null);
      expect(token.counts.length, 20);
      expect(token.counts['new_followers_following'], 41);
      expect(token.counts['gained_following'], 41);
      final first = await _runPage(f, token, 'gained_following');
      final middle = await _runPage(f, token, 'gained_following', page: 2);
      final end = await _runPage(
        f,
        token,
        'gained_following',
        page: 0x7fffffffffffffff,
      );
      expect(
        (first.page, first.totalCount, first.pageCount, first.hasMore),
        (1, 41, 3, true),
      );
      expect(
        (first.people.length, middle.people.length, end.people.length),
        (20, 20, 1),
      );
      expect((end.page, end.hasMore), (3, false));
      expect(
        [
          ...first.people,
          ...middle.people,
          ...end.people,
        ].map((p) => p.id).toSet(),
        hasLength(41),
      );
      expect(
        (await _runPage(
          f,
          token,
          'new_followers_following',
        )).people.first.badge,
        RelationBadge.youFollowed,
      );
      final empty = await _runPage(f, token, 'lost_followers', page: 9);
      expect(
        (empty.page, empty.pageCount, empty.totalCount, empty.hasMore),
        (1, 1, 0, false),
      );
      await expectLater(
        _runPage(f, token, 'followers'),
        _failure('invalid_request'),
      );
      await expectLater(
        _runPage(f, token, 'gained_following', page: 0),
        _failure('invalid_request'),
      );
      final forged = NativeComparison(
        fromId: 'R2',
        toId: 'R3',
        counts: {...token.counts, 'gained_following': 0},
      );
      await expectLater(
        _runPage(f, forged, 'gained_following'),
        _failure('stale_runs'),
      );
      await f.logRun(4);
      await expectLater(
        _runPage(f, token, 'gained_following'),
        _failure('stale_runs'),
      );
    },
  );

  test(
    'viewing history only permits that snapshot versus the backed-up latest',
    () async {
      final f = await _runFixture();
      await _runUser(f, '11', 'R3', follower: true);
      await _runPatch(f, '11', 'R1', 3, {
        'name': 'older',
        'is_follower': false,
      });
      final fresh = await f.core.compareRuns('101', null);
      final viewing = await f.core.changeRuns('101', RunOperation.view, [
        'R1',
      ], 'R3');
      expect(viewing.viewingRun, 'R1');
      await expectLater(
        _runPage(f, fresh, 'gained_followers'),
        _failure('stale_runs'),
      );
      await expectLater(
        f.core.compareRuns('101', 'R2'),
        _failure('history_active'),
      );
      final token = await f.core.compareRuns('101', null);
      expect((token.fromId, token.toId), ('R1', 'R3'));
      expect(await f.core.compareRuns('101', 'R1'), token);
      final page = await _runPage(f, token, 'gained_followers');
      expect(page.people.single.name, 'Name 11');
      expect(page.snapshots![0]!.person.name, 'Name 11');
      expect(page.snapshots![0]!.runId, 'R3');
      expect((await f.db.getNetworkRelationships('101')).single.name, 'older');
      final restored = await f.core.returnToLatest('101');
      expect(restored.viewingRun, isNull);
      await expectLater(
        _runPage(f, token, 'gained_followers'),
        _failure('stale_runs'),
      );
      expect(
        (await f.db.getNetworkRelationships('101')).single.name,
        'Name 11',
      );
    },
  );

  test('invalid or protected batches never make partial changes', () async {
    final f = await _runFixture();
    await _runLog(f, '202', 'foreign', 4);
    Future<CoreSnapshot> change(
      RunOperation operation,
      List<String> ids, {
      String latest = 'R3',
    }) => f.core.changeRuns('101', operation, ids, latest);
    await expectLater(
      f.core.changeRuns('202', RunOperation.delete, ['R1'], 'R3'),
      _failure('account_changed'),
    );
    await expectLater(
      change(RunOperation.view, ['R2', 'R1']),
      _failure('invalid_request'),
    );
    await expectLater(
      change(RunOperation.delete, ['R1', 'R1']),
      _failure('invalid_request'),
    );
    await expectLater(
      change(RunOperation.delete, []),
      _failure('invalid_request'),
    );
    await expectLater(
      change(RunOperation.delete, ['R1', 'foreign']),
      _failure('run_not_found'),
    );
    await expectLater(
      change(RunOperation.rollback, ['R1'], latest: 'R2'),
      _failure('stale_runs'),
    );
    await expectLater(
      change(RunOperation.rollback, ['R3']),
      _failure('run_protected'),
    );
    await expectLater(
      change(RunOperation.delete, ['R1', 'R3']),
      _failure('run_protected'),
    );
    await change(RunOperation.view, ['R2']);
    await expectLater(
      change(RunOperation.delete, ['R1', 'R2']),
      _failure('run_protected'),
    );
    await expectLater(
      change(RunOperation.rollback, ['R2']),
      _failure('run_protected'),
    );
    expect((await f.core.runs('101')).map((r) => r.id), ['R3', 'R2', 'R1']);
    expect((await change(RunOperation.view, ['R3'])).viewingRun, isNull);
    await change(RunOperation.delete, ['R1', 'R2']);
    expect((await f.core.runs('101')).single.id, 'R3');
  });

  test(
    'deleting intermediate runs preserves replay and only removes links with their owner',
    () async {
      final f = await _runFixture(runs: 4, useRepository: true);
      final db = f.db;
      Future<List<String>> links() => db
          .customSelect(
            'SELECT l.owner_id FROM history_run_links h LEFT JOIN sync_logs l '
            'ON h.anchor=l.id ORDER BY l.owner_id',
          )
          .map((r) => r.read<String>('owner_id'))
          .get();
      for (var day = 1; day <= 4; day++) {
        await _runLog(f, '202', 'R$day', day);
      }
      for (final owner in ['101', '202']) {
        await _runUser(f, '11', 'R3', owner: owner, follower: true);
        await _runPatch(f, '11', 'R1', 2, {'name': 'original'}, owner: owner);
        await _runPatch(f, '11', 'R2', 3, {
          'name': 'intermediate',
        }, owner: owner);
        await _runUser(f, '12', 'R2', owner: owner, following: true);
      }
      expect(await db.getFollowHistoryWithLogs('101', '11'), hasLength(2));
      await db.deleteSyncLogs(ownerId: '202', runIds: ['R2']);
      await f.core.changeRuns('101', RunOperation.delete, ['R2'], 'R4');
      expect(await links(), ['101', '202']);
      final versusR1 = await f.core.compareRuns('101', 'R1');
      expect(versusR1.counts['gained_following'], 1);
      final changed = (await _runPage(
        f,
        versusR1,
        'profile_changed',
      )).people.single;
      expect(changed.change!.edits.single.before, 'original');
      await f.core.changeRuns('101', RunOperation.delete, ['R3'], 'R4');
      expect(await links(), ['101', '101', '202']);
      await expectLater(
        _runPage(f, versusR1, 'profile_changed'),
        _failure('stale_runs'),
      );
      final after = await f.core.compareRuns('101', null);
      expect(after.counts, versusR1.counts);
      final restored = await f.core.changeRuns('101', RunOperation.rollback, [
        'R1',
      ], 'R4');
      expect(restored.viewingRun, isNull);
      expect(restored.lastUpdate, DateTime.utc(2025, 1, 1).toIso8601String());
      expect((await db.getNetworkRelationships('101')).single.name, 'original');
      expect(await db.getFollowHistoryWithLogs('101', '11'), isEmpty);
      expect((await db.getSyncLogs('101')).single.runId, 'R1');
      expect(await links(), ['202']);
      expect(await db.getNetworkRelationships('202'), hasLength(2));
      expect(await db.getFollowHistoryWithLogs('202', '11'), hasLength(2));
      expect((await db.getSyncLogs('202')).map((r) => r.runId), [
        'R4',
        'R3',
        'R1',
      ]);
      await f.providers.read(accountRepositoryProvider).removeAccount('202');
      expect(await links(), isEmpty);
      expect((await db.getNetworkRelationships('101')).single.name, 'original');
    },
  );

  test(
    'corrupt patches abort rollback without losing users or the viewing state',
    () async {
      final f = await _runFixture();
      await _runUser(f, '11', 'R3', follower: true);
      await _runUser(f, '12', 'R2', follower: true);
      await f.db
          .into(f.db.followUsersHistory)
          .insert(
            FollowUsersHistoryCompanion.insert(
              ownerId: '101',
              userId: '12',
              runId: const Value('R1'),
              reverseDiffJson: 'not valid',
              timestamp: DateTime.utc(2025, 1, 2),
            ),
          );
      await f.core.changeRuns('101', RunOperation.view, ['R2'], 'R3');
      final before = await f.db.getNetworkRelationships('101');
      await expectLater(
        f.core.changeRuns('101', RunOperation.rollback, ['R1'], 'R3'),
        _failure('core_error'),
      );
      expect(await f.db.getNetworkRelationships('101'), before);
      expect(await f.db.viewingRunId('101'), 'R2');
      expect(await f.db.getSyncLogs('101'), hasLength(3));
      await f.core.returnToLatest('101');
      expect(
        (await f.db.getNetworkRelationships('101')).every((u) => u.isFollower),
        isTrue,
      );
    },
  );

  test(
    'active sync and account changes prevent stale comparisons and edits',
    () async {
      final f = await _runFixture();
      await _runUser(f, '11', 'R3', follower: true);
      final token = await f.core.compareRuns('101', null);
      await f.core.startSync('101', SyncPlan.fast);
      await expectLater(f.core.runs('101'), _failure('sync_busy'));
      await expectLater(f.core.compareRuns('101', null), _failure('sync_busy'));
      await expectLater(
        _runPage(f, token, 'gained_followers'),
        _failure('sync_busy'),
      );
      await expectLater(
        f.core.changeRuns('101', RunOperation.delete, ['R1'], 'R3'),
        _failure('sync_busy'),
      );
      await f.core.stopSync();
      await pumpEventQueue();
      await expectLater(
        _runPage(f, token, 'gained_followers'),
        _failure('stale_runs'),
      );
      final fresh = await f.core.compareRuns('101', null);
      await f.core.selectAccount('202');
      await expectLater(
        _runPage(f, fresh, 'gained_followers'),
        _failure('account_changed'),
      );
      await expectLater(
        f.core.people(
          _request(category: 'gained_followers', owner: '202')
            ..comparison = fresh,
        ),
        _failure('stale_runs'),
      );
      expect(await f.db.getSyncLogs('101'), hasLength(3));
    },
  );
}
