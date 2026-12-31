import '../models/sync_progress.dart';

/// Turns sync events into one fraction that never goes backwards.
///
/// iOS ends continued background tasks that seem stuck, and a rate-limit wait
/// lasts up to 15 minutes. A tenth of the bar is therefore reserved for waits
/// and filled by the time that has really passed.
class SyncProgressMeter {
  static const _waitShare = 0.1;

  /// Rough share of a sync's duration at which each stage starts and ends.
  static const _stages = <SyncStage, (double, double)>{
    SyncStage.preparing: (0, 0.01),
    SyncStage.initializingServices: (0.01, 0.03),
    SyncStage.refreshingProfile: (0.03, 0.04),
    SyncStage.loadingExistingData: (0.04, 0.05),
    SyncStage.fetchingNetwork: (0.05, 0.75),
    SyncStage.analyzingChanges: (0.75, 0.85),
    SyncStage.downloadingMedia: (0.85, 0.95),
    SyncStage.savingResults: (0.95, 0.98),
    SyncStage.finalizing: (0.98, 1),
    SyncStage.completed: (1, 1),
  };

  double _work = 0;
  double _finishedWaits = 0;
  double _currentWait = 0;
  final _lists = <SyncStep, double>{};

  double get fraction =>
      _work * (1 - _waitShare) + _finishedWaits + _currentWait;

  void update(SyncProgress progress) {
    final range = _stages[progress.stage];
    if (range == null) return; // failed / stopped
    final (start, end) = range;
    final value = start + (end - start) * _within(progress);
    if (value > _work) _work = value;
  }

  double _within(SyncProgress progress) {
    final items = progress.itemFraction ?? 0;
    if (progress.stage != SyncStage.fetchingNetwork) return items;
    // Both lists load at the same time (first half), then profiles (second).
    if (progress.step == SyncStep.enrichingProfiles) return 0.5 + items / 2;
    final step = progress.step;
    if (step != null) _lists[step] = items;
    return ((_lists[SyncStep.fetchingFollowers] ?? 0) +
            (_lists[SyncStep.fetchingFollowing] ?? 0)) /
        4;
  }

  /// [elapsed] is how much of the current wait has passed, from 0 to 1. Each
  /// wait may use half of what is left, so any number of waits fits.
  void updateWait(double elapsed) {
    final value =
        (_waitShare - _finishedWaits) / 2 * elapsed.clamp(0.0, 1.0);
    if (value > _currentWait) _currentWait = value;
  }

  void finishWait() {
    _finishedWaits += _currentWait;
    _currentWait = 0;
  }
}
