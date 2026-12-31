import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/app_settings.dart';
import 'database.dart';
import 'file_export_service.dart';
import 'log_service.dart';

typedef BackupProgressCallback = void Function(BackupProgress progress);
typedef RestoreProgressCallback = void Function(RestoreProgress progress);

class BackupProgress {
  const BackupProgress({
    required this.completedFiles,
    required this.totalFiles,
    required this.currentFileName,
  });

  final int completedFiles;
  final int totalFiles;
  final String currentFileName;

  double? get fraction => totalFiles == 0 ? null : completedFiles / totalFiles;
}

enum RestoreStage {
  preparing,
  extracting,
  validatingDatabase,
  importingDatabase,
  replacingMedia,
}

class RestoreProgress {
  const RestoreProgress({
    required this.stage,
    this.completedFiles = 0,
    this.totalFiles = 0,
    this.currentFileName = '',
  });

  final RestoreStage stage;
  final int completedFiles;
  final int totalFiles;
  final String currentFileName;

  double? get fraction => totalFiles == 0 ? null : completedFiles / totalFiles;
}

class BackupCancellationToken {
  bool _isCancelled = false;
  final _listeners = <void Function()>[];

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    for (final listener in List<void Function()>.from(_listeners)) {
      listener();
    }
  }

  void addListener(void Function() listener) => _listeners.add(listener);

  void removeListener(void Function() listener) => _listeners.remove(listener);

  void throwIfCancelled() {
    if (_isCancelled) throw const BackupCancelledException();
  }
}

class BackupCancelledException implements Exception {
  const BackupCancelledException();

  @override
  String toString() => 'Backup cancelled.';
}

/// An export of a historical view would persist temporary relationship rows.
class BackupHistoryActiveException implements Exception {
  const BackupHistoryActiveException();

  @override
  String toString() => 'Return to the latest snapshot before backing up.';
}

class _ZipSourceFile {
  const _ZipSourceFile(this.file, this.archivePath);

  final File file;
  final String archivePath;
}

/// Creates and restores user data backups. Cookies are intentionally excluded:
/// they remain in platform secure storage and must be entered again after an
/// account database is restored on another device.
class BackupRestoreService {
  BackupRestoreService(
    this._database, {
    this.currentSettings,
    this.supportDirectory,
  });

  static const String configEntryName = 'settings.json';
  static const String databaseEntryName = 'autonitor_data.db';
  static const String manifestEntryName = 'manifest.json';
  static const String mediaDirectoryName = 'media_history';
  static const int _backupFormatVersion = 1;

  static const List<String> _databaseTables = [
    'logged_accounts',
    'account_profile_history',
    'follow_users',
    'follow_users_history',
    'change_reports',
    'media_history',
    'sync_logs',
  ];

  /// Tables introduced after the backup format was fixed. A backup made before
  /// schema v8 has no `screen_name_history`; it must stay restorable.
  static const List<String> _optionalDatabaseTables = [
    'screen_name_history',
    'history_run_links',
  ];

  final AppDatabase _database;
  final AppSettings? currentSettings;
  final Directory? supportDirectory;

  /// Each `create…Backup` writes to a [StagedFile] called [fileName] and never
  /// holds the backup in memory. The caller must dispose the result.
  Future<StagedFile> createConfigBackup(
    AppSettings settings, {
    required String fileName,
    BackupProgressCallback? onProgress,
    BackupCancellationToken? cancellationToken,
  }) => _stage(fileName, (file) async {
    cancellationToken?.throwIfCancelled();
    onProgress?.call(
      const BackupProgress(
        completedFiles: 0,
        totalFiles: 1,
        currentFileName: configEntryName,
      ),
    );
    await _writeConfig(settings, file);
    cancellationToken?.throwIfCancelled();
    onProgress?.call(
      const BackupProgress(
        completedFiles: 1,
        totalFiles: 1,
        currentFileName: configEntryName,
      ),
    );
  });

  Future<StagedFile> _stage(
    String fileName,
    Future<void> Function(File file) write,
  ) async {
    final staged = await StagedFile.create(fileName);
    try {
      await write(staged.file);
      return staged;
    } catch (_) {
      await staged.dispose();
      rethrow;
    }
  }

  // Older settings could embed credentials in an endpoint's user info,
  // query or fragment. These must not travel with an exported configuration.
  void _removeSecrets(Map<String, dynamic> config) {
    config.remove('fastApiApiKey');
    final url = config['remoteFastApiUrl'];
    if (url is! String || url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      config.remove('remoteFastApiUrl');
    }
  }

