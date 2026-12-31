import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Without these the account cannot be used: `auth_token` is the session,
/// `ct0` the CSRF token and `twid` carries the account ID.
const requiredLoginCookies = ['auth_token', 'ct0', 'twid'];

/// Keeps one cookie per name. A cookie jar may hold the same name for several
/// domains or paths; a browser would send the most specific one first, and X
/// (like most servers) reads the first occurrence.
List<Cookie> dedupeCookies(Iterable<Cookie> cookies) {
  final byName = <String, Cookie>{};
  for (final cookie in cookies) {
    final current = byName[cookie.name];
    if (current == null || _specificity(cookie) > _specificity(current)) {
      byName[cookie.name] = cookie;
    }
  }
  return byName.values.toList();
}

int _specificity(Cookie cookie) {
  final domain = cookie.domain ?? '';
  final host = domain.startsWith('.') ? domain.substring(1) : domain;
  final hostOnly = domain.isNotEmpty && !domain.startsWith('.');
  // Longest domain, then host-only over domain-wide, then longest path.
  return host.length * 100000 +
      (hostOnly ? 10000 : 0) +
      (cookie.path ?? '').length.clamp(0, 9999);
}

List<String> missingLoginCookies(Iterable<Cookie> cookies) {
  final present = {
    for (final cookie in cookies)
      if ('${cookie.value ?? ''}'.isNotEmpty) cookie.name,
  };
  return [
    for (final name in requiredLoginCookies)
      if (!present.contains(name)) name,
  ];
}

String cookieHeader(Iterable<Cookie> cookies) =>
    cookies.map((c) => '${c.name}=${c.value}').join('; ');
