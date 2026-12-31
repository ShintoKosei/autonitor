import 'dart:convert';
import 'dart:io';

import 'package:autonitor/core/data_processor.dart';
import 'package:autonitor/main.dart';
import 'package:autonitor/models/account.dart';
import 'package:autonitor/models/sync_schedule.dart';
import 'package:autonitor/repositories/account_repository.dart';
import 'package:autonitor/services/database.dart';
import 'package:autonitor/services/image_history_service.dart';
import 'package:autonitor/services/log_file_service.dart';
import 'package:autonitor/services/secure_storage_service.dart';
import 'package:autonitor/services/settings_service.dart';
import 'package:autonitor/services/twitter_api_service.dart';
import 'package:autonitor/services/twitter_api_v1_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ScheduledSyncService {
  ScheduledSyncService._();

  static const String _prefsKey = 'sync_schedule_v1';
  static const MethodChannel _channel = MethodChannel(
    'com.nl8526.autonitor/scheduled_sync',
  );
  static const MethodChannel _workerChannel = MethodChannel(
    'com.nl8526.autonitor/scheduled_sync_worker',
  );

  static Future<SyncSchedule> loadSchedule() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return const SyncSchedule();
    try {
      return SyncSchedule.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (_) {
      return const SyncSchedule();
    }
  }

  static SyncSchedule withNextRun(SyncSchedule schedule, DateTime now) {
    final nextRun = schedule.enabled ? schedule.computeNextRun(now) : null;
    return schedule.copyWith(
      enabled: schedule.enabled && nextRun != null,
      nextRunAt: nextRun,
    );
  }

  /// Saving an outcome must not move an already armed occurrence.
  static Future<bool> persistSchedule(SyncSchedule schedule) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(_prefsKey, jsonEncode(schedule.toJson()));
  }

  static Future<SyncSchedule> saveAndApplySchedule(
    SyncSchedule schedule,
  ) async {
    final effective = withNextRun(schedule, DateTime.now());
    final nextRun = effective.nextRunAt;

    if (Platform.isAndroid) {
      try {
        if (effective.enabled && nextRun != null) {
          await _channel.invokeMethod('scheduleNext', {
            'triggerAtMs': nextRun.millisecondsSinceEpoch,
          });
        } else {
          await _channel.invokeMethod('cancelSchedule');
        }
      } catch (_) {}
    }

    await persistSchedule(effective);
    return effective;
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>(
            'isIgnoringBatteryOptimizations',
          ) ??
          true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

  static Future<bool> canScheduleExactAlarms() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('canScheduleExactAlarms') ??
          true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> requestExactAlarmPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestExactAlarmPermission');
    } catch (_) {}
  }

  static Future<void> _showNotification(String title, String body) async {
    if (!Platform.isAndroid) return;
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      const androidInit = AndroidInitializationSettings(
        'ic_launcher_foreground',
      );
      await plugin.initialize(
        settings: const InitializationSettings(android: androidInit),
      );
      await plugin.show(
        id: 2,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'scheduled_sync_result',
            'Scheduled Sync',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
      );
    } catch (_) {}
  }

  static Future<void> runHeadlessScheduledSync() async {
    WidgetsFlutterBinding.ensureInitialized();
    await initializeDateFormatting();

    void log(String msg) {
      LogFileService.instance.add(
        '[scheduled-sync] ${DateTime.now().toIso8601String()} $msg',
      );
    }

    ProviderContainer? container;
    AppDatabase? db;
    try {
      final schedule = await loadSchedule();
      if (!schedule.enabled) {
        log('Schedule disabled; cancelling alarm.');
        if (Platform.isAndroid) {
          await _channel.invokeMethod('cancelSchedule');
        }
        return;
      }

      // Immediately re-arm next occurrence (or disable for one-shot customDate).
      final armed = await saveAndApplySchedule(
        schedule.mode == SyncScheduleMode.customDate
            ? schedule.copyWith(enabled: false, nextRunAt: null)
            : schedule,
      );

      final settings = await SettingsService().loadSettings();
      db = AppDatabase();
      container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );

      final secureStorage = SecureStorageService();
      final accounts = await db.select(db.loggedAccounts).get();
      if (accounts.isEmpty) {
        log('No logged-in accounts found; skipping.');
        await saveAndApplySchedule(
          armed.copyWith(
            lastRunAt: DateTime.now(),
            lastRunResult: 'skipped_no_account',
          ),
        );
        return;
      }

      final preferredId =
          schedule.accountId ?? await secureStorage.readActiveAccountId();
      final targetRow = accounts.firstWhere(
        (a) => a.id == preferredId,
        orElse: () => accounts.first,
      );
      final cookie = await secureStorage.getCookie(targetRow.id);
      if (cookie == null || cookie.isEmpty) {
        log('Cookie missing for ${targetRow.id}; skipping.');
        await saveAndApplySchedule(
          armed.copyWith(
            lastRunAt: DateTime.now(),
            lastRunResult: 'skipped_no_cookie',
          ),
        );
        return;
      }
      if (await db.viewingRunId(targetRow.id) != null) {
        log('Account ${targetRow.id} is viewing a historical snapshot; skipping.');
        await saveAndApplySchedule(
          armed.copyWith(
            lastRunAt: DateTime.now(),
            lastRunResult: 'skipped_viewing_snapshot',
          ),
        );
        return;
      }

      final ownerAccount = Account(
        id: targetRow.id,
        cookie: cookie,
        name: targetRow.name,
        screenName: targetRow.screenName,
        followersCount: targetRow.followersCount,
        followingCount: targetRow.followingCount,
      );

      final runnerProvider = Provider<Future<void> Function()>((ref) {
        return () async {
          final processor = DataProcessor(
            ref: ref,
            database: db!,
            apiServiceGql: ref.read(twitterApiServiceProvider),
            apiServiceV1: ref.read(twitterApiV1ServiceProvider),
            accountRepository: ref.read(accountRepositoryProvider),
            ownerAccount: ownerAccount,
            settings: settings,
            syncFetchMode: settings.effectiveSyncFetchMode,
            imageService: ref.read(imageHistoryServiceProvider),
            logCallback: log,
            checkPauseCallback: () async {},
            onProgress: (_) {},
            waitForRateLimit: (resetAt) async {
              final wait = resetAt.difference(DateTime.now());
              if (wait > Duration.zero && wait < const Duration(minutes: 16)) {
                await Future<void>.delayed(wait);
              }
            },
          );
          await processor.runFullProcess();
        };
      });

      log('Starting scheduled sync for @${ownerAccount.screenName ?? ownerAccount.id}');
      await container.read(runnerProvider)();
      log('Scheduled sync completed successfully.');

      await saveAndApplySchedule(
        armed.copyWith(
          lastRunAt: DateTime.now(),
          lastRunResult: 'success',
        ),
      );
      await _showNotification(
        'Autonitor',
        '@${ownerAccount.screenName ?? ownerAccount.id} 定时同步完成',
      );
    } catch (e, s) {
      log('Scheduled sync failed: $e\n$s');
      try {
        final current = await loadSchedule();
        await saveAndApplySchedule(
          current.copyWith(
            lastRunAt: DateTime.now(),
            lastRunResult: 'failed',
          ),
        );
      } catch (_) {}
      await _showNotification('Autonitor', '定时同步失败：$e');
    } finally {
      await LogFileService.instance.flush();
      container?.dispose();
      await db?.close();
      if (Platform.isAndroid) {
        try {
          await _workerChannel.invokeMethod('done');
        } catch (_) {}
      }
    }
  }
}

class SyncScheduleNotifier extends StateNotifier<AsyncValue<SyncSchedule>> {
  SyncScheduleNotifier() : super(const AsyncValue.loading()) {
    _load();
  }

  Future<void> _load() async {
    try {
      final schedule = await ScheduledSyncService.loadSchedule();
      state = AsyncValue.data(schedule);
    } catch (e, s) {
      state = AsyncValue.error(e, s);
    }
  }

  Future<SyncSchedule> save(SyncSchedule schedule) async {
    final saved = await ScheduledSyncService.saveAndApplySchedule(schedule);
    state = AsyncValue.data(saved);
    return saved;
  }
}

final syncScheduleProvider =
    StateNotifierProvider<SyncScheduleNotifier, AsyncValue<SyncSchedule>>(
      (ref) => SyncScheduleNotifier(),
    );