  Future<void> _writeConfig(AppSettings settings, File file) {
    final values = settings.toJson();
    _removeSecrets(values);
    return file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(values),
      flush: true,
    );
  }

  Future<AppSettings> parseConfigBackup(Uint8List bytes) async {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException(
          'The configuration root must be a JSON object.',
        );
      }
      // Old exports may include a secret. Never import it, and never forward
      // a device key to a different server selected by an imported file.
      _removeSecrets(decoded);
      if (!decoded.keys.any(AppSettings().toJson().containsKey)) {
        throw const FormatException('Unrecognized settings.');
      }
      final local = currentSettings;
      if (local != null && !decoded.containsKey('remoteFastApiUrl')) {
        decoded['remoteFastApiUrl'] = local.remoteFastApiUrl;
      }
      final restored = AppSettings.fromJson(decoded);
      return restored.copyWith(
        fastApiApiKey:
            local != null && restored.remoteFastApiUrl == local.remoteFastApiUrl
            ? local.fastApiApiKey
            : '',
      );
    } catch (_) {
      // JSON decoder errors may contain the original key or other input.
      throw const FormatException('Invalid configuration file.');
    }
  }

  Future<AppSettings> parseConfigBackupFile(File file) async {
    try {
      return await parseConfigBackup(
        Uint8List.fromList(await file.readAsBytes()),
      );
    } on FileSystemException {
      rethrow;
    } catch (_) {
      throw const FormatException('Invalid configuration file.');
    }
  }

  Future<StagedFile> createDatabaseBackup({
    required String fileName,
    BackupProgressCallback? onProgress,
    BackupCancellationToken? cancellationToken,
  }) => _stage(fileName, (file) async {
    cancellationToken?.throwIfCancelled();
    onProgress?.call(
      const BackupProgress(
        completedFiles: 0,
        totalFiles: 1,
        currentFileName: databaseEntryName,
      ),
    );
    await _createDatabaseSnapshot(file);
    cancellationToken?.throwIfCancelled();
    onProgress?.call(
      const BackupProgress(
        completedFiles: 1,
        totalFiles: 1,
        currentFileName: databaseEntryName,
      ),
    );
  });

  Future<StagedFile> createMediaBackup({
    required String fileName,
    BackupProgressCallback? onProgress,
    BackupCancellationToken? cancellationToken,
  }) => _stage(fileName, (file) async {
    logger.i('Starting media backup.');
    final files = await _mediaSourceFiles(cancellationToken);
    if (files.isEmpty) {
      // Distinguish an intentional empty backup from an unrelated ZIP. The
      // latter must never be allowed to wipe the current media directory.
      final archive = Archive()
        ..add(
          ArchiveFile.string(
            manifestEntryName,
            jsonEncode({
              'type': 'media',
              'formatVersion': _backupFormatVersion,
            }),
          ),
        );
      await file.writeAsBytes(ZipEncoder().encode(archive), flush: true);
      cancellationToken?.throwIfCancelled();
      return;
    }
    await _encodeZipInWorker(
      outputPath: file.path,
      files: files,
      onProgress: onProgress,
      cancellationToken: cancellationToken,
    );
    cancellationToken?.throwIfCancelled();
    logger.i('Media backup archive created with ${files.length} files.');
  });

  Future<StagedFile> createFullBackup(
    AppSettings settings, {
    required String fileName,
    BackupProgressCallback? onProgress,
    BackupCancellationToken? cancellationToken,
  }) => _stage(fileName, (file) async {
    logger.i('Starting full backup. Cookies are excluded.');
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'autonitor_full_backup_',
    );
    try {
      cancellationToken?.throwIfCancelled();
      final configFile = File(p.join(temporaryDirectory.path, configEntryName));
      final databaseFile = File(
        p.join(temporaryDirectory.path, databaseEntryName),
      );
      final manifestFile = File(
        p.join(temporaryDirectory.path, manifestEntryName),
      );

      onProgress?.call(
        const BackupProgress(
          completedFiles: 0,
          totalFiles: 0,
          currentFileName: configEntryName,
        ),
      );
      await _writeConfig(settings, configFile);
      cancellationToken?.throwIfCancelled();

      onProgress?.call(
        const BackupProgress(
          completedFiles: 0,
          totalFiles: 0,
          currentFileName: databaseEntryName,
        ),
      );
      await _createDatabaseSnapshot(databaseFile);
      cancellationToken?.throwIfCancelled();

      final manifest = <String, dynamic>{
        'formatVersion': _backupFormatVersion,
        'type': 'all',
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'contents': ['config', 'database', 'media'],
        'cookiesIncluded': false,
      };
      await manifestFile.writeAsString(jsonEncode(manifest));

      final mediaFiles = await _mediaSourceFiles(cancellationToken);
      final sources = <_ZipSourceFile>[
        _ZipSourceFile(configFile, configEntryName),
        _ZipSourceFile(databaseFile, databaseEntryName),
        ...mediaFiles,
        _ZipSourceFile(manifestFile, manifestEntryName),
      ];
      await _encodeZipInWorker(
        outputPath: file.path,
        files: sources,
        onProgress: onProgress,
        cancellationToken: cancellationToken,
      );
      cancellationToken?.throwIfCancelled();
      logger.i('Full backup archive created with ${sources.length} files.');
    } finally {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    }
  });

  Future<void> restoreDatabase(Uint8List bytes) async {
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'autonitor_database_restore_',
    );
    final sourceFile = File(p.join(temporaryDirectory.path, databaseEntryName));

    try {
      await sourceFile.writeAsBytes(bytes, flush: true);
      await _restoreDatabaseFile(sourceFile);
    } finally {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    }
  }

  /// Restores a database directly from the selected file. This avoids loading
  /// the entire database into Dart memory on Android.
  Future<void> restoreDatabaseFromFile(
    File sourceFile, {
    RestoreProgressCallback? onProgress,
  }) async {
    if (!await sourceFile.exists()) {
      throw const FileSystemException(
        'The selected backup file is unavailable.',
      );
    }
    onProgress?.call(
      const RestoreProgress(stage: RestoreStage.validatingDatabase),
    );
    await _restoreDatabaseFile(
      sourceFile,
      onBeforeImport: () => onProgress?.call(
        const RestoreProgress(stage: RestoreStage.importingDatabase),
      ),
    );
  }

  Future<void> restoreMedia(Uint8List bytes) async {
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'autonitor_media_restore_',
    );
    try {
      final sourceFile = File(p.join(temporaryDirectory.path, 'backup.zip'));
      await sourceFile.writeAsBytes(bytes, flush: true);
      await restoreMediaFromFile(sourceFile);
    } finally {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    }
  }

  /// Extracts media in a worker isolate and copies it from disk afterwards.
  /// Keeping archive entries on disk prevents a full media backup from being
  /// decompressed into the UI isolate at once.
  Future<void> restoreMediaFromFile(
    File sourceFile, {
    RestoreProgressCallback? onProgress,
  }) async {
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'autonitor_media_restore_',
    );
    try {
      final extracted = await _extractBackupArchiveInWorker(
        sourcePath: sourceFile.path,
        outputDirectory: temporaryDirectory.path,
        onProgress: onProgress,
      );
      if (extracted['hasDatabase']! || extracted['hasConfig']!) {
        throw const FormatException('Expected a media-only backup.');
      }
      if (!extracted['hasMedia']!) {
        if (!extracted['hasManifest']!) {
          throw const FormatException('Missing media backup contents.');
        }
        final manifest = jsonDecode(
          await File(
            p.join(temporaryDirectory.path, manifestEntryName),
          ).readAsString(),
        );
        if (manifest is! Map<String, dynamic> ||
            manifest['type'] != 'media' ||
            manifest['formatVersion'] != _backupFormatVersion) {
          throw const FormatException('Invalid media manifest.');
        }
      }
      await _replaceMediaDirectory(
        Directory(p.join(temporaryDirectory.path, mediaDirectoryName)),
        onProgress: onProgress,
      );
    } finally {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    }
  }

  /// Restores the settings, database and media embedded in an all-data archive.
  /// Cookies are never present in the archive and are deliberately untouched.
  Future<AppSettings> restoreFullBackup(Uint8List bytes) async {
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'autonitor_full_restore_',
    );
    try {
      final sourceFile = File(p.join(temporaryDirectory.path, 'backup.zip'));
      await sourceFile.writeAsBytes(bytes, flush: true);
      return await restoreFullBackupFromFile(sourceFile);
    } finally {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    }
  }

  Future<AppSettings> restoreFullBackupFromFile(
    File sourceFile, {
    RestoreProgressCallback? onProgress,
  }) async {
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'autonitor_full_restore_',
    );
    try {
      final extracted = await _extractBackupArchiveInWorker(
        sourcePath: sourceFile.path,
        outputDirectory: temporaryDirectory.path,
        onProgress: onProgress,
      );
      if (!extracted['hasManifest']! ||
          !extracted['hasConfig']! ||
          !extracted['hasDatabase']!) {
        throw const FormatException('This is not a complete Autonitor backup.');
      }

      final manifestFile = File(
        p.join(temporaryDirectory.path, manifestEntryName),
      );
      final manifestJson = jsonDecode(await manifestFile.readAsString());
      if (manifestJson is! Map<String, dynamic> ||
          manifestJson['type'] != 'all' ||
          manifestJson['formatVersion'] != _backupFormatVersion) {
        throw const FormatException('Unsupported Autonitor backup format.');
      }

      onProgress?.call(
        const RestoreProgress(stage: RestoreStage.validatingDatabase),
      );
      final settings = await parseConfigBackupFile(
        File(p.join(temporaryDirectory.path, configEntryName)),
      );
      final databaseFile = File(
        p.join(temporaryDirectory.path, databaseEntryName),
      );

      // Validate every component before changing application data.
      await _validateDatabaseFile(databaseFile);
      await _replaceMediaDirectory(
        Directory(p.join(temporaryDirectory.path, mediaDirectoryName)),
        databaseFile: databaseFile,
        onProgress: onProgress,
      );
      return settings;
    } finally {
      if (await temporaryDirectory.exists()) {
        await temporaryDirectory.delete(recursive: true);
      }
    }
  }

  Future<void> _createDatabaseSnapshot(File backupFile) async {
    if (await _hasHistoryView('main', await _tableNames('main'))) {
      throw const BackupHistoryActiveException();
    }
    // VACUUM INTO asks SQLite to create a consistent snapshot even while the
    // application keeps its normal database connection open. SQLite does not
    // reliably support a bound parameter for this statement on every bundled
    // SQLite version, so use an escaped application-generated path instead.
    final escapedPath = backupFile.path.replaceAll("'", "''");
    await _database.customStatement("VACUUM INTO '$escapedPath'");
  }

  Future<List<_ZipSourceFile>> _mediaSourceFiles(
    BackupCancellationToken? cancellationToken,
  ) async {
    final supportDirectory =
        this.supportDirectory ?? await getApplicationSupportDirectory();
    final mediaDirectory = Directory(
      p.join(supportDirectory.path, mediaDirectoryName),
    );
    if (await FileSystemEntity.isLink(mediaDirectory.path)) {
      throw const FileSystemException('Unexpected link at media directory.');
    }
    if (!await mediaDirectory.exists()) return [];

    final files = <_ZipSourceFile>[];
    await for (final entity in mediaDirectory.list(
      recursive: true,
      followLinks: false,
    )) {
      cancellationToken?.throwIfCancelled();
      if (entity is! File) continue;
      final relativePath = p.relative(entity.path, from: supportDirectory.path);
      files.add(_ZipSourceFile(entity, relativePath));
    }
    return files;
  }

  Future<void> _encodeZipInWorker({
    required String outputPath,
    required List<_ZipSourceFile> files,
    BackupProgressCallback? onProgress,
    BackupCancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final events = ReceivePort();
    final completion = Completer<void>();
    SendPort? workerCommands;
    late final void Function() cancellationListener;

    cancellationListener = () {
      workerCommands?.send('cancel');
    };
    cancellationToken?.addListener(cancellationListener);

    final subscription = events.listen((message) {
      if (message is List) {
        if (!completion.isCompleted) {
          completion.completeError(StateError('ZIP worker failed: $message'));
        }
        return;
      }
      final event = Map<String, dynamic>.from(message as Map);
      switch (event['type']) {
        case 'ready':
          workerCommands = event['commands'] as SendPort;
          if (cancellationToken?.isCancelled == true) {
            workerCommands!.send('cancel');
          }
          break;
        case 'progress':
          final progress = BackupProgress(
            completedFiles: event['completedFiles'] as int,
            totalFiles: event['totalFiles'] as int,
            currentFileName: event['currentFileName'] as String,
          );
          onProgress?.call(progress);
          break;
        case 'complete':
          if (!completion.isCompleted) completion.complete();
          break;
        case 'cancelled':
          if (!completion.isCompleted) {
            completion.completeError(const BackupCancelledException());
          }
          break;
        case 'error':
          if (!completion.isCompleted) {
            completion.completeError(StateError(event['message'] as String));
          }
          break;
      }
    });

    try {
      await Isolate.spawn(_zipBackupWorker, {
        'events': events.sendPort,
        'outputPath': outputPath,
        'files': [
          for (final file in files)
            {'path': file.file.path, 'archivePath': file.archivePath},
        ],
      }, onError: events.sendPort);
      await completion.future;
    } finally {
      cancellationToken?.removeListener(cancellationListener);
      await subscription.cancel();
      events.close();
    }
  }

  Future<Map<String, bool>> _extractBackupArchiveInWorker({
    required String sourcePath,
    required String outputDirectory,
    RestoreProgressCallback? onProgress,
  }) async {
    final events = ReceivePort();
    final completion = Completer<Map<String, bool>>();
    final subscription = events.listen((message) {
      if (message is List) {
        if (!completion.isCompleted) {
          completion.completeError(
            StateError('Archive extraction worker failed: $message'),
          );
        }
        return;
      }
      if (message is! Map) return;
      final event = Map<String, dynamic>.from(message);
      switch (event['type']) {
        case 'progress':
          onProgress?.call(
            RestoreProgress(
              stage: RestoreStage.extracting,
              completedFiles: event['completedFiles'] as int,
              totalFiles: event['totalFiles'] as int,
              currentFileName: event['currentFileName'] as String,
            ),
          );
          break;
        case 'complete':
          if (!completion.isCompleted) {
            completion.complete(
              Map<String, bool>.from(event['extracted'] as Map),
            );
          }
          break;
        case 'error':
          if (!completion.isCompleted) {
            completion.completeError(
              FormatException(event['message'] as String),
            );
          }
          break;
      }
    });
    try {
      await Isolate.spawn(_extractBackupArchiveWorker, {
        'events': events.sendPort,
        'sourcePath': sourcePath,
        'outputDirectory': outputDirectory,
      }, onError: events.sendPort);
      return await completion.future;
    } finally {
      await subscription.cancel();
      events.close();
    }
  }

  Future<void> _replaceMediaDirectory(
    Directory staged, {
    File? databaseFile,
    RestoreProgressCallback? onProgress,
  }) async {
    final support = supportDirectory ?? await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final live = Directory(p.join(support.path, mediaDirectoryName));
    if (await FileSystemEntity.isLink(live.path)) {
      throw const FileSystemException('Unexpected link at media directory.');
    }
    final swap = await support.createTemp('.autonitor_restore_');
    final previous = Directory(p.join(swap.path, 'previous'));
    final next = Directory(p.join(swap.path, 'next'));
    var moved = false;
    var installed = false;
    var committed = false;
    try {
      // Build the replacement on the same volume before moving any live data.
      if (await staged.exists()) {
        try {
          await staged.rename(next.path);
        } on FileSystemException {
          await next.create();
          await for (final entry in staged.list(
            recursive: true,
            followLinks: false,
          )) {
            if (entry is! File) continue;
            final target = File(
              p.join(next.path, p.relative(entry.path, from: staged.path)),
            );
            await target.parent.create(recursive: true);
            await entry.copy(target.path);
          }
        }
      } else {
        await next.create();
      }

      Future<void> install() async {
        onProgress?.call(
          const RestoreProgress(stage: RestoreStage.replacingMedia),
        );
        if (await live.exists()) {
          await live.rename(previous.path);
          moved = true;
        }
        await next.rename(live.path);
        installed = true;
      }

      if (databaseFile == null) {
        await install();
      } else {
        onProgress?.call(
          const RestoreProgress(stage: RestoreStage.importingDatabase),
        );
        // A failed media swap aborts SQLite import. If commit itself fails,
        // put the original media directory back as well.
        await _restoreDatabaseFile(
          databaseFile,
          skipValidation: true,
          beforeCommit: install,
        );
      }
      committed = true;
    } catch (_) {
      if (installed) await live.rename(next.path);
      if (moved) {
        await previous.rename(live.path);
        moved = false;
      }
      rethrow;
    } finally {
      // Keep the old directory recoverable if its rollback rename failed.
      if (committed || !moved) await swap.delete(recursive: true);
    }
  }

  Future<void> _restoreDatabaseFile(
    File sourceFile, {
    bool skipValidation = false,
    void Function()? onBeforeImport,
    Future<void> Function()? beforeCommit,
  }) async {
    if (!skipValidation) await _validateDatabaseFile(sourceFile);
    onBeforeImport?.call();
    await _database.customStatement('ATTACH DATABASE ? AS restore_source', [
      sourceFile.path,
    ]);
    try {
      final sourceTables = await _tableNames('restore_source');
      final wasViewing = await _hasHistoryView('restore_source', sourceTables);
      await _database.transaction(() async {
        await _database.resetHistoryForRestore();
        // Child tables must be cleared before their referenced account rows.
        for (final table in [
          ..._optionalDatabaseTables,
          ..._databaseTables.reversed,
        ]) {
          await _database.customStatement('DELETE FROM main.$table');
        }
        for (final table in [
          ..._databaseTables,
          ..._optionalDatabaseTables.where(sourceTables.contains),
        ]) {
          await _database.customStatement(
            await _copyTableStatement(table, wasViewing: wasViewing),
          );
        }
        if (!sourceTables.contains('screen_name_history')) {
          // Same backfill the v8 migration runs, so former usernames stay
          // searchable after restoring an older backup.
          await _database.customStatement(
            AppDatabase.screenNameHistoryBackfillSql,
          );
        }
        await beforeCommit?.call();
      });
    } finally {
      // COMMIT already decided which media directory belongs to the database.
      // A cleanup failure must not roll back just the files or mask an import error.
      try {
        await _database.customStatement('DETACH DATABASE restore_source');
      } catch (_) {
        logger.w('Could not detach the backup database after restore.');
      }
    }
  }

  /// Copies by column name. `SELECT *` is positional, and the physical column
  /// order differs between fresh installs (declaration order) and upgraded ones
  /// (`ALTER TABLE ADD COLUMN` always appends).
  Future<String> _copyTableStatement(
    String table, {
    required bool wasViewing,
  }) async {
    final columns = (await _tableColumns(
      'main',
      table,
    )).map((column) => '"$column"').join(', ');
    final copy =
        'INSERT INTO main.$table ($columns) '
        'SELECT $columns FROM restore_source.$table';
    if (table != 'follow_users' || !wasViewing) return copy;
    // Older exports could capture the temporary view. The backup table, not
    // that view, contains the latest rows for the affected owners.
    final owners = "(${_viewOwners('restore_source')})";
    return '$copy WHERE owner_id NOT IN $owners '
        'UNION ALL SELECT $columns FROM restore_source.follow_users_view_backup '
        'WHERE owner_id IN $owners';
  }

  Future<void> _validateDatabaseFile(File sourceFile) async {
    final input = await sourceFile.open();
    try {
      if (String.fromCharCodes(await input.read(16)) != 'SQLite format 3\x00') {
        throw const FormatException('Invalid database backup.');
      }
    } finally {
      await input.close();
    }
    await _database.customStatement('ATTACH DATABASE ? AS validation_source', [
      sourceFile.path,
    ]);
    try {
      final tables = await _tableNames('validation_source');
      if (!_databaseTables.every(tables.contains)) {
        throw const FormatException(
          'The selected database is not an Autonitor backup.',
        );
      }
      final wasViewing = await _hasHistoryView('validation_source', tables);
      if (wasViewing && !tables.contains('follow_users_view_backup')) {
        throw const FormatException('Missing latest relationship rows.');
      }
      for (final table in [
        ..._databaseTables,
        ..._optionalDatabaseTables.where(tables.contains),
        if (wasViewing) 'follow_users_view_backup',
        if (wasViewing) 'history_view_state',
      ]) {
        final currentColumns = switch (table) {
          'history_run_links' => const ['anchor', 'run_id'],
          'history_view_state' => const ['owner_id', 'run_id'],
          'follow_users_view_backup' => await _tableColumns(
            'main',
            'follow_users',
          ),
          _ => await _tableColumns('main', table),
        };
        final sourceColumns = await _tableColumns('validation_source', table);
        if (currentColumns.length != sourceColumns.length ||
            !currentColumns.toSet().containsAll(sourceColumns)) {
          throw const FormatException(
            'The selected database is incompatible with this app version.',
          );
        }
      }
      if (wasViewing) {
        final invalidView = await _database
            .customSelect(
              'SELECT 1 FROM validation_source.history_view_state s '
              'JOIN validation_source.logged_accounts a ON a.id=s.owner_id '
              'LEFT JOIN validation_source.sync_logs l ON l.owner_id=s.owner_id AND l.run_id=s.run_id '
              'WHERE l.id IS NULL LIMIT 1',
            )
            .getSingleOrNull();
        if (invalidView != null) {
          throw const FormatException('Missing historical snapshot.');
        }
        final missing = await _database
            .customSelect(
              'SELECT 1 FROM validation_source.follow_users u '
              'JOIN validation_source.history_view_state s ON s.owner_id=u.owner_id '
              'JOIN validation_source.logged_accounts a ON a.id=s.owner_id '
              'LEFT JOIN validation_source.follow_users_view_backup b '
              'ON b.owner_id=u.owner_id AND b.user_id=u.user_id '
              'WHERE b.user_id IS NULL LIMIT 1',
            )
            .getSingleOrNull();
        if (missing != null) {
          throw const FormatException('Incomplete latest snapshot.');
        }
      }
      if (tables.contains('history_run_links')) {
        final broken = await _database
            .customSelect(
              'SELECT 1 FROM validation_source.history_run_links h '
              'LEFT JOIN validation_source.sync_logs l ON h.anchor=l.id '
              'WHERE l.id IS NULL LIMIT 1',
            )
            .getSingleOrNull();
        if (broken != null) {
          throw const FormatException('Missing history anchor.');
        }
      }
    } finally {
      await _database.customStatement('DETACH DATABASE validation_source');
    }
  }

  // Older versions left temporary views behind when an account was removed.
  // They have no owner to switch back and must not affect any other account.
  String _viewOwners(String schema) =>
      'SELECT s.owner_id FROM $schema.history_view_state s '
      'JOIN $schema.logged_accounts a ON a.id=s.owner_id';

  Future<bool> _hasHistoryView(String schema, Set<String> tables) async =>
      tables.contains('history_view_state') &&
      await _database
              .customSelect('${_viewOwners(schema)} LIMIT 1')
              .getSingleOrNull() !=
          null;

  Future<Set<String>> _tableNames(String database) async {
    final rows = await _database
        .customSelect(
          "SELECT name FROM $database.sqlite_master WHERE type = 'table'",
        )
        .get();
    return rows.map((row) => row.read<String>('name')).toSet();
  }

  Future<List<String>> _tableColumns(String database, String table) async {
    final rows = await _database
        .customSelect('PRAGMA $database.table_info($table)')
        .get();
    return rows.map((row) => row.read<String>('name')).toList();
  }
}

