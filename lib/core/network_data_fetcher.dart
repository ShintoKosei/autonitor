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
  final Set<String> workExperienceFallbackIds;
  final Set<String> skippedEnrichmentIds;

  NetworkFetchResult({
    required this.uniqueUsers,
    required this.followerIds,
    required this.followingIds,
    this.workExperienceFallbackIds = const {},
    this.skippedEnrichmentIds = const {},
  });

  /// The two complete membership lists take precedence over flags from
  /// individual profiles, both in report snapshots and in the current rows.
  TwitterUser userWithRelationships(String id) => uniqueUsers[id]!.copyWith(
    isFollower: followerIds.contains(id),
    isFollowing: followingIds.contains(id),
  );
}

class NetworkDataFetcher {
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

  NetworkDataFetcher({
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
      _log("Fetching new followers from API (V1)...");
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
      // Fetch Following (GQL)
      _log("Fetching new following from API (GQL)...");
      String? nextFollowingCursor = "-1";
      var followingPage = 0;
      final gqlNotifier = _ref.read(gqlQueryIdProvider.notifier);
      final followingQueryId = gqlNotifier.getCurrentQueryIdForDisplay(
        'Following',
      );
      final followingFeatureSwitches = gqlNotifier.getFeatureSwitches(
        'Following',
      );
      final followingFieldToggles = gqlNotifier.getFieldToggles('Following');
      UserListResultGql followingResult;
      // 分页有 40+ 页，每页都打一遍“Transaction ID unavailable”会把日志刷爆。
      // 这个状态在一次抓取内不会变化，只报一次即可。
      var transactionIdLogged = false;
      do {
        // [Check] 每次分页前检查暂停
        await _checkPauseCallback();

        final transactionId = await _ref
            .read(transactionIdProvider.notifier)
            .generate(
              method: "GET",
              url: "https://api.x.com/graphql/$followingQueryId/Following",
            );
        if (!transactionIdLogged) {
          transactionIdLogged = true;
          _log(
            transactionId == null
                ? 'Transaction ID unavailable for Following; sending request without it.'
                : 'Generated Transaction ID for Following: $transactionId',
          );
        }

        followingResult = await _retryAfterRateLimit(
          () => _apiServiceGql.getFollowing(
            _ownerId,
            _ownerCookie,
            transactionId,
            nextFollowingCursor!,
            followingQueryId,
            extraFeatureSwitches: followingFeatureSwitches,
            extraFieldToggles: followingFieldToggles,
            apiRequestMode: _apiRequestMode,
            cffiUrl: _cffiUrl,
            cffiApiKey: _cffiApiKey,
          ),
        );
        for (var userJson in followingResult.users) {
          final userId =
              userJson['result']?['rest_id']?.toString() ??
              userJson['result']?['id']?.toString();

          if (userId != null) {
            newFollowingIds.add(userId);
            followingUsers[userId] = TwitterUser.fromGraphQL(
              userJson,
              currentRunId,
            );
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
          nextFollowingCursor.isNotEmpty &&
          !nextFollowingCursor.startsWith('0|'));
      _log(
        "Finished fetching following. Total unique users in combined list: ${followingUsers.length}",
      );
    }

    await Future.wait([fetchFollowers(), fetchFollowing()]);
    newUsers
      ..addAll(followerUsers)
      ..addAll(followingUsers);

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

  Future<T> _retryAfterRateLimit<T>(Future<T> Function() request) =>
      retryWithRateLimitAndBackoff(
        request,
        checkPause: _checkPauseCallback,
        log: _log,
        waitForRateLimit: _waitForRateLimit,
      );
}
