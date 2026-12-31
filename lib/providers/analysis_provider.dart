import 'dart:io';
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/data_processor.dart';
import '../core/sync_progress_meter.dart';
import '../models/account.dart';
import '../services/database.dart';
import '../services/log_service.dart';
import '../services/twitter_api_service.dart';
import '../services/twitter_api_v1_service.dart';
import '../main.dart';
import 'auth_provider.dart';
import 'log_provider.dart';
import '../providers/settings_provider.dart';
import 'report_providers.dart';
import '../services/image_history_service.dart';
import '../services/ios_sync_session.dart';
import '../repositories/account_repository.dart';
import '../models/sync_progress.dart';
import '../models/app_settings.dart';
import 'package:autonitor/l10n/app_localizations.dart';

// --- 1. Define Status Enum ---
enum AnalysisStatus {
  idle,
  running,
  pausing,
  paused,
  stopping,
  completed,
  failed,
  stopped,
}

// --- 2. Define State ---
class AnalysisState {
  final AnalysisStatus status;
  final List<String> log;
  final SyncProgress? progress;
  final DateTime? rateLimitResetAt;

  AnalysisState({
    this.status = AnalysisStatus.idle,
    this.log = const [],
    this.progress,
    this.rateLimitResetAt,
  });

  // 辅助 getter：是否处于“活跃”处理状态（不包含完成或失败）
  // 用于判断是否需要阻止返回、显示停止按钮等
  bool get isProcessing =>
      status == AnalysisStatus.running ||
      status == AnalysisStatus.pausing ||
      status == AnalysisStatus.paused ||
      status == AnalysisStatus.stopping;

  AnalysisState copyWith({
    AnalysisStatus? status,
    List<String>? log,
    SyncProgress? progress,
    DateTime? rateLimitResetAt,
  }) {
    return AnalysisState(
      status: status ?? this.status,
      log: log ?? this.log,
      progress: progress ?? this.progress,
      rateLimitResetAt: rateLimitResetAt ?? this.rateLimitResetAt,
    );
  }
}