/// Extracts only the files used by Autonitor. This runs in a dedicated isolate
/// so ZIP decompression neither blocks rendering nor retains every media entry
/// in the UI isolate's heap.
Map<String, bool> _extractBackupArchiveToDirectory(
  String sourcePath,
  String outputDirectory,
  void Function(int completedFiles, int totalFiles, String currentFileName)?
  onProgress,
) {
  final sourceFile = File(sourcePath);
  if (!sourceFile.existsSync()) {
    throw const FileSystemException('The selected backup file is unavailable.');
  }

  final outputRoot = Directory(outputDirectory)..createSync(recursive: true);
  final input = InputFileStream(sourcePath);
  Archive? archive;
  final extracted = <String, bool>{
    'hasManifest': false,
    'hasConfig': false,
    'hasDatabase': false,
    'hasMedia': false,
  };

  try {
    archive = ZipDecoder().decodeStream(input, verify: true);
    // The original media exporter emitted a bare end-of-central-directory
    // record for an empty library. Accept only that exact legacy encoding.
    if (archive.files.isEmpty && sourceFile.lengthSync() == 22) {
      final record = sourceFile.readAsBytesSync();
      extracted['hasMedia'] =
          record.buffer.asByteData().getUint32(0, Endian.little) ==
              0x06054b50 &&
          record.skip(4).every((byte) => byte == 0);
    }
    final files = <(ArchiveFile, String)>[];
    final paths = <String>{};
    for (final entry in archive.files) {
      if (entry.isSymbolicLink) {
        throw const FormatException('Unexpected archive link.');
      }
      if (!entry.isFile) continue;
      final relativePath = _archiveEntryRelativePath(entry.name);
      if (relativePath == null) continue;
      if (!paths.add(relativePath)) {
        throw const FormatException('Duplicate archive entry.');
      }
      files.add((entry, relativePath));
    }

    for (var index = 0; index < files.length; index++) {
      final (entry, relativePath) = files[index];
      onProgress?.call(index, files.length, relativePath);
      if (relativePath == BackupRestoreService.manifestEntryName) {
        extracted['hasManifest'] = true;
      } else if (relativePath == BackupRestoreService.configEntryName) {
        extracted['hasConfig'] = true;
      } else if (relativePath == BackupRestoreService.databaseEntryName) {
        extracted['hasDatabase'] = true;
      } else {
        extracted['hasMedia'] = true;
      }

      final target = File(p.join(outputRoot.path, relativePath));
      target.parent.createSync(recursive: true);
      final output = OutputFileStream(target.path);
      try {
        entry.writeContent(output);
      } finally {
        output.closeSync();
        entry.clear();
      }
      onProgress?.call(index + 1, files.length, relativePath);
    }
    return extracted;
  } catch (error) {
    if (error is FormatException || error is FileSystemException) rethrow;
    throw const FormatException('Invalid or corrupted ZIP backup.');
  } finally {
    for (final entry in archive?.files ?? const <ArchiveFile>[]) {
      entry.closeSync();
    }
    input.closeSync();
  }
}

