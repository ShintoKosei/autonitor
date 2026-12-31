import 'dart:io';

import 'package:autonitor/core/fetch_retry.dart';
import 'package:autonitor/services/native_http.dart';
import 'package:autonitor/services/twitter_api_v1_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The test host has no bundled library, which is exactly the case to cover.
  final onDesktop = !Platform.isAndroid && !Platform.isIOS;

  test('a missing library surfaces as NativeTransportUnavailable', () async {
    await expectLater(
      NativeHttp.get('https://example.invalid', const {}),
      throwsA(isA<NativeTransportUnavailable>()),
    );
  }, skip: !onDesktop);

  test('is never transient, even when its reason mentions a connection', () {
    const error = NativeTransportUnavailable('Connection timed out');
    expect(isTransientNetworkError(error), isFalse);
    // TwitterApiService re-wraps unknown errors as text.
    expect(isTransientNetworkError(Exception('request failed: $error')), isFalse);
    expect(isTransientNetworkError(Exception('Native HTTP error: reset')), isTrue);
  });

  test('retryWithRateLimitAndBackoff gives up after one attempt', () async {
    var attempts = 0;
    await expectLater(
      retryWithRateLimitAndBackoff<void>(
        () async {
          attempts++;
          throw const NativeTransportUnavailable('missing');
        },
        checkPause: () async {},
        log: (_) {},
        backoff: (_) => Duration.zero,
      ),
      throwsA(isA<NativeTransportUnavailable>()),
    );
    expect(attempts, 1);
  });

  test('the V1 service does not retry it', () async {
    final watch = Stopwatch()..start();
    await expectLater(
      TwitterApiV1Service().getFollowers('1', 'ct0=x', apiRequestMode: 'native'),
      throwsA(isA<NativeTransportUnavailable>()),
    );
    // Five retries would take at least 2 seconds.
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  }, skip: !onDesktop);
}
