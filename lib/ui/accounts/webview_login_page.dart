import 'dart:io';

import 'package:autonitor/services/log_service.dart';
import 'package:autonitor/utils/login_cookies.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../l10n/app_localizations.dart';

class WebViewLoginPage extends StatefulWidget {
  const WebViewLoginPage({super.key});

  @override
  State<WebViewLoginPage> createState() => _WebViewLoginPageState();
}

class _WebViewLoginPageState extends State<WebViewLoginPage> {
  final Uri _url = Uri.parse('https://x.com/login');
  final CookieManager _cookieManager = CookieManager.instance();

  bool _hasFoundAuthTokenInLastCheck = false;

  Future<void> _onLoginComplete() async {
    if (!mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
    );

    try {
      final WebUri targetUrl = WebUri("https://x.com");

      List<Cookie> gotCookies; // 将 gotCookies 提到 try 块之前

      try {
        // 尝试获取 cookie
        gotCookies = dedupeCookies(
          await _cookieManager.getCookies(url: targetUrl),
        );
      } catch (e, s) {
        // --- 修改点 1：捕获所有 Error 和 Exception ---
        // [已修改] 捕获 *所有* 异常和错误 (StateError, PlatformException, Error, etc.)
        // 只要 getCookies 失败，就视为空列表，让后续逻辑处理 "No cookie found" 提示。
        logger.e(
          "Error during getCookies, treating as empty list: $e\n$s",
          error: e,
          stackTrace: s,
        );
        gotCookies = []; // 手动设置为空列表
      }

      // 先关闭加载圈
      if (!mounted) return;
      // 这一行现在是安全的，因为内部的catch会捕获所有错误
      Navigator.pop(context);

      // 检查 cookie 是否存在 (现在的 gotCookies 可能是 [] 了)
      if (gotCookies.isEmpty) {
        if (!mounted) return;
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.no_cookie_found),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      // 是否有 auth_token
      final bool hasAuthToken = gotCookies.any((c) => c.name == 'auth_token');
      _hasFoundAuthTokenInLastCheck = hasAuthToken;

      if (!hasAuthToken) {
        if (!mounted) return;
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.no_auth_token_found),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      // ct0 和 twid 可能比 auth_token 晚一点写入，缺任何一个都无法使用该账号。
      final missing = missingLoginCookies(gotCookies);
      if (missing.isNotEmpty) {
        if (!mounted) return;
        final l10n = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.login_cookies_incomplete(missing.join(', '))),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      // 构造 cookie 字符串
      final String finalCookieString = cookieHeader(gotCookies);

      // 弹出确认框
      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      final bool? isConfirmed = await showDialog<bool>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: Text(l10n.cookie),
            content: SingleChildScrollView(
              child: SelectableText(
                finalCookieString,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            actions: [
              TextButton(
                child: Text(l10n.cancel),
                onPressed: () => Navigator.pop(context, false),
              ),
              ElevatedButton(
                child: Text(l10n.ok),
                onPressed: () => Navigator.pop(context, true),
              ),
            ],
          );
        },
      );

      if (isConfirmed == true && mounted) {
        Navigator.pop(context, finalCookieString);
      }
    } catch (e, s) {
      // --- 修改点 2：捕获所有 Error 和 Exception ---
      logger.e(
        "Unhandled error in _onLoginComplete: $e\n$s",
        error: e,
        stackTrace: s,
      );
      if (mounted) {
        Navigator.pop(context);
      } // 关闭加载圈
      if (mounted) {
        // 其他未预料到的错误仍会在这里显示
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("$e"), behavior: SnackBarBehavior.floating),
        );
      }
    }
  }

  /// WKWebView shares one persistent data store, so a previous account's session
  /// must be gone *before* the first request. `removeSessionCookies()` is
  /// Android-only and throws on iOS.
  Future<void> _clearThenLoad(InAppWebViewController controller) async {
    try {
      await WebStorageManager.instance().removeDataModifiedSince(
        dataTypes: WebsiteDataType.ALL,
        date: DateTime.fromMillisecondsSinceEpoch(0),
      );
    } catch (e, s) {
      logger.e('Failed to clear web data before login', error: e, stackTrace: s);
    }
    if (!mounted) return;
    await controller.loadUrl(urlRequest: URLRequest(url: WebUri.uri(_url)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.browser_login),
        actions: [
          if (_hasFoundAuthTokenInLastCheck)
            Padding(
              padding: const EdgeInsets.only(right: 8.0),
              child: Tooltip(
                message: l10n.found_auth_token_last_check,
                child: const Icon(Icons.check_circle, color: Colors.green),
              ),
            ),
          TextButton(
            onPressed: _onLoginComplete,
            child: Text(l10n.im_logged_in),
          ),
        ],
      ),
      body: InAppWebView(
        initialUrlRequest: Platform.isIOS
            ? null
            : URLRequest(url: WebUri.uri(_url)),
        onWebViewCreated: (controller) async {
          if (Platform.isIOS) {
            await _clearThenLoad(controller);
            return;
          }
          await CookieManager.instance().removeSessionCookies();
          await InAppWebViewController.clearAllCache();
        },
      ),
    );
  }
}
