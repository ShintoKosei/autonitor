part of 'native_core.dart';

// Also handle diagnostics written before the current sign-in or before a
// previous credential was replaced. Never send raw headers to the host.
final _privateHeader = RegExp(
  r'''(?:^|[\s,{?&"'])(?:set-cookie|cookie|authorization|x-api-key|api[_-]?key|fastApiApiKey|auth_token|ct0|twid|x-csrf-token)["']?\s*(?::|=|%3[dD]).*''',
  caseSensitive: false,
  multiLine: true,
);

extension _NativeLogs on NativeCoreAdapter {
  String _cleanLog(String line) =>
      redactPrivateLog(line).replaceAll(_privateHeader, ' [redacted]');

  T _protectLogs<T>(T Function() body) => withPrivateLogValues([
    _settings.fastApiApiKey,
    for (final account in _providers.read(accountsProvider))
      ..._secrets(account.cookie),
  ], body);

  Future<NativeLogPage> _logs(int since) async {
    await _initialize();
    final history = globalLogHistoryNotifier;
    return _logPage(history.lines, history.next, since);
  }

  Future<NativeLogPage> _syncLogs(String ownerId, int since) async {
    await _initialize();
    // A scheduled run may target a different account. The viewer that
    // opened it must still be able to read its final lines after completion.
    final active = _providers.read(activeAccountProvider)?.id;
    final scheduled =
        _session.scheduledOwnerId == ownerId && _syncViewer == active;
    if (_sessionOwner != ownerId || (!scheduled && active != ownerId)) {
      throw const _Rejected('account_changed');
    }
    final cursor = _providers.read(analysisServiceProvider.notifier).logCursor;
    return _logPage(_analysis.read().log, cursor, since, start: _syncLogStart);
  }

  NativeLogPage _logPage(
    List<String> lines,
    int next,
    int since, {
    int start = 0,
  }) {
    // On a new run discard the previous window, even when no new line has
    // arrived yet. An early startup failure can leave the old list intact.
    final base = next - lines.length;
    final first = start > base ? start : base;
    final skip = (since < first || since > next ? first : since) - base;
    return NativeLogPage(
      first: first,
      next: next,
      lines: skip == lines.length
          ? []
          : _protectLogs(() => lines.skip(skip).map(_cleanLog).toList()),
    );
  }

  Future<void> _clearLogs() async {
    globalLogHistoryNotifier.clearLog();
    await LogFileService.instance.clear();
  }

  Future<String> _exportLogs() async {
    await _initialize();
    await _releaseLogs();
    final disk = await LogFileService.instance.readAll();
    final full = disk.trim().isEmpty
        ? globalLogHistoryNotifier.lines.join('\n')
        : disk;
    if (full.trim().isEmpty) throw const _Rejected('empty_logs');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final staged = await StagedFile.create('autonitor_log_$stamp.log');
    try {
      await staged.file.writeAsString(
        _protectLogs(() => _cleanLog(full)),
        flush: true,
      );
      _stagedLogs = staged;
      return staged.file.path;
    } catch (_) {
      await staged.dispose();
      rethrow;
    }
  }

  Future<void> _releaseLogs() async {
    final file = _stagedLogs;
    _stagedLogs = null;
    await file?.dispose();
  }
}
