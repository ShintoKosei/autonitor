import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show Locale, ThemeMode;
import 'package:path/path.dart' as p;

import '../core/sync_progress_meter.dart';
import '../main.dart' show databaseProvider;
import '../models/account.dart';
import '../models/app_settings.dart';
import '../models/cache_data.dart';
import '../models/graphql_operation.dart' show QueryIdSource;
import '../models/sync_progress.dart';
import '../models/sync_schedule.dart';
import '../models/twitter_user.dart';
import '../providers/analysis_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/commits_provider.dart';
import '../providers/graphql_queryid_provider.dart';
import '../providers/history_provider.dart'
    show profileHistoryPageSize, profileHistoryProvider, statChartProvider;
import '../providers/log_provider.dart';
import '../providers/x_client_transaction_provider.dart';
import '../providers/media_provider.dart';
import '../providers/report_providers.dart';
import '../providers/search_provider.dart';
import '../providers/settings_provider.dart';
import '../repositories/account_repository.dart';
import '../repositories/analysis_report_repository.dart';
import '../repositories/history_repository.dart';
import '../services/backup_restore_service.dart';
import '../services/database.dart';
import '../services/file_export_service.dart' show StagedFile;
import '../services/log_file_service.dart';
import '../services/log_service.dart';
import '../services/scheduled_sync_service.dart';
import '../services/secure_storage_service.dart';
import '../services/trusted_circle_service.dart';
import '../utils/login_cookies.dart' show requiredLoginCookies;
import 'core.g.dart';

part 'native_profiles.dart';
part 'native_runs.dart';
part 'native_accounts.dart';
part 'native_network.dart';
part 'native_backups.dart';
part 'native_logs.dart';
part 'native_schedule.dart';

// One provider graph for the lifetime of the headless engine. No FlutterView
// or widget tree is needed, and registration itself never starts a sync.
final _core = NativeCoreAdapter(ProviderContainer(), CoreEvents());

Future<void> startNativeCore() => _core.register();

AppLanguage _appLanguage(Locale? locale) {
  if (locale == null) return AppLanguage.system;
  // Some legacy settings put a complete tag in languageCode. An explicit
  // script takes precedence over the region when both are available.
  final parts = locale
      .toLanguageTag()
      .toLowerCase()
      .replaceAll('_', '-')
      .split('-');
  if (parts.first == 'en') return AppLanguage.english;
  if (parts.first != 'zh') return AppLanguage.system;
  if (parts.contains('hans')) return AppLanguage.simplifiedChinese;
  if (parts.contains('hant') || parts.any(const {'tw', 'hk', 'mo'}.contains)) {
    return AppLanguage.traditionalChinese;
  }
  return AppLanguage.simplifiedChinese;
}

final _reports = <String, int Function(CacheData)>{
  'profile_update': (c) => c.profileUpdatedCount,
  'new_followers_following': (c) => c.newFollowersCount,
  'be_followed_back': (c) => c.refollowedCount,
  'followed_back': (c) => c.followedBackCount,
  'normal_unfollowed': (c) => c.unfollowedCount,
  'self_unfollowed': (c) => c.selfUnfollowedCount,
  'mutual_unfollowed': (c) => c.mutualUnfollowedCount,
  'oneway_unfollowed': (c) => c.singleUnfollowedCount,
  'locked': (c) => c.lockedCount,
  'unlocked': (c) => c.unlockedCount,
  'temporarily_restricted': (c) => c.temporarilyRestrictedCount,
  'suspended': (c) => c.frozenCount,
  'deactivated': (c) => c.deactivatedCount,
  'recovered': (c) => c.recoveredCount,
  'other_reasons': (c) => c.otherReasonsCount,
};

class _Rejected implements Exception {
  const _Rejected(this.code);
  final String code;
}

// Pigeon otherwise serializes arbitrary exception strings, including server
// responses and request headers. Only errors created here cross the boundary.
Future<T> _safe<T>(
  FutureOr<T> Function() body, {
  String fallback = 'core_error',
}) async {
  try {
    return await body();
  } on _Rejected catch (e) {
    throw PlatformException(code: e.code);
  } catch (_) {
    throw PlatformException(code: fallback);
  }
}

