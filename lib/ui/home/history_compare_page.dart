import 'dart:convert';

import 'package:autonitor/l10n/app_localizations.dart';
import 'package:autonitor/main.dart' show databaseProvider;
import 'package:autonitor/models/twitter_user.dart';
import 'package:autonitor/providers/media_provider.dart';
import 'package:autonitor/services/database.dart';
import 'package:autonitor/ui/components/user_avatar.dart';
import 'package:autonitor/ui/subpages/user/profile/user_detail_page.dart';
import 'package:autonitor/theme/app_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:autonitor/ui/components/dual_ui.dart';
import 'package:material_ui/material_ui.dart';

class HistoryComparePage extends ConsumerWidget {
  final String ownerId;

  const HistoryComparePage({super.key, required this.ownerId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final mediaDir = ref.watch(appSupportDirProvider).value;

    return DualScaffold(
      title: l10n.compare_with_latest,
      body: FutureBuilder<HistoryCompareResult?>(
        future: ref.read(databaseProvider).compareHistoryWithLatest(ownerId),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }
          final data = snapshot.data;
          if (data == null || data.isEmpty) {
            return Center(
              child: Text(
                l10n.no_diff_between_runs,
                style: TextStyle(color: Theme.of(context).colorScheme.outline),
              ),
            );
          }

          final sections = <(String, IconData, List<FollowUser>)>[
            if (data.gainedFollowers.isNotEmpty)
              (l10n.gained_followers, Icons.person_add_alt_1_outlined, data.gainedFollowers),
            if (data.lostFollowers.isNotEmpty)
              (l10n.lost_followers, Icons.person_remove_outlined, data.lostFollowers),
            if (data.gainedFollowing.isNotEmpty)
              (l10n.gained_following, Icons.group_add_outlined, data.gainedFollowing),
            if (data.lostFollowing.isNotEmpty)
              (l10n.lost_following, Icons.group_off_outlined, data.lostFollowing),
            if (data.profileChanged.isNotEmpty)
              (l10n.profile_changed, Icons.badge_outlined, data.profileChanged),
          ];

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                elevation: 0,
                color: Theme.of(context).colorScheme.surfaceContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${data.fromRunId} → ${data.toRunId}',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontFamily: 'monospace',
                          fontFamilyFallback: AppTheme.monospaceFallback,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final s in sections)
                            Chip(
                              avatar: Icon(s.$2, size: 16),
                              label: Text('${s.$1}: ${s.$3.length}'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (final s in sections) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Icon(s.$2, size: 18, color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 8),
                      Text(
                        '${s.$1} (${s.$3.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                Card(
                  elevation: 0,
                  margin: EdgeInsets.zero,
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  child: Column(
                    children: [
                      for (var i = 0; i < s.$3.length; i++) ...[
                        _UserTile(
                          row: s.$3[i],
                          ownerId: ownerId,
                          mediaDir: mediaDir,
                        ),
                        if (i + 1 < s.$3.length)
                          const Divider(height: 1, indent: 68, endIndent: 16),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _UserTile extends StatelessWidget {
  final FollowUser row;
  final String ownerId;
  final String? mediaDir;

  const _UserTile({
    required this.row,
    required this.ownerId,
    required this.mediaDir,
  });

  TwitterUser _toTwitterUser() {
    if (row.latestRawJson != null && row.latestRawJson!.isNotEmpty) {
      try {
        final map = jsonDecode(row.latestRawJson!) as Map<String, dynamic>;
        return TwitterUser.fromJson(map).copyWith(
          avatarLocalPath: row.avatarLocalPath,
          bannerLocalPath: row.bannerLocalPath,
          isFollower: row.isFollower,
          isFollowing: row.isFollowing,
        );
      } catch (_) {}
    }
    return TwitterUser(
      restId: row.userId,
      name: row.name,
      screenName: row.screenName,
      avatarUrl: row.avatarUrl,
      avatarLocalPath: row.avatarLocalPath,
      bannerUrl: row.bannerUrl,
      bannerLocalPath: row.bannerLocalPath,
      bio: row.bio,
      isFollower: row.isFollower,
      isFollowing: row.isFollowing,
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = _toTwitterUser();
    return ListTile(
      leading: UserAvatar(
        avatarUrl: user.avatarUrl,
        avatarLocalPath: user.avatarLocalPath,
        mediaDir: mediaDir,
        radius: 20,
      ),
      title: Text(
        user.name ?? user.screenName ?? user.restId,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text('@${user.screenName ?? user.restId}'),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => UserDetailPage(
              user: user,
              ownerId: ownerId,
              isFromHistory: false,
            ),
          ),
        );
      },
    );
  }
}
