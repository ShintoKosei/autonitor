part of 'native_core.dart';

// The wire token has no owner field. Keep only the last comparison issued for
// this account and check its source against SQLite before serving any page.
class _RunCache {
  _RunCache(this.owner, this.logs, this.result)
    : lists = {
        ...result.categories,
        'gained_followers': result.gainedFollowers,
        'lost_followers': result.lostFollowers,
        'gained_following': result.gainedFollowing,
        'lost_following': result.lostFollowing,
        'profile_changed': result.profileChanged,
      };

  final String owner;
  final List<SyncLogsEntry> logs;
  final HistoryCompareResult result;
  final Map<String, List<FollowUser>> lists;

  NativeComparison get token => NativeComparison(
    fromId: result.fromRunId,
    toId: result.toRunId,
    counts: {for (final item in lists.entries) item.key: item.value.length},
  );

  bool matches(String ownerId, List<SyncLogsEntry> runs, String? viewing) =>
      owner == ownerId &&
      viewing == (result.isViewingSnapshot ? result.fromRunId : null) &&
      logs.length == runs.length &&
      runs.indexed.every((entry) => logs[entry.$1] == entry.$2);
}

final _runControlCharacters = RegExp(r'[\x00-\x1f\x7f]');

bool _validRunId(String id) =>
    id.isNotEmpty && id == id.trim() && !id.contains(_runControlCharacters);

Future<List<SyncLogsEntry>> _runLogs(AppDatabase db, String ownerId) async {
  final logs = await db.getSyncLogs(ownerId);
  // A legacy import can contain duplicates. Never let the UI pick an
  // ambiguous source or apply a command to several runs sharing one ID.
  final seen = <String>{};
  if (logs.any((log) => !_validRunId(log.runId) || !seen.add(log.runId))) {
    throw const _Rejected('stale_runs');
  }
  return logs;
}

extension _NativeRuns on NativeCoreAdapter {
  void _checkRunAccess(String ownerId, {bool writing = false}) {
    _owner(ownerId);
    if ((!writing && _writing) || _running || _analysis.read().isProcessing) {
      throw const _Rejected('sync_busy');
    }
  }

  Future<List<NativeRun>> _runs(String ownerId) async {
    _checkRunAccess(ownerId);
    final logs = await _runLogs(
      _providers.read(databaseProvider),
      ownerId,
    ).timeout(timeout);
    _checkRunAccess(ownerId);
    return [
      for (final log in logs)
        NativeRun(
          id: log.runId,
          timestampMs: log.timestamp.millisecondsSinceEpoch,
          status: log.status,
        ),
    ];
  }

  Future<NativeComparison> _compareRuns(String ownerId, String? fromId) async {
    _checkRunAccess(ownerId);
    if (fromId != null && !_validRunId(fromId)) {
      throw const _Rejected('invalid_request');
    }
    final db = _providers.read(databaseProvider);
    final cache = await db
        .transaction(() async {
          final logs = await _runLogs(db, ownerId);
          final viewing = await db.viewingRunId(ownerId, readOnly: true);
          if (logs.length < 2) throw const _Rejected('comparison_unavailable');
          if (viewing != null && fromId != null && viewing != fromId) {
            throw const _Rejected('history_active');
          }
          final from = fromId ?? viewing ?? logs[1].runId;
          if (from == logs.first.runId) throw const _Rejected('run_protected');
          if (!logs.any((log) => log.runId == from)) {
            throw const _Rejected('run_not_found');
          }
          final previous = _runCache;
          if (previous != null &&
              previous.result.fromRunId == from &&
              previous.matches(ownerId, logs, viewing)) {
            return previous;
          }
          final result = await db.compareHistoryWithLatest(
            ownerId,
            fromRunId: viewing == null ? from : null,
          );
          if (result == null ||
              result.fromRunId != from ||
              result.toRunId != logs.first.runId ||
              result.isViewingSnapshot != (viewing != null)) {
            throw const _Rejected('stale_runs');
          }
          return _RunCache(ownerId, logs, result);
        })
        .timeout(timeout);
    _checkRunAccess(ownerId);
    _runCache = cache;
    return cache.token;
  }

