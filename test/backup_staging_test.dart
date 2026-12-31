import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:autonitor/models/app_settings.dart';
import 'package:autonitor/services/backup_restore_service.dart';
import 'package:autonitor/services/database.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory support;
  late AppDatabase db;
  late BackupRestoreService service;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('autonitor_support_test_');
    messenger.setMockMethodCallHandler(pathProvider, (_) async => support.path);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = BackupRestoreService(db);
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(pathProvider, null);
    await db.close();
    await support.delete(recursive: true);
  });

  test('config backup is staged under its final name and disposable', () async {
    final staged = await service.createConfigBackup(
      AppSettings(),
      fileName: 'autonitor_config_1.json',
    );
    expect(p.basename(staged.file.path), 'autonitor_config_1.json');
    expect(jsonDecode(await staged.file.readAsString()), isA<Map>());

    await staged.dispose();
    expect(await staged.file.parent.exists(), isFalse);
    await staged.dispose(); // idempotent
  });

  test('database backup can be restored', () async {
    await db.into(db.loggedAccounts).insert(LoggedAccountsCompanion.insert(id: 'a'));
    final staged = await service.createDatabaseBackup(fileName: 'x.db');
    addTearDown(staged.dispose);
    await db.delete(db.loggedAccounts).go();

    await service.restoreDatabaseFromFile(staged.file);
    expect((await db.select(db.loggedAccounts).get()).single.id, 'a');
  });

  test('full backup contains every component', () async {
    final media = File(p.join(support.path, 'media_history', 'a.jpg'));
    await media.create(recursive: true);
    await media.writeAsBytes([1, 2, 3]);

    final staged = await service.createFullBackup(
      AppSettings(),
      fileName: 'all.zip',
    );
    addTearDown(staged.dispose);

    final archive = ZipDecoder().decodeBytes(await staged.file.readAsBytes());
    expect(
      archive.files.map((f) => f.name),
      unorderedEquals([
        BackupRestoreService.configEntryName,
        BackupRestoreService.databaseEntryName,
        BackupRestoreService.manifestEntryName,
        'media_history/a.jpg',
      ]),
    );
  });

  test('a cancelled backup throws and leaves no staged directory', () async {
    Set<String> stagedDirectories() => Directory.systemTemp
        .listSync()
        .map((e) => p.basename(e.path))
        .where((name) => name.startsWith('autonitor_export_'))
        .toSet();
    final before = stagedDirectories();
    final token = BackupCancellationToken();

    await expectLater(
      service.createDatabaseBackup(
        fileName: 'x.db',
        cancellationToken: token,
        onProgress: (_) => token.cancel(),
      ),
      throwsA(isA<BackupCancelledException>()),
    );
    expect(stagedDirectories().difference(before), isEmpty);
  });
}
