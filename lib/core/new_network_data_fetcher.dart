import 'dart:convert';
import 'dart:math';
import 'package:autonitor/providers/graphql_queryid_provider.dart';
import 'package:autonitor/providers/x_client_transaction_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/database.dart' show FollowUser;
import '../services/twitter_api_service.dart';
import '../services/twitter_api_v1_service.dart';
import '../models/twitter_user.dart';
import '../models/sync_progress.dart';
import '../utils/runid_generator.dart';
import 'fetch_retry.dart';
import 'network_data_fetcher.dart' show NetworkFetchResult;

typedef LogCallback = void Function(String message);

class EnrichmentPlan {
  final List<String> highPriorityIds;
  final List<String> rotationIds;
  final Set<String> skippedIds;

  const EnrichmentPlan({
    required this.highPriorityIds,
    required this.rotationIds,
    required this.skippedIds,
  });
}

class NewNetworkDataFetcher {
  final TwitterApiService _apiServiceGql;
  final TwitterApiV1Service _apiServiceV1;
  final Ref _ref;
  final String _ownerId;
  final String _ownerCookie;
  final LogCallback _log;
  final String _apiRequestMode;
  final String? _cffiUrl;
  final String? _cffiApiKey;
  // [新增] 暂停回调
  final Future<void> Function() _checkPauseCallback;
  final SyncProgressCallback? _onProgress;
  final Future<void> Function(DateTime resetAt)? _waitForRateLimit;

  NewNetworkDataFetcher({
    required TwitterApiService apiServiceGql,
    required TwitterApiV1Service apiServiceV1,
    required Ref ref,
    required String ownerId,
    required String ownerCookie,
    required String apiRequestMode,
    String? cffiUrl,
    String? cffiApiKey,
    required LogCallback log,
    required Future<void> Function() checkPauseCallback, // [Init]
    SyncProgressCallback? onProgress,
    Future<void> Function(DateTime resetAt)? waitForRateLimit,
  }) : _apiServiceGql = apiServiceGql,
       _apiServiceV1 = apiServiceV1,
       _ref = ref,
       _ownerId = ownerId,
       _ownerCookie = ownerCookie,
       _log = log,
       _apiRequestMode = apiRequestMode,
       _cffiUrl = cffiUrl,
       _cffiApiKey = cffiApiKey,
       _checkPauseCallback = checkPauseCallback,
       _onProgress = onProgress,
       _waitForRateLimit = waitForRateLimit;

  static const int defaultEnrichTtlSeconds = 7 * 86400;

  /// Pure planner deciding which users need GQL profile enrichment:
  /// 1. `highPriorityIds`: new users or V1 core profile changed.
  /// 2. `rotationIds`: unchanged users never enriched or older than TTL (oldest first).
  /// 3. `skippedIds`: unchanged users enriched within TTL (reuse cached fields).
  static EnrichmentPlan buildEnrichmentPlan({
    required Map<String, TwitterUser> fetchedUsers,
    required Map<String, FollowUser> oldRelationsMap,
    required Map<String, int> enrichedAtSeconds,
    required int nowSeconds,
    int refreshTtlSeconds = defaultEnrichTtlSeconds,
  }) {
    final highPriorityIds = <String>[];
    final rotationCandidates = <MapEntry<String, int>>[];
    final skippedIds = <String>{};

    bool v1FieldChanged(TwitterUser oldUser, TwitterUser v1User) {
      String norm(String? s) => s?.trim() ?? '';
      return norm(oldUser.name) != norm(v1User.name) ||
          norm(oldUser.screenName) != norm(v1User.screenName) ||
          norm(oldUser.bio) != norm(v1User.bio) ||
          norm(oldUser.location) != norm(v1User.location) ||
          norm(oldUser.link) != norm(v1User.link) ||
          (oldUser.avatarUrl ?? '') != (v1User.avatarUrl ?? '') ||
          (oldUser.bannerUrl ?? '') != (v1User.bannerUrl ?? '') ||
          oldUser.isProtected != v1User.isProtected;
    }

    for (final entry in fetchedUsers.entries) {
      final id = entry.key;
      if (id.isEmpty) continue;
      final oldRel = oldRelationsMap[id];
      if (oldRel == null || oldRel.latestRawJson == null) {
        highPriorityIds.add(id);
        continue;
      }
      try {
        final oldUser = TwitterUser.fromJson(
          jsonDecode(oldRel.latestRawJson!) as Map<String, dynamic>,
        );
        if (v1FieldChanged(oldUser, entry.value)) {
          highPriorityIds.add(id);
          continue;
        }
      } catch (_) {
        highPriorityIds.add(id);
        continue;
      }

      final last = enrichedAtSeconds[id];
      if (last == null || (nowSeconds - last) >= refreshTtlSeconds) {
        rotationCandidates.add(MapEntry(id, last ?? 0));
      } else {
        skippedIds.add(id);
      }
    }

    rotationCandidates.sort((a, b) => a.value.compareTo(b.value));
    return EnrichmentPlan(
      highPriorityIds: highPriorityIds,
      rotationIds: rotationCandidates.map((e) => e.key).toList(),
      skippedIds: skippedIds,
    );
  }