class NativeCoreAdapter implements NativeCore {
  NativeCoreAdapter(
    this._providers,
    this._events, {
    this.timeout = const Duration(seconds: 10),
    this.loginTimeout = const Duration(seconds: 45),
  }) {
    _analysis = _providers.listen(analysisServiceProvider, (previous, next) {
      _updateSession(next, initial: previous == null);
    }, fireImmediately: true);
  }

  final ProviderContainer _providers;
  final CoreEvents _events;
  final Duration timeout;
  final Duration loginTimeout;
  late final ProviderSubscription<AnalysisState> _analysis;
  late NativeSession _session;
  int _generation = 0;
  int? _acknowledgedGeneration;
  Timer? _progress;
  _RunCache? _runCache;
  StagedFile? _stagedArchive;
  StagedFile? _stagedLogs;
  BackupCancellationToken? _backupCancellation;
  final _transferClock = Stopwatch()..start();
  String? _lastStage;
  bool _writing = false;
  bool _running = false;
  String? _sessionOwner;
  bool _scheduledSession = false;
  int _syncLogStart = 0;
  String? _syncViewer;
  _ScheduledRequest? _scheduledRequest;
  bool _disposed = false;

  Future<void> register() async {
    NativeCore.setUp(this);
    await _events.ready().timeout(timeout);
  }

  void dispose() {
    _disposed = true;
    _backupCancellation?.cancel();
    unawaited(_stagedArchive?.dispose());
    unawaited(_stagedLogs?.dispose());
    _progress?.cancel();
    _analysis.close();
  }

  Future<void> _wait<T>(
    ProviderListenable<T> provider,
    bool Function(T) ready,
  ) async {
    if (ready(_providers.read(provider))) return;
    final loaded = Completer<void>();
    final sub = _providers.listen(provider, (_, next) {
      if (ready(next) && !loaded.isCompleted) loaded.complete();
    });
    try {
      await loaded.future.timeout(timeout);
    } finally {
      sub.close();
    }
  }

  Future<void> _initialize() async {
    await Future.wait([
      _waitForAccounts(),
      _wait(settingsProvider, (settings) => !settings.isLoading),
    ], eagerError: true);
    if (_providers.read(settingsProvider).hasError) {
      throw const _Rejected('core_error');
    }
  }

  AppSettings get _settings => _providers.read(settingsProvider).requireValue;

  Account _owner(String id) {
    final account = _providers.read(activeAccountProvider);
    if (account == null || account.id != id) {
      throw const _Rejected('account_changed');
    }
    return account;
  }

  // Reserve before the first await. In particular, two rapid taps must not
  // both pass the history check or change accounts underneath an active run.
  Future<T> _write<T>(
    Future<T> Function() body, {
    String fallback = 'core_error',
    bool initialize = true,
  }) => _safe(() async {
    if (_writing || _running || _analysis.read().isProcessing) {
      throw const _Rejected('sync_busy');
    }
    _writing = true;
    try {
      if (initialize) await _initialize();
      return await body();
    } finally {
      _writing = false;
    }
  }, fallback: fallback);

  @override
  Future<CoreSnapshot> snapshot() {
    if (_providers.read(accountsProvider.notifier).needsRestoreReload) {
      return _write(() async {
        await _reloadArchiveAccounts();
        return _snapshot();
      }, fallback: 'restore_reload_failed');
    }
    return _safe(() => _initialize().then((_) => _snapshot()).timeout(timeout));
  }

  @override
  Future<List<NativeRun>> runs(String ownerId) => _safe(() async {
    await _initialize();
    return _runs(ownerId);
  });

  @override
  Future<NativeComparison> compareRuns(String ownerId, String? fromId) =>
      _safe(() async {
        await _initialize();
        return _compareRuns(ownerId, fromId);
      });

  @override
  Future<CoreSnapshot> changeRuns(
    String ownerId,
    RunOperation operation,
    List<String> runIds,
    String expectedLatest,
  ) => _write(() => _changeRuns(ownerId, operation, runIds, expectedLatest));

  @override
  Future<NativeRefresh> refreshAccounts() => _write(() => _refreshAccounts());

