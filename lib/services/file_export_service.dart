import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// A file waiting to be exported, alone in its own temporary directory. It
/// already carries its final name, because iOS exports under the source name.
class StagedFile {
  StagedFile._(this._directory, this.file);

  static Future<StagedFile> create(String fileName) async {
    final directory = await Directory.systemTemp.createTemp(
      'autonitor_export_',
    );
    return StagedFile._(directory, File(p.join(directory.path, fileName)));
  }

  final Directory _directory;
  final File file;

  Future<void> dispose() async {
    if (await _directory.exists()) await _directory.delete(recursive: true);
  }
}

/// Lets the user choose where to save a staged file.
class FileExportService {
  const FileExportService();

  static const _channel = MethodChannel('com.nl8526.autonitor/backup_file');

  /// Returns the destination, or null when the user cancelled. The caller still
  /// owns [staged] and must dispose it afterwards.
  Future<String?> export(StagedFile staged, {required String mimeType}) async {
    final fileName = p.basename(staged.file.path);
    if (Platform.isAndroid || Platform.isIOS) {
      // file_picker would send the whole file through a platform channel. A
      // large ZIP can make that transfer stall or crash, so the native side
      // reads the staged file directly instead.
      return _channel.invokeMethod<String>('savePreparedFile', {
        'sourcePath': staged.file.path,
        'fileName': fileName,
        'mimeType': mimeType,
      });
    }
    final saved = await FilePicker.saveFile(
      fileName: fileName,
      bytes: await staged.file.readAsBytes(),
    );
    return saved?.toFilePath();
  }
}
