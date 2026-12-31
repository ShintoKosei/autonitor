import 'dart:convert';
import 'package:drift/drift.dart';
import '../services/database.dart';
import '../models/twitter_user.dart';
import '../providers/search_provider.dart'; // Import for SearchParam & Enums

class SearchRepository {
  final AppDatabase _database;

  SearchRepository(this._database);

  /// Never use a global account lookup for another owner's contact.
  Future<TwitterUser?> findUserById(String ownerId, String userId) async {
    if (userId == ownerId) {
      final owner = await (_database.select(_database.loggedAccounts)
            ..where((t) => t.id.equals(ownerId)))
          .getSingleOrNull();
      return owner == null ? null : _toTwitterUserFromAccount(owner);
    }
    final row = await (_database.select(_database.followUsers)
          ..where((t) => t.ownerId.equals(ownerId) & t.userId.equals(userId)))
        .getSingleOrNull();
    return row == null ? null : userFromRow(row);
  }

  /// Finds one locally stored relationship by screen name for an owner.
  Future<TwitterUser?> findUserByScreenName(
    String ownerId,
    String screenName,
  ) async {
    final normalizedScreenName = screenName.trim().replaceFirst('@', '');
    if (normalizedScreenName.isEmpty) return null;

    final owner = await (_database.select(_database.loggedAccounts)
          ..where(
            (t) =>
                t.id.equals(ownerId) &
                t.screenName.lower().equals(normalizedScreenName.toLowerCase()),
          ))
        .getSingleOrNull();
    if (owner != null) {
      return _toTwitterUserFromAccount(owner);
    }

    final match = await (_database.select(_database.followUsers)
          ..where(
            (t) =>
                t.ownerId.equals(ownerId) &
                t.screenName.lower().equals(normalizedScreenName.toLowerCase()),
          ))
        .getSingleOrNull();

    if (match != null) return userFromRow(match);

    // 当前用户名没命中：按曾用名找回改名后的原账号。
    final former = await (_database.select(_database.screenNameHistory)
          ..where(
            (t) =>
                t.ownerId.equals(ownerId) &
                t.screenName.lower().equals(normalizedScreenName.toLowerCase()),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.changedAt)])
          ..limit(1))
        .getSingleOrNull();
    if (former == null) return null;
    return findUserById(ownerId, former.userId);
  }

  /// 该用户曾经用过的用户名（新到旧，去重）。
  Future<List<String>> getFormerScreenNames(
    String ownerId,
    String userId,
  ) async {
    final rows = await (_database.select(_database.screenNameHistory)
          ..where((t) => t.ownerId.equals(ownerId) & t.userId.equals(userId))
          ..orderBy([(t) => OrderingTerm.desc(t.changedAt)]))
        .get();
    final seen = <String>{};
    return [
      for (final r in rows)
        if (seen.add(r.screenName.toLowerCase())) r.screenName,
    ];
  }

  /// Restore only relationships still present in the current owner's snapshot.
  Future<List<TwitterUser>> recentPeople(
    String ownerId,
    List<String> ids,
  ) async {
    if (ids.isEmpty) return [];
    final rows = await (_database.select(
      _database.followUsers,
    )..where((t) => t.ownerId.equals(ownerId) & t.userId.isIn(ids))).get();
    final byId = {for (final row in rows) row.userId: row};
    return [
      for (final id in ids.toSet())
        if (byId[id] case final row?) userFromRow(row),
    ];
  }

  // Use only fixed model keys here. Search terms always remain bound parameters.
  // Matching a substring of serialized JSON also matches values in later fields.
  Expression<String> _attribute(
    String key, {
    String fallback = '',
  }) => CustomExpression<String>(
    "COALESCE(CASE WHEN json_valid(latest_raw_json) THEN "
    "CAST(json_extract(latest_raw_json, '\$.$key') AS TEXT) END, '$fallback')",
  );

  /// Search users with complex filters down-pushed to SQL
  Future<List<TwitterUser>> searchUsersInContext(
    String ownerId,
    SearchParam param, {
    int? limit,
    int offset = 0,
  }) async {
    final cleanQuery = param.query.trim();

    final query = _database.select(_database.followUsers)
      ..where((t) {
        // 1. Base Owner Constraint
        Expression<bool> predicate = t.ownerId.equals(ownerId);

        // 2. Dynamic Field Search (Group OR)
        if (cleanQuery.isNotEmpty) {
          // Keep the original fallback for callers that explicitly clear all fields.
          final Set<SearchField> effectiveFields = param.searchFields.isEmpty
              ? {SearchField.screenName, SearchField.name, SearchField.bio}
              : param.searchFields;

          final List<Expression<bool>> fieldExpressions = [];

          if (effectiveFields.contains(SearchField.restId)) {
            fieldExpressions.add(t.userId.equals(cleanQuery));
          }

          if (effectiveFields.contains(SearchField.screenName)) {
            fieldExpressions.add(
              t.screenName.lower().contains(cleanQuery.toLowerCase()),
            );
            // 曾用名也算命中，这样搜旧用户名能找到改名后的账号。
            final formerNames =
                _database.selectOnly(_database.screenNameHistory)
                  ..addColumns([_database.screenNameHistory.userId])
                  ..where(
                    _database.screenNameHistory.ownerId.equals(ownerId) &
                        _database.screenNameHistory.screenName.lower().contains(
                          cleanQuery.toLowerCase(),
                        ),
                  );
            fieldExpressions.add(t.userId.isInQuery(formerNames));
          }
          if (effectiveFields.contains(SearchField.name)) {
            fieldExpressions.add(
              t.name.lower().contains(cleanQuery.toLowerCase()),
            );
          }
          if (effectiveFields.contains(SearchField.bio)) {
            fieldExpressions.add(
              t.bio.lower().contains(cleanQuery.toLowerCase()),
            );
          }
          for (final field in [SearchField.location, SearchField.link]) {
            if (effectiveFields.contains(field)) {
              fieldExpressions.add(
                _attribute(
                  field.name,
                ).lower().contains(cleanQuery.toLowerCase()),
              );
            }
          }

          // 将所有字段条件用 OR 连接
          if (fieldExpressions.isNotEmpty) {
            predicate = predicate & fieldExpressions.reduce((a, b) => a | b);
          } else {
            // [防御性逻辑] 如果有查询词但无字段可搜 (理论上上面修复后不会进入)，
            // 强制返回 false (无结果)，而不是返回全部。
            predicate = predicate & const Constant(false);
          }
        }

        // 3. Relation Filters (Database Columns)
        if (param.isFollower != FilterState.all) {
          predicate =
              predicate &
              t.isFollower.equals(param.isFollower == FilterState.yes);
        }
        if (param.isFollowing != FilterState.all) {
          predicate =
              predicate &
              t.isFollowing.equals(param.isFollowing == FilterState.yes);
        }

        for (final entry in {
          'is_verified': param.isVerified,
          'is_protected': param.isProtected,
        }.entries) {
          if (entry.value != FilterState.all) {
            predicate =
                predicate &
                _attribute(
                  entry.key,
                ).equals(entry.value == FilterState.yes ? '1' : '0');
          }
        }

        if (param.statuses.isNotEmpty &&
            param.statuses.length != AccountStatus.values.length) {
          final status = _attribute('status', fallback: 'normal');
          final restricted = _attribute(
            'kept_ids_status',
          ).equals('temporarily_restricted');
          predicate =
              predicate &
              param.statuses
                  .map(
                    (value) => switch (value) {
                      AccountStatus.normal =>
                        status.equals('normal') & restricted.not(),
                      AccountStatus.temporarilyRestricted =>
                        restricted | status.equals('temporarily_restricted'),
                      _ => status.equals(value.name),
                    },
                  )
                  .reduce((a, b) => a | b);
        }

        return predicate;
      });

    // 6. Deterministic Ordering
    query.orderBy([(t) => OrderingTerm(expression: t.userId)]);

    if (limit != null) {
      query.limit(limit, offset: offset);
    }

    final results = await query.get();

    if (results.isEmpty) return [];

    final List<TwitterUser> users = [];
    for (final match in results) {
      users.add(userFromRow(match));
    }

    return users;
  }

  TwitterUser _storedUser(String id, String rawJson) {
    final data = jsonDecode(rawJson) as Map<String, dynamic>;
    // An old import may omit rest_id or encode it as a number. The scoped
    // database key is authoritative before parsing any optional fields.
    data['rest_id'] = id;
    for (final key in ['birthdate_year', 'birthdate_month', 'birthdate_day']) {
      if (data[key] is int) data[key] = data[key].toString();
    }
    return TwitterUser.fromJson(data);
  }

  TwitterUser userFromRow(FollowUser match) {
    if (match.latestRawJson != null) {
      try {
        return _storedUser(match.userId, match.latestRawJson!).copyWith(
          isFollower: match.isFollower,
          isFollowing: match.isFollowing,
          avatarLocalPath: match.avatarLocalPath,
          bannerLocalPath: match.bannerLocalPath,
        );
      } catch (_) {
        // Fall back to the columns retained for entries with malformed snapshots.
      }
    }

    return TwitterUser(
      restId: match.userId,
      screenName: match.screenName,
      name: match.name,
      avatarUrl: match.avatarUrl,
      avatarLocalPath: match.avatarLocalPath,
      bannerUrl: match.bannerUrl,
      bannerLocalPath: match.bannerLocalPath,
      bio: match.bio,
      isFollower: match.isFollower,
      isFollowing: match.isFollowing,
      isVerified: false,
    );
  }

  TwitterUser _toTwitterUserFromAccount(LoggedAccount account) {
    if (account.latestRawJson != null) {
      try {
        return _storedUser(account.id, account.latestRawJson!).copyWith(
          avatarLocalPath: account.avatarLocalPath,
          bannerLocalPath: account.bannerLocalPath,
        );
      } catch (_) {
        // Fall back to account columns when the stored snapshot is malformed.
      }
    }

    return TwitterUser(
      restId: account.id,
      screenName: account.screenName,
      name: account.name,
      avatarUrl: account.avatarUrl,
      avatarLocalPath: account.avatarLocalPath,
      bannerUrl: account.bannerUrl,
      bannerLocalPath: account.bannerLocalPath,
      bio: account.bio,
      location: account.location,
      joinedTime: account.joinTime,
      link: account.link,
      isVerified: account.isVerified ?? false,
      isProtected: account.isProtected ?? false,
      followersCount: account.followersCount,
      followingCount: account.followingCount,
      statusesCount: account.statusesCount,
      mediaCount: account.mediaCount,
      favouritesCount: account.favouritesCount,
      listedCount: account.listedCount,
    );
  }
}
