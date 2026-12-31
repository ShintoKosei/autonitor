import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:autonitor/models/app_settings.dart';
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

    await source
        .into(source.loggedAccounts)
        .insert(LoggedAccountsCompanion.insert(id: 'o1'));
    await source
        .into(source.followUsers)
        .insert(
          FollowUsersCompanion.insert(
            ownerId: 'o1',
            userId: 'u1',
            name: const Value('Name'),
            avatarLocalPath: const Value('media_history/a.jpg'),
            runId: const Value('RUN1'),
            isFollower: const Value(true),
            followerSort: const Value(7),
            followingSort: const Value(9),
          ),
        );
    await source
        .into(source.followUsersHistory)
        .insert(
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

  Future<void> addRun(String id, int day) async {
    await source
        .into(source.syncLogs)
        .insert(
          SyncLogsCompanion.insert(
            ownerId: const Value('o1'),
            runId: id,
            status: 1,
            timestamp: DateTime.utc(2025, 1, day),
          ),
        );
  }

  Future<void> addFollower(String run) async {
    await source
        .into(source.followUsers)
        .insert(
          FollowUsersCompanion.insert(
            ownerId: 'o1',
            userId: 'new',
            runId: Value(run),
            isFollower: const Value(true),
            followerSort: const Value(1),
          ),
        );
  }

  test(
    'endpoint credentials and keys cannot travel through old configuration files',
    () async {
      final settings = AppSettings(
        remoteFastApiUrl:
            'https://name:private@example.invalid/api?token=private',
        fastApiApiKey: 'private',
      );
      final service = BackupRestoreService(
        source,
        currentSettings: AppSettings(
          remoteFastApiUrl: 'https://safe.invalid',
          fastApiApiKey: 'local',
        ),
      );
      final staged = await service.createConfigBackup(
        settings,
        fileName: 'config.json',
      );
      addTearDown(staged.dispose);
      expect(await staged.file.readAsString(), isNot(contains('private')));
      await staged.file.writeAsString(jsonEncode(settings.toJson()));
      final restored = await service.parseConfigBackupFile(staged.file);
      expect(restored.remoteFastApiUrl, 'https://safe.invalid');
      expect(restored.fastApiApiKey, 'local');
    },
  );

  test(
    'backups preserve deleted-run ordering across restore and rollback',
    () async {
      await addRun('RUN1', 1);
      await addRun('RUN2', 2);
      await addRun('RUN3', 3);
      await addFollower('RUN2');
      await source.deleteSyncLogs(ownerId: 'o1', runIds: ['RUN2']);
      final backup = await BackupRestoreService(
        source,
      ).createDatabaseBackup(fileName: 'links.db');
      addTearDown(backup.dispose);
      await BackupRestoreService(target).restoreDatabaseFromFile(backup.file);
      final result = await target.compareHistoryWithLatest('o1');
      expect(result!.gainedFollowers.map((r) => r.userId), ['new']);
      await target.rollbackToRun(ownerId: 'o1', targetRunId: 'RUN1');
      expect((await target.getNetworkRelationships('o1')).single.userId, 'u1');
      expect(
        await target.customSelect('SELECT * FROM history_run_links').get(),
        isEmpty,
      );
      await source.customStatement('PRAGMA foreign_keys = OFF');
      await source.customStatement('UPDATE history_run_links SET anchor = -1');
      await expectLater(
        BackupRestoreService(
          target,
        ).restoreDatabaseFromFile(await snapshot('orphan.db')),
        throwsFormatException,
      );
      expect((await target.getSyncLogs('o1')).single.runId, 'RUN1');
    },
  );

  test(
    'a deleted account cannot block backups or restore its old rows',
    () async {
      await source.viewingRunId('o1');
      await source.customStatement(
        "INSERT INTO history_view_state VALUES ('deleted', 'gone')",
      );
      await source.customStatement(
        "INSERT INTO follow_users_view_backup (owner_id, user_id) VALUES ('deleted', 'stale')",
      );
      final backup = await BackupRestoreService(
        source,
      ).createDatabaseBackup(fileName: 'orphan.db');
      addTearDown(backup.dispose);
      final service = BackupRestoreService(target);
      await service.restoreDatabaseFromFile(backup.file);
      expect(
        (await target.select(target.followUsers).get()).single.ownerId,
        'o1',
      );

      await addRun('RUN1', 1);
      await addRun('RUN2', 2);
      await addFollower('RUN2');
      await source.switchToRun(ownerId: 'o1', targetRunId: 'RUN1');
      await expectLater(
        BackupRestoreService(
          source,
        ).createDatabaseBackup(fileName: 'active.db'),
        throwsA(isA<BackupHistoryActiveException>()),
      );
      await service.restoreDatabaseFromFile(await snapshot());
      expect(
        (await target.select(target.followUsers).get()).map((r) => r.userId),
        unorderedEquals(['u1', 'new']),
      );
    },
  );

  test(
    'legacy exports taken during a view use the backed-up latest rows',
    () async {
      await addRun('RUN1', 1);
      await addRun('RUN2', 2);
      await addFollower('RUN2');
      await source.switchToRun(ownerId: 'o1', targetRunId: 'RUN1');
      final service = BackupRestoreService(target);
      await service.restoreDatabaseFromFile(await snapshot());
      final users = await target.getNetworkRelationships('o1');
      expect(
        users.singleWhere((row) => row.userId == 'new').isFollower,
        isTrue,
      );
      expect(await target.viewingRunId('o1'), isNull);
      expect(await source.viewingRunId('o1'), 'RUN1');
      await source.customStatement('DELETE FROM follow_users_view_backup');
      await expectLater(
        service.restoreDatabaseFromFile(await snapshot('broken.db')),
        throwsFormatException,
      );
      expect(await target.getNetworkRelationships('o1'), users);
    },
  );

  test(
    'an unrelated ZIP cannot replace media, but intentional empty exports can',
    () async {
      final original = File(p.join(temp.path, 'media_history', 'original.jpg'));
      await original.create(recursive: true);
      await original.writeAsString('keep');
      final other = Archive()
        ..add(ArchiveFile.string('unrelated.txt', 'other'));
      final service = BackupRestoreService(target, supportDirectory: temp);
      await expectLater(
        service.restoreMedia(ZipEncoder().encodeBytes(other)),
        throwsFormatException,
      );
      expect(await original.readAsString(), 'keep');
      final empty = await BackupRestoreService(
        source,
        supportDirectory: Directory(p.join(temp.path, 'empty')),
      ).createMediaBackup(fileName: 'empty.zip');
      addTearDown(empty.dispose);
      await service.restoreMediaFromFile(empty.file);
      expect(await original.exists(), isFalse);
      await original.writeAsString('legacy');
      await service.restoreMedia(ZipEncoder().encodeBytes(Archive()));
      expect(await original.exists(), isFalse);
    },
  );

  test('a failed media replacement rolls back the database import', () async {
    final support = Directory(p.join(temp.path, 'app'))..createSync();
    final blocker = File(p.join(support.path, 'media_history'));
    await blocker.writeAsString('keep');
    await target
        .into(target.loggedAccounts)
        .insert(LoggedAccountsCompanion.insert(id: 'keep'));
    final backup = await BackupRestoreService(
      source,
      supportDirectory: temp,
    ).createFullBackup(AppSettings(), fileName: 'full.zip');
    addTearDown(backup.dispose);
    await expectLater(
      BackupRestoreService(
        target,
        supportDirectory: support,
      ).restoreFullBackupFromFile(backup.file),
      throwsA(isA<FileSystemException>()),
    );
    expect((await target.select(target.loggedAccounts).getSingle()).id, 'keep');
    expect(await blocker.readAsString(), 'keep');
  });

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
    await source.customStatement(
      'ALTER TABLE reordered RENAME TO follow_users',
    );
  }

  test('restores by column name when the physical order differs', () async {
    await reorderFollowUsers();

    await BackupRestoreService(
      target,
    ).restoreDatabaseFromFile(await snapshot());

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
        .insert(
          ScreenNameHistoryCompanion.insert(
            ownerId: 'o1',
            userId: 'u1',
            screenName: name,
            changedAt: DateTime.fromMillisecondsSinceEpoch(0),
          ),
        );
    await add(source, 'from_backup');
    await add(target, 'stale');

    await BackupRestoreService(
      target,
    ).restoreDatabaseFromFile(await snapshot());

    final names = await target.select(target.screenNameHistory).get();
    expect(names.map((e) => e.screenName), ['from_backup']);
  });

  test('accepts a pre-v8 backup and backfills former usernames', () async {
    await source.customStatement('DROP TABLE screen_name_history');

    await BackupRestoreService(
      target,
    ).restoreDatabaseFromFile(await snapshot());

    final names = await target.select(target.screenNameHistory).get();
    expect(names.single.screenName, 'old_handle');
    expect(names.single.userId, 'u1');
  });

  test('rejects an incompatible file and leaves current data intact', () async {
    await target
        .into(target.loggedAccounts)
        .insert(LoggedAccountsCompanion.insert(id: 'keep'));
    await source.customStatement('ALTER TABLE sync_logs DROP COLUMN status');

    await expectLater(
      BackupRestoreService(target).restoreDatabaseFromFile(await snapshot()),
      throwsFormatException,
    );

    final accounts = await target.select(target.loggedAccounts).get();
    expect(accounts.map((a) => a.id), ['keep']);
    // The validation database must have been detached again.
    await expectLater(
      BackupRestoreService(
        target,
      ).restoreDatabaseFromFile(await snapshot('second.db')),
      throwsFormatException,
    );
  });
}
