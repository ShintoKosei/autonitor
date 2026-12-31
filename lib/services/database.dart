import 'dart:convert';
import 'dart:io';
import 'package:autonitor/models/twitter_user.dart';
import 'package:autonitor/services/migrations/introduce_runid.dart';
import 'package:autonitor/utils/diff_utils.dart';
import 'package:autonitor/services/migrations/purge_backfilled_unknown_reports.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

part 'database.g.dart';

/// 关系状态类报告：描述某个用户当前处于什么关系状态，跨同步累计保留。
///
/// 每个用户在同一时刻只会命中其中一条，写入时按 (owner_id, user_id) 覆盖，
/// 因此看板上的数字等于"当前处于该状态的用户数"。
const Set<String> kCumulativeChangeTypes = {
  'normal_unfollowed',
  'mutual_unfollowed',
  'oneway_unfollowed',
  'self_unfollowed',
  'temporarily_restricted',
  'suspended',
  'deactivated',
  'recovered',
  'other_reasons',
};

/// 事件类报告：描述"本次同步发生了什么"，每次同步整体替换。
const Set<String> kTransientChangeTypes = {
  'profile_update',
  'new_followers_following',
  'be_followed_back',
  'followed_back',
  'locked',
  'unlocked',
};

//数据库表定义
@DataClassName('LoggedAccount')
class LoggedAccounts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text().nullable()();
  TextColumn get screenName => text().nullable()();
  TextColumn get bio => text().nullable()();
  TextColumn get location => text().nullable()();
  TextColumn get link => text().nullable()();
  TextColumn get joinTime => text().nullable()();
  BoolColumn get isVerified =>
      boolean().nullable().withDefault(const Constant(false))();
  BoolColumn get isProtected =>
      boolean().nullable().withDefault(const Constant(false))();
  IntColumn get followersCount => integer().withDefault(const Constant(0))();
  IntColumn get followingCount => integer().withDefault(const Constant(0))();
  IntColumn get statusesCount => integer().withDefault(const Constant(0))();
  IntColumn get mediaCount => integer().withDefault(const Constant(0))();
  IntColumn get favouritesCount => integer().withDefault(const Constant(0))();
  IntColumn get listedCount => integer().withDefault(const Constant(0))();
  TextColumn get latestRawJson => text().named('latest_raw_json').nullable()();
  TextColumn get avatarUrl => text().nullable()();
  TextColumn get bannerUrl => text().nullable()();
  TextColumn get avatarLocalPath =>
      text().named('avatar_local_path').nullable()();
  TextColumn get bannerLocalPath =>
      text().named('banner_local_path').nullable()();
  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('AccountProfileHistoryEntry')
class AccountProfileHistory extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get ownerId => text()
      .named('owner_id')
      .references(LoggedAccounts, #id, onDelete: KeyAction.cascade)();
  TextColumn get reverseDiffJson => text().named('reverse_diff_json')();
  DateTimeColumn get timestamp => dateTime()();
}

@DataClassName('FollowUser')
class FollowUsers extends Table {
  TextColumn get ownerId => text()
      .named('owner_id')
      .references(LoggedAccounts, #id, onDelete: KeyAction.cascade)();
  TextColumn get userId => text().named('user_id')();
  TextColumn get latestRawJson => text().named('latest_raw_json').nullable()();
  TextColumn get name => text().nullable()();
  TextColumn get screenName => text().nullable()();
  TextColumn get avatarUrl => text().nullable()();
  TextColumn get bannerUrl => text().nullable()();
  TextColumn get bio => text().nullable()();
  TextColumn get avatarLocalPath =>
      text().named('avatar_local_path').nullable()();
  TextColumn get bannerLocalPath =>
      text().named('banner_local_path').nullable()();
  TextColumn get runId => text().named('run_id').nullable()();
  BoolColumn get isFollower => boolean().withDefault(const Constant(false))();
  BoolColumn get isFollowing => boolean().withDefault(const Constant(false))();

  // Sort columns (Added in v2)
  IntColumn get followerSort => integer().nullable()();
  IntColumn get followingSort => integer().nullable()();

  @override
  Set<Column> get primaryKey => {ownerId, userId};
}

@DataClassName('FollowUserHistoryEntry')
class FollowUsersHistory extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get ownerId => text().named('owner_id')();
  TextColumn get userId => text().named('user_id')();
  TextColumn get reverseDiffJson => text().named('reverse_diff_json')();
  TextColumn get runId => text().named('run_id').nullable()();
  DateTimeColumn get timestamp => dateTime()();
  @override
  List<String> get customConstraints => [
    'FOREIGN KEY(owner_id, user_id) REFERENCES follow_users(owner_id, user_id) ON DELETE CASCADE',
  ];
}

@DataClassName('ChangeReportEntry')
class ChangeReports extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get ownerId => text()
      .named('owner_id')
      .references(LoggedAccounts, #id, onDelete: KeyAction.cascade)();
  TextColumn get userId => text().named('user_id')();
  TextColumn get changeType => text().named('change_type')();
  DateTimeColumn get timestamp => dateTime()();
  TextColumn get userSnapshotJson =>
      text().named('user_snapshot_json').nullable()();
}

/// 用户名（@handle）更改记录：每行是某个用户**曾经**使用过的用户名。
/// 账号以 rest_id 为准，改名后仍是同一条 follow_users 记录，旧名在这里留痕，
/// 用于按旧用户名搜索 / 解析到原账号。
@DataClassName('ScreenNameHistoryEntry')
class ScreenNameHistory extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get ownerId => text().named('owner_id')();
  TextColumn get userId => text().named('user_id')();
  TextColumn get screenName => text().named('screen_name')();
  DateTimeColumn get changedAt => dateTime().named('changed_at')();
}

