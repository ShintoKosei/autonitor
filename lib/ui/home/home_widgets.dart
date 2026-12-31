part of 'home_page.dart';

extension _HomePageWidgets on _HomePageState {
  /// 格式化最后更新时间
  String _getFormattedLastUpdate(
    BuildContext context,
    AppLocalizations l10n,
    String isoString,
  ) {
    if (isoString.isEmpty) return l10n.last_updated_at("N/A");
    try {
      final dateTime = DateTime.parse(isoString).toLocal();
      final formattedDate = DateFormat.yMd().add_Hms().format(
        DateTime.fromMillisecondsSinceEpoch(dateTime.millisecondsSinceEpoch),
      );
      return l10n.last_updated_at(formattedDate);
    } catch (e) {
      return l10n.last_updated_at("Invalid Date");
    }
  }

  /// 显示账号切换底栏
  void _showAccountSwitcher(BuildContext context) {
    final allAccounts = ref.read(accountsProvider);
    final activeAccount = ref.read(activeAccountProvider);
    final mediaDir = ref.watch(appSupportDirProvider).value;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) {
        return ListView(
          shrinkWrap: true,
          children: [
            ...allAccounts.map((account) {
              return ListTile(
                leading: SizedBox(
                  width: 48,
                  height: 48,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      UserAvatar(
                        avatarUrl: account.avatarUrl,
                        avatarLocalPath: account.avatarLocalPath,
                        mediaDir: mediaDir,
                        radius: 24,
                        heroTag: 'avatar_${account.id}',
                        isHighQuality: true,
                      ),
                      if (account.id == activeAccount?.id)
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Container(
                            width: 18,
                            height: 18,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.check_circle,
                              color: Colors.green,
                              size: 16,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      account.name ?? 'Unknown Name',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      "@${account.screenName ?? account.id}",
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      "ID: ${account.id}",
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                onTap: () {
                  ref
                      .read(activeAccountStateProvider.notifier)
                      .setActive(account);
                  Navigator.pop(context);
                },
              );
            }),
          ],
        );
      },
    );
  }

