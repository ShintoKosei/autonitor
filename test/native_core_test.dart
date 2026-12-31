import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart' show ZipDecoder;

import 'package:autonitor/core/database_updater.dart';
import 'package:autonitor/core/media_processor.dart';
import 'package:autonitor/core/network_data_fetcher.dart';
import 'package:autonitor/core/relationship_analyzer.dart';
import 'package:autonitor/core/sync_progress_meter.dart';
import 'package:autonitor/l10n/app_localizations.dart';
import 'package:autonitor/main.dart';
import 'package:autonitor/services/x_client_transaction_service.dart';
import 'package:autonitor/services/graphql_path_service.dart';
import 'package:autonitor/providers/x_client_transaction_provider.dart';
import 'package:autonitor/providers/graphql_queryid_provider.dart';
import 'package:autonitor/models/graphql_operation.dart';
import 'package:autonitor/models/account.dart';
import 'package:autonitor/models/app_settings.dart';
import 'package:autonitor/models/sync_progress.dart';
import 'package:autonitor/models/sync_schedule.dart';
import 'package:autonitor/models/twitter_user.dart';
import 'package:autonitor/native/core.g.dart';
import 'package:autonitor/native/native_core.dart';
import 'package:autonitor/providers/analysis_provider.dart';
import 'package:autonitor/providers/auth_provider.dart' show accountsProvider;
import 'package:autonitor/providers/commits_provider.dart';
import 'package:autonitor/providers/history_provider.dart'
    show profileHistoryPageSize;
import 'package:autonitor/providers/history_worker_provider.dart';
import 'package:autonitor/providers/log_provider.dart';
import 'package:autonitor/providers/media_provider.dart';
import 'package:autonitor/providers/runid_provider.dart';
import 'package:autonitor/providers/search_provider.dart';
import 'package:autonitor/providers/settings_provider.dart';
import 'package:autonitor/repositories/account_repository.dart';
import 'package:autonitor/repositories/analysis_report_repository.dart';
import 'package:autonitor/repositories/search_repository.dart';
import 'package:autonitor/services/database.dart';
import 'package:autonitor/services/image_history_service.dart' show MediaType;
import 'package:autonitor/services/ios_sync_session.dart';
import 'package:autonitor/services/log_service.dart';
import 'package:autonitor/services/scheduled_sync_service.dart';
import 'package:autonitor/services/secure_storage_service.dart';
import 'package:autonitor/services/settings_service.dart';
import 'package:autonitor/services/trusted_circle_service.dart';
import 'package:autonitor/services/twitter_api_service.dart';
import 'package:autonitor/services/twitter_api_v1_service.dart';
import 'package:autonitor/utils/json_parse_worker.dart';
import 'package:autonitor/utils/login_cookies.dart' show requiredLoginCookies;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart'
    show
        LicenseEntry,
        LicenseEntryWithLineBreaks,
        LicenseParagraph,
        LicenseRegistry;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'native_profile_cases.dart';
part 'native_run_cases.dart';
part 'native_search_cases.dart';
part 'native_network_cases.dart';
part 'native_backup_cases.dart';
part 'native_account_cases.dart';
part 'native_schedule_cases.dart';

String _cookie(String owner) =>
    'auth_token=fake-session-$owner; ct0=fake-csrf-$owner; twid=u%3D$owner';

class _Accounts extends Fake implements AccountRepository {
  final accounts = [
    Account(
      id: '101',
      screenName: 'alpha',
      name: 'Alpha',
      cookie: _cookie('101'),
      avatarLocalPath: 'avatars/101.png',
      isVerified: true,
      isProtected: true,
      followersCount: 7,
      followingCount: 4,
    ),
    Account(id: '202', cookie: '', avatarLocalPath: '../outside.png'),
  ];
  int reads = 0;
  int logins = 0;
  Completer<void>? loadGate;
  bool failLogin = false;

  @override
  Future<List<Account>> getAllAccounts() async {
    reads++;
    await loadGate?.future;
    return [...accounts];
  }

  @override
  Future<Account> addAccount(String cookie, {Duration? profileTimeout}) async {
    logins++;
    if (failLogin) {
      logger.e('HTTP 403 profile lookup: $cookie, fake-csrf-303');
      throw PlatformException(code: 'unsafe', message: cookie, details: cookie);
    }
    final added = Account(id: '303', cookie: cookie, screenName: 'gamma');
    accounts.add(added);
    return added;
  }
}

class _Storage extends Fake implements SecureStorageService {
  String? selected = '101';
  final cookies = <String, String>{};

  @override
  Future<Map<String, String>> getAllCookies() async => {...cookies};

  @override
  Future<void> saveCookie(String id, String cookie) async {
    if (!ignoreWrites) cookies[id] = cookie;
  }

  @override
  Future<String?> getCookie(String id) async => cookies[id];

  @override
  Future<void> deleteCookie(String id) async {
    if (!ignoreWrites) cookies.remove(id);
  }

  @override
  Future<void> deleteActiveAccountId() async {
    if (!ignoreWrites) selected = null;
  }

  bool ignoreWrites = false;

  @override
  Future<String?> readActiveAccountId() async => selected;

  @override
  Future<void> saveActiveAccountId(String id) async {
    if (!ignoreWrites) selected = id;
  }
}

class _ParagraphLicense extends LicenseEntry {
  const _ParagraphLicense();

  @override
  Iterable<String> get packages sync* {
    yield 'alpha';
    yield 'gamma';
  }

  @override
  Iterable<LicenseParagraph> get paragraphs sync* {
    yield const LicenseParagraph('Heading', LicenseParagraph.centeredIndent);
    yield const LicenseParagraph('First clause', 1);
    yield const LicenseParagraph('Second clause', 0);
  }
}

class _Settings extends Fake implements SettingsService {
  AppSettings value = AppSettings();

  @override
  Future<AppSettings> loadSettings() async => value;

  @override
  Future<void> saveSettings(AppSettings settings) async => value = settings;
}

class _Events extends Fake implements CoreEvents {
  int starts = 0;
  final sessions = <NativeSession>[];
  final transfers = <NativeTransfer>[];
  final schedules = <NativeSchedule>[];
  Future<void> Function(NativeSchedule)? onClaim;

  @override
  Future<void> scheduleChanged(NativeSchedule schedule) async {
    schedules.add(schedule);
    await onClaim?.call(schedule);
  }

  @override
  Future<void> transferChanged(NativeTransfer progress) async =>
      transfers.add(progress);

  @override
  Future<void> ready() async => starts++;

  Completer<void>? _nextSession;
  Future<void> get nextSession => (_nextSession ??= Completer<void>()).future
      .timeout(const Duration(seconds: 3));

  @override
  Future<void> sessionChanged(NativeSession session) async {
    sessions.add(session);
    _nextSession?.complete();
    _nextSession = null;
  }
}

class _Reports extends Fake implements AnalysisReportRepository {
  final counts = <(String, String)>[];
  final requests = <(String, String, int, int)>[];
  Completer<void>? gate;

  @override
  Future<int> getUserCountForCategory(
    String ownerId,
    String categoryKey,
  ) async {
    counts.add((ownerId, categoryKey));
    return 81;
  }

  @override
  Future<List<TwitterUser>> getUsersForCategory(
    String ownerId,
    String categoryKey, {
    required int limit,
    required int offset,
    bool historicalProfiles = false,
  }) async {
    requests.add((ownerId, categoryKey, limit, offset));
    await gate?.future;
    return [
      const TwitterUser(
        restId: 'u',
        screenName: 'handle',
        avatarLocalPath: 'https://example.invalid/avatar',
      ),
    ];
  }
}

class _Sync extends StateNotifier<AnalysisState> implements AnalysisService {
  _Sync() : super(AnalysisState());
  final starts = <(String, SyncFetchMode)>[];
  final scheduledStarts = <bool>[];

