import 'package:autonitor/utils/image_extension.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const jpeg = [0xFF, 0xD8, 0xFF, 0xE0];
  const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  final webp = [...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits];

  test('imageExtensionFromUrl keeps the dot', () {
    expect(
      imageExtensionFromUrl('https://pbs.twimg.com/a/b_normal.jpg'),
      '.jpg',
    );
    expect(imageExtensionFromUrl('https://pbs.twimg.com/a/b.PNG?x=1.gif'), '.png');
  });

  test('imageExtensionFromUrl falls back for banners and odd suffixes', () {
    expect(
      imageExtensionFromUrl('https://pbs.twimg.com/profile_banners/1/1600'),
      '.jpg',
    );
    expect(imageExtensionFromUrl('https://pbs.twimg.com/a/b.php'), '.jpg');
    expect(imageExtensionFromUrl(''), '.jpg');
  });

  test('sniffImageExtension recognises signatures and rejects short input', () {
    expect(sniffImageExtension(jpeg), '.jpg');
    expect(sniffImageExtension(png), '.png');
    expect(sniffImageExtension(webp), '.webp');
    expect(sniffImageExtension('RIFF'.codeUnits), isNull);
    expect(sniffImageExtension(const []), isNull);
  });

  test('exportImageFileName repairs legacy dotless names', () {
    expect(exportImageFileName('1_2_avatar_1700jpg', jpeg), '1_2_avatar_1700.jpg');
    // The bytes win over the misleading legacy suffix.
    expect(exportImageFileName('1_2_avatar_1700jpg', png), '1_2_avatar_1700.png');
    // Unknown bytes: keep the type the legacy name claimed.
    expect(exportImageFileName('1_2_avatar_1700png', const []), '1_2_avatar_1700.png');
    expect(exportImageFileName('avatar_99.jpg', png), 'avatar_99.jpg');
    expect(exportImageFileName('noext', const []), 'noext.jpg');
  });
}