  /// 构建未登录状态 UI
  Widget _buildNoAccountState(BuildContext context, VoidCallback onNavigate) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.group_outlined,
              size: 64,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 24),
            Text(
              l10n.login_first,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(l10n.login_first_description, textAlign: TextAlign.center),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              icon: const Icon(Icons.login),
              label: Text(l10n.log_in),
              onPressed: onNavigate,
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
                textStyle: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 构建用户资料卡片
  Widget _buildUserProfileCard(BuildContext context, CacheData? cache) {
    final l10n = AppLocalizations.of(context)!;
    final activeAccount = ref.watch(activeAccountProvider);
    final mediaDir = ref.watch(appSupportDirProvider).value;

    if (activeAccount == null) return const SizedBox.shrink();

    final followingCount = cache?.followingCount ?? "--";
    final followersCount = cache?.followersCount ?? "--";

    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () {
          final user = TwitterUser(
            avatarUrl: activeAccount.avatarUrl ?? '',
            avatarLocalPath: activeAccount.avatarLocalPath ?? '',
            bannerLocalPath: activeAccount.bannerLocalPath ?? '',
            name: activeAccount.name ?? 'Unknown',
            screenName: activeAccount.screenName ?? activeAccount.id,
            restId: activeAccount.id,
            joinedTime: activeAccount.joinTime ?? '',
            bio: activeAccount.bio,
            location: activeAccount.location,
            bannerUrl: activeAccount.bannerUrl,
            link: activeAccount.link,
            followersCount: activeAccount.followersCount,
            followingCount: activeAccount.followingCount,
            statusesCount: activeAccount.statusesCount,
            mediaCount: activeAccount.mediaCount,
            favouritesCount: activeAccount.favouritesCount,
            listedCount: activeAccount.listedCount,
            isProtected: activeAccount.isProtected,
            isVerified: activeAccount.isVerified,
          );
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) =>
                  UserDetailPage(user: user, ownerId: activeAccount.id),
            ),
          );
        },
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Row(
                children: [
                  UserAvatar(
                    avatarUrl: activeAccount.avatarUrl,
                    avatarLocalPath: activeAccount.avatarLocalPath,
                    mediaDir: mediaDir,
                    radius: 24,
                    heroTag: 'avatar_${activeAccount.id}',
                    isHighQuality: true,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          activeAccount.name ?? 'Unknown Name',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          "@${activeAccount.screenName ?? activeAccount.id}",
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.outline,
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          "ID: ${activeAccount.id}",
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.outline,
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.swap_horiz),
                    tooltip: l10n.switch_account,
                    onPressed: () => _showAccountSwitcher(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, indent: 0, endIndent: 0),
            IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => _navigateToUserList(context, 'following'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12.0),
                        child: Column(
                          children: [
                            Text(
                              followingCount.toString(),
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              l10n.following,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: InkWell(
                      onTap: () => _navigateToUserList(context, 'followers'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12.0),
                        child: Column(
                          children: [
                            Text(
                              followersCount.toString(),
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              l10n.followers,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 构建无数据状态 UI
  Widget _buildNoDataState(BuildContext context, VoidCallback onNavigate) {
    final l10n = AppLocalizations.of(context)!;
    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        _buildUserProfileCard(context, null),
        const SizedBox(height: 60),
        Icon(
          Icons.folder_off_outlined,
          size: 64,
          color: Theme.of(context).colorScheme.outline,
        ),
        const SizedBox(height: 24),
        Text(
          l10n.no_data,
          style: Theme.of(context).textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(l10n.no_data_description, textAlign: TextAlign.center),
        const SizedBox(height: 24),
      ],
    );
  }

  /// 构建账号视图入口
  Widget _buildAccountView(BuildContext context) {
    final cacheAsyncValue = ref.watch(cacheProvider);
    final compareMode = ref.watch(homeCompareModeProvider);
    final compareAsync = ref.watch(homeCompareResultProvider);
    final mediaDir = ref.watch(appSupportDirProvider).value;
    return cacheAsyncValue.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, stack) => Center(child: Text('Error on cache: $err')),
      data: (cacheData) {
        if (cacheData == null) {
          return _buildNoDataState(context, () {});
        }
        final l10n = AppLocalizations.of(context)!;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: (compareMode.isCompareMode && compareAsync.isLoading)
              ? KeyedSubtree(
                  key: const ValueKey('compare_loading'),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Text(
                          l10n.compare_with_latest,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                )
              : KeyedSubtree(
                  key: ValueKey(
                    'compare_data_${compareMode.isCompareMode}_${compareMode.targetRunId ?? ''}',
                  ),
                  child: _buildDataDisplay(
                    context,
                    cacheData,
                    mediaDir,
                    compareResult: compareMode.isCompareMode
                        ? compareAsync.valueOrNull
                        : null,
                  ),
                ),
        );
      },
    );
  }

  /// 构建数据展示列表
  Widget _buildDataDisplay(
    BuildContext context,
    CacheData cache,
    String? mediaDir, {
    HistoryCompareResult? compareResult,
  }) {
    final l10n = AppLocalizations.of(context)!;

    int countOf(String key, int fullCount) =>
        compareResult != null
            ? (compareResult.categories[key]?.length ?? 0)
            : fullCount;

    List<TwitterUser> toTwitterUsers(List<FollowUser> list) {
      return list.map((u) {
        if (u.latestRawJson != null && u.latestRawJson!.isNotEmpty) {
          try {
            final parsed = TwitterUser.fromJson(
              Map<String, dynamic>.from(jsonDecode(u.latestRawJson!) as Map),
            );
            return parsed.copyWith(
              isFollower: u.isFollower,
              isFollowing: u.isFollowing,
            );
          } catch (_) {}
        }
        return TwitterUser(
          restId: u.userId,
          screenName: u.screenName,
          name: u.name,
          avatarUrl: u.avatarUrl,
          avatarLocalPath: u.avatarLocalPath,
          bannerUrl: u.bannerUrl,
          bannerLocalPath: u.bannerLocalPath,
          bio: u.bio,
          isFollower: u.isFollower,
          isFollowing: u.isFollowing,
        );
      }).toList();
    }

    VoidCallback? tapFor(String key) {
      if (compareResult == null) return null;
      return () {
        final rawUsers = toTwitterUsers(
          compareResult.categories[key] ?? const [],
        );
        final overrideUsers = key == 'profile_update'
            ? rawUsers
                  .map(
                    (tw) => ProfileSnapshotUser(
                      original: tw,
                      jsonSnapshot:
                          compareResult.profileUpdateDiffJson[tw.restId] ??
                          jsonEncode({'diff': {}, 'user': tw.toJson()}),
                    ),
                  )
                  .toList()
            : rawUsers;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => UserListPage(
              ownerId: cache.accountId,
              categoryKey: key,
              overrideUsers: overrideUsers,
              subtitle: l10n.compare_mode_banner(
                compareResult.fromRunId,
                compareResult.toRunId,
              ),
            ),
          ),
        );
      };
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16.0, 12.0, 16.0, 88.0),
      children: <Widget>[
        _buildUserProfileCard(context, cache),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _buildDetailListItem(
                context,
                'profile_update',
                Icons.badge_outlined,
                l10n.profile_updates,
                countOf('profile_update', cache.profileUpdatedCount),
                onTap: tapFor('profile_update'),
              ),
              _buildDetailListItem(
                context,
                'new_followers_following',
                Icons.person_add_alt_1_outlined,
                l10n.new_followers_following,
                countOf('new_followers_following', cache.newFollowersCount),
                onTap: tapFor('new_followers_following'),
              ),
              _buildDetailListItem(
                context,
                'be_followed_back',
                Icons.group_add_outlined,
                l10n.be_followed_back,
                countOf('be_followed_back', cache.refollowedCount),
                onTap: tapFor('be_followed_back'),
              ),
              _buildDetailListItem(
                context,
                'followed_back',
                Icons.person_add_outlined,
                l10n.followed_back,
                countOf('followed_back', cache.followedBackCount),
                onTap: tapFor('followed_back'),
              ),
              _buildDetailListItem(
                context,
                'normal_unfollowed',
                Icons.person_remove_outlined,
                l10n.normal_unfollowed,
                countOf('normal_unfollowed', cache.unfollowedCount),
                onTap: tapFor('normal_unfollowed'),
              ),
              _buildDetailListItem(
                context,
                'self_unfollowed',
                Icons.person_off_outlined,
                l10n.self_unfollowed,
                countOf('self_unfollowed', cache.selfUnfollowedCount),
                onTap: tapFor('self_unfollowed'),
              ),
              _buildDetailListItem(
                context,
                'mutual_unfollowed',
                Icons.group_off_rounded,
                l10n.mutual_unfollowed,
                countOf('mutual_unfollowed', cache.mutualUnfollowedCount),
                onTap: tapFor('mutual_unfollowed'),
              ),
              _buildDetailListItem(
                context,
                'oneway_unfollowed',
                Icons.group_off_outlined,
                l10n.oneway_unfollowed,
                countOf('oneway_unfollowed', cache.singleUnfollowedCount),
                onTap: tapFor('oneway_unfollowed'),
              ),
              _buildDetailListItem(
                context,
                'locked',
                Icons.lock_person_outlined,
                l10n.protected_locked,
                countOf('locked', cache.lockedCount),
                onTap: tapFor('locked'),
              ),
              _buildDetailListItem(
                context,
                'unlocked',
                Icons.lock_open_outlined,
                l10n.protected_unlocked,
                countOf('unlocked', cache.unlockedCount),
                onTap: tapFor('unlocked'),
              ),
              _buildDetailListItem(
                context,
                'temporarily_restricted',
                Icons.warning_amber_rounded,
                l10n.temporarily_restricted,
                countOf(
                  'temporarily_restricted',
                  cache.temporarilyRestrictedCount,
                ),
                onTap: tapFor('temporarily_restricted'),
              ),
              _buildDetailListItem(
                context,
                'suspended',
                Icons.lock_outline,
                l10n.suspended,
                countOf('suspended', cache.frozenCount),
                onTap: tapFor('suspended'),
              ),
              _buildDetailListItem(
                context,
                'deactivated',
                Icons.no_accounts_outlined,
                l10n.deactivated,
                countOf('deactivated', cache.deactivatedCount),
                onTap: tapFor('deactivated'),
              ),
              _buildDetailListItem(
                context,
                'recovered',
                Icons.refresh_rounded,
                l10n.recovered,
                countOf('recovered', cache.recoveredCount),
                showDivider: true,
                onTap: tapFor('recovered'),
              ),
              _buildDetailListItem(
                context,
                'other_reasons',
                Icons.help_outline,
                l10n.other_reasons,
                countOf('other_reasons', cache.otherReasonsCount),
                showDivider: false,
                onTap: tapFor('other_reasons'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.only(top: 8.0, bottom: 16.0),
          child: Center(
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              color: Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) => CommitsPage(
                        lastRunId: cache.lastRunId,
                        lastUpdateTime: cache.lastUpdateTime,
                        activeAccountId: cache.accountId,
                      ),
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 8.0,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.85,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            '${_getFormattedLastUpdate(context, l10n, cache.lastUpdateTime)} ${cache.lastRunId}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 构建详情列表项
  Widget _buildDetailListItem(
    BuildContext context,
    String categoryKey,
    IconData icon,
    String label,
    int count, {
    bool showDivider = true,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap ?? () => _navigateToUserList(context, categoryKey),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 12.0,
            ),
            child: Row(
              children: [
                Icon(icon, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Container(
                  padding: count > 0
                      ? const EdgeInsets.symmetric(horizontal: 10, vertical: 2)
                      : EdgeInsets.zero,
                  decoration: count > 0
                      ? BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer
                              .withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(12),
                        )
                      : null,
                  child: Text(
                    count.toString(),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: count > 0
                          ? Theme.of(context).colorScheme.onPrimaryContainer
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ],
            ),
          ),
          if (showDivider) const Divider(height: 1, indent: 56),
        ],
      ),
    );
  }
}