String? _archiveEntryRelativePath(String entryName) {
  if (entryName == BackupRestoreService.manifestEntryName ||
      entryName == BackupRestoreService.configEntryName ||
      entryName == BackupRestoreService.databaseEntryName) {
    return entryName;
  }

  final normalized = p.posix.normalize(entryName);
  final claimedMediaPath = entryName.startsWith(
    '${BackupRestoreService.mediaDirectoryName}/',
  );
  final isSafeMediaPath =
      claimedMediaPath &&
      normalized == entryName &&
      normalized.startsWith('${BackupRestoreService.mediaDirectoryName}/') &&
      !normalized.contains('../') &&
      !p.posix.isAbsolute(normalized) &&
      !entryName.contains('\\') &&
      !entryName.contains('\x00');
  if (claimedMediaPath && !isSafeMediaPath) {
    throw const FormatException('Unsafe media file path in backup.');
  }
  return isSafeMediaPath ? normalized : null;
}

void _extractBackupArchiveWorker(Map<String, dynamic> request) {
  final events = request['events'] as SendPort;
  try {
    final extracted = _extractBackupArchiveToDirectory(
      request['sourcePath'] as String,
      request['outputDirectory'] as String,
      (completedFiles, totalFiles, currentFileName) => events.send({
        'type': 'progress',
        'completedFiles': completedFiles,
        'totalFiles': totalFiles,
        'currentFileName': currentFileName,
      }),
    );
    events.send({'type': 'complete', 'extracted': extracted});
  } catch (error) {
    events.send({'type': 'error', 'message': error.toString()});
  }
}

