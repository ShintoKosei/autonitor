import 'package:autonitor/models/graphql_operation.dart';
import 'package:material_ui/material_ui.dart';

enum AvatarQuality { low, high }

enum MediaSaveScope { all, followingOnly, mutualOnly, trustedCircle }

enum HistoryStrategy { saveAll, saveLatest, saveLastN }

/// The data collection plan selected immediately before a sync.
enum SyncFetchMode { fast, expert, fastest }

// [已更新] 包含所有 Material 3 基础色系
enum ThemeColor {
  defaultThemeColor,
  red,
  pink,
  purple,
  deepPurple,
  indigo,
  blue,
  lightBlue,
  cyan,
  teal,
  green,
  lightGreen,
  lime,
  yellow,
  amber,
  orange,
  deepOrange,
  brown,
  grey,
  blueGrey,
}

extension _EnumParser on String? {
  T toEnum<T>(List<T> values, T defaultValue) {
    if (this == null) return defaultValue;
    return values.firstWhere(
      (e) => e.toString().split('.').last == this,
      orElse: () => defaultValue,
    );
  }
}

class AppSettings {
  static const Object _localeNotProvided = Object();

  final Locale? locale;
  final ThemeMode themeMode;
  final ThemeColor theme;
  final String apiRequestMode;
  final String remoteFastApiUrl;
  final String fastApiApiKey;
  final bool saveAvatarHistory;
  final bool saveBannerHistory;
  final MediaSaveScope mediaSaveScope;
  final List<String> trustedCircleHandles;
  final SyncFetchMode syncFetchMode;
  final AvatarQuality avatarQuality;
  final HistoryStrategy historyStrategy;
  final int historyLimitN;
  final Map<String, String> customGqlQueryIds;
  final Map<String, String> apiGqlQueryIds;
  final QueryIdSource gqlQueryIdSource;

  AppSettings({
    this.locale,
    this.themeMode = ThemeMode.system,
    this.saveAvatarHistory = true,
    this.saveBannerHistory = false,
    this.mediaSaveScope = MediaSaveScope.all,
    this.trustedCircleHandles = const [],
    this.syncFetchMode = SyncFetchMode.fast,
    this.avatarQuality = AvatarQuality.low,
    this.historyStrategy = HistoryStrategy.saveAll,
    this.historyLimitN = 5,
    this.customGqlQueryIds = const {},
    this.apiGqlQueryIds = const {},
    this.gqlQueryIdSource = QueryIdSource.apiDocument,
    this.theme = ThemeColor.defaultThemeColor,
    this.apiRequestMode = 'dio',
    this.remoteFastApiUrl = '',
    this.fastApiApiKey = '',
  });

  AppSettings copyWith({
    Object? locale = _localeNotProvided,
    ThemeMode? themeMode,
    ThemeColor? theme,
    bool? saveAvatarHistory,
    bool? saveBannerHistory,
    MediaSaveScope? mediaSaveScope,
    List<String>? trustedCircleHandles,
    SyncFetchMode? syncFetchMode,
    AvatarQuality? avatarQuality,
    HistoryStrategy? historyStrategy,
    int? historyLimitN,
    Map<String, String>? customGqlQueryIds,
    Map<String, String>? apiGqlQueryIds,
    QueryIdSource? gqlQueryIdSource,
    String? apiRequestMode,
    String? remoteFastApiUrl,
    String? fastApiApiKey,
  }) {
    return AppSettings(
      locale: identical(locale, _localeNotProvided)
          ? this.locale
          : locale as Locale?,
      themeMode: themeMode ?? this.themeMode,
      theme: theme ?? this.theme,
      saveAvatarHistory: saveAvatarHistory ?? this.saveAvatarHistory,
      saveBannerHistory: saveBannerHistory ?? this.saveBannerHistory,
      mediaSaveScope: mediaSaveScope ?? this.mediaSaveScope,
      trustedCircleHandles: trustedCircleHandles ?? this.trustedCircleHandles,
      syncFetchMode: syncFetchMode ?? this.syncFetchMode,
      avatarQuality: avatarQuality ?? this.avatarQuality,
      historyStrategy: historyStrategy ?? this.historyStrategy,
      historyLimitN: historyLimitN ?? this.historyLimitN,
      customGqlQueryIds: customGqlQueryIds ?? this.customGqlQueryIds,
      apiGqlQueryIds: apiGqlQueryIds ?? this.apiGqlQueryIds,
      gqlQueryIdSource: gqlQueryIdSource ?? this.gqlQueryIdSource,
      apiRequestMode: apiRequestMode ?? this.apiRequestMode,
      remoteFastApiUrl: remoteFastApiUrl ?? this.remoteFastApiUrl,
      fastApiApiKey: fastApiApiKey ?? this.fastApiApiKey,
    );
  }