  @override
  Future<CoreSnapshot> removeAccount(String id) => _write(() async {
    final result = await _removeAccount(id);
    if (_runCache?.owner == id) _runCache = null;
    return result;
  });

  @override
  Future<CoreSnapshot> replaceCookie(String id, String cookie) =>
      _write(() => _replaceCookie(id, cookie));

  @override
  Future<String> accountCookie(String id) => _write(() => _accountCookie(id));

  @override
  Future<NativeNetwork> network() => _safe(() async {
    await _initialize();
    return _network();
  });

  @override
  Future<CoreSnapshot> saveNetwork(
    String mode,
    String remoteURL,
    String? apiKey,
  ) => _write(() => _saveNetwork(mode, remoteURL, apiKey));

  @override
  Future<NativeNetwork> saveQueries(
    bool custom,
    Map<String, String> queryIds,
  ) => _write(() => _saveQueries(custom, queryIds));

  @override
  Future<NativeNetwork> refreshQueries() => _write(_refreshQueries);

  @override
  Future<List<String>> generateIds(String method, String url, int count) =>
      _safe(() async {
        await _initialize();
        return _generateIds(method, url, count);
      });

  @override
  Future<NativeLogPage> logs(int since) => _safe(() => _logs(since));

  @override
  Future<NativeLogPage> syncLogs(String ownerId, int since) =>
      _safe(() => _syncLogs(ownerId, since));

  @override
  Future<void> clearLogs() => _safe(_clearLogs);

  @override
  Future<String> exportLogs() => _safe(_exportLogs);

  @override
  Future<void> releaseLogs() => _safe(_releaseLogs);

  @override
  Future<String> createArchive(ArchiveKind kind) =>
      _write(() => _createArchive(kind), fallback: 'backup_failed');

  @override
  Future<CoreSnapshot> restoreArchive(ArchiveKind kind, String path) =>
      _write(() => _restoreArchive(kind, path), fallback: 'restore_failed');

  @override
  Future<void> cancelArchive() => _safe(() {
    _backupCancellation?.cancel();
  });

  @override
  Future<void> releaseArchive() => _safe(_releaseArchive);

  void _transfer(String stage, int completed, int total) {
    if (_disposed) return;
    if (_lastStage == stage &&
        completed != total &&
        _transferClock.elapsedMilliseconds < 150) {
      return;
    }
    _transferClock.reset();
    _lastStage = stage;
    final progress = NativeTransfer(
      stage: stage,
      completed: completed,
      total: total,
    );
    unawaited(_events.transferChanged(progress).catchError((_) {}));
  }

  Future<CoreSnapshot> _snapshot() async {
    final owner = _providers.read(activeAccountProvider);
    final (directory, cache, viewing) = await (
      owner == null
          ? Future.value('')
          : _providers.read(appSupportDirProvider.future),
      owner == null
          ? Future<CacheData?>.value()
          : _providers.read(cacheProvider.future),
      owner == null
          ? Future<String?>.value()
          : _providers.read(viewingRunProvider(owner.id).future),
    ).wait.timeout(timeout);
    if (_providers.read(activeAccountProvider)?.id != owner?.id ||
        (cache != null && cache.accountId != owner?.id)) {
      throw const _Rejected('account_changed');
    }
    // Account profile counters refer to the live network. In a historical
    // view use precisely the membership predicate of the paginated lists.
    final totals = <String, int>{};
    if (viewing != null && owner != null) {
      final reports = _providers.read(analysisReportRepositoryProvider);
      for (final key in ['followers', 'following']) {
        totals[key] = await reports
            .getUserCountForCategory(owner.id, key)
            .timeout(timeout);
      }
      _owner(owner.id);
    }
    final settings = _settings;
    return CoreSnapshot(
      accounts: [
        for (final account in _providers.read(accountsProvider))
          _person(
            directory,
            TwitterUser(
              restId: account.id,
              name: account.name,
              screenName: account.screenName,
              avatarLocalPath: account.avatarLocalPath,
              bio: account.bio,
              isVerified: account.isVerified,
              isProtected: account.isProtected,
            ),
          ),
      ],
      loginCookieNames: requiredLoginCookies,
      activeId: owner?.id,
      preferences: NativePreferences(
        language: _appLanguage(settings.locale),
        accent: AppAccent.values.byName(settings.theme.name),
        appearance: Appearance.values.byName(settings.themeMode.name),
        saveAvatars: settings.saveAvatarHistory,
        saveBanners: settings.saveBannerHistory,
        quality: ImageQuality.values.byName(settings.avatarQuality.name),
        scope: MediaScope.values.byName(settings.mediaSaveScope.name),
        seedHandles: TrustedCircleService.normalizeHandles(
          settings.trustedCircleHandles,
        ),
        seedLimit: TrustedCircleService.maxSeedHandles,
      ),
      plan: SyncPlan.values.byName(settings.effectiveSyncFetchMode.name),
      availablePlans: settings.usesBrowserFingerprint
          ? SyncPlan.values
          : [SyncPlan.fast],
      lastUpdate: DateTime.tryParse(
        cache?.lastUpdateTime ?? '',
      )?.toUtc().toIso8601String(),
      viewingRun: viewing,
      counts: {
        'followers': cache?.followersCount ?? owner?.followersCount ?? 0,
        'following': cache?.followingCount ?? owner?.followingCount ?? 0,
        ...totals,
        for (final entry in _reports.entries)
          entry.key: cache == null ? 0 : entry.value(cache),
      },
      session: _visibleSession(owner?.id),
    );
  }

