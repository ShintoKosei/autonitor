import 'package:path/path.dart' as p;

const _imageExtensions = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'avif', 'heic'};

/// File extension (including the dot) for a remote image URL. Banner URLs have
/// no extension at all, so anything unrecognised falls back to `.jpg`.
String imageExtensionFromUrl(String url) {
  final path = Uri.tryParse(url)?.path ?? '';
  final extension = p.posix.extension(path).toLowerCase();
  return extension.isNotEmpty && _imageExtensions.contains(extension.substring(1))
      ? extension
      : '.jpg';
}

/// Detects the image type from its leading bytes, or null when unknown.
String? sniffImageExtension(List<int> bytes) {
  bool matches(int offset, List<int> signature) {
    if (bytes.length < offset + signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[offset + i] != signature[i]) return false;
    }
    return true;
  }

  if (matches(0, const [0xFF, 0xD8, 0xFF])) return '.jpg';
  if (matches(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return '.png';
  }
  if (matches(0, 'GIF8'.codeUnits)) return '.gif';
  if (matches(0, 'RIFF'.codeUnits) && matches(8, 'WEBP'.codeUnits)) {
    return '.webp';
  }
  if (matches(4, 'ftypavif'.codeUnits)) return '.avif';
  if (matches(4, 'ftypheic'.codeUnits)) return '.heic';
  return null;
}

/// Export name for a stored image. Versions up to 1.0.3 wrote names without the
/// dot (`1_2_avatar_1700000000000jpg`), which other apps cannot recognise.
String exportImageFileName(String storedName, List<int> bytes) {
  final extension = p.extension(storedName).toLowerCase();
  if (extension.isNotEmpty && _imageExtensions.contains(extension.substring(1))) {
    return storedName;
  }
  final legacy = RegExp(
    r'^(.*\d)(jpg|jpeg|png|webp|gif)$',
    caseSensitive: false,
  ).firstMatch(storedName);
  final stem = legacy?.group(1) ?? storedName;
  final fallback = legacy == null ? '.jpg' : '.${legacy.group(2)!.toLowerCase()}';
  return '$stem${sniffImageExtension(bytes) ?? fallback}';
}
