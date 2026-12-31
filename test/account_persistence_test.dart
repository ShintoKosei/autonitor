import 'dart:async';

import 'package:autonitor/l10n/app_localizations.dart';
import 'package:autonitor/main.dart' show databaseProvider;
import 'package:autonitor/models/app_settings.dart';
import 'package:autonitor/providers/auth_provider.dart';
import 'package:autonitor/providers/media_provider.dart';
import 'package:autonitor/providers/settings_provider.dart';
import 'package:autonitor/repositories/account_repository.dart';
import 'package:autonitor/services/database.dart';
import 'package:autonitor/services/secure_storage_service.dart';
import 'package:autonitor/services/settings_service.dart';
import 'package:autonitor/services/twitter_api_service.dart';
import 'package:autonitor/ui/accounts/accounts_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _first = 'twid=u%3D101; auth_token=first; ct0=fake';
const _next = 'twid=u%3D101; auth_token=next; ct0=fake';

class _Settings extends Fake implements SettingsService {
  @override
  Future<AppSettings> loadSettings() async =>
      AppSettings(saveAvatarHistory: false);
}

class _Api extends Fake implements TwitterApiService {
  String name = 'Original';
  String? avatar;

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
  }) async => {
    'data': {
      'user': {
        'result': {
          'rest_id': userId,
          'core': {'name': name},
          if (avatar != null) 'avatar': {'image_url': avatar},
        },
      },
    },
  };
}

class _Storage extends Fake implements SecureStorageService {
  final cookies = <String, String>{};
  String? selected;
  bool unavailable = false;
  bool ignoreWrites = false;
  bool failAfterWrite = false;
  bool failRead = false;
  bool failVerification = false;
  bool failDeleteVerification = false;
  Completer<void>? selectionGate;
  final reading = Completer<void>();
  Completer<void>? writeGate;
  Completer<void>? readGate;
  final writing = Completer<void>();

  @override
  Future<Map<String, String>> getAllCookies() async {
    if (unavailable) throw StateError('Storage unavailable');
    final result = {...cookies};
    final gate = readGate;
    readGate = null;
    if (gate != null) {
      reading.complete();
      await gate.future;
    }
    return result;
  }

  @override
  Future<String?> getCookie(String id) async {
    if (failRead ||
        (failVerification && cookies[id] == _next) ||
        (failDeleteVerification && !cookies.containsKey(id))) {
      throw StateError('Credential unavailable');
    }
    return cookies[id];
  }

  @override
  Future<void> saveCookie(String id, String cookie) async {
    if (ignoreWrites) return;
    if (writeGate != null) {
      writing.complete();
      await writeGate!.future;
      writeGate = null;
    }
    cookies[id] = cookie;
    if (failAfterWrite) {
      failAfterWrite = false;
      throw StateError('Keychain write failed');
    }
  }

  @override
  Future<void> deleteCookie(String id) async => cookies.remove(id);
  @override
  Future<String?> readActiveAccountId() async => selected;
  @override
  Future<void> saveActiveAccountId(String id) async {
    if (id == '101' && selectionGate != null) await selectionGate!.future;
    selected = id;
  }

