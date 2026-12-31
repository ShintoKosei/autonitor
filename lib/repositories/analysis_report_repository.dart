import 'package:autonitor/providers/json_worker_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart';
import '../services/database.dart';
import '../models/twitter_user.dart';
import '../main.dart';
import 'dart:convert';
import 'package:autonitor/services/log_service.dart';
import '../utils/json_parse_worker.dart';

// [Subclass] 携带快照数据，同时保留完整的 TwitterUser 功能
class ProfileSnapshotUser extends TwitterUser {
  final String jsonSnapshot;

  ProfileSnapshotUser({
    required TwitterUser original,
    required this.jsonSnapshot,
  }) : super(
         restId: original.restId,
         screenName: original.screenName,
         name: original.name,
         avatarUrl: original.avatarUrl,
         avatarLocalPath: original.avatarLocalPath,
         bannerUrl: original.bannerUrl,
         bannerLocalPath: original.bannerLocalPath,
         bio: original.bio,
         bioLinks: original.bioLinks,
         workExperiences: original.workExperiences,
         professionalCategory: original.professionalCategory,
         location: original.location,
         pinnedTweetIdStr: original.pinnedTweetIdStr,
         parodyCommentaryFanLabel: original.parodyCommentaryFanLabel,
         birthdateYear: original.birthdateYear,
         birthdateMonth: original.birthdateMonth,
         birthdateDay: original.birthdateDay,
         automatedScreenName: original.automatedScreenName,
         joinedTime: original.joinedTime,
         link: original.link,
         status: original.status,
         keptIdsStatus: original.keptIdsStatus,
         isVerified: original.isVerified,
         isProtected: original.isProtected,
         followersCount: original.followersCount,
         followingCount: original.followingCount,
         statusesCount: original.statusesCount,
         listedCount: original.listedCount,
         favouritesCount: original.favouritesCount,
         mediaCount: original.mediaCount,
         isFollowing: original.isFollowing,
         isFollower: original.isFollower,
         canDm: original.canDm,
         canMediaTag: original.canMediaTag,
       );
}

final analysisReportRepositoryProvider = Provider<AnalysisReportRepository>((
  ref,
) {
  final db = ref.watch(databaseProvider);
  final worker = ref.watch(jsonParseWorkerProvider);
  return AnalysisReportRepository(db, worker);
});

class AnalysisReportRepository {
  final AppDatabase _database;
  final JsonParseWorker _worker;

  AnalysisReportRepository(this._database, this._worker);

