// lib/repositories/account_repository.dart
import 'dart:async';
import 'package:autonitor/models/twitter_user.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart';
import 'dart:convert';
import '../models/account.dart';
import '../services/database.dart';
import '../services/twitter_api_service.dart';
import '../services/secure_storage_service.dart';
import '../main.dart';
import '../utils/diff_utils.dart';
import 'package:autonitor/services/log_service.dart';
import '../models/app_settings.dart';
import '../providers/settings_provider.dart';
import '../services/image_history_service.dart';
import '../providers/graphql_queryid_provider.dart';

final accountRepositoryProvider = Provider<AccountRepository>((ref) {
  final db = ref.watch(databaseProvider);
  final apiService = ref.watch(twitterApiServiceProvider);
  final secureStorage = ref.watch(secureStorageServiceProvider);

  return AccountRepository(db, apiService, secureStorage, ref);
});

class AccountRepository {
  final AppDatabase _database;
  final TwitterApiService _apiService;
  final SecureStorageService _secureStorage;
  final Ref _ref;

  AccountRepository(
    this._database,
    this._apiService,
    this._secureStorage,
    this._ref,
  );

  // Both native and Flutter sign-in must resolve the same owner. Values can
  // contain an unescaped '='. Never include a malformed cookie in diagnostics.
  static String? accountIdFromCookie(String cookie) {
    for (final part in cookie.split(';')) {
      final field = part.trim();
      if (!field.startsWith('twid=')) continue;
      try {
        final value = Uri.decodeComponent(field.substring(5).trim());
        return RegExp(r'^u[=_](.+)$').firstMatch(value)?.group(1);
      } on FormatException {
        return null;
      } on ArgumentError {
        return null;
      }
    }
    return null;
  }

  Future<Account> addAccount(String cookie, {Duration? profileTimeout}) async {
    final id = accountIdFromCookie(cookie);
    if (id == null) {
      throw Exception('Unable to parse ID from Cookie');
    }
    return _fetchAndSaveAccountProfile(
      id,
      cookie,
      profileTimeout: profileTimeout,
      saveCredential: true,
    );
  }

  /// Prevents replacing an account's credential with a cookie for another
  /// account. The account ID is the profile `rest_id` persisted by the app.
  Future<void> updateAccountCookie(String accountId, String cookie) async {
    final cookieAccountId = accountIdFromCookie(cookie);
    if (cookieAccountId == null) {
      throw Exception('Unable to parse ID from Cookie');
    }
    if (cookieAccountId != accountId) {
      throw Exception('Cookie twid does not match the target account rest_id.');
    }
    final previous = await _secureStorage.getCookie(accountId);
    if (previous == cookie) return;
    try {
      await _writeCookie(accountId, cookie);
    } catch (_) {
      await _restoreCookie(accountId, previous);
      rethrow;
    }
  }

  // Some keychain backends can ignore writes. Verify additions, edits,
  // removals and compensating writes through the same path.
  Future<void> _writeCookie(String id, String? value) async {
    if (value == null) {
      await _secureStorage.deleteCookie(id);
    } else {
      await _secureStorage.saveCookie(id, value);
    }
    if (await _secureStorage.getCookie(id) != value) {
      throw StateError('Credential change was not persisted');
    }
  }

  // Secure storage is outside SQLite's transaction, even when the write
  // runs in its callback. A failed verification or commit needs compensation.
  Future<void> _restoreCookie(String id, String? previous) async {
    try {
      await _writeCookie(id, previous);
    } catch (_) {
      logger.e('Account credential rollback failed');
      throw Exception('Failed to restore the previous credential');
    }
  }