  Future<NetworkFetchResult> fetchAllNetworkData({
    int? followersTotal,
    int? followingTotal,
    bool enrichProfiles = true,
    Map<String, FollowUser> oldRelationsMap = const {},
    Future<void> Function()? ensureGqlReady,
  }) async {
    final Map<String, TwitterUser> newUsers = {};
    final Set<String> newFollowerIds = {};
    final Set<String> newFollowingIds = {};
    final String currentRunId = generateRunId();

    // 粉丝与关注是两个独立的接口，限流互不影响：并行抓取，最后按“关注覆盖粉丝”合并。
    final Map<String, TwitterUser> followerUsers = {};
    final Map<String, TwitterUser> followingUsers = {};

    Future<void> fetchFollowers() async {
      // V1 优先（count=200，省请求避免 GQL 429）；仅第 1 页失败或为空时回退 GQL。
      _log("Fetching new followers list from API (V1)...");
      await fetchWithFirstPageFallback(
        label: 'followers',
        log: _log,
        clearPartial: () {
          newFollowerIds.clear();
          followerUsers.clear();
        },
        fetchPrimary: () => _fetchFollowersViaV1(
          newFollowerIds,
          followerUsers,
          currentRunId,
          followersTotal,
        ),
        fetchFallback: () => _fetchFollowersViaGql(
          newFollowerIds,
          followerUsers,
          currentRunId,
          followersTotal,
        ),
      );
    }

    Future<void> fetchFollowing() async {
      // V1 优先（count=200，省请求避免 GQL 429）；仅第 1 页失败或为空时回退 GQL。
      _log("Fetching new following list from API (V1)...");
      await fetchWithFirstPageFallback(
        label: 'following',
        log: _log,
        clearPartial: () {
          newFollowingIds.clear();
          followingUsers.clear();
        },
        fetchPrimary: () => _fetchFollowingViaV1(
          newFollowingIds,
          followingUsers,
          currentRunId,
          followingTotal,
        ),
        fetchFallback: () => _fetchFollowingViaGql(
          newFollowingIds,
          followingUsers,
          currentRunId,
          followingTotal,
        ),
      );
    }

    await fetchFollowers();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await fetchFollowing();
    newUsers
      ..addAll(followerUsers)
      ..addAll(followingUsers);

    if (!enrichProfiles) {
      return NetworkFetchResult(
        uniqueUsers: newUsers,
        followerIds: newFollowerIds,
        followingIds: newFollowingIds,
      );
    }

    await ensureGqlReady?.call();

    final prefsKey = 'profile_enriched_at_v1_$_ownerId';
    final prefs = await SharedPreferences.getInstance();
    final Map<String, int> enrichedAt = {};
    final rawEnriched = prefs.getString(prefsKey);
    if (rawEnriched != null && rawEnriched.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawEnriched) as Map;
        for (final e in decoded.entries) {
          final ts = int.tryParse(e.value?.toString() ?? '');
          if (ts != null) enrichedAt[e.key.toString()] = ts;
        }
      } catch (_) {}
    }

    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final plan = buildEnrichmentPlan(
      fetchedUsers: newUsers,
      oldRelationsMap: oldRelationsMap,
      enrichedAtSeconds: enrichedAt,
      nowSeconds: nowSeconds,
    );
    final toEnrichIds = <String>[
      ...plan.highPriorityIds,
      ...plan.rotationIds,
    ];
    _log(
      'Enrichment plan: ${plan.highPriorityIds.length} priority (new/changed), '
      '${plan.rotationIds.length} rotation (stale/never), '
      '${plan.skippedIds.length} skipped (fresh within 7d).',
    );

    if (toEnrichIds.isEmpty) {
      return NetworkFetchResult(
        uniqueUsers: newUsers,
        followerIds: newFollowerIds,
        followingIds: newFollowingIds,
        skippedEnrichmentIds: plan.skippedIds,
      );
    }

    void mergeProfile(
      TwitterUser user, {
      required bool markEnriched,
    }) {
      final prev = newUsers[user.restId];
      newUsers[user.restId] = prev == null
          ? user
          : user.copyWith(
              listedCount:
                  user.listedCount == 0 && prev.listedCount > 0
                      ? prev.listedCount
                      : user.listedCount,
              favouritesCount:
                  user.favouritesCount == 0 && prev.favouritesCount > 0
                      ? prev.favouritesCount
                      : user.favouritesCount,
              mediaCount:
                  user.mediaCount == 0 && prev.mediaCount > 0
                      ? prev.mediaCount
                      : user.mediaCount,
              joinedTime:
                  prev.joinedTime != null && prev.joinedTime!.isNotEmpty
                      ? prev.joinedTime
                      : user.joinedTime,
              workExperiences:
                  user.workExperiences.isEmpty &&
                          prev.workExperiences.isNotEmpty
                      ? prev.workExperiences
                      : user.workExperiences,
            );
      if (markEnriched) {
        enrichedAt[user.restId] = nowSeconds;
      }
    }

    // Phase 1: GetUserProfilesByIds (100 IDs/batch, X hard limit 50 req/15min).
    // Stop cleanly when remaining <= 2 or on 429 and hand remaining IDs to Phase 2.
    const int idsChunkSize = 100;
    bool profilesByIdsRateLimited = false;
    final List<String> fallbackIds = [];
    var profileBatch = 0;
    var processedCount = 0;

    Future<void> runProfilesByIdsBatch(List<String> batchIds) async {
      await _checkPauseCallback();
      const queryId = 'OzdQ891uBS8RAfTfBM6c8w';
      try {
        final transactionId = await _ref
            .read(transactionIdProvider.notifier)
            .generate(
              method: "GET",
              url: "https://api.x.com/graphql/$queryId/GetUserProfilesByIds",
            );
        final profiles = await _apiServiceGql.getUserProfilesByIds(
          batchIds,
          _ownerCookie,
          transactionId,
          queryId: queryId,
          apiRequestMode: _apiRequestMode,
          cffiUrl: _cffiUrl,
          cffiApiKey: _cffiApiKey,
        );
        final list = profiles['data']?['user_results_by_rest_ids'];
        if (list is! List) {
          _log(
            'GetUserProfilesByIds returned unexpected shape; queuing ${batchIds.length} IDs for UsersByScreenNames.',
          );
          fallbackIds.addAll(batchIds);
          return;
        }
        var convertedCount = 0;
        var skippedCount = 0;
        for (final profileJson in list) {
          if (profileJson is! Map) {
            skippedCount++;
            continue;
          }
          final user = TwitterUser.fromGraphQLUsersByScreenNames(
            Map<String, dynamic>.from(profileJson),
            currentRunId,
          );
          if (user.restId.isEmpty) {
            skippedCount++;
            continue;
          }
          mergeProfile(user, markEnriched: true);
          convertedCount++;
        }
        profileBatch++;
        processedCount += batchIds.length;
        _log(
          'GetUserProfilesByIds converted $convertedCount'
          '${skippedCount > 0 ? ' (skipped $skippedCount)' : ''}'
          ' in batch $profileBatch (remaining quota: ${_apiServiceGql.lastProfilesByIdsRemaining ?? "?"}).',
        );
        _onProgress?.call(
          SyncProgress(
            stage: SyncStage.fetchingNetwork,
            step: SyncStep.enrichingProfiles,
            completedItems: processedCount,
            totalItems: toEnrichIds.length,
            currentBatch: profileBatch,
          ),
        );
      } on GraphQlRateLimitException {
        if (!profilesByIdsRateLimited) {
          profilesByIdsRateLimited = true;
          _log(
            'GetUserProfilesByIds hit rate limit; switching remaining batches to UsersByScreenNames.',
          );
        }
        fallbackIds.addAll(batchIds);
      } catch (e) {
        if (isUserStoppedError(e)) rethrow;
        _log(
          'GetUserProfilesByIds batch failed ($e); queuing ${batchIds.length} IDs for UsersByScreenNames.',
        );
        fallbackIds.addAll(batchIds);
      }
    }

    int cursor = 0;
    while (cursor < toEnrichIds.length) {
      final remaining = _apiServiceGql.lastProfilesByIdsRemaining;
      if (profilesByIdsRateLimited || (remaining != null && remaining <= 2)) {
        if (!profilesByIdsRateLimited) {
          _log(
            'GetUserProfilesByIds quota low ($remaining left); switching ${toEnrichIds.length - cursor} users to UsersByScreenNames.',
          );
        }
        fallbackIds.addAll(toEnrichIds.sublist(cursor));
        break;
      }
      const concurrency = 1;
      final wave = <List<String>>[];
      for (int k = 0; k < concurrency && cursor < toEnrichIds.length; k++) {
        final end = min(cursor + idsChunkSize, toEnrichIds.length);
        wave.add(toEnrichIds.sublist(cursor, end));
        cursor = end;
      }
      await Future.wait(wave.map(runProfilesByIdsBatch));
      if (cursor < toEnrichIds.length && !profilesByIdsRateLimited) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }

    // Phase 2: UsersByScreenNames fallback bucket (150/batch, 2 concurrent).
    final Set<String> workExperienceFallbackIds = fallbackIds.toSet();
    if (fallbackIds.isNotEmpty) {
      const int fallbackChunkSize = 150;
      const int fallbackConcurrency = 1;
      final gqlNotifier = _ref.read(gqlQueryIdProvider.notifier);
      final usersByScreenNamesQueryId = gqlNotifier
          .getCurrentQueryIdForDisplay('UsersByScreenNames');
      final usersByScreenNamesFeatures = gqlNotifier.getFeatureSwitches(
        'UsersByScreenNames',
      );
      final usersByScreenNamesToggles = gqlNotifier.getFieldToggles(
        'UsersByScreenNames',
      );

      Future<void> runFallbackBatch(List<String> batchIds) async {
        final batchNames = batchIds
            .map((id) => newUsers[id]?.screenName ?? '')
            .where((name) => name.isNotEmpty)
            .toList();
        if (batchNames.isEmpty) {
          processedCount += batchIds.length;
          return;
        }
        await _checkPauseCallback();
        final transactionId = await _ref
            .read(transactionIdProvider.notifier)
            .generate(
              method: "GET",
              url:
                  "https://api.x.com/graphql/$usersByScreenNamesQueryId/UsersByScreenNames",
            );
        Map<String, dynamic>? userProfiles;
        try {
          userProfiles = await _retryAfterRateLimit(
            () => _apiServiceGql.getUsersByScreenNames(
              batchNames,
              _ownerCookie,
              usersByScreenNamesQueryId,
              transactionId,
              extraFeatureSwitches: usersByScreenNamesFeatures,
              extraFieldToggles: usersByScreenNamesToggles,
              apiRequestMode: _apiRequestMode,
              cffiUrl: _cffiUrl,
              cffiApiKey: _cffiApiKey,
            ),
          );
        } on GraphQlRateLimitException {
          rethrow;
        } catch (e) {
          if (isUserStoppedError(e)) rethrow;
          throw FormatException('UsersByScreenNames fallback failed: $e');
        }
        final fallbackList = userProfiles?['data']?['users'];
        if (fallbackList is! List) {
          throw const FormatException(
            'UsersByScreenNames response does not contain a user list.',
          );
        }
        var convertedCount = 0;
        var skippedCount = 0;
        for (final profileJson in fallbackList) {
          if (profileJson is! Map) {
            skippedCount++;
            continue;
          }
          final user = TwitterUser.fromGraphQLUsersByScreenNames(
            Map<String, dynamic>.from(profileJson),
            currentRunId,
          );
          if (user.restId.isEmpty) {
            skippedCount++;
            continue;
          }
          mergeProfile(user, markEnriched: false);
          convertedCount++;
        }
        profileBatch++;
        processedCount += batchIds.length;
        _log(
          'UsersByScreenNames fallback converted $convertedCount'
          '${skippedCount > 0 ? ' (skipped $skippedCount)' : ''}'
          ' in batch $profileBatch.',
        );
        _onProgress?.call(
          SyncProgress(
            stage: SyncStage.fetchingNetwork,
            step: SyncStep.enrichingProfiles,
            completedItems: processedCount,
            totalItems: toEnrichIds.length,
            currentBatch: profileBatch,
          ),
        );
      }

      for (
        int i = 0;
        i < fallbackIds.length;
        i += fallbackChunkSize * fallbackConcurrency
      ) {
        await Future.wait([
          for (int k = 0; k < fallbackConcurrency; k++)
            if (i + k * fallbackChunkSize < fallbackIds.length)
              runFallbackBatch(
                fallbackIds.sublist(
                  i + k * fallbackChunkSize,
                  min(i + (k + 1) * fallbackChunkSize, fallbackIds.length),
                ),
              ),
        ]);
        if (i + fallbackChunkSize * fallbackConcurrency < fallbackIds.length) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    }

    // Prune timestamps for users no longer in the network and persist.
    final pruned = <String, int>{
      for (final id in newUsers.keys)
        if (enrichedAt.containsKey(id)) id: enrichedAt[id]!,
    };
    await prefs.setString(prefsKey, jsonEncode(pruned));

    return NetworkFetchResult(
      uniqueUsers: newUsers,
      followerIds: newFollowerIds,
      followingIds: newFollowingIds,
      workExperienceFallbackIds: workExperienceFallbackIds,
      skippedEnrichmentIds: plan.skippedIds,
    );
  }

  /// 通过 GraphQL `Followers` 拉取关注者列表。任何中途错误或用户停止都直接抛出。
  Future<void> _fetchFollowersViaGql(
    Set<String> newFollowerIds,
    Map<String, TwitterUser> newUsers,
    String currentRunId,
    int? followersTotal,
  ) async {
    final gqlNotifier = _ref.read(gqlQueryIdProvider.notifier);
    final queryId = gqlNotifier.getCurrentQueryIdForDisplay('Followers');
    final featureSwitches = gqlNotifier.getFeatureSwitches('Followers');
    final fieldToggles = gqlNotifier.getFieldToggles('Followers');
    String? nextCursor = '-1';
    var page = 0;
    var transactionIdLogged = false;

    do {
      await _checkPauseCallback();
      final transactionId = await _ref
          .read(transactionIdProvider.notifier)
          .generate(
            method: "GET",
            url: "https://api.x.com/graphql/$queryId/Followers",
          );
      if (!transactionIdLogged) {
        transactionIdLogged = true;
        _log(
          transactionId == null
              ? 'Transaction ID unavailable for Followers; sending request without it.'
              : 'Generated Transaction ID for Followers: $transactionId',
        );
      }
      final result = await _retryAfterRateLimit(
        () => _apiServiceGql.getFollowers(
          _ownerId,
          _ownerCookie,
          transactionId,
          nextCursor ?? '-1',
          queryId,
          extraFeatureSwitches: featureSwitches,
          extraFieldToggles: fieldToggles,
          apiRequestMode: _apiRequestMode,
          cffiUrl: _cffiUrl,
          cffiApiKey: _cffiApiKey,
        ),
      );
      for (final userJson in result.users) {
        final userId =
            userJson['result']?['rest_id']?.toString() ??
            userJson['result']?['id']?.toString();
        if (userId != null) {
          newFollowerIds.add(userId);
          newUsers[userId] = TwitterUser.fromGraphQL(userJson, currentRunId);
        }
      }
      nextCursor = result.nextCursor;
      page++;
      _onProgress?.call(
        SyncProgress(
          stage: SyncStage.fetchingNetwork,
          step: SyncStep.fetchingFollowers,
          completedItems: newFollowerIds.length,
          totalItems: followersTotal,
          currentBatch: page,
        ),
      );
      _log(
        "Fetched ${result.users.length} followers, next cursor: $nextCursor",
      );
      if (result.users.isEmpty && (nextCursor == null || nextCursor.isEmpty)) {
        break;
      }
    } while (nextCursor != null &&
        nextCursor.isNotEmpty &&
        !nextCursor.startsWith('0|'));
    _log(
      "Finished fetching followers. Total unique users so far: ${newUsers.length}",
    );
  }

  /// V1 优先拉取 followers；仅第 1 页失败或为空时返回 false 允许回退 GQL。
  Future<bool> _fetchFollowersViaV1(
    Set<String> newFollowerIds,
    Map<String, TwitterUser> newUsers,
    String currentRunId,
    int? followersTotal,
  ) async {
    String? nextFollowerCursor;
    var followerPage = 0;
    try {
      do {
        await _checkPauseCallback();
        final followerResult = await _retryAfterRateLimit(
          () => _apiServiceV1.getFollowers(
            _ownerId,
            _ownerCookie,
            cursor: nextFollowerCursor,
            apiRequestMode: _apiRequestMode,
            cffiUrl: _cffiUrl,
            cffiApiKey: _cffiApiKey,
          ),
        );
        for (var userJson in followerResult.users) {
          final userId =
              userJson['id_str'] as String? ?? userJson['id']?.toString();
          if (userId != null) {
            newFollowerIds.add(userId);
            newUsers[userId] = TwitterUser.fromV1(userJson, currentRunId);
          }
        }
        nextFollowerCursor = followerResult.nextCursor;
        followerPage++;
        _onProgress?.call(
          SyncProgress(
            stage: SyncStage.fetchingNetwork,
            step: SyncStep.fetchingFollowers,
            completedItems: newFollowerIds.length,
            totalItems: followersTotal,
            currentBatch: followerPage,
          ),
        );
        _log(
          "Fetched ${followerResult.users.length} followers, next cursor: $nextFollowerCursor",
        );
      } while (nextFollowerCursor != null &&
          nextFollowerCursor != '0' &&
          nextFollowerCursor.isNotEmpty);
      _log(
        "Finished fetching followers. Total unique users so far: ${newUsers.length}",
      );
      return newFollowerIds.isNotEmpty;
    } catch (e) {
      if (isUserStoppedError(e) || followerPage > 0) rethrow;
      _log('V1 followers failed on first page, falling back to GQL: $e');
      return false;
    }
  }

  /// 通过 GraphQL `Following` 拉取关注列表。任何中途错误或用户停止都直接抛出。
  Future<void> _fetchFollowingViaGql(
    Set<String> newFollowingIds,
    Map<String, TwitterUser> newUsers,
    String currentRunId,
    int? followingTotal,
  ) async {
    final gqlNotifier = _ref.read(gqlQueryIdProvider.notifier);
    final queryId = gqlNotifier.getCurrentQueryIdForDisplay('Following');
    final featureSwitches = gqlNotifier.getFeatureSwitches('Following');
    final fieldToggles = gqlNotifier.getFieldToggles('Following');
    String? nextCursor = '-1';
    var page = 0;
    var transactionIdLogged = false;

    do {
      await _checkPauseCallback();
      final transactionId = await _ref
          .read(transactionIdProvider.notifier)
          .generate(
            method: "GET",
            url: "https://api.x.com/graphql/$queryId/Following",
          );
      if (!transactionIdLogged) {
        transactionIdLogged = true;
        _log(
          transactionId == null
              ? 'Transaction ID unavailable for Following; sending request without it.'
              : 'Generated Transaction ID for Following: $transactionId',
        );
      }
      final result = await _retryAfterRateLimit(
        () => _apiServiceGql.getFollowing(
          _ownerId,
          _ownerCookie,
          transactionId,
          nextCursor ?? '-1',
          queryId,
          extraFeatureSwitches: featureSwitches,
          extraFieldToggles: fieldToggles,
          apiRequestMode: _apiRequestMode,
          cffiUrl: _cffiUrl,
          cffiApiKey: _cffiApiKey,
        ),
      );
      for (final userJson in result.users) {
        final userId =
            userJson['result']?['rest_id']?.toString() ??
            userJson['result']?['id']?.toString();
        if (userId != null) {
          newFollowingIds.add(userId);
          newUsers[userId] = TwitterUser.fromGraphQL(userJson, currentRunId);
        }
      }
      nextCursor = result.nextCursor;
      page++;
      _onProgress?.call(
        SyncProgress(
          stage: SyncStage.fetchingNetwork,
          step: SyncStep.fetchingFollowing,
          completedItems: newFollowingIds.length,
          totalItems: followingTotal,
          currentBatch: page,
        ),
      );
      _log(
        "Fetched ${result.users.length} following, next cursor: $nextCursor",
      );
      if (result.users.isEmpty && (nextCursor == null || nextCursor.isEmpty)) {
        break;
      }
    } while (nextCursor != null &&
        nextCursor.isNotEmpty &&
        !nextCursor.startsWith('0|'));
    _log(
      "Finished fetching following. Total unique users so far: ${newUsers.length}",
    );
  }

  /// V1 优先拉取 following；仅第 1 页失败或为空时返回 false 允许回退 GQL。
  Future<bool> _fetchFollowingViaV1(
    Set<String> newFollowingIds,
    Map<String, TwitterUser> newUsers,
    String currentRunId,
    int? followingTotal,
  ) async {
    String? nextFollowingCursor;
    var followingPage = 0;
    try {
      do {
        await _checkPauseCallback();
        final followingResult = await _retryAfterRateLimit(
          () => _apiServiceV1.getFollowing(
            _ownerId,
            _ownerCookie,
            cursor: nextFollowingCursor,
            apiRequestMode: _apiRequestMode,
            cffiUrl: _cffiUrl,
            cffiApiKey: _cffiApiKey,
          ),
        );
        for (var userJson in followingResult.users) {
          final userId =
              userJson['id_str'] as String? ?? userJson['id']?.toString();
          if (userId != null) {
            newFollowingIds.add(userId);
            newUsers[userId] = TwitterUser.fromV1(userJson, currentRunId);
          }
        }
        nextFollowingCursor = followingResult.nextCursor;
        followingPage++;
        _onProgress?.call(
          SyncProgress(
            stage: SyncStage.fetchingNetwork,
            step: SyncStep.fetchingFollowing,
            completedItems: newFollowingIds.length,
            totalItems: followingTotal,
            currentBatch: followingPage,
          ),
        );
        _log(
          "Fetched ${followingResult.users.length} following, next cursor: $nextFollowingCursor",
        );
      } while (nextFollowingCursor != null &&
          nextFollowingCursor != '0' &&
          nextFollowingCursor.isNotEmpty);
      _log(
        "Finished fetching following. Total unique users so far: ${newUsers.length}",
      );
      return newFollowingIds.isNotEmpty;
    } catch (e) {
      if (isUserStoppedError(e) || followingPage > 0) rethrow;
      _log('V1 following failed on first page, falling back to GQL: $e');
      return false;
    }
  }

  Future<T> _retryAfterRateLimit<T>(Future<T> Function() request) =>
      retryWithRateLimitAndBackoff(
        request,
        checkPause: _checkPauseCallback,
        log: _log,
        waitForRateLimit: _waitForRateLimit,
      );
}