  static Map<String, dynamic> _savedObject(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic>) return data;
    } on FormatException {
      // Avoid including any of the stored payload in diagnostics.
    }
    return {};
  }

  // Keep the page and its count on the same visibility predicate.
  Expression<bool> _connections(String ownerId, String category) {
    final users = _database.followUsers;
    final membership = category == 'followers'
        ? users.isFollower
        : users.isFollowing;
    return users.ownerId.equals(ownerId) &
        membership.equals(true) &
        (users.followerSort.isNotNull() | users.followingSort.isNotNull());
  }

  Expression<bool> _reports(String ownerId, String category) {
    final reports = _database.changeReports;
    final type = reports.changeType;
    return reports.ownerId.equals(ownerId) &
        (category == 'other_reasons'
            ? type.isIn(const [
                'other_reasons',
                'unknown_error',
                'unknown_gql_response',
              ])
            : type.equals(category));
  }

  Future<int> getUserCountForCategory(
    String ownerId,
    String categoryKey,
  ) async {
    final connections =
        categoryKey == 'followers' || categoryKey == 'following';
    final count = connections
        ? _database.followUsers.userId.count()
        : _database.changeReports.id.count();
    final query = connections
        ? _database.selectOnly(_database.followUsers)
        : _database.selectOnly(_database.changeReports);
    query
      ..addColumns([count])
      ..where(
        connections
            ? _connections(ownerId, categoryKey)
            : _reports(ownerId, categoryKey),
      );
    return (await query.getSingle()).read(count) ?? 0;
  }

  Future<List<TwitterUser>> getUsersForCategory(
    String ownerId,
    String categoryKey, {
    required int limit,
    required int offset,
    bool historicalProfiles = false,
  }) async {
    logger.i(
      "AnalysisReportRepository: Getting users for category '$categoryKey' for owner '$ownerId' (Limit: $limit, Offset: $offset)...",
    );
    try {
      List<ParseParams> paramsList = [];

      if (categoryKey == 'followers' || categoryKey == 'following') {
        final bool isFollower = (categoryKey == 'followers');

        final query = _database.select(_database.followUsers)
          ..where((_) => _connections(ownerId, categoryKey));

        query.orderBy([
          (t) =>
              OrderingTerm.asc(isFollower ? t.followerSort : t.followingSort),
          (t) => OrderingTerm.asc(t.userId),
        ]);

        final followUsers = await (query..limit(limit, offset: offset)).get();

        paramsList = followUsers
            .map(
              (user) => ParseParams(
                userId: user.userId,
                dbScreenName: user.screenName,
                dbName: user.name,
                dbAvatarUrl: user.avatarUrl,
                dbAvatarLocalPath: user.avatarLocalPath,
                dbBannerLocalPath: user.bannerLocalPath,
                dbBio: user.bio,
                jsonString: user.latestRawJson,
                relationship: (
                  follower: user.isFollower,
                  following: user.isFollowing,
                ),
              ),
            )
            .toList();
      } else {
        // 其他报告类型按时间倒序
        final reportQuery = _database.select(_database.changeReports)
          ..where((_) => _reports(ownerId, categoryKey))
          ..orderBy([
            (t) => OrderingTerm.desc(t.timestamp),
            (t) => OrderingTerm.desc(t.id),
          ]);

        final reportResults = await (reportQuery..limit(limit, offset: offset))
            .get();

        if (reportResults.isEmpty) {
          return [];
        }

        final userIds = reportResults.map((r) => r.userId).toList();

        final usersQuery = _database.select(_database.followUsers)
          ..where(
            (tbl) => tbl.ownerId.equals(ownerId) & tbl.userId.isIn(userIds),
          );

        final userResults = await usersQuery.get();

        final userMap = {for (var u in userResults) u.userId: u};

        for (var report in reportResults) {
          // [核心修改] 针对 profile_update 构建包含完整用户数据的复合 JSON
          if (categoryKey == 'profile_update') {
            final user = userMap[report.userId];

            // New reports include the profile as it looked when the
            // change was recorded. Only legacy diffs need the current row.
            final diffMap = _savedObject(report.userSnapshotJson);
            final saved = diffMap['user'];
            final current = _savedObject(user?.latestRawJson);
            final changes = diffMap['diff'] ?? diffMap;
            final Map<String, dynamic> fullUserMap;
            if (!historicalProfiles) {
              // Flutter's change cards show the current identity alongside the diff.
              fullUserMap = current.isNotEmpty
                  ? current
                  : {
                      'name': user?.name ?? 'Unknown',
                      'screen_name': user?.screenName ?? 'unknown',
                      'avatar_url': user?.avatarUrl,
                    };
            } else if (saved is Map<String, dynamic> &&
                saved.isNotEmpty &&
                (saved['rest_id'] == null ||
                    saved['rest_id'] == report.userId)) {
              fullUserMap = {...saved};
            } else {
              fullUserMap = {
                // A legacy diff may need an identity for the list. Never
                // present today's biography or other details as historical.
                'name': user?.name ?? current['name'],
                'screen_name': user?.screenName ?? current['screen_name'],
              };
              if (changes is Map) {
                for (final key in [
                  'name',
                  'screen_name',
                  'bio',
                  'location',
                  'link',
                  'professional_category',
                  'avatar_url',
                  'banner_url',
                ]) {
                  final edit =
                      changes[key] ?? changes[key.replaceFirst('_url', '')];
                  if (edit is Map &&
                      edit.containsKey('new') &&
                      (edit['new'] is String || edit['new'] == null)) {
                    fullUserMap[key] = edit['new'];
                  }
                }
              }
            }
            fullUserMap['rest_id'] = report.userId;
            fullUserMap.remove('avatar_local_path');
            fullUserMap.remove('banner_local_path');

            // 构造复合 JSON：Diff + Full User + Timestamp
            final Map<String, dynamic> compositeJson = {
              'diff': changes,
              'user': fullUserMap, // 放入完整 Map
              'timestamp': report.timestamp.toIso8601String(),
            };

            paramsList.add(
              ParseParams(
                userId: report.userId,
                // 这里传入复合 JSON
                jsonString: jsonEncode(compositeJson),
                dbAvatarLocalPath:
                    !historicalProfiles ||
                        fullUserMap['avatar_url'] != null &&
                            fullUserMap['avatar_url'] ==
                                (user?.avatarUrl ?? current['avatar_url'])
                    ? user?.avatarLocalPath
                    : null,
                dbBannerLocalPath:
                    !historicalProfiles ||
                        fullUserMap['banner_url'] != null &&
                            fullUserMap['banner_url'] ==
                                (user?.bannerUrl ?? current['banner_url'])
                    ? user?.bannerLocalPath
                    : null,
              ),
            );
            continue;
          }

          // 其他类型报告的处理...
          if (report.userSnapshotJson != null &&
              report.userSnapshotJson!.isNotEmpty) {
            paramsList.add(
              ParseParams(
                userId: report.userId,
                jsonString: report.userSnapshotJson,
                dbAvatarLocalPath: userMap[report.userId]?.avatarLocalPath,
                dbBannerLocalPath: userMap[report.userId]?.bannerLocalPath,
              ),
            );
          } else {
            final user = userMap[report.userId];
            if (user != null) {
              paramsList.add(
                ParseParams(
                  userId: user.userId,
                  jsonString: user.latestRawJson,
                  dbAvatarLocalPath: user.avatarLocalPath,
                  dbBannerLocalPath: user.bannerLocalPath,
                  // A current profile can fill missing display details, but
                  // cannot establish the direction of an earlier addition.
                  relationship: categoryKey == 'new_followers_following'
                      ? (follower: false, following: false)
                      : null,
                ),
              );
            } else {
              paramsList.add(
                ParseParams(userId: report.userId, dbName: 'Unknown'),
              );
            }
          }
        }
      }

      List<TwitterUser> parsedUsers = [];

      if (categoryKey == 'profile_update') {
        for (var p in paramsList) {
          try {
            // 1. 解析复合 JSON
            final compositeData = jsonDecode(p.jsonString ?? '{}');

            // 2. 提取完整的 user map
            final userMap =
                compositeData['user'] as Map<String, dynamic>? ?? {};

            // 3. 注入本地路径（如果 Map 里没有但 params 里有）
            if (p.dbAvatarLocalPath != null) {
              userMap['avatar_local_path'] = p.dbAvatarLocalPath;
            }
            if (p.dbBannerLocalPath != null) {
              userMap['banner_local_path'] = p.dbBannerLocalPath;
            }

            // 4. 使用 TwitterUser.fromJson 进行**完整**解析
            final baseUser = TwitterUser.fromJson(userMap);

            parsedUsers.add(
              ProfileSnapshotUser(
                original: baseUser,
                jsonSnapshot: p.jsonString ?? '{}',
              ),
            );
          } catch (e) {
            logger.e(
              "Error constructing ProfileSnapshotUser for ${p.userId}: $e",
            );
            rethrow;
          }
        }
      } else {
        // 标准 Worker 解析逻辑
        final items = paramsList.map((p) {
          return {
            'userId': p.userId,
            'dbScreenName': p.dbScreenName,
            'dbName': p.dbName,
            'dbAvatarUrl': p.dbAvatarUrl,
            'dbAvatarLocalPath': p.dbAvatarLocalPath,
            'dbBannerLocalPath': p.dbBannerLocalPath,
            'dbBio': p.dbBio,
            'jsonString': p.jsonString ?? '',
          };
        }).toList();

        try {
          final parsedMaps = await _worker.parseBatch(items);
          for (int i = 0; i < parsedMaps.length; i++) {
            final data = parsedMaps[i];
            final relationship = paramsList[i].relationship;
            if (relationship != null) {
              // Use the very same flags as the SQL membership predicate.
              data['is_follower'] = relationship.follower;
              data['is_following'] = relationship.following;
            } else if (categoryKey == 'new_followers_following' &&
                (data['is_follower'] is! bool ||
                    data['is_following'] is! bool)) {
              // A partial legacy snapshot cannot distinguish one-way from mutual.
              data['is_follower'] = false;
              data['is_following'] = false;
            }
            parsedUsers.add(TwitterUser.fromJson(data));
          }
        } catch (e) {
          logger.e(
            'Worker parsing failed; aborting user-list loading.',
            error: e,
          );
          rethrow;
        }
      }

      // [修复] 移除内存过滤，因为已经在 DB 层过滤了
      // if (categoryKey == 'followers' || categoryKey == 'following') {
      //   return parsedUsers.where((u) => u.status == 'normal').toList();
      // }

      return parsedUsers;
    } catch (e, s) {
      logger.e(
        "Error in getUsersForCategory '$categoryKey'",
        error: e,
        stackTrace: s,
      );
      throw Exception('Failed to load user list: $e');
    }
  }
}

class ParseParams {
  final String userId;
  final String? dbScreenName;
  final String? dbName;
  final String? dbAvatarUrl;
  final String? dbAvatarLocalPath;
  final String? dbBannerLocalPath;
  final String? dbBio;
  final String? jsonString;
  final ({bool follower, bool following})? relationship;

  ParseParams({
    required this.userId,
    this.dbScreenName,
    this.dbName,
    this.dbAvatarUrl,
    this.dbAvatarLocalPath,
    this.dbBannerLocalPath,
    this.dbBio,
    this.jsonString,
    this.relationship,
  });
}
