part of 'native_core_test.dart';

// Match the FileImporter copy contract. Tests create and remove only their
// own temporary directories, using an in-memory database and fake keychain.
Future<File> _importCopy(String suffix, {File? source}) async {
  final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
  final uuid = '00000000-0000-4000-8000-${stamp.substring(stamp.length - 12)}';
  final dir = Directory.fromUri(
    Directory.systemTemp.uri.resolve('autonitor_import_$uuid/'),
  );
  if (await dir.exists()) throw StateError('Import directory already exists');
  await dir.create();
  addTearDown(() => dir.delete(recursive: true));
  final file = File.fromUri(dir.uri.resolve('source.$suffix'));
  return source == null ? file : source.copy(file.path);
}

void _backupCases() {
  late Directory support;
  late _Fixture f;

  Future<File> export(ArchiveKind kind) async {
    final file = File(await f.core.createArchive(kind));
    expect(file.isAbsolute, isTrue);
    expect(await file.exists(), isTrue);
    expect(f.events.transfers.last.stage, 'backup');
    expect(f.events.transfers.last.completed, f.events.transfers.last.total);
    expect(f.events.transfers.last.total, greaterThan(0));
    return file;
  }

  Future<void> seed({String id = '101', String name = 'Saved'}) async {
    await f.db
        .into(f.db.loggedAccounts)
        .insert(LoggedAccountsCompanion.insert(id: id, name: Value(name)));
    f.storage.cookies[id] = _cookie(id);
  }

  setUp(() async {
    support = await Directory.systemTemp.createTemp('autonitor_archive_test_');
    addTearDown(() => support.delete(recursive: true));
    f = _Fixture(
      supportPath: support.path,
      loginApi: _Api(),
      storedReports: true,
    );
    f.settings.value = AppSettings(
      saveAvatarHistory: false,
      remoteFastApiUrl: 'https://one.invalid/api',
      fastApiApiKey: 'fake-local-key',
    );
    addTearDown(f.core.releaseArchive);
  });

  test('config and legacy imports never move keys between endpoints', () async {
    final file = await export(ArchiveKind.config);
    expect(file.path, endsWith('.json'));
    final bytes = await file.readAsString();
    expect(bytes, isNot(contains('fake-local-key')));
    expect(jsonDecode(bytes), isNot(contains('fastApiApiKey')));
    final copy = await _importCopy('json', source: file);
    await f.core.releaseArchive();
    await f.core.releaseArchive();
    expect(await file.parent.exists(), isFalse);
    expect(await copy.exists(), isTrue);
    Future<CoreSnapshot> importSettings(Map<String, dynamic> values) async {
      await copy.writeAsString(
        jsonEncode({...values, 'fastApiApiKey': 'legacy-file-key'}),
      );
      return f.core.restoreArchive(ArchiveKind.config, copy.path);
    }

    final same = await importSettings({
      'remoteFastApiUrl': 'https://one.invalid/api',
      'saveAvatarHistory': true,
    });
    expect(same.preferences.saveAvatars, isTrue);
    expect(f.settings.value.fastApiApiKey, 'fake-local-key');
    await importSettings({'saveBannerHistory': true});
    expect(f.settings.value.remoteFastApiUrl, 'https://one.invalid/api');
    expect(f.settings.value.fastApiApiKey, 'fake-local-key');
    await importSettings({'remoteFastApiUrl': 'https://two.invalid/api'});
    expect(f.settings.value.remoteFastApiUrl, 'https://two.invalid/api');
    expect(f.settings.value.fastApiApiKey, isEmpty);
    expect(await copy.exists(), isTrue);
    await copy.writeAsString('{"unrecognized":1}');
    await expectLater(
      f.core.restoreArchive(ArchiveKind.config, copy.path),
      _failure('invalid_archive'),
    );
    expect(f.settings.value.remoteFastApiUrl, 'https://two.invalid/api');
  });

  test(
    'only the expected importer file is readable, including on a failed import',
    () async {
      final ownExport = await export(ArchiveKind.config);
      final link = await _importCopy('json');
      await Link(link.path).create(ownExport.path);
      final wrongType = await _importCopy('db', source: ownExport);
      for (final path in [
        ownExport.path,
        link.path,
        wrongType.path,
        'source.json',
        '',
      ]) {
        await expectLater(
          f.core.restoreArchive(ArchiveKind.config, path),
          _failure('invalid_archive'),
        );
      }
      await expectLater(
        f.core.restoreArchive(ArchiveKind.database, wrongType.path),
        _failure('invalid_archive'),
      );
      expect(await ownExport.exists(), isTrue);
      expect(await wrongType.exists(), isTrue);
      expect(f.settings.value.fastApiApiKey, 'fake-local-key');
    },
  );

  test(
    'sync blocks imports and exports and export release only removes its own file',
    () async {
      await seed();
      final first = await export(ArchiveKind.config);
      final copy = await _importCopy('json', source: first);
      final second = await export(ArchiveKind.database);
      expect(await first.exists(), isFalse);
      await f.core.startSync('101', SyncPlan.fast);
      try {
        await expectLater(
          f.core.createArchive(ArchiveKind.config),
          _failure('sync_busy'),
        );
        await expectLater(
          f.core.restoreArchive(ArchiveKind.config, copy.path),
          _failure('sync_busy'),
        );
        await f.core.releaseArchive();
        expect(await second.exists(), isFalse);
        expect(await copy.exists(), isTrue);
      } finally {
        await f.core.stopSync();
      }
    },
  );

  test(
    'database restore clears viewed rows and comparisons and refreshes selected accounts',
    () async {
      await seed();
      await f.logRun(1);
      await f.logRun(2);
      await _runUser(f, '33', 'R2', follower: true, followerSort: 1);
      final saved = await export(ArchiveKind.database);
      final copy = await _importCopy('db', source: saved);
      await f.core.releaseArchive();
      await seed(id: '202', name: 'Removed by restore');
      await f.db.customStatement(
        "UPDATE logged_accounts SET name='Updated' WHERE id='101'",
      );
      await f.providers.read(accountsProvider.notifier).loadAccounts();
      final viewing = await f.core.changeRuns('101', RunOperation.view, [
        'R1',
      ], 'R2');
      expect(viewing.viewingRun, 'R1');
      final comparison = await f.core.compareRuns('101', null);
      await f.core.selectAccount('202');
      for (final kind in [ArchiveKind.database, ArchiveKind.all]) {
        await expectLater(
          f.core.createArchive(kind),
          _failure('history_active'),
        );
      }
      await f.core.selectAccount('101');
      final current = await f.core.compareRuns('101', null);
      expect(current, comparison);
      final restored = await f.core.restoreArchive(
        ArchiveKind.database,
        copy.path,
      );
      expect(restored.accounts.single.name, 'Saved');
      expect(restored.activeId, '101');
      expect(f.storage.selected, '101');
      expect(f.storage.cookies, {'101': _cookie('101'), '202': _cookie('202')});
      expect(restored.viewingRun, isNull);
      expect(
        (await f.db.getNetworkRelationships('101')).single.isFollower,
        isTrue,
      );
      expect(
        await f.db.customSelect('SELECT * FROM follow_users_view_backup').get(),
        isEmpty,
      );
      await expectLater(
        _runPage(f, current, 'gained_followers'),
        _failure('stale_runs'),
      );
      expect(
        (await f.core.compareRuns('101', null)).counts['gained_followers'],
        1,
      );
      expect(await copy.exists(), isTrue);
    },
  );

  test(
    'failed selection after restore blocks the old account until retry',
    () async {
      await seed();
      final copy = await _importCopy(
        'db',
        source: await export(ArchiveKind.database),
      );
      await seed(id: '202', name: 'Old selection');
      await f.providers.read(accountsProvider.notifier).loadAccounts();
      await f.core.selectAccount('202');
      f.storage.ignoreWrites = true;

      await expectLater(
        f.core.restoreArchive(ArchiveKind.database, copy.path),
        _failure('restore_reload_failed'),
      );
      expect((await f.db.select(f.db.loggedAccounts).get()).single.id, '101');
      expect(f.providers.read(accountsProvider), isEmpty);
      await expectLater(
        f.core.startSync('202', SyncPlan.fast),
        _failure('account_changed'),
      );
      expect(f.sync.starts, isEmpty);
      f.storage.ignoreWrites = false;
      final restored = await f.core.snapshot();
      expect(restored.activeId, '101');
      expect(restored.accounts.single.id, '101');
      expect(f.storage.selected, '101');
    },
  );

  test(
    'media export and restore only replace media and never follow external links',
    () async {
      final image = File.fromUri(
        support.uri.resolve('media_history/nested/local.jpg'),
      );
      await image.create(recursive: true);
      await image.writeAsBytes([1, 2, 3]);
      final privateFile = File.fromUri(support.uri.resolve('private'));
      await privateFile.writeAsString('keep');
      await Link.fromUri(
        support.uri.resolve('media_history/alias'),
      ).create(privateFile.path);
      final saved = await export(ArchiveKind.media);
      final archive = ZipDecoder().decodeBytes(await saved.readAsBytes());
      expect(archive.files.map((item) => item.name), [
        'media_history/nested/local.jpg',
      ]);
      final input = await _importCopy('zip', source: saved);
      await f.core.releaseArchive();
      await image.writeAsBytes([4]);
      await seed();
      final restored = await f.core.restoreArchive(
        ArchiveKind.media,
        input.path,
      );
      expect(await image.readAsBytes(), [1, 2, 3]);
      expect(await privateFile.readAsString(), 'keep');
      expect(restored.preferences.saveAvatars, isFalse);
      expect(f.settings.value.fastApiApiKey, 'fake-local-key');
      expect((await f.db.select(f.db.loggedAccounts).get()).single.id, '101');
      expect(f.events.transfers.last.stage, 'replacingMedia');
    },
  );

  test(
    'full archive restores settings, media and accounts without credentials',
    () async {
      await seed();
      final image = File.fromUri(
        support.uri.resolve('media_history/local.jpg'),
      );
      await image.create(recursive: true);
      await image.writeAsBytes([7, 8]);
      final saved = await export(ArchiveKind.all);
      final archive = ZipDecoder().decodeBytes(await saved.readAsBytes());
      final config = utf8.decode(archive.find('settings.json')!.content);
      expect(config, isNot(contains('fastApiApiKey')));
      expect(config, isNot(contains('fake-local-key')));
      expect(
        latin1.decode(archive.find('autonitor_data.db')!.content),
        isNot(contains('fake-session')),
      );
      final input = await _importCopy('zip', source: saved);
      await image.writeAsBytes([4]);
      await f.db.delete(f.db.loggedAccounts).go();
      await seed(id: '202', name: 'Current');
      await f.providers.read(accountsProvider.notifier).loadAccounts();
      await f.core.selectAccount('202');
      await f.providers
          .read(settingsProvider.notifier)
          .restoreSettings(
            f.settings.value.copyWith(
              saveAvatarHistory: true,
              fastApiApiKey: 'device-key',
            ),
          );
      f.events.transfers.clear();
      final snapshot = await f.core.restoreArchive(ArchiveKind.all, input.path);
      expect(snapshot.activeId, '101');
      expect(f.storage.selected, '101');
      expect(snapshot.preferences.saveAvatars, isFalse);
      expect(f.settings.value.fastApiApiKey, 'device-key');
      expect(await image.readAsBytes(), [7, 8]);
      expect(
        f.events.transfers.map((e) => e.stage),
        containsAllInOrder([
          'preparing',
          'extracting',
          'validatingDatabase',
          'importingDatabase',
          'replacingMedia',
        ]),
      );
      expect(f.events.transfers.toString(), isNot(contains('local.jpg')));
      expect(f.events.transfers.toString(), isNot(contains(support.path)));
    },
  );

  test(
    'a cancelled backup releases its lock and does not affect the next export',
    () async {
      await f.core.snapshot();
      final pending = f.core.createArchive(ArchiveKind.media);
      final cancelled = expectLater(pending, _failure('backup_cancelled'));
      await Future<void>.delayed(Duration.zero);
      await f.core.cancelArchive();
      await cancelled;
      await f.core.cancelArchive();
      final file = await export(ArchiveKind.config);
      await f.core.releaseArchive();
      expect(await file.exists(), isFalse);
    },
  );
}