  @override
  Future<CoreSnapshot> selectAccount(String id) => _write(() => _select(id));

  @override
  Future<CoreSnapshot> returnToLatest(String ownerId) => _write(() async {
    _owner(ownerId);
    // Only a historical view has a backup to restore. Never call switchBack
    // for the current view, even if the user taps the button twice.
    final viewing = viewingRunProvider(ownerId);
    _providers.invalidate(viewing);
    final run = await _providers.read(viewing.future).timeout(timeout);
    _owner(ownerId);
    if (run != null) {
      await _providers.read(syncLogsProvider(ownerId).notifier).switchBack();
      _runCache = null;
      _providers.invalidate(cacheProvider);
    }
    return _snapshot();
  });

  Future<CoreSnapshot> _select(String id) async {
    final account = _providers
        .read(accountsProvider)
        .where((a) => a.id == id)
        .firstOrNull;
    if (account == null) throw const _Rejected('account_not_found');
    final previous = _providers.read(activeAccountProvider);
    final notifier = _providers.read(activeAccountStateProvider.notifier);
    try {
      await notifier.setActive(account);
      // SecureStorageService reports keychain write errors through its logger.
      // Verify the selection before reporting a successful switch to Swift.
      final saved = await _providers
          .read(secureStorageServiceProvider)
          .readActiveAccountId()
          .timeout(timeout);
      if (saved != id) throw StateError('Account selection was not saved');
      final snapshot = await _snapshot();
      if (snapshot.activeId != id) throw const _Rejected('account_changed');
      if (previous?.id != id) _runCache = null;
      return snapshot;
    } catch (_) {
      if (previous != null &&
          previous.id != id &&
          _providers.read(activeAccountProvider)?.id == id) {
        // setActive publishes immediately. Restore the UI's previous owner
        // even when a failed keychain write cannot be retried right now.
        await notifier.setActive(previous).catchError((_) {});
      }
      rethrow;
    }
  }

  @override
  Future<CoreSnapshot> addAccount(String cookie) => _write(() async {
    final header = cookie.trim();
    final id = _cookieOwner(header);
    if (id == null) throw const _Rejected('invalid_cookie');
    return withPrivateLogValues(_secrets(header), () async {
      await _providers
          .read(accountsProvider.notifier)
          .addAccount(header, profileTimeout: loginTimeout);
      return _select(id);
    });
  }, fallback: 'login_failed');

  Iterable<String> _secrets(String header) sync* {
    yield header;
    yield _settings.fastApiApiKey;
    for (final part in header.split(';')) {
      final i = part.indexOf('=');
      if (i > 0 && requiredLoginCookies.contains(part.substring(0, i).trim())) {
        yield part.substring(i + 1).trim();
      }
    }
  }

