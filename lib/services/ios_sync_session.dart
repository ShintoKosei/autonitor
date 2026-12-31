import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import 'log_service.dart';

final iosSyncSessionProvider = Provider((ref) => IosSyncSession());

/// Everything a running sync needs from iOS: keeping the screen awake, a short
/// grace period when the app is backgrounded, and local notifications.
///
/// iOS has no equivalent of an Android foreground service. The sync itself
/// always runs in Dart; losing any of these calls only degrades comfort, so
/// failures are logged and never thrown.
class IosSyncSession {
  static const _channel = MethodChannel('app.autonitor/ios_sync_session');
  static const _statusNotificationId = 1;
  static const _rateLimitNotificationId = 2;
  static const _details = NotificationDetails(iOS: DarwinNotificationDetails());

  final _notifications = FlutterLocalNotificationsPlugin();
  bool _notificationsReady = false;

  bool get isSupported => Platform.isIOS;

  /// Call directly after the user's tap, while the app is still active.
  Future<void> begin() => _invoke('begin');

  Future<void> setKeepAwake(bool enabled) =>
      _invoke('setKeepAwake', {'enabled': enabled});

  Future<void> end() => _invoke('end');

  /// Shows the system prompt on the first sync only; later calls are silent.
  Future<void> requestNotificationPermission() => _guard(() async {
    await _ensureNotificationsReady();
    await _notifications
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >()
        ?.requestPermissions(alert: true, sound: true);
  });

  Future<void> showStatus(String title, String body) => _guard(() async {
    await _ensureNotificationsReady();
    await _notifications.show(
      id: _statusNotificationId,
      title: title,
      body: body,
      notificationDetails: _details,
    );
  });

  /// Delivered by the system, so it arrives even while the app is suspended.
  Future<void> scheduleRateLimitReset(
    DateTime resetAt,
    String title,
    String body,
  ) => _guard(() async {
    await _ensureNotificationsReady();
    await _notifications.zonedSchedule(
      id: _rateLimitNotificationId,
      title: title,
      body: body,
      // An absolute instant; UTC needs no time zone database.
      scheduledDate: tz.TZDateTime.from(resetAt, tz.UTC),
      notificationDetails: _details,
      androidScheduleMode: AndroidScheduleMode.inexact, // required, unused here
    );
  });

  Future<void> cancelRateLimitReset() => _guard(() async {
    await _ensureNotificationsReady();
    await _notifications.cancel(id: _rateLimitNotificationId);
  });

  Future<void> _ensureNotificationsReady() async {
    if (_notificationsReady) return;
    await _notifications.initialize(
      settings: const InitializationSettings(
        // Ask on the first sync, not when the app starts.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    _notificationsReady = true;
  }

  Future<void> _invoke(String method, [Object? arguments]) =>
      _guard(() => _channel.invokeMethod<void>(method, arguments));

  Future<void> _guard(Future<void> Function() action) async {
    if (!isSupported) return;
    try {
      await action();
    } catch (e, s) {
      logger.w('iOS sync session call failed', error: e, stackTrace: s);
    }
  }
}
