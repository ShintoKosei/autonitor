import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

typedef _HttpGetNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _HttpGet = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _Free = void Function(Pointer<Utf8>);

/// iOS: bundled by `hook/build.dart`, which declares the same asset ID.
const _iosAssetId = 'package:autonitor/autonitor_net';

@Native<_HttpGetNative>(symbol: 'autonitor_http_get', assetId: _iosAssetId)
external Pointer<Utf8> _iosHttpGet(Pointer<Utf8> request);

@Native<_FreeNative>(symbol: 'autonitor_free', assetId: _iosAssetId)
external void _iosFree(Pointer<Utf8> response);

/// The built-in transport is missing from this build. Unlike a network error
/// this can never succeed on retry, and it must not silently fall back to `dio`:
/// the user picked a fingerprinted transport on purpose.
class NativeTransportUnavailable implements Exception {
  const NativeTransportUnavailable(this.reason);

  static const _marker = 'Native transport unavailable';

  final String reason;

  /// Also matches errors that were re-wrapped as text by the API services.
  static bool isCause(Object error) =>
      error is NativeTransportUnavailable || error.toString().contains(_marker);

  @override
  String toString() =>
      '$_marker: $reason. Choose another API request mode in Settings, or '
      'reinstall a build that includes net-rust.';
}

/// 内置的 Chrome 指纹 HTTP 传输（`net-rust`，取代远程 curl_cffi FastAPI 代理）。
class NativeHttp {
  NativeHttp._();

  @visibleForTesting
  static String libraryNameForPlatform({
    required bool isWindows,
    required bool isMacOS,
  }) {
    if (isWindows) return 'autonitor_net.dll';
    if (isMacOS) return 'libautonitor_net.dylib';
    return 'libautonitor_net.so';
  }

  /// 发起 GET 并把结果包装成 Dio [Response]，上层解析逻辑可与 dio / curl_cffi 模式完全共用。
  static Future<Response<dynamic>> get(
    String url,
    Map<String, String> headers, {
    String proxy = '',
  }) async {
    final request = jsonEncode({
      'url': url,
      'headers': headers,
      'proxy': proxy,
    });
    // FFI 调用是同步阻塞的，放到后台 isolate，避免卡住 UI。
    final raw = await Isolate.run(() => _callNative(request));
    final out = jsonDecode(raw) as Map<String, dynamic>;
    final error = out['error'] as String?;
    if (error != null) {
      throw DioException(
        requestOptions: RequestOptions(path: url),
        message: 'Native HTTP error: $error',
        type: DioExceptionType.connectionError,
      );
    }
    final bytes = base64Decode(out['body_b64'] as String? ?? '');
    final text = utf8.decode(bytes, allowMalformed: true);
    dynamic data;
    try {
      data = jsonDecode(text);
    } catch (_) {
      data = text; // 404 HTML 等非 JSON 响应保留文本
    }
    final respHeaders = <String, List<String>>{
      for (final e in (out['headers'] as Map? ?? const {}).entries)
        (e.key as String): [e.value as String],
    };
    return Response(
      requestOptions: RequestOptions(path: url),
      statusCode: out['status'] as int?,
      headers: Headers.fromMap(respHeaders),
      data: data,
    );
  }

  static String _callNative(String requestJson) {
    final (:get, :free) = _resolve();
    final reqPtr = requestJson.toNativeUtf8();
    try {
      final resPtr = get(reqPtr);
      if (resPtr == nullptr) return jsonEncode({'error': 'native returned null'});
      try {
        return resPtr.toDartString();
      } finally {
        free(resPtr);
      }
    } finally {
      malloc.free(reqPtr);
    }
  }

  static ({_HttpGet get, _Free free}) _resolve() {
    try {
      if (Platform.isAndroid ||
          Platform.isLinux ||
          Platform.isWindows ||
          Platform.isMacOS) {
        final libName = libraryNameForPlatform(
          isWindows: Platform.isWindows,
          isMacOS: Platform.isMacOS,
        );
        final lib = DynamicLibrary.open(libName);
        return (
          get: lib.lookupFunction<_HttpGetNative, _HttpGet>(
            'autonitor_http_get',
          ),
          free: lib.lookupFunction<_FreeNative, _Free>('autonitor_free'),
        );
      }
      if (Platform.isIOS) {
        return (
          get: Native.addressOf<NativeFunction<_HttpGetNative>>(
            _iosHttpGet,
          ).asFunction<_HttpGet>(),
          free: Native.addressOf<NativeFunction<_FreeNative>>(
            _iosFree,
          ).asFunction<_Free>(),
        );
      }
    } on ArgumentError catch (error) {
      // dlopen / dlsym failures surface as ArgumentError.
      throw NativeTransportUnavailable('${error.message}');
    }
    throw NativeTransportUnavailable(
      'not supported on ${Platform.operatingSystem}',
    );
  }
}