  @override
  Future<CoreSnapshot> savePreferences(NativePreferences preferences) =>
      _write(() async {
        final updated = _settings.copyWith(
          locale: switch (preferences.language) {
            AppLanguage.system => null,
            AppLanguage.english => const Locale('en'),
            AppLanguage.simplifiedChinese => const Locale('zh', 'CN'),
            AppLanguage.traditionalChinese => const Locale('zh', 'TW'),
          },
          theme: ThemeColor.values.byName(preferences.accent.name),
          themeMode: ThemeMode.values.byName(preferences.appearance.name),
          saveAvatarHistory: preferences.saveAvatars,
          saveBannerHistory: preferences.saveBanners,
          avatarQuality: AvatarQuality.values.byName(preferences.quality.name),
          mediaSaveScope: MediaSaveScope.values.byName(preferences.scope.name),
          trustedCircleHandles: TrustedCircleService.normalizeHandles(
            preferences.seedHandles,
          ),
        );
        await _providers
            .read(settingsProvider.notifier)
            .restoreSettings(updated)
            .timeout(timeout);
        return _snapshot();
      });

  @override
  Future<List<NativeLicense>> licenses() => _safe(() async {
    // Flutter loads the bundled notices lazily. Keep one copy of each text
    // on the wire, including notices shared by several packages.
    final notices = <String, Set<String>>{};
    await for (final entry in LicenseRegistry.licenses.timeout(timeout)) {
      final text = entry is LicenseEntryWithLineBreaks
          ? entry.text
          : entry.paragraphs
                .map((paragraph) {
                  if (paragraph.indent <= 0) return paragraph.text;
                  return '  ' * paragraph.indent + paragraph.text;
                })
                .join('\n\n');
      (notices[text] ??= <String>{}).addAll(entry.packages);
    }
    return [
      for (final notice in notices.entries)
        NativeLicense(packages: notice.value.toList(), text: notice.key),
    ];
  });

  @override
  Future<List<NativePerson>> recentPeople(String ownerId, List<String> ids) =>
      _safe(() async {
        if (ids.length > 12) throw const _Rejected('invalid_request');
        await _initialize();
        _owner(ownerId);
        final users = await _providers
            .read(searchRepositoryProvider)
            .recentPeople(ownerId, ids)
            .timeout(timeout);
        final directory = await _providers
            .read(appSupportDirProvider.future)
            .timeout(timeout);
        _owner(ownerId);
        return [for (final user in users) _person(directory, user)];
      });

  /// Clamp a saved position against the visible rows, not the profile counters.
  Future<UserPagedListState> _categoryPage(
    AnalysisReportRepository repository,
    UserListParam param,
    int requestedPage,
  ) async {
    final count = await repository.getUserCountForCategory(
      param.ownerId,
      param.categoryKey,
    );
    const size = UserPagedListState.defaultPageSize;
    final page = requestedPage.clamp(
      1,
      count == 0 ? 1 : 1 + (count - 1) ~/ size,
    );
    final users = count == 0
        ? const <TwitterUser>[]
        : await repository.getUsersForCategory(
            param.ownerId,
            param.categoryKey,
            limit: size,
            historicalProfiles: true,
            offset: (page - 1) * size,
          );
    return UserPagedListState(
      users: users,
      totalCount: count,
      currentPage: page,
    );
  }