  @override
  Future<void> deleteActiveAccountId() async => selected = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer container;
  late _Storage storage;
  late _Api api;
  late AccountRepository repository;
  late AccountsNotifier accounts;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    storage = _Storage();
    api = _Api();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        appSupportDirProvider.overrideWith((_) async => '/app/Support'),
        settingsServiceProvider.overrideWithValue(_Settings()),
        secureStorageServiceProvider.overrideWithValue(storage),
        twitterApiServiceProvider.overrideWithValue(api),
      ],
    );
    addTearDown(db.close);
    addTearDown(container.dispose);
    container.read(settingsProvider);
    repository = container.read(accountRepositoryProvider);
    accounts = container.read(accountsProvider.notifier);
    await accounts.loadAccounts();
  });

  test(
    'a failed manual edit restores the cookie before updating the list',
    () async {
      await accounts.addAccount(_first);
      storage.failVerification = true;
      await expectLater(
        accounts.updateAccountCookie('101', _next),
        throwsStateError,
      );
      expect(storage.cookies['101'], _first);
      expect(container.read(accountsProvider).single.cookie, _first);
    },
  );

  test(
    'a failed delete verification restores the cookie and profile',
    () async {
      await accounts.addAccount(_first);
      storage.failDeleteVerification = true;
      await expectLater(accounts.removeAccount('101'), throwsException);
      expect(storage.cookies['101'], _first);
      expect(container.read(activeAccountProvider)?.id, '101');
      expect((await db.select(db.loggedAccounts).getSingle()).id, '101');
    },
  );

  test('a failed SQLite commit restores a deleted credential', () async {
    await accounts.addAccount(_first);
    await db.customStatement('PRAGMA foreign_keys = ON');
    await db.customStatement(
      'CREATE TABLE dependent (owner TEXT REFERENCES logged_accounts(id) '
      'DEFERRABLE INITIALLY DEFERRED)',
    );
    await db.customStatement("INSERT INTO dependent VALUES ('101')");
    await expectLater(accounts.removeAccount('101'), throwsException);
    expect(storage.cookies['101'], _first);
    expect((await db.select(db.loggedAccounts).getSingle()).id, '101');
  });

  test(
    'upserts clear removed fields and keep only matching image paths',
    () async {
      await db
          .into(db.loggedAccounts)
          .insert(
            LoggedAccountsCompanion.insert(
              id: '101',
              avatarUrl: const Value('old-avatar'),
              avatarLocalPath: const Value('avatar.png'),
              bannerUrl: const Value('old-banner'),
              bannerLocalPath: const Value('banner.png'),
              bio: const Value('old bio'),
              link: const Value('old link'),
            ),
          );
      api.avatar = 'old-avatar';
      await accounts.addAccount(_first);
      final updated = await db.select(db.loggedAccounts).getSingle();
      expect(updated.avatarLocalPath, 'avatar.png');
      expect(updated.bannerUrl, isNull);
      expect(updated.bannerLocalPath, isNull);
      expect(updated.bio, isNull);
      expect(updated.link, isNull);
      api.avatar = 'new-avatar';
      await accounts.addAccount(_first);
      expect(container.read(activeAccountProvider)?.avatarLocalPath, isNull);
      expect(
        (await db.select(db.loggedAccounts).getSingle()).avatarLocalPath,
        isNull,
      );
    },
  );

  test('a stale refresh cannot reintroduce a removed account', () async {
    await accounts.addAccount(_first);
    final gate = storage.readGate = Completer<void>();
    final stale = accounts.loadAccounts();
    await storage.reading.future;
    await accounts.removeAccount('101');
    gate.complete();
    await stale;
    expect(container.read(accountsProvider), isEmpty);
    expect(container.read(activeAccountProvider), isNull);
  });

  test('an ignored credential write cannot create a profile', () async {
    storage.ignoreWrites = true;
    await expectLater(accounts.addAccount(_first), throwsException);
    expect(await db.select(db.loggedAccounts).get(), isEmpty);
    expect(container.read(accountsProvider), isEmpty);
    expect(container.read(activeAccountProvider), isNull);
    expect(storage.cookies, isEmpty);
  });

  test('a failing replacement restores cookie, profile and history', () async {
    await accounts.addAccount(_first);
    api.name = 'Uncommitted';
    storage.failAfterWrite = true;
    await expectLater(accounts.addAccount(_next), throwsException);
    expect(storage.cookies['101'], _first);
    expect((await db.select(db.loggedAccounts).getSingle()).name, 'Original');
    expect(await db.select(db.accountProfileHistory).get(), isEmpty);
    expect(container.read(activeAccountProvider)?.cookie, _first);
  });

  test(
    'an unreadable previous credential is never treated as absent',
    () async {
      storage.cookies['101'] = _first;
      storage.failRead = true;
      await expectLater(accounts.addAccount(_next), throwsException);
      expect(storage.cookies['101'], _first);
      expect(await db.select(db.loggedAccounts).get(), isEmpty);
    },
  );

  test(
    'an overdue credential write settles before rollback and retry',
    () async {
      storage.writeGate = Completer<void>();
      final pending = repository.addAccount(
        _first,
        profileTimeout: const Duration(milliseconds: 150),
      );
      final failed = expectLater(pending, throwsException);
      await storage.writing.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      storage.writeGate!.complete();
      await failed;
      expect(storage.cookies, isEmpty);
      expect(await db.select(db.loggedAccounts).get(), isEmpty);
      await accounts.addAccount(_next);
      expect(storage.cookies['101'], _next);
    },
  );

  test(
    'failed credential verification restores the original account',
    () async {
      await accounts.addAccount(_first);
      api.name = 'Unverified';
      storage.failVerification = true;
      await expectLater(accounts.addAccount(_next), throwsException);
      expect(storage.cookies['101'], _first);
      expect((await db.select(db.loggedAccounts).getSingle()).name, 'Original');
      expect(await db.select(db.accountProfileHistory).get(), isEmpty);
      expect(container.read(activeAccountProvider)?.cookie, _first);
    },
  );

  test(
    'ordinary read failure keeps the active account and credentials',
    () async {
      await accounts.addAccount(_first);
      storage.unavailable = true;
      await accounts.loadAccounts();
      expect(container.read(activeAccountProvider)?.cookie, _first);
      expect(container.read(accountsProvider).single.id, '101');
      expect(accounts.needsRestoreReload, isFalse);
    },
  );

  test(
    'a delayed default selection cannot overwrite the restored owner',
    () async {
      storage.selectionGate = Completer<void>();
      await accounts.addAccount(_first);
      await db.delete(db.loggedAccounts).go();
      await db
          .into(db.loggedAccounts)
          .insert(LoggedAccountsCompanion.insert(id: '202'));
      final restoring = accounts.reloadAccountsAfterRestore();
      await pumpEventQueue();
      storage.selectionGate!.complete();
      await restoring;
      expect(storage.selected, '202');
      expect(container.read(activeAccountProvider)?.id, '202');
    },
  );

  test('a failed restore discards stale and in-flight account lists', () async {
    await accounts.addAccount(_first);
    final gate = storage.readGate = Completer<void>();
    final older = accounts.loadAccounts();
    await storage.reading.future.timeout(const Duration(seconds: 2));
    await db.delete(db.loggedAccounts).go();
    await db
        .into(db.loggedAccounts)
        .insert(LoggedAccountsCompanion.insert(id: '202'));
    storage.unavailable = true;
    await expectLater(accounts.reloadAccountsAfterRestore(), throwsStateError);
    gate.complete();
    await older;
    expect(container.read(activeAccountProvider), isNull);
    expect(container.read(accountsProvider), isEmpty);
    expect(container.read(activeAccountStateProvider).loadFailed, isTrue);
    storage.unavailable = false;
    await accounts.loadAccounts();
    expect(container.read(activeAccountStateProvider).loadFailed, isFalse);
    expect(accounts.needsRestoreReload, isFalse);
    expect(container.read(activeAccountProvider)?.id, '202');
    expect(storage.selected, '202');
    expect(storage.cookies['101'], _first);
  });

  testWidgets(
    'Flutter offers a retry after restore and handles delete errors',
    (tester) async {
      await accounts.addAccount(_first);
      storage.unavailable = true;
      await expectLater(
        accounts.reloadAccountsAfterRestore(),
        throwsStateError,
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AccountsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
        tester.element(find.byType(AccountsPage)),
      )!;
      expect(find.text(l10n.account_load_failed), findsOneWidget);
      expect(find.text(l10n.no_accounts_added), findsNothing);
      storage.unavailable = false;
      await tester.tap(find.text(l10n.refresh));
      await tester.pumpAndSettle();
      expect(find.text('Original'), findsOneWidget);
      storage.failDeleteVerification = true;
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, l10n.delete));
      await tester.pumpAndSettle();
      expect(find.text(l10n.account_delete_failed), findsOneWidget);
      expect(find.text('Original'), findsOneWidget);
      expect(storage.cookies['101'], _first);
    },
  );
}
