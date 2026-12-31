import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/account.dart';
import '../services/secure_storage_service.dart';
import '../repositories/account_repository.dart';
import 'package:async/async.dart';
import 'package:async_locks/async_locks.dart';
import 'package:autonitor/services/log_service.dart';

class RefreshResult {
  final String accountId;
  final bool success;
  final String? error;
  RefreshResult({required this.accountId, required this.success, this.error});
}

class ActiveAccountState {
  final Account? account;
  final bool isInitialized;
  final bool loadFailed;

  const ActiveAccountState({
    this.account,
    this.isInitialized = false,
    this.loadFailed = false,
  });

  ActiveAccountState copyWith({
    Account? account,
    bool? isInitialized,
    bool clearAccount = false,
  }) {
    return ActiveAccountState(
      account: clearAccount ? null : (account ?? this.account),
      isInitialized: isInitialized ?? this.isInitialized,
      loadFailed: loadFailed,
    );
  }
}

final accountsProvider = StateNotifierProvider<AccountsNotifier, List<Account>>(
  (ref) {
    return AccountsNotifier(ref);
  },
);

class ActiveAccountNotifier extends StateNotifier<ActiveAccountState> {
  final Ref _ref;
  late final SecureStorageService _storageService;

  ActiveAccountNotifier(this._ref) : super(const ActiveAccountState()) {
    _storageService = _ref.read(secureStorageServiceProvider);
  }

  /// 初始化状态：当 accounts 加载完成后被调用
  void initializeState(List<Account> accounts, String? activeId) {
    if (state.isInitialized) {
      logger.i("ActiveAccountNotifier: Already initialized.");
      return;
    }

    logger.i(
      "ActiveAccountNotifier: Initializing with ${accounts.length} accounts and activeId: $activeId",
    );

    if (activeId != null && accounts.isNotEmpty) {
      try {
        final initialAccount = accounts.firstWhere((acc) => acc.id == activeId);
        state = state.copyWith(account: initialAccount, isInitialized: true);
      } catch (e) {
        logger.w(
          "ActiveAccountNotifier: Stored active ID not found. Resetting.",
        );
        _resetToFirst(accounts);
      }
    } else if (accounts.isNotEmpty) {
      _resetToFirst(accounts);
    } else {
      // 关键点：即使没有账户，也要标记为已初始化，这会触发 UI 刷新
      state = state.copyWith(clearAccount: true, isInitialized: true);
    }
  }

  void _resetToFirst(List<Account> accounts) {
    final first = accounts.isNotEmpty ? accounts.first : null;
    setActive(first);
  }

  String? get _selectedId => state.account?.id;
  bool get _loadFailed => state.loadFailed;

  void _awaitAccounts({bool failed = false}) {
    if (failed && state.isInitialized) return;
    state = ActiveAccountState(loadFailed: failed);
  }

  void _publish(Account? account) {
    state = ActiveAccountState(account: account, isInitialized: true);
  }

  Future<void> setActive(Account? account) async {
    _publish(account);
    await _persist(account);
  }

  // A default selection made by the list listener may still be writing when
  // the user switches accounts or restores a database. Keep writes in order.
  final _selectionWrites = Lock();

  Future<void> _persist(Account? account) => _selectionWrites.run(
    () => account == null
        ? _storageService.deleteActiveAccountId()
        : _storageService.saveActiveAccountId(account.id),
  );

  /// 当账号列表发生变化（如删除账号）时同步更新
  void updateFromList(List<Account> newList) {
    if (!state.isInitialized) return;

    final currentAccount = state.account;
    if (currentAccount != null) {
      final exists = newList.any((acc) => acc.id == currentAccount.id);
      if (!exists) {
        _resetToFirst(newList);
      } else {
        // 更新账户实例以保持数据同步
        final updated = newList.firstWhere(
          (acc) => acc.id == currentAccount.id,
        );
        if (updated != currentAccount) {
          state = state.copyWith(account: updated);
        }
      }
    } else if (newList.isNotEmpty) {
      _resetToFirst(newList);
    }
  }
}

/// 核心状态 Provider
final activeAccountStateProvider =
    StateNotifierProvider<ActiveAccountNotifier, ActiveAccountState>((ref) {
      final notifier = ActiveAccountNotifier(ref);
      // 监听账号列表变化
      ref.listen(accountsProvider, (prev, next) {
        notifier.updateFromList(next);
      });
      return notifier;
    });

/// 兼容层：保持 activeAccountProvider 返回 Account?
/// 这样你的 home_widgets.dart 和其他地方不需要大规模改动
final activeAccountProvider = Provider<Account?>((ref) {
  return ref.watch(activeAccountStateProvider).account;
});

class AccountsNotifier extends StateNotifier<List<Account>> {
  final Ref _ref;
  late final SecureStorageService _storageService;
  late final AccountRepository _accountRepository;