/// Runs outside Flutter's UI isolate so ZIP compression cannot block progress
/// rendering or cancellation taps. The worker checks for cancellation between
/// files, which also keeps its archive output in a valid state until discarded.
Future<void> _zipBackupWorker(Map<String, dynamic> request) async {
  final events = request['events'] as SendPort;
  final commandPort = ReceivePort();
  var cancelled = false;
  final commandSubscription = commandPort.listen((message) {
    if (message == 'cancel') cancelled = true;
  });
  events.send({'type': 'ready', 'commands': commandPort.sendPort});

  final outputPath = request['outputPath'] as String;
  final files = (request['files'] as List)
      .map((file) => Map<String, String>.from(file as Map))
      .toList();
  final encoder = ZipFileEncoder();
  var encoderCreated = false;
  var encoderClosed = false;

  try {
    encoder.create(outputPath);
    encoderCreated = true;
    for (var index = 0; index < files.length; index++) {
      if (cancelled) {
        events.send({'type': 'cancelled'});
        return;
      }
      final file = files[index];
      events.send({
        'type': 'progress',
        'completedFiles': index,
        'totalFiles': files.length,
        'currentFileName': file['archivePath']!,
      });
      await encoder.addFile(File(file['path']!), file['archivePath']);
      await Future<void>.delayed(Duration.zero);
    }
    if (cancelled) {
      events.send({'type': 'cancelled'});
      return;
    }
    await encoder.close();
    encoderClosed = true;
    events.send({'type': 'complete'});
  } catch (error, stackTrace) {
    events.send({'type': 'error', 'message': '$error\n$stackTrace'});
  } finally {
    if (encoderCreated && !encoderClosed) {
      try {
        await encoder.close();
      } catch (_) {
        // The incomplete temporary ZIP is removed by the caller.
      }
    }
    await commandSubscription.cancel();
    commandPort.close();
  }
}
