import 'package:autonitor/utils/login_cookies.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Cookie cookie(String name, String value, {String? domain, String? path}) =>
      Cookie(name: name, value: value, domain: domain, path: path);

  test('dedupeCookies keeps the most specific domain, in any order', () {
    final wide = cookie('ct0', 'wide', domain: '.x.com', path: '/');
    final host = cookie('ct0', 'host', domain: 'x.com', path: '/');
    final sub = cookie('ct0', 'sub', domain: '.api.x.com', path: '/');
    for (final order in [[wide, host, sub], [sub, host, wide]]) {
      expect(dedupeCookies(order).single.value, 'sub');
    }
    expect(dedupeCookies([wide, host]).single.value, 'host');
  });

  test('dedupeCookies prefers the longer path on the same domain', () {
    final root = cookie('a', 'root', domain: '.x.com', path: '/');
    final deep = cookie('a', 'deep', domain: '.x.com', path: '/i/api');
    expect(dedupeCookies([deep, root]).single.value, 'deep');
  });

  test('dedupeCookies handles Android cookies without domain info', () {
    expect(dedupeCookies([cookie('a', '1'), cookie('b', '2')]), hasLength(2));
  });

  test('missingLoginCookies names every absent or empty cookie', () {
    expect(missingLoginCookies([cookie('auth_token', 't'), cookie('ct0', '')]), [
      'ct0',
      'twid',
    ]);
    expect(
      missingLoginCookies([
        for (final name in requiredLoginCookies) cookie(name, 'v'),
      ]),
      isEmpty,
    );
  });

  test('cookieHeader keeps values untouched', () {
    expect(
      cookieHeader([cookie('ct0', 'abc'), cookie('twid', 'u%3D42')]),
      'ct0=abc; twid=u%3D42',
    );
  });
}
