import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS translations retain the English format arguments', () {
    final catalog =
        jsonDecode(File('ios/Runner/Localizable.xcstrings').readAsStringSync())
            as Map<String, dynamic>;
    final strings = catalog['strings'] as Map<String, dynamic>;
    expect(catalog['sourceLanguage'], 'en');
    expect(strings, isNotEmpty);

    final argument = RegExp(r'%(?:\d+\$)?(lld|ld|d|@|f)');
    List<String> formats(String text) =>
        argument.allMatches(text).map((match) => match[1]!).toList();
    for (final entry in strings.entries) {
      final item = entry.value;
      if (item['shouldTranslate'] == false) continue;
      for (final language in ['zh-Hans', 'zh-Hant']) {
        final translated =
            item['localizations']?[language]?['stringUnit']?['value']
                as String?;
        final reason = '$language: ${entry.key}';
        expect(translated?.trim() ?? '', isNotEmpty, reason: reason);
        expect(
          formats(translated!),
          unorderedEquals(formats(entry.key)),
          reason: reason,
        );
      }
    }
  });

  test('SwiftUI screens use the shared layout and typography', () {
    // A lightweight check for contributors without Xcode. RunnerTests captures
    // actual device layout, including the system search field.
    final standalone = RegExp(
      r'^\s*(?:NavigationStack|Form|List|ContentUnavailableView)\s*[({]'
      r'|\.(?:navigationBarTitleDisplayMode|navigationTitle|font|glassEffect|listRowInsets|listSectionSpacing|scrollContentBackground)\s*\('
      r'|\.padding\([^)]*\b\d+'
      r'|\.background\((?!AppStyle\.)',
    );
    final violations = <String>[];
    final sources = Directory('ios/Runner')
        .listSync(recursive: true)
        .whereType<File>()
        .where(
          (f) =>
              f.path.endsWith('.swift') &&
              !const {
                'AppUI.swift',
                'SocialList.swift',
                'ProfileContent.swift',
                'ProfileMedia.swift',
                'ProfileChanges.swift',
                'ProfileMetricChart.swift',
              }.contains(f.uri.pathSegments.last),
        );

    for (final source in sources) {
      final code = source.readAsStringSync();
      if (!code.contains('import SwiftUI')) continue;
      for (final (index, line) in code.split('\n').indexed) {
        if (line.trimLeft().startsWith('//')) continue;
        if (standalone.hasMatch(line)) {
          violations.add('${source.path}:${index + 1} ${line.trim()}');
        }
      }
    }
    expect(
      violations,
      isEmpty,
      reason:
          'Use shared components and styles as documented in ios/SwiftUI.md.',
    );
  });
}
