import 'dart:io';

import 'package:autonitor/services/secure_storage_service.dart';
import 'package:autonitor/services/stale_keychain_cleanup.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  final storage = SecureStorageService();

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('autonitor_keychain_test_');
    FlutterSecureStorage.setMockInitialValues({
      'cookie_1': 'old',
      'active_account_id': '1',
    });
  });
  tearDown(() => temp.delete(recursive: true));

  test('clears credentials when the database does not exist yet', () async {
    await clearKeychainAfterReinstall(
      databaseFile: File(p.join(temp.path, 'autonitor_data.db')),
      storage: storage,
    );
    expect(await storage.getAllCookies(), isEmpty);
    expect(await storage.readActiveAccountId(), isNull);
  });

  test('keeps credentials for an existing install', () async {
    final database = File(p.join(temp.path, 'autonitor_data.db'));
    await database.writeAsString('');
    await clearKeychainAfterReinstall(databaseFile: database, storage: storage);
    expect(await storage.getAllCookies(), {'1': 'old'});
    expect(await storage.readActiveAccountId(), '1');
  });
}
