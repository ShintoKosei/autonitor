import 'package:autonitor/core/sync_progress_meter.dart';
import 'package:autonitor/models/sync_progress.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  SyncProgress fetch(SyncStep step, int done) => SyncProgress(
    stage: SyncStage.fetchingNetwork,
    step: step,
    completedItems: done,
    totalItems: 100,
  );

  test('never goes backwards when two lists report alternately', () {
    final meter = SyncProgressMeter();
    var last = 0.0;
    for (final event in [
      const SyncProgress(stage: SyncStage.preparing),
      fetch(SyncStep.fetchingFollowers, 90),
      fetch(SyncStep.fetchingFollowing, 10),
      fetch(SyncStep.fetchingFollowers, 100),
      const SyncProgress(stage: SyncStage.fetchingNetwork),
      fetch(SyncStep.enrichingProfiles, 1),
      const SyncProgress(stage: SyncStage.savingResults),
      const SyncProgress(stage: SyncStage.failed),
    ]) {
      meter.update(event);
      expect(meter.fraction, greaterThanOrEqualTo(last));
      last = meter.fraction;
    }
  });

  test('a wait advances with elapsed time while work stands still', () {
    final meter = SyncProgressMeter()..update(fetch(SyncStep.fetchingFollowers, 50));
    final before = meter.fraction;
    meter.updateWait(0.5);
    final half = meter.fraction;
    expect(half, greaterThan(before));
    meter.updateWait(1);
    expect(meter.fraction, greaterThan(half));
    meter.finishWait();
    expect(meter.fraction, closeTo(before + 0.05, 1e-9));
  });

  test('many waits plus all work never exceed 1', () {
    final meter = SyncProgressMeter();
    for (var i = 0; i < 50; i++) {
      meter
        ..updateWait(1)
        ..finishWait();
    }
    meter.update(const SyncProgress(stage: SyncStage.completed));
    expect(meter.fraction, lessThanOrEqualTo(1.0 + 1e-9));
    expect(meter.fraction, greaterThan(0.99));
  });
}
