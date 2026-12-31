import '../models/sync_progress.dart';

/// Turns sync events into one fraction that never goes backwards.
///
/// iOS ends continued background tasks that seem stuck, and a rate-limit wait
/// lasts up to 15 minutes. A tenth of the bar is therefore reserved for waits
/// and filled by the time that has really passed.
class SyncProgressMeter {
  static const _waitShare = 0.1;

  /// Only stages emitted by DataProcessor, in pipeline order. Profile refresh
  /// and reading the local relationships now run alongside initialization.
  static const _stages = <SyncStage, (double, double)>{
    SyncStage.preparing: (0, 0.01),
    SyncStage.initializingServices: (0.01, 0.05),
    SyncStage.fetchingNetwork: (0.05, 0.75),
    SyncStage.analyzingChanges: (0.75, 0.85),
    SyncStage.downloadingMedia: (0.85, 0.95),
    SyncStage.savingResults: (0.95, 0.98),
    SyncStage.finalizing: (0.98, 1),
  };
  static final stages = List<String>.unmodifiable(
    _stages.keys.map((stage) => stage.name),
  );

  double _work = 0;
  double _finishedWaits = 0;
  double _currentWait = 0;
  final _lists = <SyncStep, double>{};
  SyncProgress _current = const SyncProgress(stage: SyncStage.preparing);
  int _stageIndex = 0;
  bool _complete = false;

  SyncProgress get current => _current;
  int get stageIndex => _stageIndex;

  double get fraction => _complete
      ? 1.0
      : (_work * (1 - _waitShare) + _finishedWaits + _currentWait).clamp(
          0.0,
          0.99,
        );

  void update(SyncProgress progress) {
    if (progress.stage == SyncStage.completed) {
      _complete = true;
      return;
    }
    final range = _stages[progress.stage];
    if (range == null || _complete) return;
    // The parallel query-ID lookup can finish after follower pages arrive.
    // Keep the last active step, its counters and its batch together.
    final index = stages.indexOf(progress.stage.name);
    if (index < _stageIndex) return;
    _stageIndex = index;
    _current = progress;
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
    final value = (_waitShare - _finishedWaits) / 2 * elapsed.clamp(0.0, 1.0);
    if (value > _currentWait) _currentWait = value;
  }

  void finishWait() {
    _finishedWaits += _currentWait;
    _currentWait = 0;
  }
}