  @override
  Future<PeoplePage> people(PeopleRequest request) => _safe(() async {
    final ownerId = request.ownerId;
    final category = request.category?.trim() ?? '';
    if (request.page < 1 ||
        (request.comparison == null &&
            category.isNotEmpty &&
            category != 'followers' &&
            category != 'following' &&
            !_reports.containsKey(category))) {
      throw const _Rejected('invalid_request');
    }
    await _initialize();
    _owner(ownerId);
    if (request.comparison != null) return _comparisonPage(request);
    final page = request.page;
    final UserPagedListState? categoryPage;
    final Iterable<TwitterUser> users;
    final bool hasMore;
    if (category.isNotEmpty) {
      categoryPage = await _categoryPage(
        _providers.read(analysisReportRepositoryProvider),
        UserListParam(ownerId: ownerId, categoryKey: category),
        page,
      ).timeout(timeout);
      users = categoryPage.users;
      hasMore = categoryPage.hasNext;
    } else {
      categoryPage = null;
      // Search uses one extra row instead of a count. Avoid wrapping an
      // untrusted page into a negative (and thus effectively zero) offset.
      if (page - 1 > 0x7fffffffffffffff ~/ searchResultsPageSize) {
        throw const _Rejected('invalid_request');
      }
      final filters = request.filters;
      final matches = await _providers
          .read(searchRepositoryProvider)
          .searchUsersInContext(
            ownerId,
            SearchParam(
              ownerId: ownerId,
              query: request.text.trim(),
              searchFields: filters == null || filters.fields.isEmpty
                  ? SearchParam.defaultFields
                  : filters.fields
                        .map((f) => SearchField.values.byName(f.name))
                        .toSet(),
              statuses:
                  filters?.statuses
                      .map((s) => AccountStatus.values.byName(s.name))
                      .toSet() ??
                  const {},
              isProtected: FilterState.values.byName(
                (filters?.protectedOnly ?? RelationFilter.all).name,
              ),
              isFollowing: FilterState.values.byName(request.following.name),
              isFollower: FilterState.values.byName(request.follower.name),
              isVerified: FilterState.values.byName(request.verified.name),
            ),
            limit: searchResultsPageSize + 1,
            offset: (page - 1) * searchResultsPageSize,
          )
          .timeout(timeout);
      users = matches.take(searchResultsPageSize);
      hasMore = matches.length > searchResultsPageSize;
    }
    final directory = await _providers
        .read(appSupportDirProvider.future)
        .timeout(timeout);
    final people = [
      for (final user in users) _person(directory, user, category: category),
    ];
    final snapshots = <int, NativeProfile>{};
    if (category == 'profile_update') {
      final media = _ProfileMedia(directory);
      for (final (index, user) in users.indexed) {
        if (user is! ProfileSnapshotUser) continue;
        final saved = _object(user.jsonSnapshot);
        final person = people[index];
        final timestamp = DateTime.tryParse(
          saved?['timestamp']?.toString() ?? '',
        )?.millisecondsSinceEpoch;
        person.change = media.change(saved?['diff'], timestamp);
        media.avatar(person, user.avatarUrl);
        if (timestamp != null) {
          snapshots[index] = media.profile(
            user,
            const [],
            timestampMs: timestamp,
            change: person.change,
          );
        }
      }
      await media.resolve(_providers).timeout(timeout);
    }
    _owner(ownerId);
    return PeoplePage(
      people: people,
      snapshots: snapshots.isEmpty ? null : snapshots,
      hasMore: hasMore,
      page: categoryPage?.currentPage ?? page,
      totalCount: categoryPage?.totalCount,
      pageCount: categoryPage?.totalCount == 0 ? 1 : categoryPage?.totalPages,
    );
  });

  @override
  Future<NativeProfile> profile(
    String ownerId,
    String userId,
    String? handle,
  ) => _profileQuery(
    ownerId,
    userId,
    () => _profile(ownerId, userId, handle),
    handle: handle,
  );

  @override
  Future<List<NativePerson>> profileChanges(String ownerId, String userId) =>
      _profileQuery(ownerId, userId, () => _changes(ownerId, userId));

  @override
  Future<NativeProfilePage> profileHistory(
    String ownerId,
    String userId,
    int page,
  ) => _profileQuery(ownerId, userId, () => _history(ownerId, userId, page));

  @override
  Future<List<NativeSample>> profileMetric(
    String ownerId,
    String userId,
    String field,
  ) => _profileQuery(ownerId, userId, () => _metric(ownerId, userId, field));

  @override
  Future<NativeSchedule> loadSchedule() =>
      _safe(() async => _nativeSchedule(await _loadSchedule()));

  @override
  Future<NativeSchedule> saveSchedule(NativeSchedule schedule) =>
      _write(() => _saveSchedule(schedule), initialize: false);

  @override
  Future<NativeSchedule> runScheduledSync(String requestId) =>
      _write(() => _runScheduledSync(requestId), initialize: false);

  @override
  Future<void> expireScheduledSync(String requestId) =>
      _safe(() => _expireScheduledSync(requestId));