  Future<void> removeAccount(String id) async {
    String? previousCookie;
    final int deletedRows;
    try {
      deletedRows = await _database.transaction(() async {
        // viewingRunId also creates the two lazy history tables on older DBs.
        await _database.viewingRunId(id);
        await _database.customStatement(
          'DELETE FROM follow_users_view_backup WHERE owner_id = ?',
          [id],
        );
        await _database.customStatement(
          'DELETE FROM history_view_state WHERE owner_id = ?',
          [id],
        );
        await (_database.delete(
          _database.accountProfileHistory,
        )..where((tbl) => tbl.ownerId.equals(id))).go();
        await (_database.delete(
          _database.screenNameHistory,
        )..where((tbl) => tbl.ownerId.equals(id))).go();
        await (_database.delete(
          _database.changeReports,
        )..where((tbl) => tbl.ownerId.equals(id))).go();
        await (_database.delete(
          _database.followUsersHistory,
        )..where((tbl) => tbl.ownerId.equals(id))).go();
        await (_database.delete(
          _database.followUsers,
        )..where((tbl) => tbl.ownerId.equals(id))).go();
        await (_database.delete(
          _database.syncLogs,
        )..where((tbl) => tbl.ownerId.equals(id))).go();
        final count = await (_database.delete(
          _database.loggedAccounts,
        )..where((tbl) => tbl.id.equals(id))).go();
        previousCookie = await _secureStorage.getCookie(id);
        if (previousCookie != null) await _writeCookie(id, null);
        return count;
      });
    } catch (_) {
      if (previousCookie != null) await _restoreCookie(id, previousCookie);
      logger.e('Account removal failed');
      throw Exception('Failed to remove account');
    }
    if (deletedRows > 0) {
      logger.i("AccountRepository: Deleted profile from database for ID $id.");
    } else {
      logger.w("AccountRepository: Profile for ID $id was not found.");
    }
  }

  Future<List<Account>> getAllAccounts() async {
    try {
      final profiles = await _database.select(_database.loggedAccounts).get();
      final cookies = await _secureStorage.getAllCookies();
      final List<Account> loadedAccounts = [];
      for (final profile in profiles) {
        final cookie = cookies[profile.id];
        loadedAccounts.add(
          Account(
            id: profile.id,
            // Database backups intentionally contain no cookies. Keep the
            // profile visible after restore so the user can enter a new one.
            cookie: cookie ?? '',
            name: profile.name,
            screenName: profile.screenName,
            avatarUrl: profile.avatarUrl,
            bannerUrl: profile.bannerUrl,
            // [修复 1] 映射本地路径字段
            avatarLocalPath: profile.avatarLocalPath,
            bannerLocalPath: profile.bannerLocalPath,
            bio: profile.bio,
            location: profile.location,
            link: profile.link,
            joinTime: profile.joinTime,
            followersCount: profile.followersCount,
            followingCount: profile.followingCount,
            statusesCount: profile.statusesCount,
            mediaCount: profile.mediaCount,
            favouritesCount: profile.favouritesCount,
            listedCount: profile.listedCount,
            latestRawJson: profile.latestRawJson,
            isVerified: profile.isVerified ?? false,
            isProtected: profile.isProtected ?? false,
          ),
        );
        if (cookie == null) {
          logger.w(
            "AccountRepository: Profile found for ID ${profile.id} but no cookie in SecureStorage.",
          );
        }
      }
      return loadedAccounts;
    } catch (e, s) {
      logger.e(
        "AccountRepository: Error getting all accounts",
        error: e,
        stackTrace: s,
      );
      rethrow;
    }
  }

  Future<Account> refreshAccountProfile(
    Account account, {
    Duration? profileTimeout,
  }) {
    return _fetchAndSaveAccountProfile(
      account.id,
      account.cookie,
      profileTimeout: profileTimeout,
    );
  }

