import 'package:autonitor/services/x_client_transaction_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fromCached round-trips cache json and generates a valid token', () {
    final seed = List<int>.generate(48, (i) => (i * 7) & 0xff);
    final service = XClientTransactionService.fromCached(
      keyBytes: seed,
      animationKey: 'abc123def456',
    );
    final cache = service.toCacheJson();
    expect(cache['key_bytes'], seed);
    expect(cache['animation_key'], 'abc123def456');

    final token = service.generateTransactionId(
      method: 'GET',
      url: 'https://api.x.com/graphql/test/Followers',
      timeNowOverride: 100000,
    );
    expect(token, isNotEmpty);
    expect(token.contains('='), isFalse);
  });
}