  @override
  Future<void> startSync(String ownerId, SyncPlan plan) => _write(() async {
    final owner = _owner(ownerId);
    if (_cookieOwner(owner.cookie) != ownerId) {
      throw const _Rejected('login_required');
    }
    if (plan != SyncPlan.fast && !_settings.usesBrowserFingerprint) {
      throw const _Rejected('plan_unavailable');
    }
    final viewing = await _providers
        .read(viewingRunProvider(ownerId).future)
        .timeout(timeout);
    if (viewing != null) throw const _Rejected('history_active');
    final mode = SyncFetchMode.values.byName(plan.name);
    await _providers
        .read(settingsProvider.notifier)
        .updateSyncFetchMode(mode)
        .timeout(timeout);
    final current = _owner(ownerId);
    if (current.cookie != owner.cookie) {
      throw const _Rejected('account_changed');
    }
    unawaited(_run(current, mode));
  });

  Future<void> _run(
    Account owner,
    SyncFetchMode mode, {
    bool scheduled = false,
  }) async {
    _generation++;
    _runCache = null;
    _sessionOwner = owner.id;
    _scheduledSession = scheduled;
    _syncViewer = _providers.read(activeAccountProvider)?.id;
    _syncLogStart = _providers.read(analysisServiceProvider.notifier).logCursor;
    _running = true;
    try {
      await withPrivateLogValues(
        _secrets(owner.cookie),
        () => _providers
            .read(analysisServiceProvider.notifier)
            .runAnalysis(owner, mode, scheduled: scheduled),
      );
    } catch (_) {
      // An early plugin failure can precede AnalysisService's processing loop.
      if (!_disposed) {
        _updateSession(
          AnalysisState(
            status: AnalysisStatus.failed,
            progress: const SyncProgress(stage: SyncStage.failed),
          ),
        );
      }
    } finally {
      _running = false;
    }
  }

  @override
  Future<void> togglePause() => _safe(() {
    final status = _analysis.read().status;
    if (status != AnalysisStatus.running && status != AnalysisStatus.paused) {
      throw const _Rejected('invalid_state');
    }
    _providers.read(analysisServiceProvider.notifier).togglePause();
  });

  @override
  Future<void> stopSync() => _safe(() {
    if (!_analysis.read().isProcessing) throw const _Rejected('invalid_state');
    _providers.read(analysisServiceProvider.notifier).stopAnalysis();
  });

  NativeSession _visibleSession(String? viewer) {
    if (_session.generation != null &&
        _session.generation == _acknowledgedGeneration) {
      return NativeSession(
        status: SessionStatus.idle,
        stage: '',
        generation: _session.generation,
      );
    }
    if (_sessionOwner == null ||
        _sessionOwner == viewer ||
        (_session.scheduledOwnerId != null && _syncViewer == viewer)) {
      return _session;
    }
    return NativeSession(status: SessionStatus.idle, stage: '');
  }

  @override
  Future<void> acknowledgeSync(int generation) => _safe(() {
    if (generation != _generation ||
        generation != _session.generation ||
        generation == _acknowledgedGeneration ||
        _analysis.read().isProcessing ||
        !const {
          SessionStatus.completed,
          SessionStatus.failed,
          SessionStatus.stopped,
        }.contains(_session.status)) {
      return;
    }
    // Hide the result immediately. The scheduler still needs the actual
    // terminal state to persist its outcome, and workers may still be exiting.
    _acknowledgedGeneration = generation;
    _progress?.cancel();
    _progress = null;
    unawaited(_send(_visibleSession(_syncViewer)));
  });