  @override
  SyncProgressMeter progressMeter = SyncProgressMeter();

  @override
  int logCursor = 0;

  void appendLog(String message) {
    logCursor++;
    state = state.copyWith(log: [...state.log, message]);
  }

  var done = Completer<void>();

  @override
  Future<void> runAnalysis(
    Account account,
    SyncFetchMode mode, {
    bool scheduled = false,
  }) async {
    if (done.isCompleted) done = Completer<void>();
    progressMeter = SyncProgressMeter();
    scheduledStarts.add(scheduled);
    starts.add((account.id, mode));
    emit(AnalysisStatus.running, SyncStage.preparing);
    await done.future;
  }

  void emit(
    AnalysisStatus status,
    SyncStage stage, {
    int? count,
    DateTime? reset,
    SyncStep? step,
    String? item,
    int? batch,
  }) {
    final progress = SyncProgress(
      stage: stage,
      completedItems: count,
      totalItems: 100,
      step: step,
      currentItemName: item,
      currentBatch: batch,
    );
    progressMeter.update(progress);
    state = AnalysisState(
      status: status,
      progress: progress,
      rateLimitResetAt: reset,
    );
  }

  @override
  void togglePause() => state = state.copyWith(
    status: state.status == AnalysisStatus.running
        ? AnalysisStatus.paused
        : AnalysisStatus.running,
  );

  @override
  void stopAnalysis() {
    emit(AnalysisStatus.stopped, SyncStage.stopped);
    done.complete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Api extends Fake implements TwitterApiService {
  final response = Completer<Map<String, dynamic>>();
  bool called = false;

  @override
  Future<Map<String, dynamic>> getUserByRestId(
    String userId,
    String cookie,
    String queryId, {
    String? transactionId,
    List<String>? extraFeatureSwitches,
    List<String>? extraFieldToggles,
    String apiRequestMode = 'dio',
    String? cffiUrl,
    String? cffiApiKey,
  }) {
    called = true;
    return response.future;
  }
}

class _ApiV1 extends Fake implements TwitterApiV1Service {}

class _IosSession extends Fake implements IosSyncSession {
  final started = Completer<String>();
  final gate = Completer<void>();
  int permissionRequests = 0;

  @override
  bool get isSupported => true;
  @override
  void listen(void Function(bool) onContinuedChanged) {}
  @override
  Future<void> begin({required String title, required String subtitle}) {
    started.complete(title);
    return gate.future;
  }

  @override
  Future<void> requestNotificationPermission() async => permissionRequests++;
  @override
  Future<void> cancelRateLimitReset() async {}
  @override
  Future<void> end({required bool success}) async {}
}

class _Fixture {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final storage = _Storage();
  final accounts = _Accounts();
  final settings = _Settings();
  final events = _Events();
  final reports = _Reports();
  final sync = _Sync();
  late final ProviderContainer providers;
  late final NativeCoreAdapter core;

  _Fixture({
    Duration timeout = const Duration(seconds: 3),
    bool storedReports = false,
    String supportPath = '/app/Support',
    List<Override> extraOverrides = const [],
    SearchRepository? search,
    _IosSession? ios,
    _Api? loginApi,
    Future<String?> Function(String owner)? lookupHistory,
  }) {
    providers = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        if (search != null) searchRepositoryProvider.overrideWithValue(search),
        secureStorageServiceProvider.overrideWithValue(storage),
        if (loginApi == null)
          accountRepositoryProvider.overrideWithValue(accounts),
        settingsServiceProvider.overrideWithValue(settings),
        appSupportDirProvider.overrideWith((_) async => supportPath),
        analysisReportRepositoryProvider.overrideWithValue(
          storedReports
              ? AnalysisReportRepository(db, JsonParseWorker.instance)
              : reports,
        ),
        if (lookupHistory != null)
          viewingRunProvider.overrideWith((_, owner) => lookupHistory(owner)),
        twitterApiServiceProvider.overrideWithValue(loginApi ?? _Api()),
        twitterApiV1ServiceProvider.overrideWithValue(_ApiV1()),
        if (ios == null)
          analysisServiceProvider.overrideWith((_) => sync)
        else
          iosSyncSessionProvider.overrideWithValue(ios),
        ...extraOverrides,
      ],
    );
    core = NativeCoreAdapter(
      providers,
      events,
      timeout: timeout,
      loginTimeout: timeout,
    );
    addTearDown(db.close);
    addTearDown(providers.dispose);
    addTearDown(core.dispose);
  }

  Future<void> logRun(int run) async {
    await db
        .into(db.syncLogs)
        .insert(
          SyncLogsCompanion.insert(
            ownerId: const Value('101'),
            runId: 'R$run',
            status: 1,
            timestamp: DateTime.utc(2025, 1, run),
          ),
        );
  }
}

PeopleRequest _request({
  String? category,
  int page = 1,
  String text = '',
  String owner = '101',
}) => PeopleRequest(
  ownerId: owner,
  category: category,
  text: text,
  follower: RelationFilter.yes,
  following: RelationFilter.no,
  verified: RelationFilter.yes,
  page: page,
);

