import 'package:dio/dio.dart';

import '../services/native_http.dart';
import '../services/twitter_api_service.dart';

bool isUserStoppedError(Object error) =>
    error.toString().contains('User stopped analysis');

bool isTransientNetworkError(Object error) {
  if (NativeTransportUnavailable.isCause(error)) return false;
  if (error is DioException) {
    return error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.unknown;
  }
  final text = error.toString();
  return text.contains('Native HTTP error') ||
      text.contains('SocketException') ||
      text.contains('Connection') ||
      text.contains('timed out');
}

/// Retries a request on GraphQL rate limits (when a reset time is known) and on
/// transient network errors (up to [maxTransientRetries] with linear backoff).
/// User-stop errors are always rethrown immediately.
Future<T> retryWithRateLimitAndBackoff<T>(
  Future<T> Function() request, {
  required Future<void> Function() checkPause,
  required void Function(String message) log,
  Future<void> Function(DateTime resetAt)? waitForRateLimit,
  int maxTransientRetries = 3,
  Duration Function(int attempt)? backoff,
}) async {
  var transientAttempts = 0;
  final delayFor = backoff ?? (attempt) => Duration(seconds: attempt);

  while (true) {
    try {
      return await request();
    } on GraphQlRateLimitException catch (error) {
      final resetAt = error.resetAt;
      if (resetAt == null || waitForRateLimit == null) rethrow;
      log('GQL rate limited. Waiting until $resetAt before retrying.');
      await waitForRateLimit(resetAt);
    } catch (error) {
      if (isUserStoppedError(error)) rethrow;
      if (!isTransientNetworkError(error) ||
          transientAttempts >= maxTransientRetries) {
        rethrow;
      }
      transientAttempts++;
      final delay = delayFor(transientAttempts);
      log(
        'Transient network error (retry $transientAttempts/$maxTransientRetries in ${delay.inMilliseconds}ms): $error',
      );
      await checkPause();
      if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
    }
  }
}

/// Runs a V1-first fetch with safe fallback to GQL.
///
/// Only a failure (or empty result) on the very first page may fall back to
/// GQL. Any mid-pagination error or user-stop error is rethrown immediately so
/// a partial list can never overwrite the database.
Future<void> fetchWithFirstPageFallback({
  required Future<bool> Function() fetchPrimary,
  required Future<void> Function() fetchFallback,
  required void Function() clearPartial,
  required void Function(String message) log,
  required String label,
}) async {
  final primaryOk = await fetchPrimary();
  if (!primaryOk) {
    log('V1 $label returned nothing or failed on first page; falling back to GQL...');
    clearPartial();
    await fetchFallback();
  }
}
