import 'dart:io';

import 'package:autonitor/l10n/app_localizations.dart';
import 'package:autonitor/models/sync_schedule.dart';
import 'package:autonitor/providers/auth_provider.dart';
import 'package:autonitor/services/scheduled_sync_service.dart';
import 'package:autonitor/ui/components/dual_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

class ScheduledSyncPage extends ConsumerStatefulWidget {
  const ScheduledSyncPage({super.key});

  @override
  ConsumerState<ScheduledSyncPage> createState() => _ScheduledSyncPageState();
}

class _ScheduledSyncPageState extends ConsumerState<ScheduledSyncPage>
    with WidgetsBindingObserver {
  SyncSchedule? _draft;
  bool _ignoringBattery = true;
  bool _canExactAlarm = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissions();
    }
  }

  Future<void> _refreshPermissions() async {
    final battery = await ScheduledSyncService.isIgnoringBatteryOptimizations();
    final exact = await ScheduledSyncService.canScheduleExactAlarms();
    if (!mounted) return;
    setState(() {
      _ignoringBattery = battery;
      _canExactAlarm = exact;
    });
  }

  Future<void> _promptBatteryOptimizationDialog(AppLocalizations l10n) async {
    final goDisable = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.battery_opt_dialog_title),
        content: Text(
          '${l10n.battery_opt_dialog_body}\n\n${l10n.oem_autostart_hint}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.battery_opt_later),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.battery_opt_disable_action),
          ),
        ],
      ),
    );
    if (goDisable == true) {
      await ScheduledSyncService.requestIgnoreBatteryOptimizations();
    }
  }

  Future<void> _pickTime(SyncSchedule draft) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: draft.hour, minute: draft.minute),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (draft.mode == SyncScheduleMode.customDate &&
          draft.customDateTime != null) {
        final d = draft.customDateTime!;
        _draft = draft.copyWith(
          hour: picked.hour,
          minute: picked.minute,
          customDateTime: DateTime(
            d.year,
            d.month,
            d.day,
            picked.hour,
            picked.minute,
          ),
        );
      } else {
        _draft = draft.copyWith(hour: picked.hour, minute: picked.minute);
      }
    });
  }

  Future<void> _pickCustomDate(SyncSchedule draft) async {
    final now = DateTime.now();
    final initial =
        draft.customDateTime != null && draft.customDateTime!.isAfter(now)
        ? draft.customDateTime!
        : now.add(const Duration(days: 1));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _draft = draft.copyWith(
        customDateTime: DateTime(
          picked.year,
          picked.month,
          picked.day,
          draft.hour,
          draft.minute,
        ),
      );
    });
  }

  Future<void> _save(AppLocalizations l10n) async {
    final draft = _draft;
    if (draft == null || _saving) return;

    if (draft.enabled && draft.mode == SyncScheduleMode.customDate) {
      final target = draft.customDateTime;
      if (target == null || !target.isAfter(DateTime.now())) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.schedule_custom_date_past)),
        );
        return;
      }
    }

    if (draft.enabled && Platform.isAndroid && !_ignoringBattery) {
      await _promptBatteryOptimizationDialog(l10n);
      await _refreshPermissions();
    }

    setState(() => _saving = true);
    try {
      final saved = await ref.read(syncScheduleProvider.notifier).save(draft);
      if (!mounted) return;
      setState(() => _draft = saved);
      final fmt = DateFormat('yyyy-MM-dd HH:mm');
      final msg = saved.enabled && saved.nextRunAt != null
          ? l10n.schedule_saved_next(fmt.format(saved.nextRunAt!))
          : l10n.schedule_disabled_saved;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _formatTime(int h, int m) =>
      '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheduleAsync = ref.watch(syncScheduleProvider);
    final accounts = ref.watch(accountsProvider);
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return DualScaffold(
      title: l10n.scheduled_sync,
      body: scheduleAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (loaded) {
          final draft = _draft ??= loaded;
          final fmt = DateFormat('yyyy-MM-dd HH:mm');
          final weekdayLabels = [
            l10n.weekday_mon,
            l10n.weekday_tue,
            l10n.weekday_wed,
            l10n.weekday_thu,
            l10n.weekday_fri,
            l10n.weekday_sat,
            l10n.weekday_sun,
          ];

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    SwitchListTile(
                      secondary: Icon(
                        Icons.schedule_rounded,
                        color: draft.enabled ? cs.primary : cs.onSurfaceVariant,
                      ),
                      title: Text(
                        l10n.schedule_enable,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        loaded.enabled && loaded.nextRunAt != null
                            ? l10n.schedule_next_run(
                                fmt.format(loaded.nextRunAt!),
                              )
                            : l10n.schedule_off,
                      ),
                      value: draft.enabled,
                      onChanged: (value) async {
                        setState(() => _draft = draft.copyWith(enabled: value));
                        if (value && Platform.isAndroid && !_ignoringBattery) {
                          await _promptBatteryOptimizationDialog(l10n);
                        }
                      },
                    ),
                    if (Platform.isAndroid) ...[
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 16,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                l10n.oem_autostart_hint,
                                style: textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (loaded.lastRunAt != null) ...[
                      const Divider(height: 1),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.history_rounded, size: 18),
                        title: Text(
                          l10n.schedule_last_run(
                            fmt.format(loaded.lastRunAt!),
                            loaded.lastRunResult ?? '-',
                          ),
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (Platform.isAndroid) ...[
                const SizedBox(height: 12),
                Card(
                  margin: EdgeInsets.zero,
                  color: _ignoringBattery
                      ? null
                      : cs.errorContainer.withValues(alpha: 0.55),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _ignoringBattery
                                  ? Icons.check_circle_outline_rounded
                                  : Icons.battery_alert_rounded,
                              color: _ignoringBattery
                                  ? Colors.green
                                  : cs.onErrorContainer,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _ignoringBattery
                                    ? l10n.battery_opt_ignored
                                    : l10n.battery_opt_warning_title,
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: _ignoringBattery
                                      ? cs.onSurface
                                      : cs.onErrorContainer,
                                ),
                              ),
                            ),
                            if (!_ignoringBattery)
                              FilledButton.tonal(
                                onPressed: () async {
                                  await ScheduledSyncService
                                      .requestIgnoreBatteryOptimizations();
                                },
                                child: Text(l10n.battery_opt_disable_action),
                              ),
                          ],
                        ),
                        if (!_ignoringBattery) ...[
                          const SizedBox(height: 6),
                          Text(
                            l10n.battery_opt_dialog_body,
                            style: textTheme.bodySmall?.copyWith(
                              color: cs.onErrorContainer,
                            ),
                          ),
                        ],
                        if (!_canExactAlarm) ...[
                          const Divider(height: 18),
                          Row(
                            children: [
                              const Icon(Icons.alarm_off_rounded, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  l10n.exact_alarm_hint,
                                  style: textTheme.bodySmall,
                                ),
                              ),
                              TextButton(
                                onPressed: () async {
                                  await ScheduledSyncService
                                      .requestExactAlarmPermission();
                                },
                                child: Text(l10n.exact_alarm_grant),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  l10n.schedule_mode_title,
                  style: textTheme.titleSmall?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final entry in <(SyncScheduleMode, String)>[
                            (SyncScheduleMode.interval, l10n.schedule_interval),
                            (SyncScheduleMode.daily, l10n.schedule_daily),
                            (SyncScheduleMode.weekly, l10n.schedule_weekly),
                            (SyncScheduleMode.monthly, l10n.schedule_monthly),
                            (
                              SyncScheduleMode.customDate,
                              l10n.schedule_custom_date,
                            ),
                          ])
                            ChoiceChip(
                              label: Text(entry.$2),
                              selected: draft.mode == entry.$1,
                              onSelected: (_) => setState(
                                () => _draft = draft.copyWith(mode: entry.$1),
                              ),
                            ),
                        ],
                      ),
                      const Divider(height: 24),
                      if (draft.mode == SyncScheduleMode.interval) ...[
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                initialValue: draft.intervalHours.clamp(0, 72),
                                decoration: InputDecoration(
                                  labelText: l10n.schedule_hours,
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  for (int h = 0; h <= 72; h++)
                                    DropdownMenuItem(
                                      value: h,
                                      child: Text('$h'),
                                    ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(
                                      () => _draft = draft.copyWith(
                                        intervalHours: v,
                                      ),
                                    );
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                initialValue:
                                    (draft.intervalMinutes ~/ 5 * 5).clamp(
                                      0,
                                      55,
                                    ),
                                decoration: InputDecoration(
                                  labelText: l10n.schedule_minutes,
                                  border: const OutlineInputBorder(),
                                  isDense: true,
                                ),
                                items: [
                                  for (int m = 0; m <= 55; m += 5)
                                    DropdownMenuItem(
                                      value: m,
                                      child: Text('$m'),
                                    ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(
                                      () => _draft = draft.copyWith(
                                        intervalMinutes: v,
                                      ),
                                    );
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          l10n.schedule_min_interval_hint,
                          style: textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (draft.mode == SyncScheduleMode.weekly) ...[
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (int d = 1; d <= 7; d++)
                              FilterChip(
                                label: Text(weekdayLabels[d - 1]),
                                selected: draft.weekdays.contains(d),
                                onSelected: (sel) {
                                  final next = Set<int>.from(draft.weekdays);
                                  if (sel) {
                                    next.add(d);
                                  } else if (next.length > 1) {
                                    next.remove(d);
                                  }
                                  setState(
                                    () =>
                                        _draft = draft.copyWith(weekdays: next),
                                  );
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (draft.mode == SyncScheduleMode.monthly) ...[
                        DropdownButtonFormField<int>(
                          initialValue: draft.dayOfMonth.clamp(1, 31),
                          decoration: InputDecoration(
                            labelText: l10n.schedule_day_of_month,
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: [
                            for (int d = 1; d <= 31; d++)
                              DropdownMenuItem(value: d, child: Text('$d')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(
                                () => _draft = draft.copyWith(dayOfMonth: v),
                              );
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (draft.mode == SyncScheduleMode.customDate) ...[
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.calendar_today_rounded),
                          title: Text(l10n.schedule_pick_date),
                          trailing: Text(
                            draft.customDateTime != null
                                ? DateFormat(
                                    'yyyy-MM-dd',
                                  ).format(draft.customDateTime!)
                                : l10n.schedule_not_set,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          onTap: () => _pickCustomDate(draft),
                        ),
                        const Divider(height: 1),
                      ],
                      if (draft.mode != SyncScheduleMode.interval)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.access_time_rounded),
                          title: Text(l10n.schedule_pick_time),
                          trailing: Text(
                            _formatTime(draft.hour, draft.minute),
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          onTap: () => _pickTime(draft),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: DropdownButtonFormField<String?>(
                    initialValue:
                        accounts.any((a) => a.id == draft.accountId)
                        ? draft.accountId
                        : null,
                    decoration: InputDecoration(
                      labelText: l10n.schedule_target_account,
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(l10n.schedule_follow_active_account),
                      ),
                      for (final a in accounts)
                        DropdownMenuItem<String?>(
                          value: a.id,
                          child: Text(
                            '${a.name ?? a.id} (@${a.screenName ?? a.id})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) =>
                        setState(() => _draft = draft.copyWith(accountId: v)),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _saving ? null : () => _save(l10n),
                icon: const Icon(Icons.save_rounded),
                label: Text(l10n.save),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
