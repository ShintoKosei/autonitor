import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logger/logger.dart';
import '../providers/log_provider.dart'; // <--- Import the provider file

// Scope credential redaction to the originating login or sync, including
// its asynchronous work. Other requests keep their normal diagnostics.
final _sensitiveValues = Object();

T withPrivateLogValues<T>(Iterable<String> secrets, T Function() action) {
  final values = <String>{};
  for (final secret in secrets.where((s) => s.isNotEmpty)) {
    values.addAll([
      secret,
      Uri.encodeComponent(secret),
      Uri.encodeQueryComponent(secret),
    ]);
  }
  return runZoned(action, zoneValues: {_sensitiveValues: values});
}

String redactPrivateLog(String message) {
  final values = Zone.current[_sensitiveValues] as Set<String>?;
  if (values == null) return message;
  for (final value in values) {
    message = message.replaceAll(value, '[redacted]');
  }
  return message;
}

class _AppPrinter extends SimplePrinter {
  _AppPrinter() : super(colors: false, printTime: true);

  @override
  List<String> log(LogEvent event) {
    final lines = super.log(event);
    if (Zone.current[_sensitiveValues] == null) return lines;
    return lines.map(redactPrivateLog).toList();
  }
}

// --- 2. Create a custom LogOutput ---
class _RiverpodLogOutput extends LogOutput {
  @override
  void output(OutputEvent event) {
    for (var line in event.lines) {
      // --- MODIFICATION: Call the global notifier ---
      // (修改：调用全局 notifier)
      globalLogHistoryNotifier.addLog(line);
      // --- END MODIFICATION ---
    }
  }
}

// --- 3. RESTORE the global logger variable ---
// (恢复全局的 logger 变量)
final logger = Logger(
  printer: _AppPrinter(),

  filter: ProductionFilter(), // ✅ 永远启用日志（新增）
  // (Set the output to *both* Console and our new Notifier)
  output: MultiOutput([
    if (!bool.fromEnvironment('dart.vm.product'))
      ConsoleOutput(), // ✅ 仅在非 release 下输出到控制台
    _RiverpodLogOutput(), // (This sends to our LogHistoryNotifier)
  ]),
);

// --- 4. REWRITE the loggerProvider ---
// (重写 loggerProvider)
final loggerProvider = Provider<Logger>((ref) {
  // (The provider now just returns the global instance)
  // (provider 现在只返回全局实例)
  return logger;
});