@DataClassName('MediaHistoryEntry')
class MediaHistory extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get mediaType => text().named('media_type')();
  TextColumn get localFilePath => text().named('local_file_path')();
  TextColumn get remoteUrl => text().named('remote_url')();
  BoolColumn get isHighQuality =>
      boolean().named('is_high_quality').withDefault(const Constant(false))();
}

@DataClassName('SyncLogsEntry')
class SyncLogs extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get runId => text().named('run_id')();
  DateTimeColumn get timestamp => dateTime().named('timestamp')();
  IntColumn get status => integer().named('status')();
  TextColumn get ownerId =>
      text().named('owner_id').withDefault(const Constant(''))();
}

@DriftDatabase(
  tables: [
    LoggedAccounts,
    AccountProfileHistory,
    FollowUsers,
    FollowUsersHistory,
    ChangeReports,
    MediaHistory,
    SyncLogs,
    ScreenNameHistory,
  ],
)
// 主class
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  /// 测试用：传入内存数据库。
  AppDatabase.forTesting(super.e);
  // 数据库迁移
  @override
  // [Upgraded] Upgrade to version 3 to include indices
  int get schemaVersion => 9;

  /// 全新安装只走 onCreate，之前的索引只在 onUpgrade 里建，导致新库完全没有索引。
  static const List<String> _indexStatements = [
    'CREATE INDEX IF NOT EXISTS idx_follower_sort ON follow_users (owner_id, is_follower, follower_sort)',
    'CREATE INDEX IF NOT EXISTS idx_following_sort ON follow_users (owner_id, is_following, following_sort)',
    'CREATE INDEX IF NOT EXISTS idx_fuh_user ON follow_users_history (owner_id, user_id, id)',
    'CREATE INDEX IF NOT EXISTS idx_fuh_run ON follow_users_history (run_id)',
    'CREATE INDEX IF NOT EXISTS idx_reports_owner_type ON change_reports (owner_id, change_type, user_id)',
    'CREATE INDEX IF NOT EXISTS idx_reports_user ON change_reports (owner_id, user_id)',
    'CREATE INDEX IF NOT EXISTS idx_sync_logs_owner ON sync_logs (owner_id, timestamp)',
    'CREATE INDEX IF NOT EXISTS idx_sync_logs_run ON sync_logs (run_id)',
    'CREATE INDEX IF NOT EXISTS idx_account_history_owner ON account_profile_history (owner_id, timestamp)',
    'CREATE INDEX IF NOT EXISTS idx_snh_user ON screen_name_history (owner_id, user_id)',
    'CREATE INDEX IF NOT EXISTS idx_snh_name ON screen_name_history (owner_id, screen_name COLLATE NOCASE)',
    'CREATE INDEX IF NOT EXISTS idx_media_history_url ON media_history (remote_url)',
  ];

  /// 从反向补丁里回填旧用户名；v8 迁移和恢复旧备份共用。
  static const String screenNameHistoryBackfillSql = '''
INSERT INTO screen_name_history (owner_id, user_id, screen_name, changed_at)
SELECT owner_id, user_id, json_extract(reverse_diff_json, '\$.screen_name'), timestamp
FROM follow_users_history
WHERE CASE WHEN json_valid(reverse_diff_json)
           THEN json_type(reverse_diff_json, '\$.screen_name') = 'text'
           ELSE 0 END
  AND json_extract(reverse_diff_json, '\$.screen_name') <> ''
''';

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
      for (final sql in _indexStatements) {
        await customStatement(sql);
      }
    },
    onUpgrade: (Migrator m, int from, int to) async {
      if (from < 2) {
        await m.addColumn(followUsers, followUsers.followerSort);
        await m.addColumn(followUsers, followUsers.followingSort);
      }
      if (from < 3) {
        // [Performance Fix] Create indices for sorting columns
        // This makes ORDER BY + LIMIT/OFFSET extremely fast
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_follower_sort ON follow_users (owner_id, is_follower, follower_sort)',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_following_sort ON follow_users (owner_id, is_following, following_sort)',
        );
      }
      if (from < 4) {
        // [New Migration] Add run_id columns
        await customStatement(
          'ALTER TABLE follow_users ADD COLUMN run_id TEXT',
        );
      }
      if (from < 5) {
        await MigrateToV5.execute(this);
      }
      if (from < 6) {
        // 清掉旧版本把 `unknown_error` 当成结论回填出来的「其它原因」行。
        await PurgeBackfilledUnknownReports.execute(this);
      }
      if (from < 7) {
        for (final sql in _indexStatements.take(9)) {
          await customStatement(sql);
        }
      }
      if (from < 8) {
        await m.createTable(screenNameHistory);
        // 从已有的反向补丁里回填：补丁里的 screen_name 就是改名前的旧用户名。
        await customStatement(screenNameHistoryBackfillSql);
        for (final sql in _indexStatements.skip(9).take(2)) {
          await customStatement(sql);
        }
      }
      if (from < 9) {
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_media_history_url ON media_history (remote_url)',
        );
      }
    },
  );
  // 快捷方法

  Future<List<TypedResult>> getFollowHistoryWithLogs(
    String ownerId,
    String userId,
  ) {
    return (select(followUsersHistory).join([
            leftOuterJoin(
              syncLogs,
              syncLogs.ownerId.equalsExp(followUsersHistory.ownerId) &
                  syncLogs.runId.equalsExp(followUsersHistory.runId),
            ),
          ])
          ..where(
            followUsersHistory.ownerId.equals(ownerId) &
                followUsersHistory.userId.equals(userId),
          )
          ..orderBy([
            OrderingTerm.desc(syncLogs.timestamp),
          ])) // Order by master run time
        .get();
  }

  Future<List<FollowUser>> getNetworkRelationships(String ownerId) async {
    return (select(
      followUsers,
    )..where((tbl) => tbl.ownerId.equals(ownerId))).get();
  }

  Future<void> batchUpsertNetworkRelationships(
    List<FollowUsersCompanion> companions,
  ) async {
    await batch((batch) {
      for (final companion in companions) {
        batch.insert(
          followUsers,
          companion,
          mode: InsertMode.insertOrReplace,
          onConflict: DoUpdate(
            (old) => FollowUsersCompanion(
              name: companion.name,
              screenName: companion.screenName,
              avatarUrl: companion.avatarUrl,
              bannerUrl: companion.bannerUrl,
              bio: companion.bio,
              latestRawJson: companion.latestRawJson,
              isFollower: companion.isFollower,
              isFollowing: companion.isFollowing,
              followerSort: companion.followerSort,
              followingSort: companion.followingSort,
              avatarLocalPath: companion.avatarLocalPath,
              bannerLocalPath: companion.bannerLocalPath,
            ),
          ),
        );
      }
    });
  }

  Future<void> deleteNetworkRelationships(
    String ownerId,
    List<String> userIdsToRemove,
  ) async {
    await (delete(followUsers)..where(
          (tbl) =>
              tbl.ownerId.equals(ownerId) & tbl.userId.isIn(userIdsToRemove),
        ))
        .go();
  }

  Future<void> batchInsertScreenNameHistory(
    List<ScreenNameHistoryCompanion> rows,
  ) async {
    await batch((batch) => batch.insertAll(screenNameHistory, rows));
  }

  Future<void> batchInsertFollowUsersHistory(
    List<FollowUsersHistoryCompanion> historyCompanions,
  ) async {
    await batch((batch) {
      batch.insertAll(followUsersHistory, historyCompanions);
    });
  }

  Future<void> replaceChangeReport(
    String ownerId,
    List<ChangeReportsCompanion> reportCompanions,
  ) async {
    // 状态类：描述某个关系用户当前处于什么状态，跨同步累计保留。
    // 事件类：描述"本次同步发生了什么"，每次同步整体替换。
    final cumulative = reportCompanions
        .where((c) => kCumulativeChangeTypes.contains(c.changeType.value))
        .toList();
    final transient = reportCompanions
        .where((c) => !kCumulativeChangeTypes.contains(c.changeType.value))
        .toList();
    final touchedUserIds = cumulative
        .map((c) => c.userId.value)
        .toSet()
        .toList();

    await transaction(() async {
      // 1) 事件类整体替换。
      await (delete(changeReports)..where(
            (tbl) =>
                tbl.ownerId.equals(ownerId) &
                tbl.changeType.isIn(kTransientChangeTypes.toList()),
          ))
          .go();

      // 2) 状态类只替换本次涉及的这些用户，其他用户的历史状态保留。
      if (touchedUserIds.isNotEmpty) {
        await (delete(changeReports)..where(
              (tbl) =>
                  tbl.ownerId.equals(ownerId) &
                  tbl.changeType.isIn(kCumulativeChangeTypes.toList()) &
                  tbl.userId.isIn(touchedUserIds),
            ))
            .go();
      }

      if (transient.isNotEmpty || cumulative.isNotEmpty) {
        await batch((batch) {
          batch.insertAll(changeReports, [...transient, ...cumulative]);
        });
      }

      // 3) 回填：升级前只写进 follow_users.status、没进过报告表的历史状态。
      await _backfillStatusReports(ownerId);
    });
  }

  /// 把 `follow_users.status` 中已有的关系状态补成报告行，每个用户最多一条。
  ///
  /// 旧版本每次同步都会清空 change_reports，导致历史状态（取关/冻结/注销…）
  /// 只剩在看板之外的用户表里。该回填让累计视图在升级后立刻反映真实情况。
  ///
  /// 注意：`unknown_error` / `unknown_gql_response` **不在回填范围内**。
  /// 它们表示"查询失败、状态未知"，不是一种关系结论；早期版本把它们映射成
  /// `other_reasons`，结果看板上的「其它原因」被历史遗留行灌到几百条
  /// （一份实测数据库里 362 条 unknown 状态被回填成 291 条报告）。
  ///
  /// `status` 保存在 `latest_raw_json` 里，因此用 `json_extract` 读取。
  Future<void> _backfillStatusReports(String ownerId) async {
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final statusList = kCumulativeChangeTypes
        .map((type) => "'$type'")
        .join(', ');
    await customStatement(
      '''
INSERT INTO change_reports (owner_id, user_id, change_type, timestamp, user_snapshot_json)
SELECT f.owner_id,
       f.user_id,
       CASE
         WHEN f.status IN ('unknown_error', 'unknown_gql_response') THEN 'other_reasons'
         ELSE f.status
       END,
       ?,
       NULL
FROM (
       SELECT owner_id,
              user_id,
              json_extract(latest_raw_json, '\$.status') AS status
       FROM follow_users
       WHERE owner_id = ?
     ) AS f
WHERE f.status IS NOT NULL
  AND f.status <> 'normal'
  AND f.status IN ('normal_unfollowed', 'mutual_unfollowed', 'oneway_unfollowed', 'self_unfollowed',
                   'temporarily_restricted', 'suspended', 'deactivated', 'recovered')
  AND NOT EXISTS (
        SELECT 1 FROM change_reports c
        WHERE c.owner_id = f.owner_id
          AND c.user_id = f.user_id
          AND c.change_type IN ($statusList)
      )
''',
      [nowSeconds, ownerId],
    );
  }

  Future<int> insertMediaHistory(MediaHistoryCompanion companion) {
    return into(mediaHistory).insert(companion);
  }

  Future<void> updateFollowUserLocalPath({
    required String ownerId,
    required String userId,
    String? avatarPath,
    String? bannerPath,
  }) {
    final companion = FollowUsersCompanion(
      avatarLocalPath: avatarPath == null
          ? const Value.absent()
          : Value(avatarPath),
      bannerLocalPath: bannerPath == null
          ? const Value.absent()
          : Value(bannerPath),
      bannerUrl: const Value.absent(),
    );

    return (update(followUsers)..where(
          (tbl) => tbl.ownerId.equals(ownerId) & tbl.userId.equals(userId),
        ))
        .write(companion);
  }

  Future<void> updateLoggedAccountLocalPath({
    required String accountId,
    String? avatarPath,
    String? bannerPath,
  }) {
    final companion = LoggedAccountsCompanion(
      avatarLocalPath: avatarPath == null
          ? const Value.absent()
          : Value(avatarPath),
      bannerLocalPath: bannerPath == null
          ? const Value.absent()
          : Value(bannerPath),
    );

    return (update(
      loggedAccounts,
    )..where((tbl) => tbl.id.equals(accountId))).write(companion);
  }

  // Drift persists dates with second precision. Keep reads and destructive
  // operations in the same order even if two runs finished in one second.
  SimpleSelectStatement<$SyncLogsTable, SyncLogsEntry> _syncLogQuery(
    String ownerId,
  ) => select(syncLogs)
    // A failed attempt is a log entry, never a restorable snapshot.
    ..where((t) => t.ownerId.equals(ownerId) & t.status.equals(1))
    ..orderBy([
      (t) => OrderingTerm.desc(t.timestamp),
      (t) => OrderingTerm.desc(t.id),
    ]);

  Future<List<SyncLogsEntry>> getSyncLogs(String ownerId) =>
      _syncLogQuery(ownerId).get();

  Stream<List<SyncLogsEntry>> watchSyncLogs(String ownerId) =>
      _syncLogQuery(ownerId).watch();

  // ---------------------------------------------------------------------------
  // 历史快照：切换（非破坏性，可切回）与回滚（破坏性）
  // ---------------------------------------------------------------------------

  static const _followUserCols =
      'owner_id, user_id, latest_raw_json, name, screen_name, avatar_url, banner_url, bio, '
      'avatar_local_path, banner_local_path, run_id, is_follower, is_following, follower_sort, following_sort';

  Future<void> _ensureViewTables() async {
    await customStatement(
      'CREATE TABLE IF NOT EXISTS follow_users_view_backup AS SELECT * FROM follow_users WHERE 0',
    );
    await customStatement(
      'CREATE TABLE IF NOT EXISTS history_view_state (owner_id TEXT PRIMARY KEY, run_id TEXT NOT NULL)',
    );
  }

  Future<void> _ensureHistoryRunLinks() async {
    await customStatement(
      'CREATE TABLE IF NOT EXISTS history_run_links ('
      'anchor INTEGER NOT NULL REFERENCES sync_logs(id) ON DELETE CASCADE, '
      'run_id TEXT NOT NULL, PRIMARY KEY (anchor, run_id))',
    );
    // Some upgraded databases have foreign keys disabled.
    await customStatement(
      'CREATE TRIGGER IF NOT EXISTS remove_history_run_links '
      'AFTER DELETE ON sync_logs BEGIN '
      'DELETE FROM history_run_links WHERE anchor = OLD.id; END',
    );
  }

  /// Called inside the restore transaction. A future switch back to latest
  /// must never apply backups of users from the previous database.
  Future<void> resetHistoryForRestore() async {
    await _ensureViewTables();
    await _ensureHistoryRunLinks();
    await customStatement('DELETE FROM main.history_view_state');
    await customStatement('DELETE FROM main.follow_users_view_backup');
  }

  /// 当前正在查看的历史 runId；null 表示在最新数据上。
  Future<String?> viewingRunId(String ownerId, {bool readOnly = false}) async {
    if (readOnly) {
      final table = await customSelect(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='history_view_state'",
      ).getSingleOrNull();
      if (table == null) return null;
    } else {
      await _ensureViewTables();
    }
    final row = await customSelect(
      'SELECT run_id FROM history_view_state WHERE owner_id = ?',
      variables: [Variable<String>(ownerId)],
    ).getSingleOrNull();
    return row?.read<String>('run_id');
  }

  Future<void> _backupFollowUsers(String ownerId) async {
    await customStatement(
      'DELETE FROM follow_users_view_backup WHERE owner_id = ?',
      [ownerId],
    );
    await customStatement(
      'INSERT INTO follow_users_view_backup SELECT * FROM follow_users WHERE owner_id = ?',
      [ownerId],
    );
  }

  /// 用备份覆盖回 follow_users。用 UPSERT 而不是 DELETE/REPLACE，避免外键级联误删历史。
  Future<void> _restoreFollowUsers(String ownerId) async {
    final cols = _followUserCols
        .split(', ')
        .where((c) => c != 'owner_id' && c != 'user_id');
    final set = cols.map((c) => '$c = excluded.$c').join(', ');
    await customStatement(
      'INSERT INTO follow_users ($_followUserCols) '
      'SELECT $_followUserCols FROM follow_users_view_backup WHERE owner_id = ? '
      'ON CONFLICT(owner_id, user_id) DO UPDATE SET $set',
      [ownerId],
    );
  }

  Future<Set<String>> _runsAfter(
    String ownerId,
    List<SyncLogsEntry> logs,
    String target,
  ) async {
    final boundary = logs.indexWhere((log) => log.runId == target);
    if (boundary < 0) throw StateError('Unknown sync run');
    if (boundary == 0) return {};
    final newer = {for (final run in logs.take(boundary)) run.runId};
    final linked = await customSelect(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='history_run_links'",
    ).getSingleOrNull();
    if (linked != null) {
      final links = await customSelect(
        'SELECT links.run_id, logs.run_id AS anchor FROM history_run_links links '
        'JOIN sync_logs logs ON logs.id = links.anchor WHERE logs.owner_id = ?',
        variables: [Variable<String>(ownerId)],
      ).get();
      for (final link in links) {
        if (newer.contains(link.read<String>('anchor'))) {
          newer.add(link.read<String>('run_id'));
        }
      }
    }
    return newer;
  }

  // A patch identifies the previous version's run, not the run during which
  // the patch was written. A user may also have been unchanged for many runs.
  // Use the same walk for read-only comparisons, viewing and rollback.
  Stream<
    ({
      FollowUser current,
      FollowUser? previous,
      List<FollowUserHistoryEntry> steps,
    })
  >
  _changesSince(
    String ownerId,
    List<SyncLogsEntry> logs,
    String target, {
    bool readBackup = false,
  }) async* {
    final newer = await _runsAfter(ownerId, logs, target);
    // Only fetch rows changed since the requested run. Keep the number of
    // parameters below the SQLite limit, including on older devices.
    final ids = newer.toList();
    for (var start = 0; start < ids.length; start += 500) {
      final runs = ids.skip(start).take(500);
      // A historical view replaces follow_users. Every explicit comparison
      // still starts from the latest rows, without switching the active view.
      final table = readBackup ? 'follow_users_view_backup' : 'follow_users';
      final users = await customSelect(
        'SELECT $_followUserCols FROM $table WHERE owner_id = ? '
        'AND run_id IN (${List.filled(runs.length, '?').join(',')}) ORDER BY user_id',
        variables: [Variable(ownerId), for (final run in runs) Variable(run)],
      ).map((row) => followUsers.map(row.data)).get();
      for (var offset = 0; offset < users.length; offset += 500) {
        final batch = users.skip(offset).take(500);
        final userIds = batch.map((row) => row.userId);
        final history =
            await (select(followUsersHistory)
                  ..where(
                    (t) => t.ownerId.equals(ownerId) & t.userId.isIn(userIds),
                  )
                  ..orderBy([
                    (t) => OrderingTerm.desc(t.timestamp),
                    (t) => OrderingTerm.desc(t.id),
                  ]))
                .get();
        final byUser = <String, List<FollowUserHistoryEntry>>{};
        for (final h in history) {
          (byUser[h.userId] ??= []).add(h);
        }

        for (final user in batch) {
          final steps = <FollowUserHistoryEntry>[];
          FollowUser? previous;
          Map<String, dynamic>? original;
          Map<String, dynamic>? raw;
          for (final patch
              in byUser[user.userId] ?? const <FollowUserHistoryEntry>[]) {
            // Malformed history must abort a write, never turn an existing
            // user into a "new" one that a rollback would then delete.
            original ??=
                jsonDecode(user.latestRawJson!) as Map<String, dynamic>;
            raw ??= original;
            if (jsonDecode(patch.reverseDiffJson) is! Map<String, dynamic>) {
              throw const FormatException('Invalid history patch');
            }
            raw = applyReversePatch(raw, patch.reverseDiffJson)!;
            steps.add(patch);
            if (newer.contains(patch.runId)) continue;
            final state = raw;
            final latest = original;
            String? field(String key, String? fallback) =>
                state.containsKey(key) || latest.containsKey(key)
                ? state[key] as String?
                : fallback;
            final follower = state['is_follower'] as bool? ?? user.isFollower;
            final following =
                state['is_following'] as bool? ?? user.isFollowing;
            // Sort positions aren't in the patches. Keep any known position,
            // then append restored relationships by the list's userId tie-break.
            // Suspended/deactivated accounts can retain both flags while hidden.
            const hidden = {'suspended', 'deactivated'};
            final unavailable =
                hidden.contains(state['status']) ||
                hidden.contains(state['kept_ids_status']);
            int? rank(bool belongs, int? current) {
              if (!belongs || unavailable) return null;
              return current ?? 0x7fffffffffffffff;
            }

            previous = user.copyWith(
              latestRawJson: Value(jsonEncode(state)),
              name: Value(field('name', user.name)),
              screenName: Value(field('screen_name', user.screenName)),
              avatarUrl: Value(field('avatar_url', user.avatarUrl)),
              bannerUrl: Value(field('banner_url', user.bannerUrl)),
              bio: Value(field('bio', user.bio)),
              avatarLocalPath: Value(state['avatar_local_path'] as String?),
              bannerLocalPath: Value(state['banner_local_path'] as String?),
              isFollower: follower,
              isFollowing: following,
              followerSort: Value(rank(follower, user.followerSort)),
              followingSort: Value(rank(following, user.followingSort)),
              runId: Value(patch.runId),
            );
            break;
          }
          yield (current: user, previous: previous, steps: steps);
        }
      }
    }
  }

  Future<List<int>> _applyStateAsOfRun(
    String ownerId,
    List<SyncLogsEntry> logs,
    SyncLogsEntry target, {
    required bool destructive,
  }) async {
    final applied = <int>[];
    final added = <String>[];
    final targetTime = target.timestamp;
    await for (final pair in _changesSince(ownerId, logs, target.runId)) {
      final user = pair.current;
      final previous = pair.previous;
      if (destructive &&
          pair.steps.isNotEmpty &&
          pair.steps.last.timestamp.isBefore(targetTime)) {
        throw StateError(
          'Cannot undo a change made before the rollback target.',
        );
      }
      if (previous != null) {
        if (destructive) {
          applied.addAll(pair.steps.map((patch) => patch.id));
          if (pair.steps.last.timestamp == targetTime) {
            await _removeTiedChanges(previous, user, pair.steps, targetTime);
          }
        }
        await update(followUsers).replace(previous);
      } else if (destructive) {
        added.add(user.userId);
        if (added.length == 500) {
          await _deleteAdditions(ownerId, added, targetTime);
          added.clear();
        }
      } else {
        // Introduced after the target. Keep the row for the history FK,
        // without counting it in either direction until we switch back.
        await (update(followUsers)..where(
              (t) => t.ownerId.equals(ownerId) & t.userId.equals(user.userId),
            ))
            .write(
              const FollowUsersCompanion(
                isFollower: Value(false),
                isFollowing: Value(false),
              ),
            );
      }
    }
    if (added.isNotEmpty) await _deleteAdditions(ownerId, added, targetTime);
    return applied;
  }

  // Reports and former names have no run ID. Only remove events supported
  // by a reverted patch, never all events in the target second.
  Future<void> _removeTiedChanges(
    FollowUser previous,
    FollowUser current,
    List<FollowUserHistoryEntry> steps,
    DateTime target,
  ) async {
    final before = _comparisonJson(previous.latestRawJson);
    final after = _comparisonJson(current.latestRawJson);
    final statuses = {
      for (final key in ['status', 'kept_ids_status'])
        if (before[key] != after[key] &&
            kCumulativeChangeTypes.contains(after[key]))
          after[key] as String,
    };
    if (statuses.isNotEmpty) {
      await (delete(changeReports)..where(
            (t) =>
                t.ownerId.equals(current.ownerId) &
                t.userId.equals(current.userId) &
                t.timestamp.equals(target) &
                t.changeType.isIn(statuses),
          ))
          .go();
    }
    for (final patch in steps) {
      if (patch.timestamp != target) continue;
      final name = jsonDecode(patch.reverseDiffJson)['screen_name'];
      if (name is! String) continue;
      await customStatement(
        'DELETE FROM screen_name_history WHERE id = ('
        'SELECT id FROM screen_name_history WHERE owner_id = ? '
        'AND user_id = ? AND changed_at = ? AND screen_name = ? '
        'ORDER BY id DESC LIMIT 1)',
        [
          current.ownerId,
          current.userId,
          target.millisecondsSinceEpoch ~/ 1000,
          name,
        ],
      );
    }
  }

  // Older clients could advance run_id on a media retry without writing a
  // patch. An earlier report or rename proves the user already existed.
  // Check only deletion candidates, using the (owner_id, user_id) indexes.
  Future<void> _deleteAdditions(
    String ownerId,
    List<String> ids,
    DateTime target,
  ) async {
    final reports = select(changeReports)
      ..where(
        (t) =>
            t.ownerId.equals(ownerId) &
            t.userId.isIn(ids) &
            t.timestamp.isSmallerThanValue(target),
      )
      ..limit(1);
    final names = select(screenNameHistory)
      ..where(
        (t) =>
            t.ownerId.equals(ownerId) &
            t.userId.isIn(ids) &
            t.changedAt.isSmallerThanValue(target),
      )
      ..limit(1);
    if (await reports.getSingleOrNull() != null ||
        await names.getSingleOrNull() != null) {
      throw StateError(
        'Incomplete history. Rollback would remove an existing user.',
      );
    }
    // Rows for a removed addition cannot survive even on a timestamp tie.
    await (delete(
      changeReports,
    )..where((t) => t.ownerId.equals(ownerId) & t.userId.isIn(ids))).go();
    await (delete(
      screenNameHistory,
    )..where((t) => t.ownerId.equals(ownerId) & t.userId.isIn(ids))).go();
    await (delete(
      followUsersHistory,
    )..where((t) => t.ownerId.equals(ownerId) & t.userId.isIn(ids))).go();
    await (delete(
      followUsers,
    )..where((t) => t.ownerId.equals(ownerId) & t.userId.isIn(ids))).go();
  }

  /// 非破坏性切换：把查看基准切到某次同步，不删任何数据；切到最新或调用 [switchBackToLatest] 即可恢复。
  Future<void> switchToRun({
    required String ownerId,
    required String targetRunId,
  }) async {
    await _ensureViewTables();
    await transaction(() async {
      final logs = await getSyncLogs(ownerId);
      final target = logs.singleWhere((run) => run.runId == targetRunId);
      final viewing = await viewingRunId(ownerId);
      if (logs.first.id == target.id) {
        if (viewing != null) await _switchBackInTx(ownerId);
        return;
      }
      if (viewing != null) {
        await _restoreFollowUsers(ownerId); // 先回到最新，再从最新出发切换
      } else {
        await _backupFollowUsers(ownerId);
      }
      await _applyStateAsOfRun(ownerId, logs, target, destructive: false);
      await customStatement(
        'INSERT INTO history_view_state (owner_id, run_id) VALUES (?, ?) '
        'ON CONFLICT(owner_id) DO UPDATE SET run_id = excluded.run_id',
        [ownerId, targetRunId],
      );
    });
  }

  Future<void> _switchBackInTx(String ownerId) async {
    await _restoreFollowUsers(ownerId);
    await customStatement(
      'DELETE FROM follow_users_view_backup WHERE owner_id = ?',
      [ownerId],
    );
    await customStatement('DELETE FROM history_view_state WHERE owner_id = ?', [
      ownerId,
    ]);
  }

  Future<void> switchBackToLatest(String ownerId) async {
    await _ensureViewTables();
    await transaction(() => _switchBackInTx(ownerId));
  }

  /// 破坏性回滚：把状态还原到某次同步，并删除之后的同步记录、变更报告、历史补丁、曾用名记录。
  Future<void> rollbackToRun({
    required String ownerId,
    required String targetRunId,
  }) async {
    await _ensureViewTables();
    await transaction(() async {
      if (await viewingRunId(ownerId) != null) await _switchBackInTx(ownerId);

      final logs = await getSyncLogs(ownerId);
      final targetLog = logs.singleWhere((run) => run.runId == targetRunId);
      final targetTime = targetLog.timestamp;

      final applied = await _applyStateAsOfRun(
        ownerId,
        logs,
        targetLog,
        destructive: true,
      );
      for (var i = 0; i < applied.length; i += 500) {
        final chunk = applied.sublist(i, (i + 500).clamp(0, applied.length));
        await (delete(
          followUsersHistory,
        )..where((t) => t.ownerId.equals(ownerId) & t.id.isIn(chunk))).go();
      }

      await (delete(syncLogs)..where(
            (t) =>
                t.ownerId.equals(ownerId) &
                (t.timestamp.isBiggerThanValue(targetTime) |
                    (t.timestamp.equals(targetTime) &
                        t.id.isBiggerThanValue(targetLog.id))),
          ))
          .go();
      // Each successful sync replaces all transient reports. Cumulative
      // reports may have survived from an earlier run in the same second.
      await (delete(changeReports)..where((t) {
            var later = t.timestamp.isBiggerThanValue(targetTime);
            if (targetLog.id != logs.first.id) {
              later =
                  later |
                  (t.timestamp.equals(targetTime) &
                      t.changeType.isIn(kTransientChangeTypes));
            }
            return t.ownerId.equals(ownerId) & later;
          }))
          .go();
      await (delete(screenNameHistory)..where(
            (t) =>
                t.ownerId.equals(ownerId) &
                t.changedAt.isBiggerThanValue(targetTime),
          ))
          .go();
    });
  }

  /// 删除时间线条目，保留用户历史补丁和可回放的先后关系。
  Future<int> deleteSyncLogs({
    required String ownerId,
    required List<String> runIds,
  }) async {
    if (runIds.isEmpty) return 0;
    return transaction(() async {
      final logs = await getSyncLogs(ownerId);
      if (logs.isEmpty) return 0;
      final viewing = await viewingRunId(ownerId);
      final requested = runIds.toSet()
        ..remove(logs.first.runId)
        ..remove(viewing);
      if (requested.isEmpty) return 0;

      // The newest remaining run immediately after a removed run is on
      // exactly the same side of every surviving comparison boundary.
      // Preserve just that link for referenced IDs, without rewriting users,
      // their patches or a snapshot currently being viewed.
      final anchors = <SyncLogsEntry, int>{};
      var anchor = logs.first.id;
      for (final log in logs) {
        if (requested.contains(log.runId)) {
          anchors[log] = anchor;
        } else {
          anchor = log.id;
        }
      }
      if (anchors.isEmpty) return 0;
      await _ensureHistoryRunLinks();
      final referenced = await customSelect(
        'SELECT run_id FROM follow_users WHERE owner_id = ? '
        'UNION SELECT run_id FROM follow_users_history WHERE owner_id = ? '
        'UNION SELECT run_id FROM follow_users_view_backup WHERE owner_id = ?',
        variables: List.filled(3, Variable<String>(ownerId)),
      ).map((r) => r.readNullable<String>('run_id')).get();
      final refs = referenced.toSet();
      for (final entry in anchors.entries) {
        await customStatement(
          'UPDATE history_run_links SET anchor = ? WHERE anchor = ?',
          [entry.value, entry.key.id],
        );
        if (refs.contains(entry.key.runId)) {
          await customStatement(
            'INSERT INTO history_run_links (anchor, run_id) VALUES (?, ?)',
            [entry.value, entry.key.runId],
          );
        }
      }
      final ids = anchors.keys.map((log) => log.id).toList();
      var deleted = 0;
      for (var i = 0; i < ids.length; i += 500) {
        deleted +=
            await (delete(syncLogs)..where(
                  (t) =>
                      t.ownerId.equals(ownerId) &
                      t.id.isIn(ids.skip(i).take(500)),
                ))
                .go();
      }
      return deleted;
    });
  }

  /// 对比「当前查看的历史快照 vs 最新」；若当前已在最新数据上，则对比「指定或上一次同步 vs 最新」。
  Future<HistoryCompareResult?> compareHistoryWithLatest(
    String ownerId, {
    String? fromRunId,
  }) async {
    final logs = await getSyncLogs(ownerId);
    if (logs.isEmpty) return null;
    final viewing = await viewingRunId(ownerId, readOnly: true);
    final previous = logs.firstWhere(
      (run) => run.runId == (fromRunId ?? viewing),
      orElse: () => logs.length > 1 ? logs[1] : logs.first,
    );
    final latest = logs.first;
    final profileDiffs = <String, Map<String, dynamic>>{};
    final gainedFollowers = <FollowUser>[];
    final lostFollowers = <FollowUser>[];
    final gainedFollowing = <FollowUser>[];
    final lostFollowing = <FollowUser>[];
    final profileChanged = <FollowUser>[];
    final categories = <String, List<FollowUser>>{
      'profile_update': [],
      'new_followers_following': [],
      'be_followed_back': [],
      'followed_back': [],
      'normal_unfollowed': [],
      'self_unfollowed': [],
      'mutual_unfollowed': [],
      'oneway_unfollowed': [],
      'locked': [],
      'unlocked': [],
      'temporarily_restricted': [],
      'suspended': [],
      'deactivated': [],
      'recovered': [],
      'other_reasons': [],
    };

    void classifyPair(FollowUser? old, FollowUser current) {
      final wasF = old?.isFollower ?? false;
      final nowF = current.isFollower;
      final wasG = old?.isFollowing ?? false;
      final nowG = current.isFollowing;
      if (!wasF && nowF) gainedFollowers.add(current);
      if (wasF && !nowF) lostFollowers.add(current);
      if (!wasG && nowG) gainedFollowing.add(current);
      if (wasG && !nowG) lostFollowing.add(current);

      final before = _comparisonJson(old?.latestRawJson);
      final after = _comparisonJson(current.latestRawJson);
      if (old != null) {
        final changes = <String, dynamic>{};
        void check(String key, Object? from, Object? to) {
          final a = from is String ? from.trim() : '';
          final b = to is String ? to.trim() : '';
          if (a != b) changes[key] = {'old': a, 'new': b};
        }

        check(
          'name',
          old.name ?? before['name'],
          current.name ?? after['name'],
        );
        check(
          'screen_name',
          old.screenName ?? before['screen_name'],
          current.screenName ?? after['screen_name'],
        );
        check('bio', old.bio ?? before['bio'], current.bio ?? after['bio']);
        check('location', before['location'], after['location']);
        check('link', before['link'], after['link']);
        check(
          'professional_category',
          before['professional_category'],
          after['professional_category'],
        );
        check(
          'work_experiences',
          TwitterUser.formatWorkExperiences(before['work_experiences']),
          TwitterUser.formatWorkExperiences(after['work_experiences']),
        );
        check(
          'avatar',
          old.avatarUrl ?? before['avatar_url'],
          current.avatarUrl ?? after['avatar_url'],
        );
        check(
          'banner',
          old.bannerUrl ?? before['banner_url'],
          current.bannerUrl ?? after['banner_url'],
        );
        if (changes.isNotEmpty) {
          profileChanged.add(current);
          profileDiffs[current.userId] = changes;
          categories['profile_update']!.add(current);
        }
        final wasLocked = before['is_protected'] == true;
        final locked = after['is_protected'] == true;
        if (wasLocked != locked) {
          categories[locked ? 'locked' : 'unlocked']!.add(current);
        }
      }

      // Cumulative reports may refer to an intermediate run. Only the
      // endpoints can establish a status change for this comparison.
      if (old != null) {
        final was = _comparisonStatus(before);
        final now = _comparisonStatus(after);
        if (was != now) {
          if (now != null) {
            categories[now]!.add(current);
            if ((wasF && !nowF) || (wasG && !nowG)) return;
          } else if (was != 'other_reasons') {
            categories['recovered']!.add(current);
          }
        }
      }

      // Direction and mutuality match the sync analyzer's kept/removed rules.
      if (!wasF && !wasG && (nowF || nowG)) {
        categories['new_followers_following']!.add(current);
      } else if (!wasF && wasG && nowF && nowG) {
        categories['be_followed_back']!.add(current);
      } else if (wasF && !wasG && nowF && nowG) {
        categories['followed_back']!.add(current);
      } else if (wasF && wasG && nowF != nowG) {
        categories['oneway_unfollowed']!.add(current);
      } else if (wasF && wasG && !nowF && !nowG) {
        categories['mutual_unfollowed']!.add(current);
      } else if (wasF && !nowF) {
        categories['normal_unfollowed']!.add(current);
      } else if (wasG && !nowG) {
        categories['self_unfollowed']!.add(current);
      }
    }

    var processed = 0;
    await for (final pair in _changesSince(
      ownerId,
      logs,
      previous.runId,
      readBackup: viewing != null,
    )) {
      classifyPair(pair.previous, pair.current);
      if (++processed % 100 == 0) await Future<void>.delayed(Duration.zero);
    }

    return HistoryCompareResult(
      fromRunId: previous.runId,
      toRunId: latest.runId,
      isViewingSnapshot: viewing == previous.runId,
      gainedFollowers: gainedFollowers,
      lostFollowers: lostFollowers,
      gainedFollowing: gainedFollowing,
      lostFollowing: lostFollowing,
      profileChanged: profileChanged,
      categories: categories,
      profileDiffs: profileDiffs,
    );
  }
}

