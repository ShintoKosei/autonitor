import 'dart:async';

import 'package:autonitor/main.dart';
import 'package:autonitor/providers/analysis_provider.dart';
import 'package:autonitor/services/database.dart';
import 'package:autonitor/services/ios_sync_session.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSession extends IosSyncSession {
  final calls = <String>[];
  DateTime? scheduledReset;
  late void Function(bool) setContinued;
  final fractions = <double>[];

  @override
  bool get isSupported => true;
  @override
  void listen(void Function(bool isContinued) onContinuedChanged) =>
      setContinued = onContinuedChanged;
  @override
  Future<void> begin({required String title, required String subtitle}) async =>
      calls.add('begin');
  @override
  Future<void> updateProgress(double fraction, String subtitle) async =>
      fractions.add(fraction);
  @override
  Future<void> end({required bool success}) async => calls.add('end');
  @override
  Future<void> setKeepAwake(bool enabled) async => calls.add('awake:$enabled');
  @override
  Future<void> requestNotificationPermission() async {}
  @override
  Future<void> showStatus(String title, String body) async =>
      calls.add('status');
  @override
  Future<void> scheduleRateLimitReset(
    DateTime resetAt,
    String title,
    String body,
  ) async => scheduledReset = resetAt;
  @override
  Future<void> cancelRateLimitReset() async => scheduledReset = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeSession session;
  late ProviderContainer container;
  late AnalysisService service;

  AnalysisStatus status() => container.read(analysisServiceProvider).status;
  void background() =>
      service.didChangeAppLifecycleState(AppLifecycleState.paused);
  void foreground() =>
      service.didChangeAppLifecycleState(AppLifecycleState.resumed);

  /// Whether a checkpoint lets the worker through right now.
  Future<bool> passes(Future<void> checkPoint) async {
    var done = false;
    unawaited(checkPoint.then((_) => done = true, onError: (_) => done = true));
    await pumpEventQueue();
    return done;
  }

  setUp(() {
    session = _FakeSession();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        iosSyncSessionProvider.overrideWithValue(session),
      ],
    );
    addTearDown(db.close);
    addTearDown(container.dispose);
    service = container.read(analysisServiceProvider.notifier);
    service.debugStartRun();
  });

  test(
    'the gate holds workers in the background and releases on resume',
    () async {
      expect(await passes(service.debugCheckPoint()), isTrue);

      background();
      final worker = service.debugCheckPoint();
      expect(await passes(worker), isFalse);
      expect(status(), AnalysisStatus.running); // the UI shows no user pause

      foreground();
      expect(await passes(worker), isTrue);
    },
  );

  test('brief interruptions do not close the gate', () async {
    service.didChangeAppLifecycleState(AppLifecycleState.inactive);
    service.didChangeAppLifecycleState(AppLifecycleState.hidden);
    expect(await passes(service.debugCheckPoint()), isTrue);
  });

  test('a user pause survives background and resume', () async {
    service.togglePause();
    final worker = service.debugCheckPoint();
    expect(await passes(worker), isFalse);
    expect(status(), AnalysisStatus.paused);

    background();
    foreground();
    expect(await passes(worker), isFalse);
    expect(status(), AnalysisStatus.paused);

    service.togglePause();
    expect(await passes(worker), isTrue);
  });

  test('resuming from a user pause still respects a closed gate', () async {
    service.togglePause();
    final worker = service.debugCheckPoint();
    await pumpEventQueue();
    background();
    service.togglePause();
    expect(await passes(worker), isFalse);
    foreground();
    expect(await passes(worker), isTrue);
  });

  test('stop releases every gated worker with the stop error', () async {
    background();
    final workers = [service.debugCheckPoint(), service.debugCheckPoint()];
    final expectations = [
      for (final worker in workers)
        expectLater(
          worker,
          throwsA(predicate((e) => '$e'.contains('User stopped'))),
        ),
    ];
    await pumpEventQueue();

    service.stopAnalysis();
    await Future.wait(expectations);
    expect(status(), AnalysisStatus.stopped);
  });

  test('a 429 wait schedules one reminder and cancels it on resume', () async {
    final early = DateTime.now().add(const Duration(minutes: 5));
    final late = DateTime.now().add(const Duration(minutes: 9));
    for (final resetAt in [early, late]) {
      unawaited(
        service.debugWaitForRateLimit(resetAt).then((_) {}, onError: (_) {}),
      );
    }
    await pumpEventQueue();
    expect(session.scheduledReset, isNull); // visible countdown is enough

    background();
    expect(session.scheduledReset, late);

    foreground();
    expect(session.scheduledReset, isNull);
    service.stopAnalysis();
    await Future<void>.delayed(const Duration(milliseconds: 1100));
  });

  test('a shorter overlapping wait cannot clear the later countdown', () async {
    final late = DateTime.now().add(const Duration(seconds: 2));
    final longer = service.debugWaitForRateLimit(late);
    await service.debugWaitForRateLimit(DateTime.now());
    expect(container.read(analysisServiceProvider).rateLimitResetAt, late);
    background();
    expect(session.scheduledReset, late);
    foreground();
    service.stopAnalysis();
    await expectLater(longer, throwsException);
    expect(container.read(analysisServiceProvider).rateLimitResetAt, isNull);
  });

  test('a 429 that arrives after backgrounding also schedules one', () async {
    background();
    expect(session.scheduledReset, isNull);
    final resetAt = DateTime.now().add(const Duration(minutes: 5));
    unawaited(
      service.debugWaitForRateLimit(resetAt).then((_) {}, onError: (_) {}),
    );
    expect(session.scheduledReset, resetAt);
    service.stopAnalysis();
    await pumpEventQueue();
  });

  test(
    'a wait whose reset passed while suspended ends right after resume',
    () async {
      final wait = service.debugWaitForRateLimit(
        DateTime.now().add(const Duration(milliseconds: 50)),
      );
      background();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await passes(wait), isFalse);
      foreground();
      expect(await passes(wait), isTrue);
    },
  );

  test('ending the run resets everything', () async {
    background();
    final worker = service.debugCheckPoint();
    await service.debugFinishRun();
    expect(await passes(worker), isTrue);
    expect(session.calls, contains('end'));

    background(); // ignored: no sync is running
    expect(await passes(service.debugCheckPoint()), isTrue);
  });

  test('a continued task keeps the gate open in the background', () async {
    session.setContinued(true);
    background();
    expect(await passes(service.debugCheckPoint()), isTrue);
  });

  test('a task that starts after backgrounding reopens the gate', () async {
    background();
    final worker = service.debugCheckPoint();
    expect(await passes(worker), isFalse);
    session.setContinued(true);
    expect(await passes(worker), isTrue);
  });

  test('expiry suspends the sync instead of failing it', () async {
    session.setContinued(true);
    background();
    session.setContinued(false);

    final worker = service.debugCheckPoint();
    expect(await passes(worker), isFalse);
    expect(status(), AnalysisStatus.running);
    expect(session.calls, contains('status')); // "iOS paused the sync"

    foreground();
    expect(await passes(worker), isTrue);
  });

  test('expiry in the foreground changes nothing', () async {
    session.setContinued(true);
    session.setContinued(false);
    expect(await passes(service.debugCheckPoint()), isTrue);
    expect(session.calls, isNot(contains('status')));
  });

  test('expiry during a 429 wait schedules the reset reminder', () async {
    final resetAt = DateTime.now().add(const Duration(minutes: 5));
    session.setContinued(true);
    background();
    unawaited(
      service.debugWaitForRateLimit(resetAt).then((_) {}, onError: (_) {}),
    );
    await pumpEventQueue();
    expect(session.scheduledReset, isNull);
    expect(session.fractions, isNotEmpty);

    session.setContinued(false);
    expect(session.scheduledReset, resetAt);
    expect(session.calls, isNot(contains('status')));
    service.stopAnalysis();
    await Future<void>.delayed(const Duration(milliseconds: 1100));
  });

  test('the screen may sleep while the user has paused', () {
    service.togglePause();
    expect(session.calls.last, 'awake:false');
  });
}
