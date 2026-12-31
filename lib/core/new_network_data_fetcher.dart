import 'dart:math';
import 'package:autonitor/providers/graphql_queryid_provider.dart';
import 'package:autonitor/providers/x_client_transaction_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/twitter_api_service.dart';
import '../services/twitter_api_v1_service.dart';
import '../models/twitter_user.dart';
import '../models/sync_progress.dart';
import '../utils/runid_generator.dart';
import 'fetch_retry.dart';

typedef LogCallback = void Function(String message);

// Data class to hold the results of the network fetch
class NetworkFetchResult {
  final Map<String, TwitterUser> uniqueUsers;
  final Set<String> followerIds;
  final Set<String> followingIds;

  NetworkFetchResult({
    required this.uniqueUsers,
    required this.followerIds,
    required this.followingIds,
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

  Future<NetworkFetchResult> fetchAllNetworkData({
    int? followersTotal,
    int? followingTotal,
    bool enrichProfiles = true,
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

    await Future.wait([fetchFollowers(), fetchFollowing()]);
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

    List<String> allRestIds = newUsers.keys
        .where((id) => id.isNotEmpty)
        .toList();
    _log(
      "Fetched users. Starting to fetch profiles for ${allRestIds.length} users...",
    );
    const int profileChunkSize = 100;
    var profileBatch = 0;
    Future<void> processBatch(int i) async {
      int end = min(i + profileChunkSize, allRestIds.length);
      List<String> batchIds = allRestIds.sublist(i, end);
      List<String> batchNames = batchIds
          .map((id) => newUsers[id]?.screenName ?? '')
          .where((name) => name.isNotEmpty)
          .toList();
      _log(
        'Prepared batch of ${batchIds.length} user IDs (indices $i..${end - 1}).',
      );
      await _checkPauseCallback();
      List? usersData;
      try {
        const queryId = 'OzdQ891uBS8RAfTfBM6c8w';
        final transactionId = await _ref
            .read(transactionIdProvider.notifier)
            .generate(
              method: "GET",
              url:
                  "https://api.x.com/graphql/$queryId/GetUserProfilesByIds",
            );
        final profiles = await _retryAfterRateLimit(
          () => _apiServiceGql.getUserProfilesByIds(
            batchIds,
            _ownerCookie,
            transactionId,
            queryId: queryId,
            apiRequestMode: _apiRequestMode,
            cffiUrl: _cffiUrl,
            cffiApiKey: _cffiApiKey,
          ),
        );
        final list = profiles['data']?['user_results_by_rest_ids'];
        if (list is List) {
          usersData = list;
        } else {
          _log(
            'GetUserProfilesByIds returned unexpected shape; falling back to UsersByScreenNames.',
          );
        }
      } on GraphQlRateLimitException {
        rethrow;
      } catch (e) {
        if (isUserStoppedError(e)) rethrow;
        _log(
          'GetUserProfilesByIds failed ($e); falling back to UsersByScreenNames.',
        );
      }

      if (usersData == null && batchNames.isNotEmpty) {
        final gqlNotifier = _ref.read(gqlQueryIdProvider.notifier);
        final usersByScreenNamesQueryId = gqlNotifier
            .getCurrentQueryIdForDisplay('UsersByScreenNames');
        final usersByScreenNamesFeatures = gqlNotifier.getFeatureSwitches(
          'UsersByScreenNames',
        );
        final usersByScreenNamesToggles = gqlNotifier.getFieldToggles(
          'UsersByScreenNames',
        );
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
          throw FormatException(
            'GQL profile batch ${i ~/ profileChunkSize + 1} failed: $e',
          );
        }
        final fallbackList = userProfiles?['data']?['users'];
        if (fallbackList is! List) {
          throw const FormatException(
            'UsersByScreenNames response does not contain a user list.',
          );
        }
        usersData = fallbackList;
      }
      if (usersData == null) return;

      int convertedCount = 0;
      int skippedCount = 0;
      for (final profileJson in usersData) {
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
        convertedCount++;
      }
      _log(
        'Converted $convertedCount user profiles'
        '${skippedCount > 0 ? ' (skipped $skippedCount unavailable/empty entries)' : ''}'
        ' in batch ${i ~/ profileChunkSize + 1}.',
      );
      profileBatch++;
      _onProgress?.call(
        SyncProgress(
          stage: SyncStage.fetchingNetwork,
          step: SyncStep.enrichingProfiles,
          completedItems: end,
          totalItems: allRestIds.length,
          currentBatch: profileBatch,
        ),
      );
    }

    // 每批 100 个、同时发 2 批，组间歇 250ms，降低瞬时断连和 429 概率。
    const int concurrentBatches = 2;
    for (
      int i = 0;
      i < allRestIds.length;
      i += profileChunkSize * concurrentBatches
    ) {
      await Future.wait([
        for (int k = 0; k < concurrentBatches; k++)
          if (i + k * profileChunkSize < allRestIds.length)
            processBatch(i + k * profileChunkSize),
      ]);
      if (i + profileChunkSize * concurrentBatches <
          allRestIds.length) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }

    return NetworkFetchResult(
      uniqueUsers: newUsers,
      followerIds: newFollowerIds,
      followingIds: newFollowingIds,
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
