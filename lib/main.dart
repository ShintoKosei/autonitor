import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:intl/date_symbol_data_local.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:autonitor/models/app_settings.dart';
import 'package:autonitor/ui/main_scaffold.dart';
import 'l10n/app_localizations.dart';
import 'providers/settings_provider.dart';
import 'native/native_core.dart';
import 'services/database.dart';
import 'services/scheduled_sync_service.dart';
import 'services/secure_storage_service.dart';
import 'services/stale_keychain_cleanup.dart';
import 'package:autonitor/theme/app_theme.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

final databaseProvider = Provider<AppDatabase>((ref) {
  return AppDatabase();
});

Future<void> _initialize() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    FlutterForegroundTask.initCommunicationPort();
  }
  if (Platform.isIOS) {
    await clearKeychainAfterReinstall(
      databaseFile: await appDatabaseFile(),
      storage: SecureStorageService(),
    );
  }

  await initializeDateFormatting();
}

// Called by the SwiftUI host. No widget tree or FlutterViewController.
@pragma('vm:entry-point')
Future<void> nativeMain() async {
  if (!Platform.isIOS) return;
  await _initialize();
  await startNativeCore();
}

Future<void> main() async {
  await _initialize();
  runApp(const ProviderScope(child: MyApp()));
}

@pragma('vm:entry-point')
Future<void> scheduledSyncMain() async {
  await ScheduledSyncService.runHeadlessScheduledSync();
}

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsValue = ref.watch(settingsProvider);

    return DynamicColorBuilder(
      builder: (lightDynRaw, darkDynRaw) {
        final lightDynamic = lightDynRaw == null
            ? null
            : ColorScheme.fromSeed(
                seedColor: lightDynRaw.primary,
                brightness: Brightness.light,
              );
        final darkDynamic = darkDynRaw == null
            ? null
            : ColorScheme.fromSeed(
                seedColor: darkDynRaw.primary,
                brightness: Brightness.dark,
              );
        final userThemeColorEnum = settingsValue.when(
          data: (s) => s.theme,
          loading: () => ThemeColor.defaultThemeColor,
          error: (_, _) => ThemeColor.defaultThemeColor,
        );

        final lightScheme = AppTheme.getLightScheme(
          userThemeColor: userThemeColorEnum,
          lightDynamic: lightDynamic,
        );

        final darkScheme = AppTheme.getDarkScheme(
          userThemeColor: userThemeColorEnum,
          darkDynamic: darkDynamic,
        );

        final pageTransitionsTheme = PageTransitionsTheme(
          builders: <TargetPlatform, PageTransitionsBuilder>{
            TargetPlatform.android: const FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          },
        );

        final resolvedThemeMode = settingsValue.when(
          loading: () => ThemeMode.system,
          error: (e, s) => ThemeMode.system,
          data: (settings) => settings.themeMode,
        );

        return MaterialApp(
              navigatorKey: navigatorKey,
              onGenerateTitle: (context) {
                return AppLocalizations.of(context)?.app_title ?? 'Autonitor';
              },

              theme: AppTheme.buildTheme(
                lightScheme,
                pageTransitionsTheme: pageTransitionsTheme,
              ),

              darkTheme: AppTheme.buildTheme(
                darkScheme,
                pageTransitionsTheme: pageTransitionsTheme,
              ),

              themeMode: resolvedThemeMode,

              builder: (context, child) {
                return CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.escape): () {
                      navigatorKey.currentState?.maybePop();
                    },
                  },
                  child: child ?? const SizedBox(),
                );
              },

              home: const MainScaffold(),

              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],

              supportedLocales: const [
                Locale('en'),
                Locale('zh', 'CN'),
                Locale('zh', 'TW'),
                Locale('zh'),
              ],

              locale: settingsValue.when(
                loading: () => null,
                error: (e, s) => null,
                data: (settings) => settings.locale,
              ),
            );
      },
    );
  }
}