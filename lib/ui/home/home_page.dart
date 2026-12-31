import 'dart:convert';
import 'package:autonitor/providers/commits_provider.dart';
import 'package:autonitor/services/database.dart';
import 'package:autonitor/ui/home/commits_page.dart';
import 'package:autonitor/ui/subpages/user/user_list_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:autonitor/models/twitter_user.dart';
import 'package:autonitor/models/cache_data.dart';
import 'package:autonitor/providers/auth_provider.dart';
import 'package:autonitor/providers/report_providers.dart';
import 'package:autonitor/repositories/analysis_report_repository.dart';
import 'package:autonitor/providers/media_provider.dart';
import 'package:autonitor/ui/subpages/user/profile/user_detail_page.dart';
import 'package:autonitor/ui/components/user_avatar.dart';
import 'package:autonitor/models/app_settings.dart';
import 'package:autonitor/providers/analysis_provider.dart';
import 'package:autonitor/providers/settings_provider.dart';
import '../../l10n/app_localizations.dart';
import '../accounts/accounts_page.dart' show AccountLoadRetry;
import 'analysis_page.dart';

// Declare parts
part 'home_widgets.dart';

class HomePage extends ConsumerStatefulWidget {
  final VoidCallback onNavigateToAccounts;
  const HomePage({super.key, required this.onNavigateToAccounts});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final activeAccount = ref.watch(activeAccountProvider);
    final authState = ref.watch(activeAccountStateProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.app_title),
        actions: activeAccount == null
          ? const []
          : [
              Builder(
                builder: (ctx) {
                  final compareMode = ref.watch(homeCompareModeProvider);
                  final cs = Theme.of(ctx).colorScheme;
                  return PopupMenuButton<String>(
                    icon: Icon(
                      Icons.compare_arrows_rounded,
                      color: compareMode.isCompareMode ? cs.primary : null,
                    ),
                    tooltip: l10n.compare_with_latest,
                    position: PopupMenuPosition.under,
                    constraints: const BoxConstraints(
                      minWidth: 230,
                      maxWidth: 320,
                    ),
                    onSelected: (value) async {
                      final notifier = ref.read(
                        homeCompareModeProvider.notifier,
                      );
                      if (value == 'full') {
                        notifier.state = const HomeCompareMode.full();
                      } else if (value == 'last') {
                        notifier.state = const HomeCompareMode.lastSnapshot();
                      } else if (value == 'pick') {
                        await _pickSnapshotToCompare(ctx, activeAccount.id);
                      }
                    },
                    itemBuilder: (ctx) {
                      Widget buildItem(
                        String text, {
                        required bool selected,
                        IconData? trailingIcon,
                      }) {
                        return Row(
                          children: [
                            Icon(
                              selected ? Icons.check_rounded : trailingIcon,
                              size: 18,
                              color: selected
                                  ? cs.primary
                                  : cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                text,
                                softWrap: true,
                                style: Theme.of(ctx).textTheme.bodyMedium
                                    ?.copyWith(
                                      fontWeight: selected
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                    ),
                              ),
                            ),
                          ],
                        );
                      }

                      return [
                        PopupMenuItem(
                          value: 'full',
                          child: buildItem(
                            l10n.compare_mode_full,
                            selected: !compareMode.isCompareMode,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'last',
                          child: buildItem(
                            l10n.compare_mode_last,
                            selected:
                                compareMode.isCompareMode &&
                                compareMode.targetRunId == null,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'pick',
                          child: buildItem(
                            l10n.compare_mode_pick,
                            selected:
                                compareMode.isCompareMode &&
                                compareMode.targetRunId != null,
                            trailingIcon: Icons.history_rounded,
                          ),
                        ),
                      ];
                    },
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.history_rounded),
                tooltip: l10n.all_db_history,
                onPressed: () {
                  final cache = ref.read(cacheProvider).valueOrNull;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CommitsPage(
                        lastRunId: cache?.lastRunId ?? '',
                        lastUpdateTime: cache?.lastUpdateTime,
                        activeAccountId: activeAccount.id,
                      ),
                    ),
                  );
                },
              ),
            ],
      ),
      body: authState.loadFailed
          ? const AccountLoadRetry()
          : !authState.isInitialized
          ? const Center(child: CircularProgressIndicator())
          : activeAccount != null
          ? Column(
              children: [
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildViewingBanner(context, activeAccount.id),
                      _buildCompareBanner(context, activeAccount.id),
                    ],
                  ),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: KeyedSubtree(
                      key: ValueKey(
                        '${activeAccount.id}_${ref.watch(homeCompareModeProvider).isCompareMode}_${ref.watch(homeCompareModeProvider).targetRunId ?? ''}',
                      ),
                      child: _buildAccountView(context),
                    ),
                  ),
                ),
              ],
            )
          : _buildNoAccountState(context, widget.onNavigateToAccounts),
      floatingActionButton:
          (activeAccount == null || ref.watch(analysisIsRunningProvider))
          ? null
          : FloatingActionButton(
              onPressed: _chooseSyncMode,
              tooltip: l10n.run,
              shape: const CircleBorder(),
              child: const Icon(Icons.sync_rounded),
            ),
    );
  }

  Widget _buildCompareBanner(BuildContext context, String ownerId) {
    final mode = ref.watch(homeCompareModeProvider);
    if (!mode.isCompareMode) return const SizedBox.shrink();
    final compare = ref.watch(homeCompareResultProvider).valueOrNull;
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final text = compare != null
        ? l10n.compare_mode_banner(compare.fromRunId, compare.toRunId)
        : l10n.compare_mode_last;
    return Material(
      color: cs.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Icon(Icons.compare_arrows_rounded, color: cs.onSecondaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: cs.onSecondaryContainer,
                  fontSize: 13,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: () => _pickSnapshotToCompare(context, ownerId),
              child: Text(l10n.compare_mode_pick),
            ),
            TextButton(
              onPressed: () => ref.read(homeCompareModeProvider.notifier).state =
                  const HomeCompareMode.full(),
              child: Text(l10n.switch_back_full),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickSnapshotToCompare(
    BuildContext context,
    String ownerId,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final logs = await ref.read(syncLogsProvider(ownerId).future);
    final candidates = logs.length > 1 ? logs.skip(1).toList() : const [];
    if (!context.mounted) return;
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.no_other_snapshots)));
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                l10n.pick_snapshot_title,
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: candidates.length,
                itemBuilder: (ctx, i) {
                  final log = candidates[i];
                  final timeStr = DateFormat(
                    'yyyy-MM-dd HH:mm',
                  ).format(log.timestamp.toLocal());
                  return ListTile(
                    leading: const Icon(Icons.history_rounded),
                    title: Text(log.runId),
                    subtitle: Text(timeStr),
                    onTap: () => Navigator.pop(ctx, log.runId),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      ref.read(homeCompareModeProvider.notifier).state =
          HomeCompareMode.snapshot(picked);
    }
  }

  /// 正在查看历史快照时的提示条（此时不允许同步）。
  Widget _buildViewingBanner(BuildContext context, String ownerId) {
    final viewing = ref.watch(viewingRunProvider(ownerId)).value;
    if (viewing == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.visibility_outlined, color: cs.onTertiaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                l10n.viewing_history_banner(viewing),
                style: TextStyle(color: cs.onTertiaryContainer),
              ),
            ),
            TextButton(
              onPressed: () => ref
                  .read(syncLogsProvider(ownerId).notifier)
                  .switchBack(),
              child: Text(l10n.switch_back_latest),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseSyncMode() async {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    if (ref.read(analysisServiceProvider).isProcessing) {
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const AnalysisPage()),
      );
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    final ownerId = ref.read(activeAccountProvider)?.id;
    if (ownerId != null &&
        await ref.read(viewingRunProvider(ownerId).future) != null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.viewing_history_sync_blocked)),
      );
      return;
    }
    if (!mounted) return;
    final selected = await showDialog<SyncFetchMode>(
      context: context,
      builder: (dialogContext) {
        var selectedMode = settings.effectiveSyncFetchMode;
        final usesCurlCffi = settings.usesBrowserFingerprint;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(l10n.sync_mode_title),
            content: RadioGroup<SyncFetchMode>(
              groupValue: selectedMode,
              onChanged: (value) {
                if (value != null) {
                  setDialogState(() => selectedMode = value);
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: SyncFetchMode.values.map((mode) {
                  final requiresCurlCffi = mode != SyncFetchMode.fast;
                  final enabled = !requiresCurlCffi || usesCurlCffi;
                  return RadioListTile<SyncFetchMode>(
                    value: mode,
                    enabled: enabled,
                    title: Text(_syncModeTitle(l10n, mode)),
                    subtitle: Text(
                      enabled
                          ? _syncModeDescription(l10n, mode)
                          : l10n.sync_mode_requires_curl_cffi,
                    ),
                  );
                }).toList(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, selectedMode),
                child: Text(l10n.run),
              ),
            ],
          ),
        );
      },
    );
    if (selected == null || !mounted) return;

    await ref.read(settingsProvider.notifier).updateSyncFetchMode(selected);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AnalysisPage(syncFetchMode: selected)),
    );
  }

  String _syncModeTitle(AppLocalizations l10n, SyncFetchMode mode) {
    return switch (mode) {
      SyncFetchMode.fast => l10n.sync_mode_fast,
      SyncFetchMode.expert => l10n.sync_mode_expert,
      SyncFetchMode.fastest => l10n.sync_mode_fastest,
    };
  }

  String _syncModeDescription(AppLocalizations l10n, SyncFetchMode mode) {
    return switch (mode) {
      SyncFetchMode.fast => l10n.sync_mode_fast_description,
      SyncFetchMode.expert => l10n.sync_mode_expert_description,
      SyncFetchMode.fastest => l10n.sync_mode_fastest_description,
    };
  }

  // Navigation logic
  Future<void> _navigateToUserList(
    BuildContext context,
    String categoryKey,
  ) async {
    final activeAccount = ref.read(activeAccountProvider);
    if (activeAccount == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            UserListPage(ownerId: activeAccount.id, categoryKey: categoryKey),
      ),
    );
  }
}
