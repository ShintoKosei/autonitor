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

  // 获取指定账号的所有同步记录
  Stream<List<SyncLogsEntry>> watchSyncLogs(String ownerId) {
    return (select(syncLogs)
          ..where((tbl) => tbl.ownerId.equals(ownerId))
          ..orderBy([(t) => OrderingTerm.desc(t.timestamp)]))
        .watch();
  }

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

  /// 当前正在查看的历史 runId；null 表示在最新数据上。
  Future<String?> viewingRunId(String ownerId) async {
    await _ensureViewTables();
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
    final cols = _followUserCols.split(', ').where((c) => c != 'owner_id' && c != 'user_id');
    final set = cols.map((c) => '$c = excluded.$c').join(', ');
    await customStatement(
      'INSERT INTO follow_users ($_followUserCols) '
      'SELECT $_followUserCols FROM follow_users_view_backup WHERE owner_id = ? '
      'ON CONFLICT(owner_id, user_id) DO UPDATE SET $set',
      [ownerId],
    );
  }

  /// 把 follow_users 还原成「某次同步结束时」的样子（逐用户回放反向补丁）。
  /// destructive=false：目标时间点之后才出现的用户只清掉关注/粉丝标志，行保留（切回时由备份恢复）。
  /// destructive=true：这些用户整行删除。返回已被回放的历史条目 id。
  Future<List<int>> _applyStateAsOfRun(
    String ownerId,
    String targetRunId, {
    required bool destructive,
  }) async {
    final logs = await (select(syncLogs)..where((t) => t.ownerId.equals(ownerId))).get();
    final runTime = {for (final l in logs) l.runId: l.timestamp};
    final target = runTime[targetRunId];
    if (target == null) throw StateError('Unknown sync run: $targetRunId');

    final users = await (select(followUsers)..where((t) => t.ownerId.equals(ownerId))).get();
    final history =
        await (select(followUsersHistory)
              ..where((t) => t.ownerId.equals(ownerId))
              ..orderBy([
                (t) => OrderingTerm.desc(t.timestamp),
                (t) => OrderingTerm.desc(t.id),
              ]))
            .get();
    final byUser = <String, List<FollowUserHistoryEntry>>{};
    for (final h in history) {
      byUser.putIfAbsent(h.userId, () => []).add(h);
    }

    final applied = <int>[];
    for (final u in users) {
      final currentRunTs = u.runId == null ? null : runTime[u.runId];
      // 状态不晚于目标点（或无法判断）：保持不动。
      if (currentRunTs == null || !currentRunTs.isAfter(target)) continue;

      Map<String, dynamic>? json;
      try {
        json = u.latestRawJson == null
            ? null
            : Map<String, dynamic>.from(jsonDecode(u.latestRawJson!) as Map);
      } catch (_) {
        json = null;
      }

      var restored = false;
      String? restoredRunId = u.runId;
      final steps = <int>[];
      if (json != null) {
        for (final h in byUser[u.userId] ?? const <FollowUserHistoryEntry>[]) {
          json = applyReversePatch(json!, h.reverseDiffJson);
          steps.add(h.id);
          restoredRunId = h.runId;
          final ts = h.runId == null ? null : runTime[h.runId];
          if (ts == null || !ts.isAfter(target)) {
            restored = true;
            break;
          }
        }
      }

      if (!restored || json == null) {
        // 目标时间点还不存在这个用户。
        if (destructive) {
          await (delete(followUsersHistory)..where(
                (t) => t.ownerId.equals(ownerId) & t.userId.equals(u.userId),
              ))
              .go();
          await (delete(followUsers)..where(
                (t) => t.ownerId.equals(ownerId) & t.userId.equals(u.userId),
              ))
              .go();
        } else {
          await (update(followUsers)..where(
                (t) => t.ownerId.equals(ownerId) & t.userId.equals(u.userId),
              ))
              .write(
            const FollowUsersCompanion(
              isFollower: Value(false),
              isFollowing: Value(false),
            ),
          );
        }
        continue;
      }

      applied.addAll(steps);
      final j = json;
      String? s(String k) => j[k] as String?;
      bool? bl(String k) => j[k] as bool?;
      await (update(followUsers)..where(
            (t) => t.ownerId.equals(ownerId) & t.userId.equals(u.userId),
          ))
          .write(
        FollowUsersCompanion(
          latestRawJson: Value(jsonEncode(j)),
          name: Value(s('name')),
          screenName: Value(s('screen_name')),
          avatarUrl: Value(s('avatar_url')),
          bannerUrl: Value(s('banner_url')),
          bio: Value(s('bio')),
          avatarLocalPath: Value(s('avatar_local_path')),
          bannerLocalPath: Value(s('banner_local_path')),
          isFollower: Value(bl('is_follower') ?? u.isFollower),
          isFollowing: Value(bl('is_following') ?? u.isFollowing),
          runId: Value(restoredRunId),
        ),
      );
    }
    return applied;
  }

  /// 非破坏性切换：把查看基准切到某次同步，不删任何数据；切到最新或调用 [switchBackToLatest] 即可恢复。
  Future<void> switchToRun({
    required String ownerId,
    required String targetRunId,
  }) async {
    await _ensureViewTables();
    await transaction(() async {
      final latest =
          await (select(syncLogs)
                ..where((t) => t.ownerId.equals(ownerId))
                ..orderBy([(t) => OrderingTerm.desc(t.timestamp)])
                ..limit(1))
              .getSingleOrNull();
      final viewing = await viewingRunId(ownerId);
      if (latest != null && latest.runId == targetRunId) {
        if (viewing != null) await _switchBackInTx(ownerId);
        return;
      }
      if (viewing != null) {
        await _restoreFollowUsers(ownerId); // 先回到最新，再从最新出发切换
      } else {
        await _backupFollowUsers(ownerId);
      }
      await _applyStateAsOfRun(ownerId, targetRunId, destructive: false);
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
    await customStatement(
      'DELETE FROM history_view_state WHERE owner_id = ?',
      [ownerId],
    );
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

      final targetLog = await (select(
        syncLogs,
      )..where((t) => t.runId.equals(targetRunId))).getSingle();
      final targetTime = targetLog.timestamp;

      final applied = await _applyStateAsOfRun(
        ownerId,
        targetRunId,
        destructive: true,
      );
      for (var i = 0; i < applied.length; i += 500) {
        final chunk = applied.sublist(i, (i + 500).clamp(0, applied.length));
        await (delete(followUsersHistory)..where((t) => t.id.isIn(chunk))).go();
      }

      await (delete(syncLogs)..where(
            (t) => t.ownerId.equals(ownerId) & t.timestamp.isBiggerThanValue(targetTime),
          ))
          .go();
      await (delete(changeReports)..where(
            (t) => t.ownerId.equals(ownerId) & t.timestamp.isBiggerThanValue(targetTime),
          ))
          .go();
      await (delete(screenNameHistory)..where(
            (t) => t.ownerId.equals(ownerId) & t.changedAt.isBiggerThanValue(targetTime),
          ))
          .go();
    });
  }

  /// 多选删除同步记录。只删时间线上的条目，不动每个用户的历史补丁链，数据保持一致。
  /// 最新一次同步和正在查看的那次不允许删除。
  Future<int> deleteSyncLogs({
    required String ownerId,
    required List<String> runIds,
  }) async {
    if (runIds.isEmpty) return 0;
    final latest =
        await (select(syncLogs)
              ..where((t) => t.ownerId.equals(ownerId))
              ..orderBy([(t) => OrderingTerm.desc(t.timestamp)])
              ..limit(1))
            .getSingleOrNull();
    final viewing = await viewingRunId(ownerId);
    final ids = runIds.where((r) => r != latest?.runId && r != viewing).toList();
    if (ids.isEmpty) return 0;
    return (delete(syncLogs)..where(
          (t) => t.ownerId.equals(ownerId) & t.runId.isIn(ids),
        ))
        .go();
  }

  /// 对比「当前查看的历史快照 vs 最新」；若当前已在最新数据上，则对比「指定或上一次同步 vs 最新」。
  Future<HistoryCompareResult?> compareHistoryWithLatest(
    String ownerId, {
    String? fromRunId,
  }) async {
    await _ensureViewTables();
    final logs =
        await (select(syncLogs)
              ..where((t) => t.ownerId.equals(ownerId) & t.status.equals(1))
              ..orderBy([(t) => OrderingTerm.desc(t.timestamp)]))
            .get();
    if (logs.isEmpty) return null;

    final viewing = await viewingRunId(ownerId);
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

    final profileUpdateDiffJson = <String, String>{};

    Map<String, dynamic> decodeRaw(String? raw) {
      if (raw == null || raw.isEmpty) return const {};
      try {
        final decoded = jsonDecode(raw);
        return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
      } catch (_) {
        return const {};
      }
    }

    String formatWorkExpRaw(dynamic value) {
      if (value is! List) return '';
      final items = value
          .whereType<Map>()
          .map(
            (e) => e.map((k, v) => MapEntry(k.toString(), v?.toString() ?? '')),
          )
          .toList();
      return TwitterUser.formatWorkExperiences(items);
    }

    String normalizeStatus(dynamic value) {
      final s = value?.toString() ?? '';
      if (s.isEmpty) return 'normal';
      if (s == 'unknown_error' || s == 'unknown_gql_response') {
        return 'other_reasons';
      }
      return s;
    }

    void classifyPair(FollowUser? oldU, FollowUser? newU) {
      final wasF = oldU?.isFollower ?? false;
      final nowF = newU?.isFollower ?? false;
      final wasG = oldU?.isFollowing ?? false;
      final nowG = newU?.isFollowing ?? false;
      final display = newU ?? oldU;
      if (display == null) return;
      if (!wasF && nowF) gainedFollowers.add(display);
      if (wasF && !nowF) lostFollowers.add(display);
      if (!wasG && nowG) gainedFollowing.add(display);
      if (wasG && !nowG) lostFollowing.add(display);

      final oldRaw = oldU != null ? decodeRaw(oldU.latestRawJson) : const <String, dynamic>{};
      final newRaw = newU != null ? decodeRaw(newU.latestRawJson) : const <String, dynamic>{};

      if (oldU != null && newU != null) {
        final diffs = <String, Map<String, String?>>{};
        void checkText(String key, String? o, String? n) {
          final ot = o?.trim() ?? '';
          final nt = n?.trim() ?? '';
          if (ot != nt) {
            diffs[key] = {'old': o?.trim(), 'new': n?.trim()};
          }
        }

        checkText('name', oldU.name, newU.name);
        checkText('screen_name', oldU.screenName, newU.screenName);
        checkText('bio', oldU.bio, newU.bio);
        checkText(
          'location',
          oldRaw['location']?.toString(),
          newRaw['location']?.toString(),
        );
        checkText(
          'link',
          oldRaw['link']?.toString(),
          newRaw['link']?.toString(),
        );
        checkText(
          'professional_category',
          oldRaw['professional_category']?.toString(),
          newRaw['professional_category']?.toString(),
        );
        checkText(
          'work_experiences',
          formatWorkExpRaw(oldRaw['work_experiences']),
          formatWorkExpRaw(newRaw['work_experiences']),
        );
        if ((oldU.avatarUrl ?? '') != (newU.avatarUrl ?? '')) {
          diffs['avatar'] = {'old': oldU.avatarUrl, 'new': newU.avatarUrl};
        }
        if ((oldU.bannerUrl ?? '') != (newU.bannerUrl ?? '')) {
          diffs['banner'] = {'old': oldU.bannerUrl, 'new': newU.bannerUrl};
        }

        if (diffs.isNotEmpty) {
          profileChanged.add(newU);
          categories['profile_update']!.add(newU);
          final userMap = Map<String, dynamic>.from(newRaw);
          userMap['rest_id'] ??= newU.userId;
          userMap['name'] ??= newU.name;
          userMap['screen_name'] ??= newU.screenName;
          userMap['avatar_url'] ??= newU.avatarUrl;
          userMap['is_follower'] = newU.isFollower;
          userMap['is_following'] = newU.isFollowing;
          profileUpdateDiffJson[newU.userId] = jsonEncode({
            'diff': diffs,
            'user': userMap,
          });
        }

        final oldP = oldRaw['is_protected'] == true;
        final newP = newRaw['is_protected'] == true;
        if (!oldP && newP) {
          categories['locked']!.add(newU);
        } else if (oldP && !newP) {
          categories['unlocked']!.add(newU);
        }

        final oldStatus = normalizeStatus(oldRaw['status']);
        final newStatus = normalizeStatus(newRaw['status']);
        final oldKept = normalizeStatus(oldRaw['kept_ids_status']);
        final newKept = normalizeStatus(newRaw['kept_ids_status']);

        if (newStatus != oldStatus) {
          if (newStatus == 'suspended' ||
              newStatus == 'deactivated' ||
              newStatus == 'temporarily_restricted' ||
              newStatus == 'other_reasons') {
            categories[newStatus]!.add(display);
            if ((wasF && !nowF) || (wasG && !nowG)) {
              return;
            }
          } else if (newStatus == 'normal' &&
              (oldStatus == 'suspended' ||
                  oldStatus == 'deactivated' ||
                  oldStatus == 'temporarily_restricted')) {
            categories['recovered']!.add(display);
          }
        } else if (newKept != oldKept) {
          if (newKept == 'temporarily_restricted' ||
              newKept == 'other_reasons') {
            categories[newKept]!.add(display);
          } else if (newKept == 'normal' &&
              oldKept == 'temporarily_restricted') {
            categories['recovered']!.add(display);
          }
        }
      }

      if (!wasF && nowF && !wasG && nowG) {
        categories['new_followers_following']!.add(display);
      } else if (!wasF && nowF && wasG && nowG) {
        categories['be_followed_back']!.add(display);
      } else if (wasF && nowF && !wasG && nowG) {
        categories['followed_back']!.add(display);
      } else if (!wasF && nowF && !nowG) {
        categories['new_followers_following']!.add(display);
      }

      if (wasF && !nowF && wasG && !nowG) {
        categories['mutual_unfollowed']!.add(display);
      } else if (wasF && !nowF && !wasG && !nowG) {
        categories['oneway_unfollowed']!.add(display);
      } else if (wasF && !nowF && nowG) {
        categories['normal_unfollowed']!.add(display);
      } else if (wasG && !nowG) {
        categories['self_unfollowed']!.add(display);
      }
    }

    if (viewing != null && fromRunId == null) {
      final oldRows = await (select(
        followUsers,
      )..where((t) => t.ownerId.equals(ownerId))).get();
      final backupRows = await customSelect(
        'SELECT $_followUserCols FROM follow_users_view_backup WHERE owner_id = ?',
        variables: [Variable<String>(ownerId)],
      ).get();
      final oldMap = {for (final u in oldRows) u.userId: u};
      final newMap = <String, FollowUser>{};
      for (final r in backupRows) {
        final u = FollowUser(
          ownerId: r.read<String>('owner_id'),
          userId: r.read<String>('user_id'),
          latestRawJson: r.readNullable<String>('latest_raw_json'),
          name: r.readNullable<String>('name'),
          screenName: r.readNullable<String>('screen_name'),
          avatarUrl: r.readNullable<String>('avatar_url'),
          bannerUrl: r.readNullable<String>('banner_url'),
          bio: r.readNullable<String>('bio'),
          avatarLocalPath: r.readNullable<String>('avatar_local_path'),
          bannerLocalPath: r.readNullable<String>('banner_local_path'),
          runId: r.readNullable<String>('run_id'),
          isFollower: r.read<bool>('is_follower'),
          isFollowing: r.read<bool>('is_following'),
          followerSort: r.readNullable<int>('follower_sort'),
          followingSort: r.readNullable<int>('following_sort'),
        );
        newMap[u.userId] = u;
      }
      final allIds = {...oldMap.keys, ...newMap.keys};
      var processed = 0;
      for (final id in allIds) {
        classifyPair(oldMap[id], newMap[id]);
        if (++processed % 40 == 0) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      return HistoryCompareResult(
        fromRunId: viewing,
        toRunId: logs.first.runId,
        isViewingSnapshot: true,
        gainedFollowers: gainedFollowers,
        lostFollowers: lostFollowers,
        gainedFollowing: gainedFollowing,
        lostFollowing: lostFollowing,
        profileChanged: profileChanged,
        categories: categories,
        profileUpdateDiffJson: profileUpdateDiffJson,
      );
    }

    // 当前在最新数据：对比指定或最近两次同步
    if (logs.length < 2) {
      return HistoryCompareResult(
        fromRunId: logs.first.runId,
        toRunId: logs.first.runId,
        isViewingSnapshot: false,
        gainedFollowers: gainedFollowers,
        lostFollowers: lostFollowers,
        gainedFollowing: gainedFollowing,
        lostFollowing: lostFollowing,
        profileChanged: profileChanged,
        categories: categories,
        profileUpdateDiffJson: profileUpdateDiffJson,
      );
    }
    final latestRun = logs[0];
    final prevRun = fromRunId == null
        ? logs[1]
        : logs.firstWhere(
            (l) => l.runId == fromRunId,
            orElse: () => logs[1],
          );
    if (prevRun.runId == latestRun.runId) {
      return HistoryCompareResult(
        fromRunId: prevRun.runId,
        toRunId: latestRun.runId,
        isViewingSnapshot: false,
        gainedFollowers: gainedFollowers,
        lostFollowers: lostFollowers,
        gainedFollowing: gainedFollowing,
        lostFollowing: lostFollowing,
        profileChanged: profileChanged,
        categories: categories,
        profileUpdateDiffJson: profileUpdateDiffJson,
      );
    }
    final runTimeById = {for (final l in logs) l.runId: l.timestamp};
    final latestUsers =
        await (select(followUsers)..where(
              (t) => t.ownerId.equals(ownerId),
            ))
            .get();
    final recentHist =
        await (select(followUsersHistory)
              ..where(
                (t) =>
                    t.ownerId.equals(ownerId) &
                    t.timestamp.isBiggerThanValue(prevRun.timestamp),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.timestamp),
                (t) => OrderingTerm.desc(t.id),
              ]))
            .get();
    final histByUser = <String, List<FollowUserHistoryEntry>>{};
    for (final h in recentHist) {
      histByUser.putIfAbsent(h.userId, () => []).add(h);
    }
    var processedLatest = 0;
    for (final u in latestUsers) {
      if (++processedLatest % 40 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      final patches = histByUser[u.userId];
      if (patches == null || patches.isEmpty) {
        final userRunTime = u.runId != null ? runTimeById[u.runId!] : null;
        if (userRunTime != null && userRunTime.isAfter(prevRun.timestamp)) {
          // 本次同步期间新增用户
          classifyPair(null, u);
        }
        continue;
      }
      Map<String, dynamic>? json;
      try {
        json = u.latestRawJson == null
            ? null
            : Map<String, dynamic>.from(jsonDecode(u.latestRawJson!) as Map);
      } catch (_) {
        json = null;
      }
      if (json == null) {
        classifyPair(null, u);
        continue;
      }
      for (final h in patches) {
        json = applyReversePatch(json!, h.reverseDiffJson);
      }
      final j = json!;
      final oldU = FollowUser(
        ownerId: u.ownerId,
        userId: u.userId,
        latestRawJson: jsonEncode(j),
        name: j['name'] as String?,
        screenName: j['screen_name'] as String?,
        avatarUrl: j['avatar_url'] as String?,
        bannerUrl: j['banner_url'] as String?,
        bio: j['bio'] as String?,
        avatarLocalPath: j['avatar_local_path'] as String?,
        bannerLocalPath: j['banner_local_path'] as String?,
        runId: prevRun.runId,
        isFollower: (j['is_follower'] as bool?) ?? u.isFollower,
        isFollowing: (j['is_following'] as bool?) ?? u.isFollowing,
        followerSort: u.followerSort,
        followingSort: u.followingSort,
      );
      classifyPair(oldU, u);
    }
    return HistoryCompareResult(
      fromRunId: prevRun.runId,
      toRunId: latestRun.runId,
      isViewingSnapshot: false,
      gainedFollowers: gainedFollowers,
      lostFollowers: lostFollowers,
      gainedFollowing: gainedFollowing,
      lostFollowing: lostFollowing,
      profileChanged: profileChanged,
      categories: categories,
      profileUpdateDiffJson: profileUpdateDiffJson,
    );
  }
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
  final Map<String, String> profileUpdateDiffJson;

  const HistoryCompareResult({
    required this.fromRunId,
    required this.toRunId,
    required this.isViewingSnapshot,
    required this.gainedFollowers,
    required this.lostFollowers,
    required this.gainedFollowing,
    required this.lostFollowing,
    required this.profileChanged,
    this.categories = const {},
    this.profileUpdateDiffJson = const {},
  });

  bool get isEmpty =>
      gainedFollowers.isEmpty &&
      lostFollowers.isEmpty &&
      gainedFollowing.isEmpty &&
      lostFollowing.isEmpty &&
      profileChanged.isEmpty;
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