  Future<CoreSnapshot> _changeRuns(
    String ownerId,
    RunOperation operation,
    List<String> runIds,
    String expectedLatest,
  ) async {
    _checkRunAccess(ownerId, writing: true);
    final ids = runIds.toSet();
    if (ids.isEmpty ||
        ids.length != runIds.length ||
        (operation != RunOperation.delete && ids.length != 1) ||
        !_validRunId(expectedLatest) ||
        !ids.every(_validRunId)) {
      throw const _Rejected('invalid_request');
    }

    final db = _providers.read(databaseProvider);
    // Keep validation and the complete batch in one transaction. A rejected
    // mixed selection must never delete even the otherwise eligible subset.
    // Do not release the adapter's write lock on a timer during a DB write.
    await db.transaction(() async {
      final logs = await _runLogs(db, ownerId);
      if (logs.isEmpty || logs.first.runId != expectedLatest) {
        throw const _Rejected('stale_runs');
      }
      final available = logs.map((log) => log.runId).toSet();
      if (!available.containsAll(ids)) throw const _Rejected('run_not_found');
      final viewing = await db.viewingRunId(ownerId, readOnly: true);
      if (viewing != null && !available.contains(viewing)) {
        throw const _Rejected('stale_runs');
      }
      if (operation != RunOperation.view &&
          (ids.contains(expectedLatest) || ids.contains(viewing))) {
        throw const _Rejected('run_protected');
      }
      _checkRunAccess(ownerId, writing: true);
      switch (operation) {
        case RunOperation.view:
          await db.switchToRun(ownerId: ownerId, targetRunId: ids.single);
        case RunOperation.rollback:
          await db.rollbackToRun(ownerId: ownerId, targetRunId: ids.single);
        case RunOperation.delete:
          final count = await db.deleteSyncLogs(
            ownerId: ownerId,
            runIds: ids.toList(),
          );
          if (count != ids.length) throw const _Rejected('stale_runs');
      }
      _checkRunAccess(ownerId, writing: true);
    });
    _runCache = null;
    _providers.invalidate(syncLogsProvider(ownerId));
    _providers.invalidate(viewingRunProvider(ownerId));
    _providers.invalidate(homeCompareResultProvider);
    _providers.invalidate(cacheProvider);
    _owner(ownerId);
    return _snapshot();
  }

  Future<PeoplePage> _comparisonPage(PeopleRequest request) async {
    final ownerId = request.ownerId;
    _checkRunAccess(ownerId);
    final cache = _runCache;
    if (cache == null ||
        cache.owner != ownerId ||
        cache.token != request.comparison) {
      throw const _Rejected('stale_runs');
    }
    final category = request.category?.trim() ?? '';
    final rows = cache.lists[category];
    if (rows == null) throw const _Rejected('invalid_request');
    final db = _providers.read(databaseProvider);
    final valid = await db
        .transaction(() async {
          final logs = await db.getSyncLogs(ownerId);
          final viewing = await db.viewingRunId(ownerId, readOnly: true);
          return cache.matches(ownerId, logs, viewing);
        })
        .timeout(timeout);
    if (!valid) throw const _Rejected('stale_runs');

    const size = UserPagedListState.defaultPageSize;
    final pages = rows.isEmpty ? 1 : 1 + (rows.length - 1) ~/ size;
    final page = request.page.clamp(1, pages);
    final directory = await _providers
        .read(appSupportDirProvider.future)
        .timeout(timeout);
    final media = _ProfileMedia(directory);
    final people = <NativePerson>[];
    final snapshots = <int, NativeProfile>{};
    final search = _providers.read(searchRepositoryProvider);
    final timestamp = cache.logs.first.timestamp.millisecondsSinceEpoch;
    for (final row in rows.skip((page - 1) * size).take(size)) {
      if (row.ownerId != ownerId) throw const _Rejected('stale_runs');
      // Snapshot IDs and relationship flags always come from the scoped row.
      final user = search
          .userFromRow(row)
          .copyWith(
            screenName: row.screenName,
            name: row.name,
            bio: row.bio,
            avatarUrl: row.avatarUrl,
            bannerUrl: row.bannerUrl,
          );
      final person = _person(directory, user, category: category);
      if (category == 'profile_update' || category == 'profile_changed') {
        person.change = media.change(
          cache.result.profileDiffs[row.userId],
          timestamp,
        );
      }
      media.avatar(person, user.avatarUrl);
      // The active database may still be displaying the comparison's
      // starting snapshot. Keep the detail bound to the ending snapshot.
      snapshots[people.length] = media.profile(
        user,
        const [],
        timestampMs: timestamp,
        runId: cache.result.toRunId,
        change: person.change,
      );
      people.add(person);
    }
    await media.resolve(_providers).timeout(timeout);
    _checkRunAccess(ownerId);
    if (!identical(cache, _runCache)) throw const _Rejected('stale_runs');
    return PeoplePage(
      people: people,
      snapshots: snapshots,
      hasMore: page < pages,
      page: page,
      totalCount: rows.length,
      pageCount: pages,
    );
  }
}