// --- 3. Define Service ---
class AnalysisService extends StateNotifier<AnalysisState>
    with WidgetsBindingObserver {
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final Ref _ref;

  late final AppDatabase _database;
  late final TwitterApiService _apiServiceGql;
  late final TwitterApiV1Service _apiServiceV1;

  /// 用户主动暂停。
  Completer<void>? _pauseLock;

  /// 用于立即中止等待中的限流倒计时。
  Completer<void>? _stopSignal;

  /// 每次启动或立即终止时自增，确保已终止任务的残留回调不会覆盖新状态。
  int _activeRunToken = 0;

  // A monotonically increasing cursor survives both log rotation and the
  // start of a new sync. Keep only one copy of the messages, in state.log.
  int _logCursor = 0;
  int get logCursor => _logCursor;

  List<String> _appendLog(String message) {
    _logCursor++;
    const limit = 500;
    final log = [...state.log, message];
    return log.length > limit ? log.sublist(log.length - limit) : log;
  }

  /// iOS 即将挂起应用时关闭，回到前台时打开。与 [_pauseLock] 相互独立：
  /// 回到前台不能解除用户自己按下的暂停。
  Completer<void>? _suspendGate;

  late final IosSyncSession _iosSession;
  bool _iosSessionActive = false;
  bool _inBackground = false;

  /// iOS 26+：系统允许应用在后台继续运行。
  bool _isContinued = false;
  SyncProgressMeter _progressMeter = SyncProgressMeter();
  SyncProgressMeter get progressMeter => _progressMeter;
  DateTime _lastProgressReport = DateTime.fromMillisecondsSinceEpoch(0);

  /// 正在等待的限流截止时间；多个并发请求可能同时在等。
  final List<DateTime> _rateLimitWaits = [];
  String _notificationTitle = '';
  String _rateLimitResetText = '';
  String _syncingText = '';
  String _suspendedText = '';
  String Function(String time)? _rateLimitedText;

  AnalysisService(this._ref) : super(AnalysisState()) {
    _iosSession = _ref.read(iosSyncSessionProvider);
    _iosSession.listen(_onContinuedChanged);
    if (Platform.isAndroid) {
      _initLocalNotifications();
    }
    _database = _ref.read(databaseProvider);
    _apiServiceGql = _ref.read(twitterApiServiceProvider);
    _apiServiceV1 = _ref.read(twitterApiV1ServiceProvider);
  }

  void _initLocalNotifications() {
    if (!Platform.isAndroid) return;
    const androidInit = AndroidInitializationSettings('ic_launcher_foreground');
    const initSettings = InitializationSettings(android: androidInit);
    _localNotifications.initialize(settings: initSettings);
  }

  Future<void> _showStatusNotification(String title, String body) async {
    // 在前台时页面本身已经显示结果。
    if (_iosSessionActive && _inBackground) {
      await _iosSession.showStatus(title, body);
    }
    if (!Platform.isAndroid) return;
    const androidDetails = AndroidNotificationDetails(
      'analysis_completion_channel',
      'Analysis Status',
      importance: Importance.high,
      priority: Priority.high,
    );
    await _localNotifications.show(
      id: 1,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(android: androidDetails),
    );
  }

  void _initForegroundTask() {
    if (!Platform.isAndroid) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'analysis_service',
        channelName: 'Analysis Service',
        channelDescription: 'Running background analysis...',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: true,
        eventAction: ForegroundTaskEventAction.once(),
      ),
    );
  }

  // --- 控制逻辑 ---

  void togglePause() {
    if (state.status == AnalysisStatus.running) {
      state = state.copyWith(status: AnalysisStatus.pausing);
      if (_iosSessionActive) unawaited(_iosSession.setKeepAwake(false));
    } else if (state.status == AnalysisStatus.paused) {
      state = state.copyWith(status: AnalysisStatus.running);
      if (_iosSessionActive) unawaited(_iosSession.setKeepAwake(true));
      if (_pauseLock != null && !_pauseLock!.isCompleted) {
        _pauseLock!.complete();
      }
      _pauseLock = null;
    }
  }

  void stopAnalysis() {
    if (!state.isProcessing) return;
    _activeRunToken++;
    if (_stopSignal != null && !_stopSignal!.isCompleted) {
      _stopSignal!.complete();
    }
    if (_pauseLock != null && !_pauseLock!.isCompleted) {
      _pauseLock!.complete();
    }
    _pauseLock = null;
    _openSuspendGate();
    state = AnalysisState(
      status: AnalysisStatus.stopped,
      log: _appendLog('Analysis stopped by user.'),
      progress: const SyncProgress(stage: SyncStage.stopped),
    );
    if (Platform.isAndroid) {
      unawaited(FlutterForegroundTask.stopService());
    }
    unawaited(_endIosSession());
  }

  Future<void> _workerCheckPoint() async {
    while (true) {
      // `stopped` 也要检查：多个 worker 同时等待时，第一个醒来的会把
      // `stopping` 改成 `stopped`，其余的同样必须退出。
      if (state.status == AnalysisStatus.stopping ||
          state.status == AnalysisStatus.stopped) {
        state = state.copyWith(status: AnalysisStatus.stopped);
        throw Exception("User stopped analysis");
      }

      if (state.status == AnalysisStatus.pausing) {
        _pauseLock = Completer<void>();
        state = state.copyWith(status: AnalysisStatus.paused);
      }

      final pauseLock = _pauseLock;
      if (state.status == AnalysisStatus.paused && pauseLock != null) {
        await pauseLock.future;
        continue; // 状态可能已变，重新检查
      }

      final suspendGate = _suspendGate;
      if (suspendGate != null) {
        await suspendGate.future;
        continue;
      }
      return;
    }
  }

  // --- iOS 生命周期 ---

  Future<void> _beginIosSession(
    AppLocalizations l10n,
    String screenName,
  ) async {
    if (!_iosSession.isSupported) return;
    _notificationTitle = l10n.sync_notification_title;
    _rateLimitResetText = l10n.sync_rate_limit_reset_notification_text;
    _syncingText = l10n.sync_notification_text(screenName);
    _suspendedText = l10n.sync_suspended_notification_text;
    _rateLimitedText = l10n.sync_rate_limited_until;
    _attachIosSession();
    await _iosSession.begin(title: _notificationTitle, subtitle: _syncingText);
    // 不等待授权弹窗：用户犹豫时同步照常进行。
    unawaited(_iosSession.requestNotificationPermission());
  }

  void _attachIosSession() {
    _iosSessionActive = true;
    _inBackground = false;
    _isContinued = false;
    WidgetsBinding.instance.addObserver(this);
  }

  Future<void> _endIosSession() async {
    if (!_iosSessionActive) return;
    // 在 await 之前读取：dispose 之后不能再访问 state。
    // 用户主动停止不算失败，否则系统界面会显示错误。
    final success = state.status != AnalysisStatus.failed;
    WidgetsBinding.instance.removeObserver(this);
    _iosSessionActive = false;
    _inBackground = false;
    _isContinued = false;
    _openSuspendGate();
    await _iosSession.cancelRateLimitReset();
    await _iosSession.end(success: success);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_iosSessionActive) return;
    switch (state) {
      case AppLifecycleState.paused:
        _inBackground = true;
      case AppLifecycleState.resumed:
        _inBackground = false;
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        return; // 控制中心、来电横幅等短暂状态，同步继续
    }
    _updateSuspension();
  }

  void _onContinuedChanged(bool isContinued) {
    if (!_iosSessionActive) return;
    _isContinued = isContinued;
    _updateSuspension();
    // 后台运行被系统（或用户在实时活动里）中止：同步没有失败，只是暂停了。
    if (!isContinued && _inBackground && _rateLimitWaits.isEmpty) {
      unawaited(_iosSession.showStatus(_notificationTitle, _suspendedText));
    }
  }

  /// 每秒最多上报一次；数值没有变化时也上报，成本可以忽略。
  void _reportProgress(String subtitle) {
    if (!_iosSessionActive) return;
    final now = DateTime.now();
    if (now.difference(_lastProgressReport) < const Duration(seconds: 1)) {
      return;
    }
    _lastProgressReport = now;
    unawaited(_iosSession.updateProgress(_progressMeter.fraction, subtitle));
  }

  /// 让闸门和限流提醒与当前的前后台状态保持一致。
  void _updateSuspension() {
    if (_iosSessionActive && _inBackground && !_isContinued) {
      _suspendGate ??= Completer<void>();
    } else {
      _openSuspendGate();
    }
    _updateRateLimitReminder();
  }

  void _openSuspendGate() {
    _suspendGate?.complete();
    _suspendGate = null;
  }

  // Parallel requests can reset at different times. The foreground timer
  // and the system reminder must agree on when all of them can continue.
  DateTime? get _latestReset => _rateLimitWaits.isEmpty
      ? null
      : _rateLimitWaits.reduce((a, b) => a.isAfter(b) ? a : b);

  /// 挂起后 Dart 计时器会冻结，所以由系统在限流解除时提醒用户回来。
  void _updateRateLimitReminder() {
    if (!_iosSessionActive) return;
    final reset = _latestReset;
    if (_suspendGate == null ||
        reset == null ||
        !reset.isAfter(DateTime.now())) {
      unawaited(_iosSession.cancelRateLimitReset());
      return;
    }
    // 取最晚的一个：那时所有请求都可以继续。
    unawaited(
      _iosSession.scheduleRateLimitReset(
        reset,
        _notificationTitle,
        _rateLimitResetText,
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_endIosSession());
    super.dispose();
  }

  @visibleForTesting
  void debugStartRun() {
    _progressMeter = SyncProgressMeter();
    state = AnalysisState(status: AnalysisStatus.running);
    _attachIosSession();
  }

  @visibleForTesting
  Future<void> debugFinishRun() => _endIosSession();

  @visibleForTesting
  Future<void> debugCheckPoint() => _workerCheckPoint();

  @visibleForTesting
  Future<void> debugWaitForRateLimit(DateTime resetAt) =>
      _waitForRateLimit(resetAt);

  Future<void> _waitForRateLimit(DateTime resetAt) async {
    final run = _activeRunToken;
    _rateLimitWaits.add(resetAt);
    // 应用已在后台时，进行中的请求仍可能返回 429。
    if (_suspendGate != null) _updateRateLimitReminder();
    try {
      await _countDownRateLimit(resetAt);
    } finally {
      if (run == _activeRunToken && mounted) {
        _rateLimitWaits.remove(resetAt);
        if (_rateLimitWaits.isEmpty) _progressMeter.finishWait();
        _publishRateLimit();
      }
    }
  }

  void _publishRateLimit() {
    state = AnalysisState(
      status: state.status,
      log: state.log,
      progress: state.progress,
      rateLimitResetAt: _latestReset,
    );
  }

  Future<void> _countDownRateLimit(DateTime resetAt) async {
    _publishRateLimit();
    final startedAt = DateTime.now();
    while (true) {
      await _workerCheckPoint();
      final remaining = resetAt.difference(DateTime.now());
      if (remaining <= Duration.zero) break;
      final total = resetAt.difference(startedAt).inMilliseconds;
      _progressMeter.updateWait(1 - remaining.inMilliseconds / total);
      final local = (_latestReset ?? resetAt).toLocal();
      final resetTime =
          '${local.hour.toString().padLeft(2, '0')}:'
          '${local.minute.toString().padLeft(2, '0')}';
      _reportProgress(_rateLimitedText?.call(resetTime) ?? '');
      final delay = remaining > const Duration(seconds: 1)
          ? const Duration(seconds: 1)
          : remaining;
      final stopFuture = _stopSignal?.future;
      if (stopFuture != null) {
        await Future.any<void>([Future<void>.delayed(delay), stopFuture]);
      } else {
        await Future<void>.delayed(delay);
      }
      await _workerCheckPoint();
      // Trigger a UI refresh for the visible countdown without changing the
      // active operation or resuming the blocked request early.
      _publishRateLimit();
    }
  }

  // 重置状态（UI返回时调用）
  void resetState() {
    if (!state.isProcessing) {
      state = AnalysisState();
    }
  }

  AppLocalizations _headlessLocalizations() {
    // The native iOS host runs this service without a Flutter view.
    final preferred = _ref.read(settingsProvider).valueOrNull?.locale;
    return lookupAppLocalizations(
      basicLocaleListResolution(
        preferred == null
            ? WidgetsBinding.instance.platformDispatcher.locales
            : [preferred],
        AppLocalizations.supportedLocales,
      ),
    );
  }

  Future<void> runAnalysis(
    Account accountToProcess,
    SyncFetchMode syncFetchMode, {
    bool scheduled = false,
  }) async {
    if (state.isProcessing) return;
    // Scheduled runs have no Live Activity and still need a fresh meter.
    _progressMeter = SyncProgressMeter();
    final context = navigatorKey.currentContext;
    final l10n = context == null
        ? _headlessLocalizations()
        : AppLocalizations.of(context)!;
    final int runToken = ++_activeRunToken;
    _stopSignal = Completer<void>();

    if (Platform.isAndroid) {
      if (await FlutterForegroundTask.checkNotificationPermission() !=
          NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      final bool isIgnoringBattery =
          await FlutterForegroundTask.isIgnoringBatteryOptimizations;
      if (!isIgnoringBattery) {
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
      _initForegroundTask();
      await FlutterForegroundTask.startService(
        notificationTitle: l10n.sync_notification_title,
        notificationText: l10n.sync_notification_text(
          accountToProcess.screenName ?? 'Unknown',
        ),
        notificationIcon: const NotificationIcon(
          metaDataName: 'com.nl8526.autonitor.NOTIFICATION_ICON',
        ),
      );
    }

    // --- Init ---
    _pauseLock = null;
    _rateLimitWaits.clear();
    state = AnalysisState(
      status: AnalysisStatus.running,
      progress: const SyncProgress(stage: SyncStage.preparing),
    );
    void logCallback(String message) {
      if (runToken != _activeRunToken) return;
      message = redactPrivateLog(message);
      // Keep diagnostics available without allowing a long-running sync to
      // repeatedly copy an unbounded list and stall the visual progress UI.
      state = state.copyWith(log: _appendLog(message));
      // 同步过程日志不是 logger 输出的，单独并入统一日志流，
      // 这样"查看日志"和"导出日志"都能拿到完整的同步记录。
      globalLogHistoryNotifier.addLog('[sync] $message');
    }

    void progressCallback(SyncProgress progress) {
      if (runToken != _activeRunToken) return;
      _progressMeter.update(progress);
      state = state.copyWith(progress: progress);
      _reportProgress(_syncingText);
    }

    try {
      // A scheduled run already has an execution window managed by iOS.
      // Live Activities and permission prompts belong to manual sync only.
      if (!scheduled) {
        await _beginIosSession(l10n, accountToProcess.screenName ?? 'Unknown');
      }
      if (runToken != _activeRunToken) return;
      logCallback('Initializing DataProcessor...');
      final settings = _ref.read(settingsProvider).asData!.value;
      final imageService = _ref.read(imageHistoryServiceProvider);
      final accountRepository = _ref.read(accountRepositoryProvider);

      final dataProcessor = DataProcessor(
        ref: _ref,
        database: _database,
        apiServiceGql: _apiServiceGql,
        apiServiceV1: _apiServiceV1,
        ownerAccount: accountToProcess,
        logCallback: logCallback,
        settings: settings,
        syncFetchMode: syncFetchMode,
        imageService: imageService,
        accountRepository: accountRepository,
        checkPauseCallback: _workerCheckPoint,
        onProgress: progressCallback,
        waitForRateLimit: _waitForRateLimit,
      );

      await dataProcessor.runFullProcess();
      if (runToken != _activeRunToken) return;
      await _ref.read(accountsProvider.notifier).loadAccounts();
      if (runToken != _activeRunToken) return;
      _ref.invalidate(cacheProvider);

      logCallback('Process finished successfully.');

      // [Change] 成功完成，状态设为 completed
      state = state.copyWith(
        status: AnalysisStatus.completed,
        progress: const SyncProgress(stage: SyncStage.completed),
      );

      await _showStatusNotification(
        l10n.sync_notification_title,
        l10n.sync_completed_notification_text(
          accountToProcess.screenName ?? 'Unknown',
        ),
      );
    } catch (e, s) {
      if (runToken != _activeRunToken) return;
      if (e.toString().contains("User stopped analysis")) {
        logCallback('Analysis stopped by user.');
        state = state.copyWith(
          status: AnalysisStatus.stopped,
          progress: const SyncProgress(stage: SyncStage.stopped),
        );
      } else {
        logCallback(
          '!!! PROCESS FAILED for account ${accountToProcess.id}: $e',
        );
        logger.e("Analysis process failed", error: e, stackTrace: s);

        // [Change] 失败，状态设为 failed
        state = state.copyWith(
          status: AnalysisStatus.failed,
          progress: const SyncProgress(stage: SyncStage.failed),
        );

        await _showStatusNotification(
          l10n.sync_notification_title,
          l10n.sync_failed_notification_text(
            accountToProcess.screenName ?? 'Unknown',
          ),
        );
      }
    } finally {
      // Cleanup locks
      if (_pauseLock != null && !_pauseLock!.isCompleted) {
        _pauseLock!.complete();
      }

      if (runToken == _activeRunToken) {
        if (state.status == AnalysisStatus.stopping) {
          state = state.copyWith(
            status: AnalysisStatus.stopped,
            progress: const SyncProgress(stage: SyncStage.stopped),
          );
        }

        if (Platform.isAndroid) {
          await FlutterForegroundTask.stopService();
        }
        await _endIosSession();
      }
    }
  }
}

final analysisServiceProvider =
    StateNotifierProvider<AnalysisService, AnalysisState>((ref) {
      return AnalysisService(ref);
    });

final analysisIsRunningProvider = Provider<bool>((ref) {
  return ref.watch(analysisServiceProvider).isProcessing;
});

final analysisLogProvider = Provider<List<String>>((ref) {
  return ref.watch(analysisServiceProvider).log;
});
