import 'package:autonitor/l10n/app_localizations.dart';
import 'package:autonitor/providers/commits_provider.dart';
import 'package:autonitor/services/database.dart';
import 'package:autonitor/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
// import 'sync_logs_provider.dart';

class CommitsPage extends ConsumerStatefulWidget {
  final String lastRunId;
  final String? lastUpdateTime;
  final String activeAccountId;

  const CommitsPage({
    super.key,
    required this.lastRunId,
    required this.lastUpdateTime,
    required this.activeAccountId,
  });

  @override
  ConsumerState<CommitsPage> createState() => _CommitsPageState();
}

class _CommitsPageState extends ConsumerState<CommitsPage> {
  String get lastRunId => widget.lastRunId;
  String get activeAccountId => widget.activeAccountId;

  /// 多选模式下已勾选的 runId。
  final Set<String> _selected = {};
  bool _selectMode = false;

  String _formatTimestamp(DateTime dt) => DateFormat.yMd().add_Hms().format(dt);

  void _exitSelect() => setState(() {
    _selected.clear();
    _selectMode = false;
  });

  void _toggle(String runId) => setState(() {
    if (!_selected.remove(runId)) _selected.add(runId);
    if (_selected.isEmpty) _selectMode = false;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final logsAsync = ref.watch(syncLogsProvider(activeAccountId));
    final viewing = ref.watch(viewingRunProvider(activeAccountId)).value;
    final colorScheme = Theme.of(context).colorScheme;
    final logs = logsAsync.value ?? const <SyncLogsEntry>[];
    final selectable = logs
        .where((l) => l.runId != lastRunId && l.runId != viewing)
        .map((l) => l.runId)
        .toList();

    return Scaffold(
      appBar: AppBar(
        leading: _selectMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: _exitSelect,
              )
            : null,
        title: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: Text(
            _selectMode
                ? l10n.selected_count(_selected.length)
                : 'History Commits',
            key: ValueKey(_selectMode ? 'sel_${_selected.length}' : 'title'),
          ),
        ),
        actions: _selectMode
            ? [
                IconButton(
                  tooltip: l10n.select_all,
                  icon: const Icon(Icons.select_all_rounded),
                  onPressed: () => setState(() => _selected.addAll(selectable)),
                ),
              ]
            : const [],
      ),
      bottomNavigationBar: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: _selectMode
            ? _buildSelectionBar(context, viewing)
            : const SizedBox.shrink(),
      ),
      body: Column(
        children: [
          if (viewing != null) _buildViewingBanner(context, viewing),
          Expanded(
            child: logsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, stack) => Center(child: Text('Error: $err')),
              data: (logs) {
                if (logs.isEmpty) return _buildEmptyState(colorScheme);

                return ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  itemCount: logs.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 12),
                  itemBuilder: (context, index) => _buildLogCard(
                    context,
                    ref,
                    logs[index],
                    colorScheme,
                    viewing,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewingBanner(BuildContext context, String viewing) {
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
              onPressed: () async {
                await ref
                    .read(syncLogsProvider(activeAccountId).notifier)
                    .switchBack();
              },
              child: Text(l10n.switch_back_latest),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionBar(BuildContext context, String? viewing) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final single = _selected.length == 1 ? _selected.first : null;
    return SafeArea(
      child: Material(
        elevation: 8,
        color: cs.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (single != null) ...[
                // 勾选单条时提示：优先「切换」，不要默认回滚。
                Text(l10n.switch_history_hint, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  if (single != null) ...[
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.visibility_outlined),
                        label: Text(l10n.switch_to_this_history),
                        onPressed: () => _handleSwitch(context, single),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.settings_backup_restore_rounded),
                        style: OutlinedButton.styleFrom(foregroundColor: cs.error),
                        label: Text(l10n.rollback_to_here),
                        onPressed: () => _handleRollback(context, ref, single),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  IconButton.filledTonal(
                    tooltip: l10n.delete_selected,
                    icon: Icon(Icons.delete_outline, color: cs.error),
                    onPressed: () => _handleDelete(context),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleSwitch(BuildContext context, String runId) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.switch_to_this_history),
        content: Text(l10n.switch_history_hint),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.switch_to_this_history)),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await ref.read(syncLogsProvider(activeAccountId).notifier).switchTo(runId);
      if (mounted) _exitSelect();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  Future<void> _handleDelete(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final ids = _selected.toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.delete_selected),
        content: Text(l10n.delete_logs_confirm(ids.length)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await ref.read(syncLogsProvider(activeAccountId).notifier).deleteLogs(ids);
    if (mounted) _exitSelect();
  }

  Widget _buildLogCard(
    BuildContext context,
    WidgetRef ref,
    SyncLogsEntry log,
    ColorScheme colorScheme,
    String? viewing,
  ) {
    final isCurrent = log.runId == lastRunId;
    final isViewing = viewing != null && log.runId == viewing;
    final canSelect = !isCurrent && !isViewing;
    final selected = _selected.contains(log.runId);

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: isViewing
          ? colorScheme.tertiaryContainer
          : isCurrent
          ? colorScheme.secondaryContainer
          : selected
          ? colorScheme.primaryContainer
          : colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isCurrent
              ? colorScheme.secondary
              : colorScheme.outlineVariant.withValues(alpha: 0.5),
          width: isCurrent ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _selectMode && canSelect ? () => _toggle(log.runId) : null,
        onLongPress: canSelect
            ? () => setState(() {
                _selectMode = true;
                _selected.add(log.runId);
              })
            : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              if (_selectMode && canSelect)
                Checkbox(
                  value: selected,
                  onChanged: (_) => _toggle(log.runId),
                )
              else
                _buildStatusIcon(isCurrent, colorScheme, isViewing),
              const SizedBox(width: 16),
              _buildInfoColumn(context, log, isCurrent, colorScheme),
              // 最新数据不需要三个点（操作菜单）
              if (!isCurrent && !isViewing && !_selectMode)
                _buildPopupMenu(context, ref, log.runId, colorScheme)
              else
                const SizedBox(width: 48), // 占位保持布局平衡
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusIcon(bool isCurrent, ColorScheme colorScheme, bool isViewing) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isCurrent
            ? colorScheme.secondary
            : colorScheme.surfaceContainerHigh,
        shape: BoxShape.circle,
      ),
      child: Icon(
        isViewing
            ? Icons.visibility_outlined
            : isCurrent
            ? Icons.check_circle_rounded
            : Icons.history_rounded,
        color: isCurrent ? colorScheme.onSecondary : colorScheme.primary,
        size: 24,
      ),
    );
  }

  Widget _buildInfoColumn(
    BuildContext context,
    SyncLogsEntry log,
    bool isCurrent,
    ColorScheme colorScheme,
  ) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              Text(
                log.runId,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontFamily: 'monospace',
                  fontFamilyFallback: AppTheme.monospaceFallback,
                  fontWeight: FontWeight.bold,
                  color: isCurrent
                      ? colorScheme.onSecondaryContainer
                      : colorScheme.onSurface,
                ),
              ),
              InkWell(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: log.runId));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        AppLocalizations.of(context)!.copied_to_clipboard,
                      ),
                      duration: Duration(seconds: 2),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.content_copy_rounded,
                    size: 14,
                    color: colorScheme.outline,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                Icons.access_time_rounded,
                size: 14,
                color: colorScheme.outline,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  _formatTimestamp(log.timestamp),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPopupMenu(
    BuildContext context,
    WidgetRef ref,
    String runId,
    ColorScheme colorScheme,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert_rounded, color: colorScheme.onSurfaceVariant),
      onSelected: (value) => value == 'switch'
          ? _handleSwitch(context, runId)
          : _handleRollback(context, ref, runId),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'switch',
          child: ListTile(
            leading: const Icon(Icons.visibility_outlined),
            title: Text(l10n.switch_to_this_history),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
        PopupMenuItem(
          value: 'rollback',
          child: ListTile(
            leading: Icon(Icons.settings_backup_restore_rounded, color: colorScheme.error),
            title: Text(l10n.rollback_to_here),
            contentPadding: EdgeInsets.zero,
            dense: true,
          ),
        ),
      ],
    );
  }

  Future<void> _handleRollback(
    BuildContext context,
    WidgetRef ref,
    String runId,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(AppLocalizations.of(context)!.rollback_to_here),
        content: Text(AppLocalizations.of(context)!.rollback_confirm(runId)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppLocalizations.of(context)!.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(AppLocalizations.of(context)!.rollback_to_here),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      try {
        // 通过 Notifier 执行业务逻辑，UI 层不接触数据库接口
        await ref
            .read(syncLogsProvider(activeAccountId).notifier)
            .rollback(runId);
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.rollback_done)));
          _exitSelect();
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Error: $e')));
        }
      }
    }
  }

  Widget _buildEmptyState(ColorScheme colorScheme) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.history_toggle_off,
            size: 64,
            color: colorScheme.outlineVariant,
          ),
          const SizedBox(height: 16),
          Text(
            'No history records found',
            style: TextStyle(color: colorScheme.outline),
          ),
        ],
      ),
    );
  }
}