  AccountsNotifier(this._ref) : super([]) {
    _storageService = _ref.read(secureStorageServiceProvider);
    _accountRepository = _ref.read(accountRepositoryProvider);
    _loadAccounts();
  }

  int _loadVersion = 0;
  bool _needsRestoreReload = false;
  String? _preferredOwner;
  bool get needsRestoreReload => _needsRestoreReload;

  Future<void> loadAccounts() {
    final selection = _ref.read(activeAccountStateProvider.notifier);
    if (selection._loadFailed) {
      selection._awaitAccounts();
    } else if (_needsRestoreReload) {
      // A refresh finishing during a restore must not supersede it.
      return Future.value();
    }
    return _loadAccounts();
  }

  Future<void> _loadAccounts({bool reportRestoreError = false}) async {
    final version = ++_loadVersion;
    try {
      final loaded = await _accountRepository.getAllAccounts();
      if (!mounted || version != _loadVersion) return;
      final selection = _ref.read(activeAccountStateProvider.notifier);
      if (_needsRestoreReload) {
        final next =
            loaded.where((a) => a.id == _preferredOwner).firstOrNull ??
            loaded.firstOrNull;
        await selection._persist(next);
        final saved = await _storageService.readActiveAccountId();
        if (!mounted || version != _loadVersion) return;
        if (saved != next?.id) {
          throw StateError('Restored account selection was not saved');
        }
        selection._publish(next);
        _preferredOwner = null;
        _needsRestoreReload = false;
      } else {
        final storedId = await _storageService.readActiveAccountId();
        if (!mounted || version != _loadVersion) return;
        selection.initializeState(loaded, storedId);
      }
      state = loaded;
    } catch (_) {
      if (!mounted || version != _loadVersion) return;
      logger.e("AccountsNotifier: Error loading accounts");
      // A refresh can keep the existing list. An initial or post-restore
      // failure must not look like a successful load of an empty database.
      _ref
          .read(activeAccountStateProvider.notifier)
          ._awaitAccounts(failed: true);
      if (reportRestoreError) rethrow;
    }
  }

  Future<void> addAccount(String cookie, {Duration? profileTimeout}) async {
    if (_needsRestoreReload) await reloadAccountsAfterRestore();
    final account = await _accountRepository.addAccount(
      cookie,
      profileTimeout: profileTimeout,
    );
    // The repository already verified this credential and committed the row.
    // Don't re-read every account after a successful add.
    _loadVersion++;
    final updated = [...state];
    final index = updated.indexWhere((a) => a.id == account.id);
    if (index < 0) {
      updated.add(account);
    } else {
      updated[index] = account;
    }
    state = updated;
  }

  Future<void> updateAccountCookie(String id, String cookie) async {
    if (cookie.trim().isEmpty) {
      throw ArgumentError.value(cookie, 'cookie', 'Cookie cannot be empty.');
    }
    final header = cookie.trim();
    await _accountRepository.updateAccountCookie(id, header);
    _loadVersion++;
    state = [
      for (final account in state)
        if (account.id == id) account.copyWith(cookie: header) else account,
    ];
  }

  /// The database has already been replaced. Never fall back to a previous
  /// database's accounts, even if an older load finishes after this one.
  Future<void> reloadAccountsAfterRestore() {
    final selection = _ref.read(activeAccountStateProvider.notifier);
    if (!_needsRestoreReload) {
      _preferredOwner = selection._selectedId;
    }
    _needsRestoreReload = true;
    selection._awaitAccounts();
    state = const [];
    return _loadAccounts(reportRestoreError: true);
  }

  Future<void> removeAccount(String id) async {
    await _accountRepository.removeAccount(id);
    _loadVersion++;
    state = state.where((account) => account.id != id).toList();
  }

  Future<List<RefreshResult>> refreshAllAccountProfiles(
    List<Account> accounts, {
    Duration? profileTimeout,
  }) async {
    final elapsed = Stopwatch()..start();
    final semaphore = Semaphore(5);
    final group = FutureGroup<RefreshResult>();
    for (final account in accounts) {
      group.add(
        Future(() async {
          await semaphore.acquire();
          try {
            // All batches share one deadline, including time in the queue.
            final remaining = profileTimeout == null
                ? null
                : profileTimeout - elapsed.elapsed;
            if (remaining != null && remaining <= Duration.zero) {
              return RefreshResult(accountId: account.id, success: false);
            }
            await _accountRepository.refreshAccountProfile(
              account,
              profileTimeout: remaining,
            );
            return RefreshResult(accountId: account.id, success: true);
          } catch (e) {
            return RefreshResult(
              accountId: account.id,
              success: false,
              error: profileTimeout == null ? e.toString() : null,
            );
          } finally {
            semaphore.release();
          }
        }),
      );
    }
    group.close();
    return await group.future;
  }
}
