import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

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

  static DynamicLibrary _openLibrary() {
    if (Platform.isIOS) return DynamicLibrary.process();
    return DynamicLibrary.open(
      libraryNameForPlatform(
        isWindows: Platform.isWindows,
        isMacOS: Platform.isMacOS,
      ),
    );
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
    final DynamicLibrary lib;
    final Pointer<Utf8> Function(Pointer<Utf8>) get;
    final void Function(Pointer<Utf8>) free;
    try {
      lib = _openLibrary();
      get = lib.lookupFunction<
          Pointer<Utf8> Function(Pointer<Utf8>),
          Pointer<Utf8> Function(Pointer<Utf8>)>('autonitor_http_get');
      free = lib.lookupFunction<Void Function(Pointer<Utf8>),
          void Function(Pointer<Utf8>)>('autonitor_free');
    } catch (e) {
      return jsonEncode({
        'error':
            'Native HTTP library unavailable on ${Platform.operatingSystem}: $e',
      });
    }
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
}
