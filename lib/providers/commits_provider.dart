import 'dart:async';
import 'package:autonitor/main.dart';
import 'package:autonitor/services/database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 使用 FamilyStreamNotifier 处理带参数 (activeAccountId) 的流
class SyncLogsNotifier
    extends FamilyStreamNotifier<List<SyncLogsEntry>, String> {
  @override
  Stream<List<SyncLogsEntry>> build(String arg) {
    // arg 即为传入的 activeAccountId
    // 自动监听数据库 provider，当数据库实例变化时流会自动重建
    return ref.watch(databaseProvider).watchSyncLogs(arg);
  }

  /// 封装回滚业务逻辑，UI 不再直接接触 DB 接口
  Future<void> rollback(String runId) async {
    final db = ref.read(databaseProvider);
    await db.rollbackToRun(
      ownerId: arg,
      targetRunId: runId,
    );
    ref.invalidate(viewingRunProvider(arg));
  }

  /// 非破坏性切换：只改查看基准，数据都保留。
  Future<void> switchTo(String runId) async {
    await ref.read(databaseProvider).switchToRun(ownerId: arg, targetRunId: runId);
    ref.invalidate(viewingRunProvider(arg));
  }

  Future<void> switchBack() async {
    await ref.read(databaseProvider).switchBackToLatest(arg);
    ref.invalidate(viewingRunProvider(arg));
  }

  Future<int> deleteLogs(List<String> runIds) =>
      ref.read(databaseProvider).deleteSyncLogs(ownerId: arg, runIds: runIds);
}

/// 全局 Provider 定义
final syncLogsProvider =
    StreamNotifierProvider.family<
      SyncLogsNotifier,
      List<SyncLogsEntry>,
      String
    >(() => SyncLogsNotifier());

/// 当前账号正在查看的历史 runId；null 表示在最新数据上。
final viewingRunProvider = FutureProvider.autoDispose.family<String?, String>(
  (ref, ownerId) => ref.watch(databaseProvider).viewingRunId(ownerId),
);