  Future<Account> _fetchAndSaveAccountProfile(
    String id,
    String cookie, {
    Duration? profileTimeout,
    bool saveCredential = false,
  }) async {
    final elapsed = Stopwatch()..start();
    Future<T> bounded<T>(Future<T> work) => profileTimeout == null
        ? work
        : work.timeout(profileTimeout - elapsed.elapsed);

    // 定义变量 (保持原有结构，以便用于 Account 构造)
    String? name;
    String? screenName;
    String? avatarUrl;
    String? bannerUrl;
    String? bio;
    String? location;
    String? link;
    String? joinTime;
    int followersCount = 0;
    int followingCount = 0;
    int statusesCount = 0;
    int mediaCount = 0;
    int favouritesCount = 0;
    int listedCount = 0;
    String rawJsonString = '{}';
    bool isVerified = false;
    bool isProtected = false;

    try {
      final gqlNotifier = _ref.read(gqlQueryIdProvider.notifier);
      final queryId = gqlNotifier.getCurrentQueryIdForDisplay('UserByRestId');
      final featureSwitches = gqlNotifier.getFeatureSwitches('UserByRestId');
      final fieldToggles = gqlNotifier.getFieldToggles('UserByRestId');
      final settings = _ref.read(settingsProvider).valueOrNull ?? AppSettings();

      // 1. 获取原始 API 数据
      final request = _apiService.getUserByRestId(
        id,
        cookie,
        queryId,
        extraFeatureSwitches: featureSwitches,
        extraFieldToggles: fieldToggles,
        apiRequestMode: settings.apiRequestMode,
        cffiUrl: settings.remoteFastApiUrl,
        cffiApiKey: settings.fastApiApiKey,
      );
      // Timing out the whole addAccount future would leave this method
      // running and able to write a late response to the database and keychain.
      final userProfileJson = await bounded(request);
      final userData = userProfileJson['data']?['user'];
      if (userData == null) {
        throw Exception("Invalid API response: 'data.user' not found");
      }
      // [核心修复] 2. 使用新工厂方法进行标准化解析
      // 这会自动处理：深层嵌套剥离、生日解析、BioLinks 提取
      final twitterUser = TwitterUser.fromUsersByRestIds(userData);

      // The authenticated account identified by twid must be the profile
      // returned for that ID. Do this before writing either credentials or
      // profile rows, so a mismatched cookie cannot be persisted.
      if (twitterUser.restId != id) {
        throw Exception(
          'Cookie twid does not match the returned profile rest_id.',
        );
      }

      // [核心修复] 3. 将标准化后的对象序列化为 JSON
      // 现在存入数据库的是扁平结构，HistoryWorker 可以识别了！
      rawJsonString = jsonEncode(twitterUser.toJson());

      // 4. 从 twitterUser 对象更新本地变量 (替代原本的手动解析)
      name = twitterUser.name;
      screenName = twitterUser.screenName;
      avatarUrl = twitterUser.avatarUrl;
      // 注意：TwitterUser 中是 joinedTime，Account 中是 joinTime
      joinTime = twitterUser.joinedTime;
      bio = twitterUser.bio;
      location = twitterUser.location;
      link = twitterUser.link;
      bannerUrl = twitterUser.bannerUrl;

      followersCount = twitterUser.followersCount;
      followingCount = twitterUser.followingCount;
      statusesCount = twitterUser.statusesCount;
      mediaCount = twitterUser.mediaCount;
      favouritesCount = twitterUser.favouritesCount;
      listedCount = twitterUser.listedCount;

      isVerified = twitterUser.isVerified;
      isProtected = twitterUser.isProtected;

      logger.i(
        "addAccount: Profile parsed (Standardized via TwitterUser) - Name: $name, ScreenName: $screenName",
      );
    } catch (e, s) {
      logger.e(
        "addAccount: Failed to call the API or parse the Profile.",
        error: e,
        stackTrace: s,
      );
      rethrow;
    }

    String? previousCookie;
    bool credentialWriteStarted = false;
    try {
      final settingsValue = _ref.read(settingsProvider);
      final imageService = _ref.read(imageHistoryServiceProvider);

      final AppSettings settings;
      if (settingsValue is AsyncData<AppSettings>) {
        settings = settingsValue.value;
      } else {
        logger.e("在 AccountRepository 中读取设置失败，状态为: $settingsValue");
        throw Exception("无法执行操作，因为设置未准备好: $settingsValue");
      }

      String? finalAvatarLocalPath;
      String? finalBannerLocalPath;

      await _database.transaction(() async {
        final oldProfile = await (_database.select(
          _database.loggedAccounts,
        )..where((tbl) => tbl.id.equals(id))).getSingleOrNull();

        final oldJsonString = oldProfile?.latestRawJson;

        // 计算 Diff (现在是基于两个标准化的 JSON 进行比较，结果更准确)
        final diffString = calculateReverseDiff(rawJsonString, oldJsonString);

        logger.i(
          "addAccount: Calculated reverse diff (length: ${diffString?.length ?? 'null'}) for ID: $id",
        );

        final String? newAvatarLocalPath = await bounded(
          imageService.processMediaUpdate(
            ownerId: id,
            userId: id,
            mediaType: MediaType.avatar,
            oldUrl: oldProfile?.avatarUrl,
            newUrl: avatarUrl,
            settings: settings,
          ),
        );

        final String? newBannerLocalPath = await bounded(
          imageService.processMediaUpdate(
            ownerId: id,
            userId: id,
            mediaType: MediaType.banner,
            oldUrl: oldProfile?.bannerUrl,
            newUrl: bannerUrl,
            settings: settings,
          ),
        );

        finalAvatarLocalPath =
            newAvatarLocalPath ??
            (avatarUrl != null && avatarUrl == oldProfile?.avatarUrl
                ? oldProfile?.avatarLocalPath
                : null);
        finalBannerLocalPath =
            newBannerLocalPath ??
            (bannerUrl != null && bannerUrl == oldProfile?.bannerUrl
                ? oldProfile?.bannerLocalPath
                : null);

        // This is a full profile. An absent column would leave a cleared
        // field or the previous image's path in place on conflict.
        final companion = LoggedAccountsCompanion(
          id: Value(id),
          name: Value(name),
          screenName: Value(screenName),
          avatarUrl: Value(avatarUrl),
          bannerUrl: Value(bannerUrl),
          bio: Value(bio),
          location: Value(location),
          link: Value(link),
          joinTime: Value(joinTime),
          followersCount: Value(followersCount),
          followingCount: Value(followingCount),
          statusesCount: Value(statusesCount),
          mediaCount: Value(mediaCount),
          favouritesCount: Value(favouritesCount),
          listedCount: Value(listedCount),
          isVerified: Value(isVerified),
          isProtected: Value(isProtected),
          latestRawJson: Value(rawJsonString), // 存入标准化的 JSON
          avatarLocalPath: Value(finalAvatarLocalPath),
          bannerLocalPath: Value(finalBannerLocalPath),
        );

        await _database
            .into(_database.loggedAccounts)
            .insertOnConflictUpdate(companion);

        logger.i(
          "addAccount: Inserted/Replaced profile in LoggedAccounts for ID: $id",
        );

        if (diffString != null && diffString.isNotEmpty) {
          final historyCompanion = AccountProfileHistoryCompanion(
            ownerId: Value(id),
            reverseDiffJson: Value(diffString),
            timestamp: Value(DateTime.now()),
          );
          await _database
              .into(_database.accountProfileHistory)
              .insert(historyCompanion);
          logger.i(
            "addAccount: Inserted profile history into AccountProfileHistory for ID: $id",
          );
        }

        if (saveCredential) {
          previousCookie = await bounded(_secureStorage.getCookie(id));
          if (previousCookie != cookie) {
            // Do not time out the write itself: a late keychain completion
            // could otherwise overwrite the rollback or the next login.
            credentialWriteStarted = true;
            await _writeCookie(id, cookie);
          }
          if (profileTimeout != null && elapsed.elapsed >= profileTimeout) {
            throw TimeoutException('Account sign-in expired');
          }
        }
      });

      return Account(
        id: id,
        cookie: cookie,
        name: name,
        screenName: screenName,
        avatarUrl: avatarUrl,
        avatarLocalPath: finalAvatarLocalPath,
        bannerUrl: bannerUrl,
        bannerLocalPath: finalBannerLocalPath,
        bio: bio,
        location: location,
        link: link,
        joinTime: joinTime,
        followersCount: followersCount,
        followingCount: followingCount,
        statusesCount: statusesCount,
        mediaCount: mediaCount,
        favouritesCount: favouritesCount,
        isVerified: isVerified,
        isProtected: isProtected,
        listedCount: listedCount,
        latestRawJson: rawJsonString,
      );
    } catch (_) {
      if (credentialWriteStarted) await _restoreCookie(id, previousCookie);
      logger.e('Account profile transaction failed');
      throw Exception('Failed to save account data');
    }
  }

  String getCurrentQueryId(String operationName) {
    return _ref
        .read(gqlQueryIdProvider.notifier)
        .getCurrentQueryIdForDisplay(operationName);
  }

  List<String> getFeatureSwitches(String operationName) {
    return _ref
        .read(gqlQueryIdProvider.notifier)
        .getFeatureSwitches(operationName);
  }

  List<String> getFieldToggles(String operationName) {
    return _ref
        .read(gqlQueryIdProvider.notifier)
        .getFieldToggles(operationName);
  }
}