Matcher _failure(String code) => throwsA(
  isA<PlatformException>()
      .having((error) => error.code, 'code', code)
      .having((error) => error.message, 'message', isNull)
      .having((error) => error.details, 'details', isNull),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDownAll(() => JsonParseWorker.instance.dispose());
  group('native profile queries', _profileCases);
  group('native run queries', _runCases);
  group('native search', _searchCases);
  group('native network', _networkCases);
  group('native schedule', _scheduleCases);
  group('native logs', () {
    test('sync logs are scoped to the run, incremental and redacted', () async {
      final f = _Fixture();
      await f.core.snapshot();
      await expectLater(f.core.syncLogs('101', 0), _failure('account_changed'));
      f.sync.appendLog('previous run');
      await f.core.startSync('101', SyncPlan.fast);
      globalLogHistoryNotifier.addLog('unrelated diagnostic');
      f.sync.appendLog('stage 1');
      final page = await f.core.syncLogs('101', 0);
      expect(page.lines, ['stage 1']);
      await expectLater(f.core.syncLogs('202', 0), _failure('account_changed'));
      f.sync.appendLog('HTTP 503 Cookie: old-secret');
      final delta = await f.core.syncLogs('101', page.next);
      expect(delta.lines.single, contains('HTTP 503'));
      expect(delta.lines.single, isNot(contains('old-secret')));
      expect((await f.core.syncLogs('101', delta.next)).lines, isEmpty);
      await f.core.stopSync();
    });

    test(
      'incremental reads, private headers, staged export and clear',
      () async {
        final f = _Fixture();
        await f.core.snapshot();
        await pumpEventQueue();
        await f.core.clearLogs();
        final initial = await f.core.logs(0);
        expect(initial.lines, isEmpty);
        globalLogHistoryNotifier.addLog(
          'HTTP 503 auth_token=former-token; ct0=former-ct0',
        );
        globalLogHistoryNotifier.addLog('Cookie: session=old');
        globalLogHistoryNotifier.addLog('test fake-session-101');
        globalLogHistoryNotifier.addLog('X-API-Key: old-key');
        await pumpEventQueue();
        final page = await f.core.logs(initial.next);
        expect(page.lines, hasLength(4));
        expect(page.lines.first, contains('HTTP 503'));
        expect((await f.core.logs(page.next)).lines, isEmpty);
        final file = File(await f.core.exportLogs());
        addTearDown(f.core.releaseLogs);
        for (final s in [page.lines.join('\n'), await file.readAsString()]) {
          for (final private in [
            'former-token',
            'former-ct0',
            'session=old',
            'fake-session-101',
            'old-key',
          ]) {
            expect(s, isNot(contains(private)));
          }
        }
        await f.core.releaseLogs();
        expect(await file.exists(), isFalse);
        globalLogHistoryNotifier.addLog('queued');
        await f.core.clearLogs();
        await pumpEventQueue();
        final cleared = await f.core.logs(page.next);
        expect(cleared.lines, isEmpty);
        expect(cleared.first, greaterThan(page.next));
        await expectLater(f.core.exportLogs(), _failure('empty_logs'));
      },
    );
  });
  group('native backup', _backupCases);

  test('a failed command cannot invalidate the current comparison', () async {
    final f = await _runFixture();
    await _runUser(f, 'new', 'R3', follower: true, followerSort: 0);
    final comparison = await f.core.compareRuns('101', 'R2');
    await expectLater(
      f.core.selectAccount('unknown'),
      _failure('account_not_found'),
    );
    await expectLater(
      f.core.startSync('101', SyncPlan.expert),
      _failure('plan_unavailable'),
    );
    final page = await _runPage(f, comparison, 'gained_followers');
    expect(page.people.single.id, 'new');
  });

  test(
    'snapshot totals use the same membership as the historical lists',
    () async {
      final f = await _runFixture();
      await _runUser(
        f,
        'stable',
        'R1',
        follower: true,
        followerSort: 0,
        fields: {'rest_id': 'stable'},
      );
      await _runUser(f, 'new', 'R3', following: true, followingSort: 0);
      final viewing = await f.core.changeRuns('101', RunOperation.view, [
        'R2',
      ], 'R3');
      expect(viewing.counts['followers'], 1);
      expect(viewing.counts['following'], 0);
      for (final key in ['followers', 'following']) {
        final page = await f.core.people(_request(category: key));
        expect(page.totalCount, viewing.counts[key]);
      }
    },
  );
  group('native account management', _accountCases);

  test(
    'registers before ready and returns an empty snapshot without a view',
    () async {
      final f = _Fixture();
      f.accounts.accounts.clear();
      addTearDown(() => NativeCore.setUp(null));
      await f.core.register();
      expect(f.events.starts, 1);
      expect(f.accounts.reads, 0);
      final reply = await TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .handlePlatformMessage(
            'dev.flutter.pigeon.autonitor.NativeCore.snapshot',
            null,
            null,
          );
      final result =
          (NativeCore.pigeonChannelCodec.decodeMessage(reply) as List).single
              as CoreSnapshot;
      expect(result.accounts, isEmpty);
      expect(result.loginCookieNames, requiredLoginCookies);
      expect(result.activeId, isNull);
      expect(result.session.status, SessionStatus.idle);
      expect(result.counts.values, everyElement(0));
      expect(f.sync.starts, isEmpty);
      expect(f.accounts.logins, 0);
      expect(f.events.sessions, isEmpty);
    },
  );

  test(
    'projects account, UTC date and every original home category from the database',
    () async {
      final f = _Fixture();
      final db = f.db;
      await db
          .into(db.loggedAccounts)
          .insert(
            LoggedAccountsCompanion.insert(
              id: '101',
              followersCount: const Value(80),
              followingCount: const Value(51),
            ),
          );
      await f.logRun(1);
      const keys = [
        'profile_update',
        'new_followers_following',
        'be_followed_back',
        'followed_back',
        'normal_unfollowed',
        'self_unfollowed',
        'mutual_unfollowed',
        'oneway_unfollowed',
        'locked',
        'unlocked',
        'temporarily_restricted',
        'suspended',
        'deactivated',
        'recovered',
        'other_reasons',
      ];
      await db.batch((batch) {
        for (final (i, key) in [
          ...keys,
          'unknown_error',
          'unknown_gql_response',
        ].indexed) {
          for (var j = 0; j <= (i < keys.length ? i : 0); j++) {
            batch.insert(
              db.changeReports,
              ChangeReportsCompanion.insert(
                ownerId: '101',
                userId: '$i-$j',
                changeType: key,
                timestamp: DateTime.utc(2025),
              ),
            );
          }
        }
      });
      final snap = await f.core.snapshot();
      expect(snap.activeId, '101');
      expect(snap.accounts.first.handle, 'alpha');
      expect(snap.accounts.first.isVerified, isTrue);
      expect(snap.accounts.first.isProtected, isTrue);
      expect(snap.accounts.first.badge, RelationBadge.none);
      expect(snap.accounts.first.avatarPath, '/app/Support/avatars/101.png');
      expect(snap.accounts.last.avatarPath, isNull);
      expect(snap.toString(), isNot(contains('fake-session')));
      expect(snap.lastUpdate, DateTime.utc(2025).toIso8601String());
      expect(snap.counts, {
        'followers': 80,
        'following': 51,
        for (final (i, key) in keys.indexed)
          key: i + 1 + (key == 'other_reasons' ? 2 : 0),
      });
      expect(snap.availablePlans, [SyncPlan.fast]);
      expect(f.sync.starts, isEmpty);
    },
  );

  test(
    'an empty search retains each independent filter and paginates within one owner',
    () async {
      final f = _Fixture();
      final db = f.db;
      await db.batch((batch) {
        for (var i = 0; i < 25; i++) {
          final id = 'user${i + 100}';
          final person = TwitterUser(
            restId: id,
            screenName: id,
            name: 'Name $i',
            isFollower: i != 21,
            isFollowing: i == 22,
            isVerified: i != 23,
          );
          batch.insert(
            db.followUsers,
            FollowUsersCompanion.insert(
              ownerId: i == 24 ? '202' : '101',
              userId: id,
              screenName: Value(id),
              avatarLocalPath: Value('media/$id.png'),
              isFollower: Value(person.isFollower),
              isFollowing: Value(person.isFollowing),
              latestRawJson: Value(jsonEncode(person.toJson())),
            ),
          );
        }
      });
      final page = await f.core.people(_request(text: '  '));
      expect(page.people, hasLength(20));
      expect(page.page, 1);
      expect(page.totalCount, isNull);
      expect(page.pageCount, isNull);
      expect(page.hasMore, isTrue);
      expect(page.people.first.avatarPath, '/app/Support/media/user100.png');
      expect(page.people.every((u) => u.isFollower && !u.isFollowing), isTrue);
      final last = await f.core.people(_request(page: 2));
      expect(last.page, 2);
      expect(last.people.single.id, 'user120');
      expect(last.hasMore, isFalse);
      expect(
        (await f.core.people(_request(text: 'User111'))).people.single.id,
        'user111',
      );
      expect(f.reports.requests, isEmpty);
      expect(f.reports.counts, isEmpty);
      await expectLater(
        f.core.people(_request(page: 0)),
        _failure('invalid_request'),
      );
      await expectLater(
        f.core.people(_request(page: 0x7fffffffffffffff)),
        _failure('invalid_request'),
      );
      await expectLater(
        f.core.people(_request(category: 'unknown')),
        _failure('invalid_request'),
      );
    },
  );

  test(
    'five stable SQL pages use local counts, clamp the last page and isolate owners',
    () async {
      final f = _Fixture(storedReports: true);
      final db = f.db;
      String id(int i) => 'u${100 + i}';
      FollowUsersCompanion row(
        int i, {
        String owner = '101',
        bool visible = true,
      }) {
        final user = TwitterUser(
          restId: id(i),
          screenName: id(i),
          name: 'Owner $owner',
          // Legacy JSON has the opposite relationship to the query columns.
          isFollower: false,
          isFollowing: i % 4 != 0,
          isVerified: true,
          isProtected: i == 0,
          automatedScreenName: i == 0 ? 'private-bot-owner' : ' ',
          parodyCommentaryFanLabel: i == 0 ? 'Parody' : 'None',
          bio: 'Visible profile',
          birthdateYear: 'hidden-birthdate',
        );
        return FollowUsersCompanion.insert(
          ownerId: owner,
          userId: id(i),
          isFollower: const Value(true),
          isFollowing: Value(i % 4 == 0),
          followerSort: Value(visible ? i % 3 : null),
          followingSort: Value(visible && i % 4 == 0 ? 0 : null),
          latestRawJson: Value(
            jsonEncode({...user.toJson(), 'cookie': _cookie(owner)}),
          ),
        );
      }

      await db.batch((batch) {
        for (final owner in ['101', '202']) {
          batch.insert(
            db.loggedAccounts,
            LoggedAccountsCompanion.insert(id: owner),
          );
        }
        for (var i = 82; i >= 0; i--) {
          batch.insert(db.followUsers, row(i));
        }
        batch.insert(db.followUsers, row(88, visible: false));
        batch.insert(db.followUsers, row(0, owner: '202'));
      });
      final expected = [
        for (var rank = 0; rank < 3; rank++)
          for (var i = rank; i < 83; i += 3) id(i),
      ];
      Future<PeoplePage> followers(int page) =>
          f.core.people(_request(category: 'followers', page: page));
      for (final page in [5, 1, 4, 3, 2, 1, 7, 0x7fffffffffffffff]) {
        final result = await followers(page);
        final actual = page.clamp(1, 5);
        expect(
          (result.page, result.pageCount, result.totalCount),
          (actual, 5, 83),
        );
        expect(result.hasMore, actual < 5);
        expect(
          result.people.map((u) => u.id),
          expected.skip((actual - 1) * 20).take(20),
        );
        expect(
          result.people.every((u) => u.isFollower && u.name == 'Owner 101'),
          isTrue,
        );
        for (final user in result.people) {
          expect(
            user.badge,
            user.isFollowing ? RelationBadge.mutual : RelationBadge.none,
          );
        }
      }
      final first = await followers(1);
      final mutual = first.people.first;
      expect(mutual.isFollowing, isTrue);
      expect(mutual.isVerified, isTrue);
      expect(mutual.isProtected, isTrue);
      expect(mutual.isAutomated, isTrue);
      expect(mutual.parodyLabel, 'Parody');
      expect(mutual.bio, 'Visible profile');
      expect(first.people[1].isAutomated, isFalse);
      expect(first.people[1].parodyLabel, isNull);
      final encoded = NativeCore.pigeonChannelCodec.encodeMessage(first)!;
      final wire = utf8.decode(
        encoded.buffer.asUint8List(
          encoded.offsetInBytes,
          encoded.lengthInBytes,
        ),
        allowMalformed: true,
      );
      for (final secret in [
        'fake-session',
        'fake-csrf',
        'private-bot-owner',
        'hidden-birthdate',
      ]) {
        expect(wire, isNot(contains(secret)));
      }
      final following = await f.core.people(_request(category: 'following'));
      expect(following.totalCount, 21);
      expect(following.people.map((p) => p.id), [
        for (var i = 0; i < 80; i += 4) id(i),
      ]);
      expect(
        following.people.map((p) => p.badge),
        everyElement(RelationBadge.mutual),
      );
      final search = await f.core.people(_request(text: id(3)));
      expect(search.people.single.badge, RelationBadge.followsYou);
      expect(search.people.single.isFollowing, isFalse);
      await expectLater(followers(0), _failure('invalid_request'));
      await expectLater(followers(-1), _failure('invalid_request'));
      await expectLater(
        f.core.people(_request(category: 'followers', owner: '202')),
        _failure('account_changed'),
      );
      await f.core.selectAccount('202');
      final other = await f.core.people(
        _request(category: 'followers', owner: '202', page: 5),
      );
      expect((other.page, other.pageCount, other.totalCount), (1, 1, 1));
      expect(other.people.single.name, 'Owner 202');
      await expectLater(followers(1), _failure('account_changed'));
    },
  );

  test(
    'report ties have a unique order, exact multiples and empty results have no extra page',
    () async {
      final f = _Fixture(storedReports: true);
      final db = f.db;
      const kinds = ['other_reasons', 'unknown_error', 'unknown_gql_response'];
      await db.batch((batch) {
        for (var i = 0; i < 41; i++) {
          final user = TwitterUser(
            restId: 'r$i',
            screenName: 'r$i',
            isFollower: true,
            isFollowing: true,
          );
          batch.insert(
            db.changeReports,
            ChangeReportsCompanion.insert(
              ownerId: i == 40 ? '202' : '101',
              userId: user.restId,
              changeType: kinds[i % kinds.length],
              timestamp: DateTime.utc(2025, 1, 1 + i % 2),
              userSnapshotJson: Value(jsonEncode(user.toJson())),
            ),
          );
        }
      });
      for (final page in [1, 2, 3, 1]) {
        final result = await f.core.people(
          _request(category: 'other_reasons', page: page),
        );
        expect((result.pageCount, result.totalCount), (2, 40));
        expect(result.page, page == 1 ? 1 : 2);
        expect(result.hasMore, page == 1);
        expect(result.people.map((p) => p.id), [
          for (var i = page == 1 ? 39 : 38; i >= 0; i -= 2) 'r$i',
        ]);
        expect(
          result.people.map((p) => p.badge),
          everyElement(RelationBadge.none),
        );
      }
      final empty = await f.core.people(_request(category: 'locked', page: 99));
      expect((empty.page, empty.pageCount, empty.totalCount), (1, 1, 0));
      expect(empty.people, isEmpty);
      expect(empty.hasMore, isFalse);
    },
  );

  test(
    'addition snapshots and persisted profiles share the complete network membership sets',
    () async {
      final f = _Fixture(storedReports: true);
      final db = f.db;
      await db
          .into(db.loggedAccounts)
          .insert(LoggedAccountsCompanion.insert(id: '101'));
      final api = _Api();
      final network = NetworkFetchResult(
        uniqueUsers: {
          for (final id in ['outbound', 'inbound', 'both', 'unknown'])
            id: TwitterUser(
              restId: id,
              screenName: id,
              isFollower: id == 'outbound' || id == 'unknown',
              isFollowing: id == 'inbound' || id == 'unknown',
            ),
        },
        followerIds: {'inbound', 'both'},
        followingIds: {'outbound', 'both'},
      );
      final result = await RelationshipAnalyzer(
        apiServiceGql: api,
        accountRepository: f.accounts,
        ownerId: '101',
        ownerCookie: _cookie('101'),
        log: (_) {},
        checkPauseCallback: () async {},
        apiRequestMode: 'dio',
      ).analyze(oldRelationsMap: {}, networkData: network);
      expect(api.called, isFalse);
      expect(result.reports, hasLength(4));
      await DatabaseUpdater(database: db).saveChanges(
        ownerId: '101',
        networkData: network,
        analysisResult: result,
        mediaResult: MediaProcessingResult(
          downloadedPaths: {},
          newDownloadCount: 0,
        ),
        oldRelationsMap: {},
        currentRunId: 'R1',
        syncFetchMode: SyncFetchMode.fast,
      );
      final rows = await db.select(db.followUsers).get();
      expect(rows, hasLength(4));
      for (final row in rows) {
        final expected = (
          network.followerIds.contains(row.userId),
          network.followingIds.contains(row.userId),
        );
        expect((row.isFollower, row.isFollowing), expected);
        final latest = jsonDecode(row.latestRawJson!);
        expect((latest['is_follower'], latest['is_following']), expected);
        final report = result.reports.singleWhere(
          (r) => r.userId.value == row.userId,
        );
        final snapshot = jsonDecode(report.userSnapshotJson.value!);
        expect((snapshot['is_follower'], snapshot['is_following']), expected);
      }
      Future<Map<String, RelationBadge>> badges(String? category) async {
        final request = _request(category: category)
          ..follower = RelationFilter.all
          ..following = RelationFilter.all
          ..verified = RelationFilter.all;
        return {
          for (final p in (await f.core.people(request)).people) p.id: p.badge,
        };
      }

      expect(await badges('followers'), {
        'inbound': RelationBadge.none,
        'both': RelationBadge.mutual,
      });
      expect(await badges('following'), {
        'outbound': RelationBadge.none,
        'both': RelationBadge.mutual,
      });
      expect(await badges(null), {
        'outbound': RelationBadge.following,
        'inbound': RelationBadge.followsYou,
        'both': RelationBadge.mutual,
        'unknown': RelationBadge.none,
      });
      // A successful retry of a cached avatar has no user diff. The user's
      // original run must remain the boundary for history and rollback.
      await DatabaseUpdater(database: db).saveChanges(
        ownerId: '101',
        networkData: network,
        analysisResult: result,
        mediaResult: MediaProcessingResult(
          downloadedPaths: {
            'inbound': {MediaType.avatar: 'media/retry.png'},
          },
          newDownloadCount: 1,
        ),
        oldRelationsMap: {for (final row in rows) row.userId: row},
        currentRunId: 'R2',
        syncFetchMode: SyncFetchMode.fast,
      );
      final retried = await (db.select(
        db.followUsers,
      )..where((u) => u.userId.equals('inbound'))).getSingle();
      expect(retried.avatarLocalPath, 'media/retry.png');
      expect(retried.runId, 'R1');
      // A later relationship change must not relabel a stored addition.
      await db
          .update(db.followUsers)
          .write(
            const FollowUsersCompanion(
              isFollower: Value(true),
              isFollowing: Value(true),
            ),
          );
      expect(await badges('new_followers_following'), {
        'outbound': RelationBadge.youFollowed,
        'inbound': RelationBadge.followsYou,
        'both': RelationBadge.newMutual,
        'unknown': RelationBadge.none,
      });
    },
  );

  test(
    'new additions never infer their original direction from missing or partial snapshots',
    () async {
      final f = _Fixture(storedReports: true);
      final db = f.db;
      for (final id in ['absent', 'partial']) {
        final current = TwitterUser(
          restId: id,
          screenName: id,
          isFollower: true,
          isFollowing: true,
        );
        await db
            .into(db.followUsers)
            .insert(
              FollowUsersCompanion.insert(
                ownerId: '101',
                userId: id,
                isFollower: const Value(true),
                isFollowing: const Value(true),
                latestRawJson: Value(jsonEncode(current.toJson())),
              ),
            );
        await db
            .into(db.changeReports)
            .insert(
              ChangeReportsCompanion.insert(
                ownerId: '101',
                userId: id,
                changeType: 'new_followers_following',
                timestamp: DateTime.utc(2025),
                userSnapshotJson: Value(
                  id == 'absent'
                      ? null
                      : jsonEncode(current.toJson()..remove('is_follower')),
                ),
              ),
            );
      }
      final page = await f.core.people(
        _request(category: 'new_followers_following'),
      );
      expect(page.people, hasLength(2));
      expect(page.people.map((p) => p.badge), everyElement(RelationBadge.none));
      expect(page.people.every((p) => !p.isFollowing && !p.isFollower), isTrue);
    },
  );

  test(
    'category requests reject stale results if the active account changes',
    () async {
      final f = _Fixture();
      final page = await f.core.people(
        _request(category: 'profile_update', page: 5),
      );
      expect(f.reports.counts.single, ('101', 'profile_update'));
      expect(f.reports.requests.single, ('101', 'profile_update', 20, 80));
      expect(page.totalCount, 81);
      expect(page.pageCount, 5);
      expect(page.page, 5);
      expect(page.hasMore, isFalse);
      expect(page.people.single.avatarPath, isNull);
      f.reports.gate = Completer<void>();
      final pending = f.core.people(_request(category: 'followers'));
      await pumpEventQueue();
      expect(f.reports.requests.last, ('101', 'followers', 20, 0));
      final selected = await f.core.selectAccount('202');
      expect(selected.activeId, '202');
      expect(f.storage.selected, '202');
      f.reports.gate!.complete();
      await expectLater(pending, _failure('account_changed'));
      await expectLater(
        f.core.startSync('101', SyncPlan.fast),
        _failure('account_changed'),
      );
      await expectLater(
        f.core.startSync('202', SyncPlan.fast),
        _failure('login_required'),
      );
      expect(f.sync.starts, isEmpty);
    },
  );

  test(
    'invalid cookies never reach the repository, valid sign-in selects the new account',
    () async {
      final f = _Fixture();
      for (final invalid in [
        'twid=u%3D303',
        '${_cookie('303')}; ct0=duplicate',
        '${_cookie('303')}\r\nextra=bad',
        'auth_token=x; ct0=y; twid=not-a-user',
      ]) {
        await expectLater(
          f.core.addAccount(invalid),
          _failure('invalid_cookie'),
        );
      }
      expect(f.accounts.logins, 0);
      final snapshot = await f.core.addAccount(_cookie('303'));
      expect(snapshot.activeId, '303');
      expect(snapshot.accounts.last.handle, 'gamma');
      expect(snapshot.toString(), isNot(contains('fake-session')));
      expect(f.storage.selected, '303');
      expect(f.accounts.logins, 1);
      expect(f.sync.starts, isEmpty);
    },
  );

  test(
    'login failures return only a safe code and redact secrets in scoped diagnostics',
    () async {
      final f = _Fixture();
      f.accounts.failLogin = true;
      final lines = <String>[];
      await runZoned(
        () => expectLater(
          f.core.addAccount(_cookie('303')),
          _failure('login_failed'),
        ),
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => lines.add(line),
        ),
      );
      final output = lines.join('\n');
      expect(output, contains('HTTP 403 profile lookup'));
      expect(output, contains('[redacted]'));
      expect(output, isNot(contains('fake-session-303')));
      expect(output, isNot(contains('fake-csrf-303')));
      expect(redactPrivateLog('fake-csrf-303'), 'fake-csrf-303');
      expect((await f.core.snapshot()).activeId, '101');
    },
  );

  test(
    'a stuck account load times out and the same container can recover',
    () async {
      final f = _Fixture(timeout: const Duration(milliseconds: 150));
      f.accounts.loadGate = Completer<void>();
      await expectLater(f.core.snapshot(), _failure('core_error'));
      f.accounts.loadGate!.complete();
      expect((await f.core.snapshot()).activeId, '101');
      expect(f.accounts.reads, 1);
      expect(f.sync.starts, isEmpty);
    },
  );

  test(
    'late profile responses cannot persist credentials or select an account',
    () async {
      final api = _Api();
      final f = _Fixture(
        timeout: const Duration(milliseconds: 300),
        loginApi: api,
      );
      expect((await f.core.snapshot()).activeId, isNull);
      await expectLater(
        f.core.addAccount(_cookie('303')).timeout(const Duration(seconds: 2)),
        _failure('login_failed'),
      );
      expect(api.called, isTrue);
      api.response.complete({
        'data': {
          'user': {
            'result': {
              'rest_id': '303',
              'legacy': {'screen_name': 'gamma'},
            },
          },
        },
      });
      await pumpEventQueue();
      expect(f.storage.cookies, isEmpty);
      expect(await f.db.select(f.db.loggedAccounts).get(), isEmpty);
      expect((await f.core.snapshot()).activeId, isNull);
    },
  );

  test('both login paths accept encoded, literal and legacy account IDs', () {
    for (final value in ['u%3D303', 'u=303', 'u_303']) {
      expect(
        AccountRepository.accountIdFromCookie('ct0=a; twid=$value'),
        '303',
      );
    }
    for (final value in ['u%GG', 'u=', 'other', '']) {
      expect(AccountRepository.accountIdFromCookie('twid=$value'), isNull);
    }
  });

  test(
    'a failed keychain write restores the previous active account',
    () async {
      final f = _Fixture();
      f.storage.ignoreWrites = true;
      await expectLater(
        f.core.selectAccount('999'),
        _failure('account_not_found'),
      );
      await expectLater(f.core.selectAccount('202'), _failure('core_error'));
      expect((await f.core.snapshot()).activeId, '101');
      expect(f.storage.selected, '101');
    },
  );

  test(
    'a timeout fetching the new snapshot rolls back the selection',
    () async {
      final blocked = Completer<String?>();
      final f = _Fixture(
        timeout: const Duration(milliseconds: 300),
        lookupHistory: (id) =>
            id == '202' ? blocked.future : Future.value(null),
      );
      await expectLater(f.core.selectAccount('202'), _failure('core_error'));
      blocked.complete('R1');
      final snapshot = await f.core.snapshot();
      expect(snapshot.activeId, '101');
      expect(snapshot.viewingRun, isNull);
      expect(f.storage.selected, '101');
      expect(f.sync.starts, isEmpty);
    },
  );

  test(
    'saving preferences preserves unrelated settings and transport restrictions',
    () async {
      final f = _Fixture();
      f.settings.value = AppSettings(
        locale: const Locale('zh', 'TW'),
        historyLimitN: 8,
        syncFetchMode: SyncFetchMode.fastest,
      );
      final prefs = NativePreferences(
        language: AppLanguage.traditionalChinese,
        accent: AppAccent.defaultThemeColor,
        appearance: Appearance.dark,
        saveAvatars: false,
        saveBanners: true,
        quality: ImageQuality.high,
        scope: MediaScope.all,
        seedHandles: [],
        seedLimit: TrustedCircleService.maxSeedHandles,
      );
      final saved = await f.core.savePreferences(prefs);
      expect(saved.preferences, prefs);
      expect(saved.availablePlans, [SyncPlan.fast]);
      expect(saved.plan, SyncPlan.fast);
      expect(f.settings.value.locale, const Locale('zh', 'TW'));
      expect(f.settings.value.historyLimitN, 8);
      await expectLater(
        f.core.startSync('101', SyncPlan.expert),
        _failure('plan_unavailable'),
      );
      expect(f.sync.starts, isEmpty);
    },
  );

  group('native language and accent', () {
    late _Fixture f;
    setUp(() => f = _Fixture());

    Future<NativePreferences> reloadJson() async {
      final persisted = jsonEncode(f.settings.value.toJson());
      f.settings.value = AppSettings.fromJson(
        jsonDecode(persisted) as Map<String, dynamic>,
      );
      f.providers.invalidate(settingsProvider);
      return (await f.core.snapshot()).preferences;
    }

    test(
      'all language selections use the original settings format and survive JSON reload',
      () async {
        final original = AppSettings(
          locale: const Locale('zh', 'TW'),
          theme: ThemeColor.deepPurple,
          saveAvatarHistory: false,
          saveBannerHistory: true,
          mediaSaveScope: MediaSaveScope.trustedCircle,
          trustedCircleHandles: const ['Alice', 'bob'],
          apiRequestMode: 'native',
          syncFetchMode: SyncFetchMode.expert,
          fastApiApiKey: 'local-only',
          historyLimitN: 9,
        );
        f.settings.value = original;
        const locales = <AppLanguage, Locale?>{
          AppLanguage.system: null,
          AppLanguage.english: Locale('en'),
          AppLanguage.simplifiedChinese: Locale('zh', 'CN'),
          AppLanguage.traditionalChinese: Locale('zh', 'TW'),
        };
        expect(locales.keys, unorderedEquals(AppLanguage.values));
        for (final entry in locales.entries) {
          final request = (await f.core.snapshot()).preferences
            ..language = entry.key;
          final saved = await f.core.savePreferences(request);
          expect(saved.preferences.language, entry.key);
          expect(f.settings.value.locale, entry.value);
          final expected = original.copyWith(locale: entry.value).toJson();
          expect(f.settings.value.toJson(), expected);
          expect(await reloadJson(), saved.preferences);
          expect(f.settings.value.toJson(), expected);
        }
        expect(f.sync.starts, isEmpty);
      },
    );

    test(
      'legacy locales honor explicit Chinese scripts before region',
      () async {
        const cases = <(Locale?, AppLanguage)>[
          (null, AppLanguage.system),
          (Locale('en', 'GB'), AppLanguage.english),
          (Locale('zh'), AppLanguage.simplifiedChinese),
          (Locale('zh', 'SG'), AppLanguage.simplifiedChinese),
          (Locale('zh', 'HK'), AppLanguage.traditionalChinese),
          (Locale('zh', 'MO'), AppLanguage.traditionalChinese),
          (Locale('zh-HK'), AppLanguage.traditionalChinese),
          (Locale('zh_Hant'), AppLanguage.traditionalChinese),
          (
            Locale.fromSubtags(
              languageCode: 'zh',
              scriptCode: 'Hant',
              countryCode: 'CN',
            ),
            AppLanguage.traditionalChinese,
          ),
          (
            Locale.fromSubtags(
              languageCode: 'zh',
              scriptCode: 'Hans',
              countryCode: 'HK',
            ),
            AppLanguage.simplifiedChinese,
          ),
          (Locale('fr', 'FR'), AppLanguage.system),
        ];
        for (final (locale, language) in cases) {
          f.settings.value = AppSettings(locale: locale);
          f.providers.invalidate(settingsProvider);
          final snapshot = await f.core.snapshot();
          expect(snapshot.preferences.language, language, reason: '$locale');
          expect(f.settings.value.locale, locale);
        }
      },
    );

    test(
      'all theme colors round-trip independently of language and appearance',
      () async {
        expect(
          AppAccent.values.map((a) => a.name),
          unorderedEquals(ThemeColor.values.map((color) => color.name)),
        );
        f.settings.value = AppSettings(
          locale: const Locale('en'),
          mediaSaveScope: MediaSaveScope.mutualOnly,
          avatarQuality: AvatarQuality.high,
        );
        final initial = (await f.core.snapshot()).preferences;
        expect(initial.accent, AppAccent.defaultThemeColor);
        initial.appearance = Appearance.dark;
        await f.core.savePreferences(initial);
        final original = f.settings.value;
        for (final accent in AppAccent.values) {
          final request = (await f.core.snapshot()).preferences
            ..accent = accent;
          final saved = await f.core.savePreferences(request);
          expect(saved.preferences.accent, accent);
          expect(saved.preferences.appearance, Appearance.dark);
          expect(saved.preferences.language, AppLanguage.english);
          final expected = original
              .copyWith(theme: ThemeColor.values.byName(accent.name))
              .toJson();
          expect(f.settings.value.toJson(), expected);
          expect(await reloadJson(), saved.preferences);
          expect(f.settings.value.toJson(), expected);
        }
      },
    );
  });

  test(
    'media preferences round-trip all scopes and keep seeds and unrelated settings',
    () async {
      final f = _Fixture();
      final original = AppSettings(
        locale: const Locale('zh', 'TW'),
        saveAvatarHistory: false,
        saveBannerHistory: true,
        avatarQuality: AvatarQuality.high,
        trustedCircleHandles: const ['First', 'second'],
        syncFetchMode: SyncFetchMode.expert,
        apiRequestMode: 'native',
        fastApiApiKey: 'local-only',
        historyStrategy: HistoryStrategy.saveLastN,
        historyLimitN: 11,
        customGqlQueryIds: const {'Followers': 'custom'},
        apiGqlQueryIds: const {'Following': 'document'},
      );
      f.settings.value = original;
      for (final scope in MediaScope.values) {
        final request = (await f.core.snapshot()).preferences
          ..scope = scope
          ..seedLimit = 0;
        final saved = await f.core.savePreferences(request);
        expect(saved.preferences.scope, scope);
        expect(saved.preferences.seedHandles, ['First', 'second']);
        expect(
          saved.preferences.seedLimit,
          TrustedCircleService.maxSeedHandles,
        );
        expect(saved.plan, SyncPlan.expert);
        final expected = original.copyWith(
          mediaSaveScope: MediaSaveScope.values.byName(scope.name),
        );
        expect(f.settings.value.toJson(), expected.toJson());
        expect((await f.core.snapshot()).preferences, saved.preferences);
      }
      expect(f.sync.starts, isEmpty);
    },
  );

  test(
    'seed editing uses the service limit and deduplicates before truncating',
    () async {
      final f = _Fixture();
      const limit = TrustedCircleService.maxSeedHandles;
      f.settings.value = AppSettings(
        mediaSaveScope: MediaSaveScope.trustedCircle,
        trustedCircleHandles: const ['  @First  ', 'FIRST', '', '@@second'],
      );
      final prefs = (await f.core.snapshot()).preferences;
      expect(prefs.seedHandles, ['First', 'second']);
      expect(prefs.seedLimit, limit);
      final raw = [
        ' @First ',
        '@@FIRST',
        '@@',
        '  ',
        '@second',
        for (var i = 2; i <= limit; i++) '@Seed$i',
      ];
      final expected = [
        'First',
        'second',
        for (var i = 2; i < limit; i++) 'Seed$i',
      ];
      final filled = await f.core.savePreferences(
        prefs
          ..seedHandles = raw
          ..seedLimit = 1,
      );
      expect(filled.preferences.seedHandles, expected);
      expect(filled.preferences.seedLimit, limit);
      raw.clear();
      filled.preferences.seedHandles.remove('second');
      expect(f.settings.value.trustedCircleHandles, expected);
      final edited = await f.core.savePreferences(
        filled.preferences
          ..seedLimit = 1000
          ..seedHandles.addAll([' @New ', '@@new', '@overflow']),
      );
      expect(edited.preferences.seedHandles, [
        'First',
        ...expected.skip(2),
        'New',
      ]);
      expect(edited.preferences.seedLimit, limit);
      expect(
        f.settings.value.trustedCircleHandles,
        edited.preferences.seedHandles,
      );
      final empty = await f.core.savePreferences(
        edited.preferences..seedHandles.clear(),
      );
      expect(empty.preferences.seedHandles, isEmpty);
      expect(empty.preferences.scope, MediaScope.trustedCircle);
      expect(f.settings.value.trustedCircleHandles, isEmpty);
      await f.providers
          .read(settingsProvider.notifier)
          .updateTrustedCircleHandles([
            ' @First ',
            '@@first',
            '@second',
            ...expected.skip(2),
            '@overflow',
          ]);
      expect(f.settings.value.trustedCircleHandles, expected);
    },
  );

  test(
    'licenses load on demand, share text across packages and retain distinct notices',
    () async {
      LicenseRegistry.reset();
      addTearDown(LicenseRegistry.reset);
      var calls = 0;
      const shared = 'Original line\nwrapped line\n\n  Indented notice';
      LicenseRegistry.addLicense(() async* {
        calls++;
        yield const LicenseEntryWithLineBreaks(['alpha', 'beta'], shared);
        yield const LicenseEntryWithLineBreaks(['beta', 'delta'], shared);
        yield const _ParagraphLicense();
        yield const LicenseEntryWithLineBreaks([], 'Unassigned notice');
      });
      final f = _Fixture();
      await f.core.snapshot();
      expect(calls, 0);
      final notices = await f.core.licenses();
      expect(calls, 1);
      expect(notices, [
        NativeLicense(packages: ['alpha', 'beta', 'delta'], text: shared),
        NativeLicense(
          packages: ['alpha', 'gamma'],
          text: 'Heading\n\n  First clause\n\nSecond clause',
        ),
        NativeLicense(packages: [], text: 'Unassigned notice'),
      ]);
      expect(f.sync.starts, isEmpty);
    },
  );

  test(
    'history blocks sync until the owner returns to latest, preserving all rows',
    () async {
      final f = _Fixture();
      final db = f.db;
      await db
          .into(db.loggedAccounts)
          .insert(LoggedAccountsCompanion.insert(id: '101'));
      await f.logRun(1);
      await f.logRun(2);
      await db
          .into(db.followUsers)
          .insert(
            FollowUsersCompanion.insert(
              ownerId: '101',
              userId: 'new',
              isFollower: const Value(true),
              runId: const Value('R2'),
            ),
          );
      await db.switchToRun(ownerId: '101', targetRunId: 'R1');
      expect((await f.core.snapshot()).viewingRun, 'R1');
      expect((await db.select(db.followUsers).getSingle()).isFollower, isFalse);
      await expectLater(
        f.core.startSync('101', SyncPlan.fast),
        _failure('history_active'),
      );
      await expectLater(
        f.core.returnToLatest('202'),
        _failure('account_changed'),
      );
      expect(f.sync.starts, isEmpty);
      expect((await f.core.returnToLatest('101')).viewingRun, isNull);
      expect((await f.core.returnToLatest('101')).viewingRun, isNull);
      expect((await db.select(db.followUsers).getSingle()).isFollower, isTrue);
      expect(await db.select(db.syncLogs).get(), hasLength(2));
      expect(f.sync.starts, isEmpty);
      await f.core.startSync('101', SyncPlan.fast);
      expect(f.sync.starts.single, ('101', SyncFetchMode.fast));
      await f.core.stopSync();
    },
  );

  test(
    'sync steps, batches and overall progress survive interleaved callbacks',
    () async {
      final f = _Fixture();
      await f.core.startSync('101', SyncPlan.fast);
      Future<NativeSession> current() async =>
          (await f.core.snapshot()).session;
      final start = await current();
      expect(start.generation, isNotNull);
      expect(start.overall, 0);
      expect(start.completedStages, 0);
      expect(start.stages, [
        'preparing',
        'initializingServices',
        'fetchingNetwork',
        'analyzingChanges',
        'downloadingMedia',
        'savingResults',
        'finalizing',
      ]);
      f.sync.emit(
        AnalysisStatus.running,
        SyncStage.fetchingNetwork,
        step: SyncStep.fetchingFollowers,
        count: 35,
        batch: 3,
      );
      final fetching = await current();
      expect(fetching.completedStages, 2);
      expect(fetching.stage, 'fetchingNetwork');
      expect(fetching.step, 'fetchingFollowers');
      expect(fetching.currentBatch, 3);
      expect(fetching.completed, 35);
      expect(fetching.total, 100);
      expect(fetching.overall, greaterThan(0));
      f.sync.emit(
        AnalysisStatus.running,
        SyncStage.initializingServices,
        step: SyncStep.loadingQueryIds,
      );
      expect(await current(), fetching);
      f.sync.progressMeter.updateWait(0.5);
      await f.core.togglePause();
      final paused = await current();
      expect(paused.status, SessionStatus.paused);
      expect(paused.overall, greaterThan(fetching.overall!));
      expect(paused.currentBatch, 3);
      expect(paused.generation, start.generation);
      await f.core.acknowledgeSync(paused.generation!);
      expect(await current(), paused);
      await f.core.togglePause();
      f.sync.emit(
        AnalysisStatus.running,
        SyncStage.downloadingMedia,
        step: SyncStep.downloadingMedia,
        count: 4,
        item: 'avatar.jpg',
      );
      final media = await current();
      expect(media.completedStages, 4);
      expect(media.currentItemName, 'avatar.jpg');
      expect(media.currentBatch, isNull);
      expect(media.overall, greaterThan(paused.overall!));
      f.sync.emit(
        AnalysisStatus.running,
        SyncStage.downloadingMedia,
        item: 'Cookie: private-value',
      );
      expect(
        (await current()).currentItemName,
        isNot(contains('private-value')),
      );
      await f.core.stopSync();
      final stopped = await current();
      expect(stopped.status, SessionStatus.stopped);
      expect(stopped.overall, media.overall);
      expect(stopped.completedStages, 4);
      expect(stopped.currentItemName, isNull);
      expect(stopped.overall, lessThan(1));
      await f.core.acknowledgeSync(stopped.generation!);
      expect((await current()).status, SessionStatus.idle);
    },
  );

  test(
    'acknowledgment hides only the matching result, including queued events and late logs',
    () async {
      final f = _Fixture();
      Future<NativeSession> current() async =>
          (await f.core.snapshot()).session;
      await f.core.startSync('101', SyncPlan.fast);
      final first = (await current()).generation!;
      await f.core.acknowledgeSync(first);
      expect((await current()).status, SessionStatus.running);
      f.sync.emit(
        AnalysisStatus.running,
        SyncStage.finalizing,
        step: SyncStep.recordingSyncLog,
      );
      f.sync.emit(AnalysisStatus.running, SyncStage.completed);
      final refreshing = await current();
      expect(refreshing.stage, 'finalizing');
      expect(refreshing.completedStages, 6);
      expect(refreshing.overall, lessThan(1));
      await pumpEventQueue();
      f.events.sessions.clear();
      f.sync.emit(AnalysisStatus.failed, SyncStage.failed);
      await f.core.acknowledgeSync(first);
      await f.core.acknowledgeSync(first);
      f.sync.appendLog('final diagnostic');
      expect((await current()).status, SessionStatus.idle);
      expect((await f.core.syncLogs('101', 0)).lines, ['final diagnostic']);
      await expectLater(
        f.core.startSync('101', SyncPlan.fast),
        _failure('sync_busy'),
      );
      f.sync.done.complete();
      await pumpEventQueue();
      expect(f.events.sessions.single.status, SessionStatus.idle);
      expect(f.events.sessions.single.generation, first);
      expect((await current()).status, SessionStatus.idle);
      await f.core.startSync('101', SyncPlan.fast);
      final second = await current();
      expect(second.generation, greaterThan(first));
      expect(second.overall, 0);
      expect(second.completedStages, 0);
      await f.core.acknowledgeSync(first);
      expect(await current(), second);
      f.sync.emit(AnalysisStatus.completed, SyncStage.completed);
      f.sync.done.complete();
      await f.core.acknowledgeSync(first);
      final success = await current();
      expect(success.status, SessionStatus.completed);
      expect(success.completedStages, success.stages!.length);
      expect(success.overall, 1);
      await f.core.acknowledgeSync(second.generation!);
      expect((await current()).status, SessionStatus.idle);
    },
  );

  test(
    'commands guard reentry, return before events and throttle progress while preserving terminal state',
    () async {
      final f = _Fixture();
      f.settings.value = AppSettings(apiRequestMode: 'native');
      expect((await f.core.snapshot()).availablePlans, SyncPlan.values);
      await expectLater(f.core.togglePause(), _failure('invalid_state'));
      await expectLater(f.core.stopSync(), _failure('invalid_state'));
      final accepted = f.core.startSync('101', SyncPlan.expert);
      await expectLater(
        f.core.startSync('101', SyncPlan.fast),
        _failure('sync_busy'),
      );
      await accepted;
      expect(f.events.sessions, isEmpty);
      expect(f.sync.starts, [('101', SyncFetchMode.expert)]);
      expect(f.settings.value.syncFetchMode, SyncFetchMode.expert);
      await expectLater(f.core.selectAccount('202'), _failure('sync_busy'));
      await expectLater(
        f.core.addAccount(_cookie('303')),
        _failure('sync_busy'),
      );
      await expectLater(f.core.returnToLatest('101'), _failure('sync_busy'));
      expect(f.accounts.logins, 0);
      final reset = DateTime.utc(2026, 6);
      for (var i = 0; i <= 100; i++) {
        f.sync.emit(
          AnalysisStatus.running,
          SyncStage.fetchingNetwork,
          count: i,
          reset: reset,
        );
      }
      await pumpEventQueue();
      expect(f.events.sessions.map((s) => s.stage), [
        'preparing',
        'fetchingNetwork',
      ]);
      // The throttle timer enqueues a second event-loop turn for the channel.
      // Under build load a fixed delay can expire before that callback runs.
      await f.events.nextSession;
      expect(f.events.sessions, hasLength(3));
      final last = f.events.sessions.last;
      expect(last.completed, 100);
      expect(last.total, 100);
      expect(last.resumeAt, reset.millisecondsSinceEpoch);
      await f.core.togglePause();
      await f.core.togglePause();
      await f.core.stopSync();
      await pumpEventQueue();
      expect(f.events.sessions.skip(3).map((s) => s.status), [
        SessionStatus.paused,
        SessionStatus.running,
        SessionStatus.stopped,
      ]);
      expect((await f.core.snapshot()).session.status, SessionStatus.stopped);
      expect((await f.core.selectAccount('202')).activeId, '202');
    },
  );

  test(
    'completion refreshes counts, dropping any pending intermediate event',
    () async {
      final f = _Fixture();
      expect((await f.core.snapshot()).counts['followers'], 7);
      await f.core.startSync('101', SyncPlan.fast);
      await f.db
          .into(f.db.loggedAccounts)
          .insert(
            LoggedAccountsCompanion.insert(
              id: '101',
              followersCount: const Value(123),
            ),
          );
      await f.logRun(1);
      f.sync.emit(AnalysisStatus.running, SyncStage.savingResults, count: 1);
      f.sync.emit(AnalysisStatus.running, SyncStage.savingResults, count: 2);
      f.sync.emit(AnalysisStatus.completed, SyncStage.completed);
      f.sync.done.complete();
      await pumpEventQueue();
      final fresh = await f.core.snapshot();
      expect(fresh.counts['followers'], 123);
      expect(fresh.session.status, SessionStatus.completed);
      expect(f.events.sessions.last.status, SessionStatus.completed);
      expect(f.events.sessions.where((s) => s.completed == 2), isEmpty);
    },
  );

  test(
    'a failed sync keeps diagnostic details without raw credentials',
    () async {
      final ios = _IosSession();
      final f = _Fixture(ios: ios);
      f.settings.value = AppSettings(fastApiApiKey: 'fake-key-101');
      final lines = <String>[];
      await runZoned(
        () async {
          await f.core.startSync('101', SyncPlan.fast);
          ios.gate.completeError(
            StateError(
              'HTTP 503, fake-key-101, ${_cookie('101')}, fake-csrf-101',
            ),
          );
          await pumpEventQueue();
        },
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => lines.add(line),
        ),
      );
      final state = f.providers.read(analysisServiceProvider);
      expect(state.status, AnalysisStatus.failed);
      expect(f.events.sessions.last.status, SessionStatus.failed);
      final syncPage = await f.core.syncLogs('101', 0);
      for (final output in [
        state.log.join('\n'),
        lines.join('\n'),
        syncPage.lines.join('\n'),
      ]) {
        expect(output, contains('HTTP 503'));
        expect(output, isNot(contains('fake-key-101')));
        expect(output, isNot(contains('fake-csrf-101')));
        expect(output, isNot(contains('fake-session-101')));
      }
      expect((await f.core.selectAccount('202')).activeId, '202');
    },
  );

  test(
    'real analysis starts localized without a Navigator and can stop during iOS setup',
    () async {
      final ios = _IosSession();
      final f = _Fixture(ios: ios);
      const locale = Locale('zh', 'TW');
      f.settings.value = AppSettings(locale: locale);
      expect(navigatorKey.currentContext, isNull);
      await f.core.startSync('101', SyncPlan.fast);
      try {
        expect(
          await ios.started.future.timeout(const Duration(seconds: 1)),
          lookupAppLocalizations(locale).sync_notification_title,
        );
      } finally {
        await f.core.stopSync();
        ios.gate.complete();
      }
      await pumpEventQueue();
      expect((await f.core.snapshot()).session.status, SessionStatus.stopped);
      expect(f.accounts.logins, 0);
      expect(f.events.sessions.map((s) => s.status), [
        SessionStatus.running,
        SessionStatus.stopped,
      ]);
    },
  );
}
