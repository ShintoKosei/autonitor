import 'dart:convert';
import 'dart:io';

import 'package:autonitor/services/backup_restore_service.dart';
import 'package:autonitor/services/database.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late AppDatabase source;
  late AppDatabase target;

  setUp(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    temp = await Directory.systemTemp.createTemp('autonitor_restore_test_');
    source = AppDatabase.forTesting(NativeDatabase.memory());
    target = AppDatabase.forTesting(NativeDatabase.memory());

    await source.into(source.loggedAccounts).insert(LoggedAccountsCompanion.insert(id: 'o1'));
    await source.into(source.followUsers).insert(FollowUsersCompanion.insert(
      ownerId: 'o1',
      userId: 'u1',
      name: const Value('Name'),
      avatarLocalPath: const Value('media_history/a.jpg'),
      runId: const Value('RUN1'),
      isFollower: const Value(true),
      followerSort: const Value(7),
      followingSort: const Value(9),
    ));
    await source.into(source.followUsersHistory).insert(
      FollowUsersHistoryCompanion.insert(
        ownerId: 'o1',
        userId: 'u1',
        reverseDiffJson: jsonEncode({'screen_name': 'old_handle'}),
        runId: const Value('RUN1'),
        timestamp: DateTime.fromMillisecondsSinceEpoch(1000 * 1000),
      ),
    );
  });

  tearDown(() async {
    await source.close();
    await target.close();
    await temp.delete(recursive: true);
  });

  Future<File> snapshot([String name = 'backup.db']) async {
    final file = File(p.join(temp.path, name));
    await source.customStatement("VACUUM INTO '${file.path}'");
    return file;
  }

  /// Rebuilds follow_users the way an upgraded install has it: the columns
  /// added by migrations sit at the end instead of in declaration order.
  Future<void> reorderFollowUsers() async {
    final columns = await source
        .customSelect('PRAGMA table_info(follow_users)')
        .map((row) => row.read<String>('name'))
        .get();
    const added = ['follower_sort', 'following_sort', 'run_id'];
    final order = [...columns.where((c) => !added.contains(c)), ...added];
    expect(order, isNot(columns));
    await source.customStatement('PRAGMA foreign_keys = OFF');
    await source.customStatement(
      'CREATE TABLE reordered AS SELECT ${order.join(', ')} FROM follow_users',
    );
    await source.customStatement('DROP TABLE follow_users');
    await source.customStatement('ALTER TABLE reordered RENAME TO follow_users');
  }

  test('restores by column name when the physical order differs', () async {
    await reorderFollowUsers();

    await BackupRestoreService(target).restoreDatabaseFromFile(await snapshot());

    final user = await target.select(target.followUsers).getSingle();
    expect(user.name, 'Name');
    expect(user.avatarLocalPath, 'media_history/a.jpg');
    expect(user.runId, 'RUN1');
    expect(user.isFollower, isTrue);
    expect(user.isFollowing, isFalse);
    expect(user.followerSort, 7);
    expect(user.followingSort, 9);
  });

  test('restores screen_name_history and replaces existing rows', () async {
    Future<void> add(AppDatabase db, String name) => db
        .into(db.screenNameHistory)
        .insert(ScreenNameHistoryCompanion.insert(
          ownerId: 'o1',
          userId: 'u1',
          screenName: name,
          changedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ));
    await add(source, 'from_backup');
    await add(target, 'stale');

    await BackupRestoreService(target).restoreDatabaseFromFile(await snapshot());

    final names = await target.select(target.screenNameHistory).get();
    expect(names.map((e) => e.screenName), ['from_backup']);
  });

  test('accepts a pre-v8 backup and backfills former usernames', () async {
    await source.customStatement('DROP TABLE screen_name_history');

    await BackupRestoreService(target).restoreDatabaseFromFile(await snapshot());

    final names = await target.select(target.screenNameHistory).get();
    expect(names.single.screenName, 'old_handle');
    expect(names.single.userId, 'u1');
  });

  test('rejects an incompatible file and leaves current data intact', () async {
    await target.into(target.loggedAccounts).insert(LoggedAccountsCompanion.insert(id: 'keep'));
    await source.customStatement('ALTER TABLE sync_logs DROP COLUMN status');

    await expectLater(
      BackupRestoreService(target).restoreDatabaseFromFile(await snapshot()),
      throwsFormatException,
    );

    final accounts = await target.select(target.loggedAccounts).get();
    expect(accounts.map((a) => a.id), ['keep']);
    // The validation database must have been detached again.
    await expectLater(
      BackupRestoreService(target).restoreDatabaseFromFile(await snapshot('second.db')),
      throwsFormatException,
    );
  });
}
