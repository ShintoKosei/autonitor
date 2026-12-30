import 'package:autonitor/core/fetch_retry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('fetchWithFirstPageFallback', () {
    test('falls back and clears partial data when first page returns false', () async {
      final events = <String>[];
      var cleared = false;

      await fetchWithFirstPageFallback(
        label: 'followers',
        log: events.add,
        clearPartial: () => cleared = true,
        fetchPrimary: () async {
          events.add('primary');
          return false;
        },
        fetchFallback: () async {
          events.add('fallback');
        },
      );

      expect(cleared, isTrue);
      expect(events.where((e) => e == 'primary' || e == 'fallback').toList(), [
        'primary',
        'fallback',
      ]);
    });

    test('rethrows mid-pagination failure without running fallback', () async {
      var fallbackCalled = false;

      await expectLater(
        fetchWithFirstPageFallback(
          label: 'followers',
          log: (_) {},
          clearPartial: () {},
          fetchPrimary: () async {
            throw const FormatException('HTTP 404 on page 2');
          },
          fetchFallback: () async {
            fallbackCalled = true;
          },
        ),
        throwsA(isA<FormatException>()),
      );

      expect(fallbackCalled, isFalse);
    });

    test('rethrows User stopped analysis without fallback', () async {
      var fallbackCalled = false;

      await expectLater(
        fetchWithFirstPageFallback(
          label: 'followers',
          log: (_) {},
          clearPartial: () {},
          fetchPrimary: () async {
            throw Exception('User stopped analysis');
          },
          fetchFallback: () async {
            fallbackCalled = true;
          },
        ),
        throwsA(predicate((e) => isUserStoppedError(e as Object))),
      );

      expect(fallbackCalled, isFalse);
    });
  });

  group('retryWithRateLimitAndBackoff', () {
    test('retries transient native HTTP errors and succeeds', () async {
      var attempts = 0;

      final result = await retryWithRateLimitAndBackoff<String>(
        () async {
          attempts++;
          if (attempts < 3) {
            throw Exception('Native HTTP error: connection reset');
          }
          return 'ok';
        },
        checkPause: () async {},
        log: (_) {},
        backoff: (_) => Duration.zero,
      );

      expect(result, 'ok');
      expect(attempts, 3);
    });

    test('does not retry when user stopped analysis', () async {
      var attempts = 0;

      await expectLater(
        retryWithRateLimitAndBackoff<String>(
          () async {
            attempts++;
            throw Exception('User stopped analysis');
          },
          checkPause: () async {},
          log: (_) {},
          backoff: (_) => Duration.zero,
        ),
        throwsA(predicate((e) => isUserStoppedError(e as Object))),
      );

      expect(attempts, 1);
    });
  });
}