Map<String, dynamic> _comparisonJson(String? raw) {
  if (raw != null) {
    try {
      final value = jsonDecode(raw);
      if (value is Map<String, dynamic>) return value;
    } on FormatException {
      // Older imports can still be compared using the indexed columns.
    }
  }
  return const {};
}

String? _comparisonStatus(Map<String, dynamic> snapshot) {
  String? reason(Object? value) => switch (value) {
    'suspended' ||
    'deactivated' ||
    'temporarily_restricted' ||
    'other_reasons' => value as String,
    'unknown_error' || 'unknown_gql_response' => 'other_reasons',
    _ => null,
  };
  return reason(snapshot['status']) ?? reason(snapshot['kept_ids_status']);
}

class HistoryCompareResult {
  final String fromRunId;
  final String toRunId;
  final bool isViewingSnapshot;
  final List<FollowUser> gainedFollowers;
  final List<FollowUser> lostFollowers;
  final List<FollowUser> gainedFollowing;
  final List<FollowUser> lostFollowing;
  final List<FollowUser> profileChanged;
  final Map<String, List<FollowUser>> categories;
  final Map<String, Map<String, dynamic>> profileDiffs;

  // The Flutter card expects a serialized report. Produce it lazily from
  // the same ending row and field changes used by paged native comparisons.
  late final Map<String, String> profileUpdateDiffJson = {
    for (final row in profileChanged)
      row.userId: jsonEncode({
        'diff': profileDiffs[row.userId],
        'user': {
          ..._comparisonJson(row.latestRawJson),
          'rest_id': row.userId,
          if (row.name != null) 'name': row.name,
          if (row.screenName != null) 'screen_name': row.screenName,
          if (row.avatarUrl != null) 'avatar_url': row.avatarUrl,
          'is_follower': row.isFollower,
          'is_following': row.isFollowing,
        },
      }),
  };

  HistoryCompareResult({
    required this.fromRunId,
    required this.toRunId,
    required this.isViewingSnapshot,
    required this.gainedFollowers,
    required this.lostFollowers,
    required this.gainedFollowing,
    required this.lostFollowing,
    required this.profileChanged,
    this.categories = const {},
    this.profileDiffs = const {},
  });

  bool get isEmpty =>
      gainedFollowers.isEmpty &&
      lostFollowers.isEmpty &&
      gainedFollowing.isEmpty &&
      lostFollowing.isEmpty &&
      profileChanged.isEmpty &&
      categories.values.every((users) => users.isEmpty);
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final file = await appDatabaseFile();
    await file.parent.create(recursive: true);
    return NativeDatabase.createInBackground(file);
  });
}

Future<File> appDatabaseFile() async {
  final dbFolder = await getApplicationSupportDirectory();
  return File(p.join(dbFolder.path, 'autonitor_data.db'));
}
