import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

/// Must match the `assetId` in `lib/services/native_http.dart`
/// (`package:autonitor/<name>`).
const _assetName = 'autonitor_net';

/// Builds `net-rust` for iOS and hands the dylib to Flutter, which wraps it in
/// a framework, merges architectures and signs it.
///
/// Android is built by the Gradle task `buildRustNet`; every other platform has
/// no native transport.
void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final code = input.config.code;
    if (code.targetOS != OS.iOS) return;

    final triple = rustTargetTriple(
      code.targetArchitecture,
      simulator: code.iOS.targetSdk == IOSSdk.iPhoneSimulator,
    );
    final crate = input.packageRoot.resolve('net-rust/');
    final targetDirectory = input.outputDirectoryShared.resolve('cargo/');
    final targetVariable = triple.toUpperCase().replaceAll('-', '_');

    final cargo = _findCargo();
    final arguments = [
      'build',
      '--release',
      '--locked',
      '--target',
      triple,
      '--manifest-path',
      crate.resolve('Cargo.toml').toFilePath(),
    ];
    final ProcessResult result;
    try {
      result = await Process.run(
        cargo,
        arguments,
        environment: {
          // Xcode's PATH lacks ~/.cargo/bin; cargo must still find rustc there.
          'PATH': [
            if (File(cargo).isAbsolute) File(cargo).parent.path,
            Platform.environment['PATH'] ?? '/usr/bin:/bin',
          ].join(':'),
          'CARGO_TARGET_DIR': targetDirectory.toFilePath(),
          'IPHONEOS_DEPLOYMENT_TARGET': '${code.iOS.deploymentVersion.major}.0',
          // Flutter rewrites the install name to a longer @rpath afterwards.
          'CARGO_TARGET_${targetVariable}_RUSTFLAGS':
              '-Clink-arg=-Wl,-headerpad_max_install_names',
        },
      );
    } on ProcessException catch (error) {
      throw BuildError(
        message:
            'Could not run cargo ($error). Install Rust from https://rustup.rs '
            'and run: rustup target add $triple',
      );
    }
    if (result.exitCode != 0) {
      throw BuildError(
        message:
            'Building net-rust for $triple failed.\n${result.stderr}\n'
            'If the target is missing, run: rustup target add $triple',
      );
    }

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: _assetName,
        linkMode: DynamicLoadingBundled(),
        file: targetDirectory.resolve('$triple/release/libautonitor_net.dylib'),
      ),
    );
    output.dependencies.addAll([
      crate.resolve('Cargo.toml'),
      crate.resolve('Cargo.lock'),
      // The directory itself, so that added and removed files count too.
      crate.resolve('src/'),
      await for (final entity in Directory.fromUri(
        crate.resolve('src/'),
      ).list(recursive: true))
        if (entity is File) entity.uri,
    ]);
  });
}

String rustTargetTriple(Architecture architecture, {required bool simulator}) =>
    switch ((architecture, simulator)) {
      (Architecture.arm64, false) => 'aarch64-apple-ios',
      (Architecture.arm64, true) => 'aarch64-apple-ios-sim',
      (Architecture.x64, true) => 'x86_64-apple-ios',
      _ => throw BuildError(
        message: 'net-rust has no iOS target for $architecture.',
      ),
    };

/// `CARGO_HOME`, then the rustup default, then whatever is on `PATH`.
String _findCargo() {
  final environment = Platform.environment;
  final candidates = [
    if (environment['CARGO_HOME'] case final home?) '$home/bin/cargo',
    if (environment['HOME'] case final home?) '$home/.cargo/bin/cargo',
  ];
  return candidates.firstWhere(
    (path) => File(path).existsSync(),
    orElse: () => 'cargo',
  );
}
