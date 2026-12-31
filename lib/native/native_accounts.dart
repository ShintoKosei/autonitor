part of 'native_core.dart';

extension _AccountManagement on NativeCoreAdapter {
  Future<void> _waitForAccounts() async {
    final accounts = _providers.read(accountsProvider.notifier);
    // snapshot() retries a committed restore under the adapter's write lock.
    // Other operations only see the cleared selection until then.
    if (accounts.needsRestoreReload) return;
    if (_providers.read(activeAccountStateProvider).loadFailed) {
      await accounts.loadAccounts().timeout(timeout);
    } else {
      await _wait(
        activeAccountStateProvider,
        (state) => state.isInitialized || state.loadFailed,
      );
    }
    if (_providers.read(activeAccountStateProvider).loadFailed) {
      throw const _Rejected('core_error');
    }
  }

  Account _managedAccount(String id) {
    final account = _providers
        .read(accountsProvider)
        .where((account) => account.id == id)
        .firstOrNull;
    if (account == null) throw const _Rejected('account_not_found');
    return account;
  }

  Future<NativeRefresh> _refreshAccounts() async {
    final accounts = _providers.read(accountsProvider);
    final eligible = accounts
        .where((account) => _cookieOwner(account.cookie) == account.id)
        .toList();
    return withPrivateLogValues(
      accounts.expand((a) => _secrets(a.cookie)),
      () async {
        final notifier = _providers.read(accountsProvider.notifier);
        final results = await notifier.refreshAllAccountProfiles(
          eligible,
          profileTimeout: loginTimeout,
        );
        final refreshed = {
          for (final result in results)
            if (result.success) result.accountId,
        };
        if (refreshed.isNotEmpty) {
          await notifier.loadAccounts().timeout(timeout);
          _providers.invalidate(cacheProvider);
        }
        return NativeRefresh(
          snapshot: await _snapshot(),
          failedIds: [
            for (final account in accounts)
              if (!refreshed.contains(account.id)) account.id,
          ],
        );
      },
    );
  }

  Future<String> _accountCookie(String id) async {
    final header = await _storedCookie(_managedAccount(id));
    // An old or corrupted keychain entry must never reveal another owner's
    // credential. As for a restored profile, the user can enter a replacement.
    return _cookieOwner(header) == id ? header : '';
  }

  Future<String> _storedCookie(Account account) {
    return withPrivateLogValues(_secrets(account.cookie), () async {
      final header = await _providers
          .read(secureStorageServiceProvider)
          .getCookie(account.id)
          .timeout(timeout);
      if (header == null && account.cookie.isNotEmpty) {
        throw const _Rejected('core_error');
      }
      return header ?? '';
    });
  }

  Future<CoreSnapshot> _replaceCookie(String id, String cookie) async {
    final account = _managedAccount(id);
    final header = cookie.trim();
    if (_cookieOwner(header) != id) throw const _Rejected('invalid_cookie');
    // Credentials are never part of the snapshot. Resolve it before changing
    // the keychain so a cache/history failure cannot leave a failed edit saved.
    final snapshot = await _snapshot();
    return withPrivateLogValues(
      [..._secrets(account.cookie), ..._secrets(header)],
      () async {
        try {
          await _providers
              .read(accountsProvider.notifier)
              .updateAccountCookie(account.id, header);
        } catch (_) {
          throw const _Rejected('login_failed');
        }
        return snapshot;
      },
    );
  }

  Future<CoreSnapshot> _removeAccount(String id) async {
    final account = _managedAccount(id);
    final viewing = viewingRunProvider(id);
    _providers.invalidate(viewing);
    if (await _providers.read(viewing.future).timeout(timeout) != null) {
      throw const _Rejected('history_active');
    }

    return withPrivateLogValues(_secrets(account.cookie), () async {
      final active = _providers.read(activeAccountProvider)?.id == id;
      final selection = _providers.read(activeAccountStateProvider.notifier);
      try {
        // Persist the replacement before deleting the old owner. A failed
        // selection must not strand the user on a deleted account.
        if (active) {
          final next = _providers
              .read(accountsProvider)
              .where((a) => a.id != id)
              .firstOrNull;
          if (next != null) {
            await _select(next.id);
          } else {
            await selection.setActive(null).timeout(timeout);
            final stored = await _providers
                .read(secureStorageServiceProvider)
                .readActiveAccountId()
                .timeout(timeout);
            if (stored != null) throw const _Rejected('core_error');
          }
        }
        await _providers.read(accountsProvider.notifier).removeAccount(id);
      } catch (_) {
        if (active && _providers.read(activeAccountProvider)?.id != id) {
          await selection.setActive(account).timeout(timeout);
        }
        rethrow;
      }
      if (_sessionOwner == id) {
        _sessionOwner = null;
        _session = NativeSession(status: SessionStatus.idle, stage: '');
      }
      _providers.invalidate(viewing);
      return _snapshot();
    });
  }
}
