import 'package:code_assets/code_assets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks/hooks.dart';

import '../hook/build.dart' as hook;

void main() {
  test('maps iOS architectures to Rust targets', () {
    expect(
      hook.rustTargetTriple(Architecture.arm64, simulator: false),
      'aarch64-apple-ios',
    );
    expect(
      hook.rustTargetTriple(Architecture.arm64, simulator: true),
      'aarch64-apple-ios-sim',
    );
    expect(
      hook.rustTargetTriple(Architecture.x64, simulator: true),
      'x86_64-apple-ios',
    );
  });

  test('rejects architectures without an iOS target', () {
    expect(
      () => hook.rustTargetTriple(Architecture.x64, simulator: false),
      throwsA(isA<BuildError>()),
    );
  });
}
