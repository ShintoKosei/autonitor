part of 'native_core.dart';

String _archiveExtension(ArchiveKind kind) => switch (kind) {
  ArchiveKind.config => 'json',
  ArchiveKind.database => 'db',
  ArchiveKind.media || ArchiveKind.all => 'zip',
};

// FileImporter owns and removes the copy. Never open an arbitrary caller path
// or follow links out of the app's temporary import directory.
final _importDirectory = RegExp(
  r'^autonitor_import_[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$',
);

Future<File> _archiveSource(ArchiveKind kind, String path) async {
  const invalid = _Rejected('invalid_archive');
  if (!p.isAbsolute(path) ||
      p.normalize(path) != path ||
      path.contains('\x00')) {
    throw invalid;
  }
  final file = File(path);
  final directory = file.parent;
  try {
    if (p.basename(path) != 'source.${_archiveExtension(kind)}' ||
        !_importDirectory.hasMatch(p.basename(directory.path)) ||
        !await FileSystemEntity.identical(
          directory.parent.path,
          Directory.systemTemp.path,
        ) ||
        await FileSystemEntity.type(directory.path, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() == 0) {
      throw invalid;
    }
  } on FileSystemException {
    throw invalid;
  }
  return file;
}

extension _NativeBackups on NativeCoreAdapter {
  Future<BackupRestoreService> _archiveService(ArchiveKind kind) async {
    final includesMedia = kind == ArchiveKind.media || kind == ArchiveKind.all;
    return BackupRestoreService(
      _providers.read(databaseProvider),
      currentSettings: _settings,
      supportDirectory: includesMedia
          ? Directory(
              await _providers
                  .read(appSupportDirProvider.future)
                  .timeout(timeout),
            )
          : null,
    );
  }

  Future<void> _releaseArchive() async {
    final staged = _stagedArchive;
    _stagedArchive = null;
    await staged?.dispose();
  }

  Future<String> _createArchive(ArchiveKind kind) async {
    final token = BackupCancellationToken();
    _backupCancellation = token;
    StagedFile? staged;
    var total = 0;
    var completed = 0;
    void progress(BackupProgress value) {
      if (token.isCancelled) return;
      total = value.totalFiles;
      completed = value.completedFiles;
      _transfer('backup', completed, total);
    }

    try {
      _transfer('backup', 0, 0);
      await _releaseArchive();
      final service = await _archiveService(kind);
      token.throwIfCancelled();
      final name =
          'autonitor_${kind.name}_${DateTime.now().millisecondsSinceEpoch}.${_archiveExtension(kind)}';
      staged = await switch (kind) {
        ArchiveKind.config => service.createConfigBackup(
          _settings,
          fileName: name,
          cancellationToken: token,
          onProgress: progress,
        ),
        ArchiveKind.database => service.createDatabaseBackup(
          fileName: name,
          cancellationToken: token,
          onProgress: progress,
        ),
        ArchiveKind.media => service.createMediaBackup(
          fileName: name,
          cancellationToken: token,
          onProgress: progress,
        ),
        ArchiveKind.all => service.createFullBackup(
          _settings,
          fileName: name,
          cancellationToken: token,
          onProgress: progress,
        ),
      };
      token.throwIfCancelled();
      if (total == 0 || completed < total) {
        final count = total == 0 ? 1 : total;
        _transfer('backup', count, count);
      }
      _stagedArchive = staged;
      return staged.file.absolute.path;
    } on BackupCancelledException {
      throw const _Rejected('backup_cancelled');
    } on BackupHistoryActiveException {
      throw const _Rejected('history_active');
    } finally {
      _backupCancellation = null;
      if (staged != null && !identical(staged, _stagedArchive)) {
        await staged.dispose();
      }
    }
  }

  Future<void> _reloadArchiveAccounts() async {
    _runCache = null;
    _providers
      ..invalidate(viewingRunProvider)
      ..invalidate(syncLogsProvider)
      ..invalidate(homeCompareModeProvider)
      ..invalidate(homeCompareResultProvider)
      ..invalidate(cacheProvider)
      ..invalidate(userListProvider)
      ..invalidate(searchResultsProvider)
      ..invalidate(formerScreenNamesProvider)
      ..invalidate(localUserByScreenNameProvider)
      ..invalidate(profileHistoryProvider)
      ..invalidate(statChartProvider);
    _sessionOwner = null;
    _session = NativeSession(status: SessionStatus.idle, stage: '');
    try {
      await _providers
          .read(accountsProvider.notifier)
          .reloadAccountsAfterRestore();
    } catch (_) {
      throw const _Rejected('restore_reload_failed');
    }
  }

  Future<CoreSnapshot> _restoreArchive(ArchiveKind kind, String path) async {
    final source = await _archiveSource(kind, path);
    final service = await _archiveService(kind);
    var stage = RestoreStage.preparing;
    void progress(RestoreProgress value) {
      stage = value.stage;
      _transfer(stage.name, value.completedFiles, value.totalFiles);
    }

    _transfer(stage.name, 0, 0);
    AppSettings? restored;
    try {
      switch (kind) {
        case ArchiveKind.config:
          restored = await service.parseConfigBackupFile(source);
        case ArchiveKind.database:
          await service.restoreDatabaseFromFile(source, onProgress: progress);
        case ArchiveKind.media:
          await service.restoreMediaFromFile(source, onProgress: progress);
        case ArchiveKind.all:
          restored = await service.restoreFullBackupFromFile(
            source,
            onProgress: progress,
          );
      }
    } on FormatException {
      throw const _Rejected('invalid_archive');
    }
    final databaseChanged =
        kind == ArchiveKind.database || kind == ArchiveKind.all;
    try {
      try {
        if (databaseChanged) await _reloadArchiveAccounts();
      } finally {
        // A retry only reloads accounts. Apply the imported configuration
        // even when a temporary keychain problem prevents that first reload.
        if (restored != null) {
          final settings = restored;
          await withPrivateLogValues(
            [_settings.fastApiApiKey, settings.fastApiApiKey],
            () => _providers
                .read(settingsProvider.notifier)
                .restoreSettings(settings),
          );
        }
      }
      final snapshot = await _snapshot();
      _transfer(stage.name, 1, 1);
      return snapshot;
    } catch (_) {
      if (databaseChanged) throw const _Rejected('restore_reload_failed');
      rethrow;
    }
  }
}
