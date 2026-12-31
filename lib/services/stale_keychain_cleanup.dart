import 'dart:io';

import 'log_service.dart';
import 'secure_storage_service.dart';

/// iOS keeps Keychain items after an app is deleted. A missing database means
/// this is a fresh install, so any saved cookie belongs to a previous one.
///
/// Must run before anything opens the database, because opening creates it.
Future<void> clearKeychainAfterReinstall({
  required File databaseFile,
  required SecureStorageService storage,
}) async {
  try {
    if (await databaseFile.exists()) return;
    await storage.deleteAllCookies();
    await storage.deleteActiveAccountId();
  } catch (e, s) {
    // Never block startup on this.
    logger.e('Stale Keychain cleanup failed', error: e, stackTrace: s);
  }
}
