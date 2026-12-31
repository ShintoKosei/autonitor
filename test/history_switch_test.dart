import 'dart:convert';

import 'package:autonitor/services/database.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  const owner = 'o1';
  final t1 = DateTime.fromMillisecondsSinceEpoch(1000 * 1000);
  final t2 = DateTime.fromMillisecondsSinceEpoch(2000 * 1000);
  final t3 = DateTime.fromMillisecondsSinceEpoch(3000 * 1000);

  String raw(String name, {bool follower = true}) => jsonEncode({
    'rest_id': 'x',
    'name': name,
    'is_follower': follower,
    'is_following': false,
  });

  Future<FollowUser> user(String id) => (db.select(db.followUsers)
        ..where((t) => t.ownerId.equals(owner) & t.userId.equals(id)))
      .getSingle();

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.loggedAccounts).insert(LoggedAccountsCompanion.insert(id: owner));
    for (final e in {'R1': t1, 'R2': t2, 'R3': t3}.entries) {
      await db.into(db.syncLogs).insert(SyncLogsCompanion.insert(
        runId: e.key, timestamp: e.value, status: 1, ownerId: const Value(owner)));
    }
    Future<void> put(String id, String name, String run, bool follower) =>
        db.into(db.followUsers).insert(FollowUsersCompanion.insert(
          ownerId: owner, userId: id, name: Value(name), runId: Value(run),
          latestRawJson: Value(raw(name, follower: follower)),
          isFollower: Value(follower)));
    // A: a1 (R1) -> a2 (R2) -> a3 (R3);  B 只在 R3 出现;  C 自 R1 起不变
    await put('A', 'a3', 'R3', true);
    await put('B', 'b', 'R3', true);
    await put('C', 'c', 'R1', true);
    Future<void> hist(String id, String diff, String run, DateTime ts) =>
        db.into(db.followUsersHistory).insert(FollowUsersHistoryCompanion.insert(
          ownerId: owner, userId: id, reverseDiffJson: diff, runId: Value(run), timestamp: ts));
    await hist('A', jsonEncode({'name': 'a1'}), 'R1', t2); // R2 时改动
    await hist('A', jsonEncode({'name': 'a2'}), 'R2', t3); // R3 时改动
  });

  tearDown(() => db.close());

  test('switch is non-destructive and switching back restores everything', () async {
    await db.switchToRun(ownerId: owner, targetRunId: 'R2');
    expect((await user('A')).name, 'a2');
    expect((await user('B')).isFollower, false); // R2 时还不存在
    expect((await user('C')).name, 'c');
    expect(await db.viewingRunId(owner), 'R2');

    await db.switchToRun(ownerId: owner, targetRunId: 'R1'); // 从最新出发再切
    expect((await user('A')).name, 'a1');

    await db.switchBackToLatest(owner);
    expect((await user('A')).name, 'a3');
    expect((await user('B')).isFollower, true);
    expect(await db.viewingRunId(owner), isNull);
    expect((await db.select(db.followUsersHistory).get()).length, 2);
    expect((await db.select(db.syncLogs).get()).length, 3);
  });

  test('rollback restores state and deletes later data', () async {
    await db.rollbackToRun(ownerId: owner, targetRunId: 'R2');
    expect((await user('A')).name, 'a2');
    expect(
      await (db.select(db.followUsers)..where((t) => t.userId.equals('B'))).get(),
      isEmpty,
    );
    final logs = (await db.select(db.syncLogs).get()).map((l) => l.runId).toSet();
    expect(logs, {'R1', 'R2'});
    final hist = await db.select(db.followUsersHistory).get();
    expect(hist.length, 1); // 只剩 R1→R2 那条
    expect(hist.single.runId, 'R1');
  });

  Future<void> report(String id, String type, DateTime at, {String account = owner}) =>
      db.into(db.changeReports).insert(ChangeReportsCompanion.insert(
        ownerId: account, userId: id, changeType: type, timestamp: at,
      ));

  Future<void> formerName(String id, String name, DateTime at) =>
      db.into(db.screenNameHistory).insert(ScreenNameHistoryCompanion.insert(
        ownerId: owner, userId: id, screenName: name, changedAt: at,
      ));

  for (final evidence in ['report', 'former name']) {
    test(
      'rollback protects a patchless legacy user with an earlier $evidence',
      () async {
        // A legacy cache retry could advance B's run without creating a patch.
        if (evidence == 'report') {
          await report('B', 'recovered', t1);
        } else {
          await formerName('B', 'old', t1);
        }
        await db.switchToRun(ownerId: owner, targetRunId: 'R1');
        await expectLater(
          db.rollbackToRun(ownerId: owner, targetRunId: 'R2'),
          throwsStateError,
        );
        expect(await db.viewingRunId(owner), 'R1');
        expect((await user('A')).name, 'a1');
        expect(await db.getSyncLogs(owner), hasLength(3));
        expect(await db.select(db.followUsersHistory).get(), hasLength(2));
        await db.switchBackToLatest(owner);
        expect((await user('A')).name, 'a3');
        expect((await user('B')).isFollower, isTrue);
      },
    );
  }

  test(
    'an explicit comparison uses the latest backup and leaves the view intact',
    () async {
      final expected = await db.compareHistoryWithLatest(
        owner,
        fromRunId: 'R2',
      );
      await db.switchToRun(ownerId: owner, targetRunId: 'R1');
      final result = await db.compareHistoryWithLatest(owner, fromRunId: 'R2');
      expect(result!.fromRunId, 'R2');
      expect(result.toRunId, 'R3');
      expect(result.isViewingSnapshot, isFalse);
      expect(result.profileUpdateDiffJson, expected!.profileUpdateDiffJson);
      expect(result.gainedFollowers.map((u) => u.userId), ['B']);
      expect(await db.viewingRunId(owner), 'R1');
      expect((await user('A')).name, 'a1');
      expect((await db.compareHistoryWithLatest(owner))!.fromRunId, 'R1');
      await db.switchBackToLatest(owner);
      expect((await user('A')).name, 'a3');
    },
  );

  test(
    'same-second rollback removes only later reports and former names',
    () async {
      await (db.update(db.syncLogs)..where((t) => t.runId.equals('R3'))).write(
        SyncLogsCompanion(timestamp: Value(t2)),
      );
      await (db.update(
        db.followUsers,
      )..where((t) => t.userId.equals('A'))).write(
        FollowUsersCompanion(
          screenName: const Value('third'),
          latestRawJson: Value(
            jsonEncode({
              'name': 'a3',
              'screen_name': 'third',
              'status': 'suspended',
            }),
          ),
        ),
      );
      await (db.update(
        db.followUsersHistory,
      )..where((t) => t.runId.equals('R2'))).write(
        FollowUsersHistoryCompanion(
          timestamp: Value(t2),
          reverseDiffJson: Value(
            jsonEncode({
              'name': 'a2',
              'screen_name': 'second',
              'status': 'normal',
            }),
          ),
        ),
      );
      await report('A', 'profile_update', t2);
      await report('A', 'suspended', t2);
      await report('B', 'new_followers_following', t2);
      await report('C', 'recovered', t2);
      await formerName('A', 'first', t2);
      await formerName('A', 'second', t2);
      await db
          .into(db.loggedAccounts)
          .insert(LoggedAccountsCompanion.insert(id: 'other'));
      await report('B', 'suspended', t1, account: 'other');
      await db.rollbackToRun(ownerId: owner, targetRunId: 'R2');
      expect((await db.getSyncLogs(owner)).map((r) => r.runId), ['R2', 'R1']);
      expect((await user('A')).screenName, 'second');
      expect(
        (await db.select(db.screenNameHistory).get()).single.screenName,
        'first',
      );
      expect(
        (await db.select(db.changeReports).get()).map((r) => (r.ownerId, r.changeType)),
        unorderedEquals([(owner, 'recovered'), ('other', 'suspended')]),
      );
    },
  );

  test(
    'a legacy run bump cannot consume a patch older than the rollback boundary',
    () async {
      // Only R1 -> R2 has a patch. R3 only changed the row's run ID.
      await (db.delete(db.followUsersHistory)
            ..where((t) => t.runId.equals('R2')))
          .go();
      final before = t2.subtract(const Duration(seconds: 1));
      await db.update(db.followUsersHistory).write(
        FollowUsersHistoryCompanion(timestamp: Value(before)),
      );
      await expectLater(
        db.rollbackToRun(ownerId: owner, targetRunId: 'R2'),
        throwsStateError,
      );
      expect((await user('A')).name, 'a3');
      expect(await db.getSyncLogs(owner), hasLength(3));
    },
  );

  test('delete skips latest and viewed runs', () async {
    await db.switchToRun(ownerId: owner, targetRunId: 'R2');
    final n = await db.deleteSyncLogs(
        ownerId: owner, runIds: ['R1', 'R2', 'R3']); // R3 最新、R2 正在查看
    expect(n, 1);
    final left = (await db.select(db.syncLogs).get()).map((l) => l.runId).toSet();
    expect(left, {'R2', 'R3'});
  });

  test('compareHistoryWithLatest works in both snapshot and latest modes', () async {
    await db.switchToRun(ownerId: owner, targetRunId: 'R2');
    final snapDiff = await db.compareHistoryWithLatest(owner);
    expect(snapDiff, isNotNull);
    expect(snapDiff!.fromRunId, 'R2');
    expect(snapDiff.toRunId, 'R3');
    expect(snapDiff.isViewingSnapshot, isTrue);
    expect(snapDiff.gainedFollowers.map((u) => u.userId), contains('B'));
    expect(snapDiff.profileChanged.map((u) => u.userId), contains('A'));

    await db.switchBackToLatest(owner);
    final latestDiff = await db.compareHistoryWithLatest(owner);
    expect(latestDiff, isNotNull);
    expect(latestDiff!.fromRunId, 'R2');
    expect(latestDiff.toRunId, 'R3');
    expect(latestDiff.isViewingSnapshot, isFalse);
    expect(latestDiff.gainedFollowers.map((u) => u.userId), contains('B'));
    expect(latestDiff.profileChanged.map((u) => u.userId), contains('A'));
    expect(latestDiff.gainedFollowers.map((u) => u.userId), isNot(contains('C')));
    expect(latestDiff.profileUpdateDiffJson.containsKey('A'), isTrue);
  });

  test('compareHistoryWithLatest ignores failed sync logs and detects status and work_experiences diffs', () async {
    // Insert a failed sync log newer than R3 — must be ignored.
    await db.into(db.syncLogs).insert(SyncLogsCompanion.insert(
      runId: 'R_FAIL',
      timestamp: DateTime.fromMillisecondsSinceEpoch(4000 * 1000),
      status: 0,
      ownerId: const Value(owner),
    ));

    // User D: suspended in R3 while remaining isFollower=true.
    await db.into(db.followUsers).insert(FollowUsersCompanion.insert(
      ownerId: owner,
      userId: 'D',
      name: const Value('d'),
      runId: const Value('R3'),
      isFollower: const Value(true),
      latestRawJson: Value(jsonEncode({
        'rest_id': 'D',
        'name': 'd',
        'status': 'suspended',
        'is_follower': true,
        'is_following': false,
      })),
    ));
    await db.into(db.followUsersHistory).insert(FollowUsersHistoryCompanion.insert(
      ownerId: owner,
      userId: 'D',
      reverseDiffJson: jsonEncode({'status': 'normal'}),
      runId: const Value('R2'),
      timestamp: t3,
    ));

    // User E: work_experiences updated in R3.
    await db.into(db.followUsers).insert(FollowUsersCompanion.insert(
      ownerId: owner,
      userId: 'E',
      name: const Value('e'),
      runId: const Value('R3'),
      isFollower: const Value(true),
      latestRawJson: Value(jsonEncode({
        'rest_id': 'E',
        'name': 'e',
        'is_follower': true,
        'is_following': false,
        'work_experiences': [
          {'title': 'Lead', 'company': 'X'},
        ],
      })),
    ));
    await db.into(db.followUsersHistory).insert(FollowUsersHistoryCompanion.insert(
      ownerId: owner,
      userId: 'E',
      reverseDiffJson: jsonEncode({'work_experiences': []}),
      runId: const Value('R2'),
      timestamp: t3,
    ));

    final diff = await db.compareHistoryWithLatest(owner);
    expect(diff, isNotNull);
    expect(diff!.toRunId, 'R3');
    expect(diff.fromRunId, 'R2');
    expect(diff.categories['suspended']!.map((u) => u.userId), contains('D'));
    expect(diff.categories['profile_update']!.map((u) => u.userId), contains('E'));
    final eDiff = jsonDecode(diff.profileUpdateDiffJson['E']!) as Map<String, dynamic>;
    expect((eDiff['diff'] as Map).containsKey('work_experiences'), isTrue);
  });
}