  Map<String, dynamic> toJson() => {
    'languageCode': locale?.languageCode,
    'countryCode': locale?.countryCode,
    'themeMode': themeMode.name,
    'theme': theme.name,
    'saveAvatarHistory': saveAvatarHistory,
    'saveBannerHistory': saveBannerHistory,
    'mediaSaveScope': mediaSaveScope.name,
    'trustedCircleHandles': trustedCircleHandles,
    'syncFetchMode': syncFetchMode.name,
    'avatarQuality': avatarQuality.toString().split('.').last,
    'historyStrategy': historyStrategy.toString().split('.').last,
    'historyLimitN': historyLimitN,
    'customGqlQueryIds': customGqlQueryIds,
    'apiGqlQueryIds': apiGqlQueryIds,
    'gqlQueryIdSource': gqlQueryIdSource.name,
    'apiRequestMode': apiRequestMode,
    'remoteFastApiUrl': remoteFastApiUrl,
    'fastApiApiKey': fastApiApiKey,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final defaultSettings = AppSettings();

    final languageCode = json['languageCode'] as String?;
    final countryCode = json['countryCode'] as String?;

    Map<String, String> queryIds(String key) =>
        (json[key] as Map<String, dynamic>?)?.map(
          (name, value) => MapEntry(name, value.toString()),
        ) ??
        const {};
    final source = (json['gqlQueryIdSource'] as String?).toEnum(
      QueryIdSource.values,
      defaultSettings.gqlQueryIdSource,
    );
    final customIds = queryIds('customGqlQueryIds');
    // Older settings and backups used one map for both sources. Only reuse
    // those entries as a document cache if the document was active.
    final apiIds =
        !json.containsKey('apiGqlQueryIds') &&
            source == QueryIdSource.apiDocument
        ? Map<String, String>.of(customIds)
        : queryIds('apiGqlQueryIds');

    return AppSettings(
      locale: languageCode != null ? Locale(languageCode, countryCode) : null,
      themeMode: (json['themeMode'] as String?).toEnum(
        ThemeMode.values,
        defaultSettings.themeMode,
      ),
      theme: (json['theme'] as String?).toEnum(
        ThemeColor.values,
        defaultSettings.theme,
      ),
      saveAvatarHistory:
          json['saveAvatarHistory'] as bool? ??
          defaultSettings.saveAvatarHistory,
      saveBannerHistory:
          json['saveBannerHistory'] as bool? ??
          defaultSettings.saveBannerHistory,
      mediaSaveScope: (json['mediaSaveScope'] as String?).toEnum(
        MediaSaveScope.values,
        defaultSettings.mediaSaveScope,
      ),
      trustedCircleHandles:
          (json['trustedCircleHandles'] as List?)
              ?.map((e) => e.toString().trim().replaceFirst(RegExp(r'^@+'), ''))
              .where((e) => e.isNotEmpty)
              .take(10)
              .toList() ??
          const [],
      syncFetchMode: (json['syncFetchMode'] as String?).toEnum(
        SyncFetchMode.values,
        defaultSettings.syncFetchMode,
      ),
      avatarQuality: (json['avatarQuality'] as String?).toEnum(
        AvatarQuality.values,
        defaultSettings.avatarQuality,
      ),
      historyStrategy: (json['historyStrategy'] as String?).toEnum(
        HistoryStrategy.values,
        defaultSettings.historyStrategy,
      ),
      historyLimitN:
          json['historyLimitN'] as int? ?? defaultSettings.historyLimitN,
      customGqlQueryIds: customIds,
      apiGqlQueryIds: apiIds,
      gqlQueryIdSource: source,
      apiRequestMode:
          json['apiRequestMode'] as String? ?? defaultSettings.apiRequestMode,
      remoteFastApiUrl:
          json['remoteFastApiUrl'] as String? ??
          defaultSettings.remoteFastApiUrl,
      fastApiApiKey:
          json['fastApiApiKey'] as String? ?? defaultSettings.fastApiApiKey,
    );
  }

  /// 内置 Rust 传输（native）和远程 curl_cffi 代理都能伪装浏览器 TLS 指纹。
  bool get usesBrowserFingerprint =>
      apiRequestMode == 'curl_cffi' || apiRequestMode == 'native';

  /// Expert and Fastest need a browser-fingerprint transport (native or curl_cffi).  A remembered plan
  /// becomes Fast as soon as the current HTTP setting can no longer run it.
  SyncFetchMode get effectiveSyncFetchMode {
    if (syncFetchMode != SyncFetchMode.fast && !usesBrowserFingerprint) {
      return SyncFetchMode.fast;
    }
    return syncFetchMode;
  }
}
