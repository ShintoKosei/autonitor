// [已更新]
// 核心改动：
// 1. 新增了 `toJson` 方法，用于将 CacheData 对象实例序列化为 Map<String, dynamic>。
// 2. 这是解决 `The method 'toJson' isn't defined` 编译错误所必需的。

class CacheData {
  final String accountId;
  final String accountName;
  final String lastUpdateTime;
  final String lastRunId;
  final int followersCount;
  final int followingCount;
  final int unfollowedCount;
  final int mutualUnfollowedCount;
  final int singleUnfollowedCount;
  final int selfUnfollowedCount;
  final int frozenCount;
  final int deactivatedCount;
  final int refollowedCount;
  final int followedBackCount;
  final int newFollowersCount;
  final int temporarilyRestrictedCount;
  final int lockedCount;
  final int unlockedCount;
  final int recoveredCount;
  final int profileUpdatedCount;
  final int otherReasonsCount;

  CacheData({
    required this.accountId,
    required this.accountName,
    required this.lastUpdateTime,
    required this.followersCount,
    required this.followingCount,
    required this.unfollowedCount,
    required this.mutualUnfollowedCount,
    required this.singleUnfollowedCount,
    this.selfUnfollowedCount = 0,
    required this.frozenCount,
    required this.deactivatedCount,
    required this.refollowedCount,
    this.followedBackCount = 0,
    required this.newFollowersCount,
    required this.temporarilyRestrictedCount,
    this.lockedCount = 0,
    this.unlockedCount = 0,
    required this.recoveredCount,
    required this.profileUpdatedCount,
    required this.otherReasonsCount,
    required this.lastRunId,
  });

  factory CacheData.fromJson(Map<String, dynamic> json) {
    return CacheData(
      accountId: json['accountId'] ?? '',
      accountName: json['accountName'] ?? 'Unknown',
      lastUpdateTime: json['lastUpdateTime'] ?? '',
      followersCount: json['followersCount'] ?? 0,
      followingCount: json['followingCount'] ?? 0,
      unfollowedCount: json['unfollowedCount'] ?? 0,
      mutualUnfollowedCount: json['mutualUnfollowedCount'] ?? 0,
      singleUnfollowedCount: json['singleUnfollowedCount'] ?? 0,
      selfUnfollowedCount: json['selfUnfollowedCount'] ?? 0,
      frozenCount: json['frozenCount'] ?? 0,
      deactivatedCount: json['deactivatedCount'] ?? 0,
      refollowedCount: json['refollowedCount'] ?? 0,
      followedBackCount: json['followedBackCount'] ?? 0,
      newFollowersCount: json['newFollowersCount'] ?? 0,
      temporarilyRestrictedCount: json['temporarilyRestrictedCount'] ?? 0,
      lockedCount: json['lockedCount'] ?? 0,
      unlockedCount: json['unlockedCount'] ?? 0,
      recoveredCount: json['recoveredCount'] ?? 0,
      profileUpdatedCount: json['profileUpdatedCount'] ?? 0,
      lastRunId: json['lastRunId'] ?? '',
      otherReasonsCount: json['otherReasonsCount'] ?? 0,
    );
  }

  /// [新增] 将 CacheData 实例转换为 Map 的方法
  Map<String, dynamic> toJson() {
    return {
      'accountId': accountId,
      'accountName': accountName,
      'lastUpdateTime': lastUpdateTime,
      'followersCount': followersCount,
      'followingCount': followingCount,
      'unfollowedCount': unfollowedCount,
      'mutualUnfollowedCount': mutualUnfollowedCount,
      'singleUnfollowedCount': singleUnfollowedCount,
      'selfUnfollowedCount': selfUnfollowedCount,
      'frozenCount': frozenCount,
      'deactivatedCount': deactivatedCount,
      'refollowedCount': refollowedCount,
      'followedBackCount': followedBackCount,
      'newFollowersCount': newFollowersCount,
      'temporarilyRestrictedCount': temporarilyRestrictedCount,
      'lockedCount': lockedCount,
      'unlockedCount': unlockedCount,
      'recoveredCount': recoveredCount,
      'profileUpdatedCount': profileUpdatedCount,
      'lastRunId': lastRunId,
      'otherReasonsCount': otherReasonsCount,
    };
  }
}