  NativeSession _sessionFor(AnalysisState state) {
    if (state.status == AnalysisStatus.idle) {
      return NativeSession(status: SessionStatus.idle, stage: '');
    }
    final meter = _providers
        .read(analysisServiceProvider.notifier)
        .progressMeter;
    final progress = state.isProcessing ? meter.current : null;
    final success = state.status == AnalysisStatus.completed;
    final item = progress?.currentItemName;
    return NativeSession(
      status: SessionStatus.values.byName(state.status.name),
      stage: progress?.stage.name ?? state.status.name,
      step: progress?.step?.name,
      currentItemName: item == null ? null : _cleanLog(item),
      currentBatch: progress?.currentBatch,
      completed: progress?.completedItems,
      total: progress?.totalItems,
      resumeAt: state.isProcessing
          ? state.rateLimitResetAt?.millisecondsSinceEpoch
          : null,
      // The request can finish before the last log update is observed.
      scheduledOwnerId: _scheduledSession ? _sessionOwner : null,
      // DataProcessor emits completed before the refreshed accounts are
      // loaded. Only the service's final success commits the last stage.
      overall: success ? 1.0 : meter.fraction.clamp(0.0, 0.99),
      stages: SyncProgressMeter.stages,
      completedStages: success
          ? SyncProgressMeter.stages.length
          : meter.stageIndex,
      generation: _generation,
    );
  }

  void _updateSession(AnalysisState state, {bool initial = false}) {
    final next = _sessionFor(state);
    if (initial) {
      _session = next;
      return;
    }
    if (_session == next) return;
    final immediate =
        next.generation != _session.generation ||
        next.status != _session.status ||
        next.stage != _session.stage ||
        next.resumeAt != _session.resumeAt;
    _session = next;
    if (!state.isProcessing) {
      _runCache = null;
      _providers.invalidate(cacheProvider);
    }
    if (immediate) {
      _progress?.cancel();
      _progress = null;
      unawaited(_send(next));
    } else {
      _progress ??= Timer(const Duration(milliseconds: 200), () {
        _progress = null;
        unawaited(_send(_session));
      });
    }
  }

  Future<void> _send(NativeSession value) async {
    // Let the in-flight Pigeon command return before emitting its events.
    await Future<void>.delayed(Duration.zero);
    if (_disposed ||
        value.generation != _generation ||
        (value.generation == _acknowledgedGeneration &&
            value.status != SessionStatus.idle)) {
      return;
    }
    try {
      await _events.sessionChanged(value);
    } catch (_) {
      // A detached host can recover the latest state through snapshot().
    }
  }
}

RelationBadge _badge(String category, TwitterUser user) => switch ((
  category,
  user.isFollower,
  user.isFollowing,
)) {
  ('new_followers_following', true, true) => RelationBadge.newMutual,
  ('new_followers_following', false, true) => RelationBadge.youFollowed,
  ('' || 'new_followers_following', true, false) => RelationBadge.followsYou,
  ('' || 'followers' || 'following', true, true) => RelationBadge.mutual,
  ('', false, true) => RelationBadge.following,
  _ => RelationBadge.none,
};

NativePerson _person(
  String directory,
  TwitterUser user, {
  String category = '',
}) {
  final label = user.parodyCommentaryFanLabel?.trim() ?? '';
  return NativePerson(
    id: user.restId,
    name: user.name ?? user.screenName ?? user.restId,
    handle: user.screenName ?? user.restId,
    avatarPath: _localMediaPath(directory, user.avatarLocalPath),
    bio: user.bio,
    isFollower: user.isFollower,
    isFollowing: user.isFollowing,
    isVerified: user.isVerified,
    isProtected: user.isProtected,
    isAutomated: user.automatedScreenName?.trim().isNotEmpty == true,
    parodyLabel: label.isEmpty || label.toLowerCase() == 'none' ? null : label,
    badge: _badge(category, user),
  );
}

// Reject malformed headers before they reach repository diagnostics. Split
// only once so encoded or padded cookie values retain their contents.
String? _cookieOwner(String header) {
  if (header.contains(RegExp(r'[\x00-\x1f\x7f]'))) return null;
  final fields = <String, String>{};
  for (final part in header.split(';')) {
    final i = part.indexOf('=');
    if (part.trim().isEmpty) continue;
    if (i < 1 || part.substring(0, i).trim().isEmpty) return null;
    final key = part.substring(0, i).trim();
    if (!requiredLoginCookies.contains(key)) continue;
    if (fields.containsKey(key)) return null;
    fields[key] = part.substring(i + 1).trim();
  }
  if (!requiredLoginCookies.every((key) => fields[key]?.isNotEmpty == true)) {
    return null;
  }
  final id = AccountRepository.accountIdFromCookie(header);
  return id != null && RegExp(r'^[0-9]+$').hasMatch(id) ? id : null;
}
