import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/graphql_operation.dart';
import '../services/graphql_path_service.dart'; // 远程 API 获取
import 'settings_provider.dart'; // 访问 AppSettings
import '../services/log_service.dart';
import '../models/app_settings.dart'; // 导入 AppSettings 和 QueryIdSource
import 'package:material_ui/material_ui.dart'; // 用于 SnackBar

// 假设这是所有需要配置的 Operation Name 列表 (与 Service 中保持一致)
const List<String> _targetOperations = [
  'UserByRestId',
  'UsersByRestIds',
  'UserByScreenName',
  'UsersByScreenNames',
  'Followers',
  'Following',
];

// 辅助函数：生成默认路径（与 Service 中的默认值保持一致）
Map<String, String> _getDefaultQueryIds() {
  return {
    'UserByRestId': 'mxaYWwt52eAb6OAzYHMVzg',
    'UsersByRestIds': 'ubfbnAM4qTlMTOYleYhXSg',
    'UserByScreenName': 'AMIBMjtxEEATh4z8V9GtRg',
    'UsersByScreenNames': 'cACg_kWQkzNQ74lcK5rksQ',
    // 2026-12 X 重新部署前端后这两个 operation 的 queryId 变更，
    // 内置默认值同步更新，避免文档刷新失败时仍用旧 ID 打 404。
    'Followers': 'RE3xM4v1QcKYtlhEEcEuig',
    'Following': '28TzLNUpOoduwH1w8n3vlw',
  };
}

class GqlQueryIdState {
  final QueryIdSource source;
  final List<GraphQLOperation> apiOperations; // 从 JSON 获取的列表
  final Map<String, String>
  customQueryIds; // operationName -> customQueryId (来自 Settings)
  final String? selectedOperationName; // 当前选中的 Operation Name
  final bool isLoading;
  final String? error;
  final bool isApiDataLoaded; // (新) 标记 API 数据是否已成功加载过

  GqlQueryIdState({
    this.source = QueryIdSource.apiDocument,
    this.apiOperations = const [],
    this.customQueryIds = const {},
    this.selectedOperationName,
    this.isLoading = false,
    this.error,
    this.isApiDataLoaded = false, // (新) 默认未加载
  });

  GqlQueryIdState copyWith({
    QueryIdSource? source,
    List<GraphQLOperation>? apiOperations,
    Map<String, String>? customQueryIds,
    String? selectedOperationName,
    bool? isLoading,
    String? error,
    bool? isApiDataLoaded, // (新)
  }) {
    return GqlQueryIdState(
      source: source ?? this.source,
      apiOperations: apiOperations ?? this.apiOperations,
      customQueryIds: customQueryIds ?? this.customQueryIds,
      selectedOperationName:
          selectedOperationName ?? this.selectedOperationName,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      isApiDataLoaded: isApiDataLoaded ?? this.isApiDataLoaded, // (新)
    );
  }
}

class GqlQueryIdNotifier extends StateNotifier<GqlQueryIdState> {
  final Ref _ref;
  final GraphQLService _graphQLApiService;

  GqlQueryIdNotifier(this._ref, this._graphQLApiService)
    : super(GqlQueryIdState()) {
    // 1. 监听 SettingsProvider，以获取最新的 Custom QueryIds 和 Source
    _ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
      if (next.hasValue) {
        final settings = next.value!;
        final newCustomQueryIds = _ensureAllQueryIdsExist(
          settings.customGqlQueryIds,
        );
        final existingOpsByName = {
          for (final op in state.apiOperations) op.operationName: op,
        };
        final List<GraphQLOperation> persistedApiOps =
            _convertPersistedQueryIdsToOperations(
              newCustomQueryIds,
              existingOpsByName: existingOpsByName,
            );
        // 从 Settings 中读取 source
        state = state.copyWith(
          customQueryIds: newCustomQueryIds,
          source: settings.gqlQueryIdSource,
          apiOperations: persistedApiOps,
          isApiDataLoaded: persistedApiOps.length == _targetOperations.length,
        );
      }
    });

    // 2. 初始加载本地状态 (不自动获取 API)
    _initialLoadLocalState();
  }

  // (新) 仅加载本地状态，不自动获取 API 数据
  Future<void> _initialLoadLocalState() async {
    // 确保 Settings 已加载
    final settingsAsync = _ref.read(settingsProvider);
    if (!settingsAsync.hasValue) {
      // 如果还没有值，直接返回或抛出异常
      return;
    }
    final currentSettings = settingsAsync.value!;

    final customQueryIds = _ensureAllQueryIdsExist(
      currentSettings.customGqlQueryIds,
    );

    // 默认选择第一个 Operation Name
    final firstOpName = _targetOperations.first;

    // 需要定义 persistedApiOps
    final persistedApiOps = _convertPersistedQueryIdsToOperations(
      customQueryIds,
    );

    state = state.copyWith(
      customQueryIds: customQueryIds,
      isLoading: false,
      selectedOperationName: firstOpName,
      source: currentSettings.gqlQueryIdSource,
      apiOperations: persistedApiOps,
      isApiDataLoaded: persistedApiOps.length == _targetOperations.length,
    );
  }

  List<GraphQLOperation> _convertPersistedQueryIdsToOperations(
    Map<String, String> paths, {
    Map<String, GraphQLOperation> existingOpsByName = const {},
  }) {
    final List<GraphQLOperation> ops = [];
    for (final opName in _targetOperations) {
      final queryId = paths[opName];
      if (queryId != null && queryId.isNotEmpty) {
        final existing = existingOpsByName[opName];
        ops.add(
          GraphQLOperation(
            queryId: queryId,
            operationName: opName,
            featureSwitches: existing?.featureSwitches ?? const [],
            fieldToggles: existing?.fieldToggles ?? const [],
          ),
        );
      }
    }
    return ops;
  }

  // 确保 customQueryIds 包含所有 targetOperations 的默认值
  Map<String, String> _ensureAllQueryIdsExist(Map<String, String> paths) {
    final defaults = _getDefaultQueryIds();
    final Map<String, String> result = Map.from(paths);
    for (final opName in _targetOperations) {
      if (!result.containsKey(opName) || result[opName]!.isEmpty) {
        result[opName] = defaults[opName]!;
      }
    }
    // 旧版本持久化下来的 queryId 可能已经失效：如果文档刷新失败，用户会一直
    // 拿着旧 ID 打 404。这里把已知作废的 ID 直接换成本次内置的新值。
    result.forEach((opName, queryId) {
      final replacement = _staleQueryIdReplacements[queryId];
      if (replacement != null && defaults[opName] == replacement) {
        result[opName] = replacement;
      }
    });
    return result;
  }

  /// 已知作废的 queryId → 当前有效值。
  static const Map<String, String> _staleQueryIdReplacements = {
    'Xe3y9_ndZ9-RtWz8zd_wpg': 'RE3xM4v1QcKYtlhEEcEuig', // Followers
    'eDqlbOS46zda8jDT8dEQ_Q': '28TzLNUpOoduwH1w8n3vlw', // Following
  };

  // 用户点击 Refresh 按钮时调用
  Future<void> loadApiData(BuildContext context) async {
    state = state.copyWith(isLoading: true, error: null);

    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final theme = Theme.of(context);

    try {
      final operations = await _graphQLApiService.fetchAndParseOperations();
      final Map<String, String> newApiQueryIds = _ensureAllQueryIdsExist({
        for (var op in operations) op.operationName: op.queryId,
      });
      await _ref
          .read(settingsProvider.notifier)
          .updateCustomGqlQueryIds(newApiQueryIds);

      state = state.copyWith(
        apiOperations: operations,
        customQueryIds: newApiQueryIds,
        isLoading: false,
        error: null,
        isApiDataLoaded: true, // 成功加载
      );
    } catch (e, s) {
      logger.e(
        "User refresh of GraphQL API paths failed: $e",
        error: e,
        stackTrace: s,
      );

      // 1. SnackBar 报错
      scaffoldMessenger.showSnackBar(
        SnackBar(
          content: Text(
            "API Refresh Failed: ${e.toString()}",
            style: TextStyle(color: theme.colorScheme.onError),
          ),
          backgroundColor: theme.colorScheme.error,
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          margin: const EdgeInsets.all(12),
        ),
      );

      // 2. 停止获取，并确保 API 列表为空，isApiDataLoaded 为 false
      state = state.copyWith(
        isLoading: false,
        error: "API Refresh Failed: ${e.toString()}",
        apiOperations: [], // 清空 API 列表
        isApiDataLoaded: false, // 标记为加载失败
      );
    }
  }

  void setSource(QueryIdSource newSource) {
    // 1. 更新 Settings (持久化)
    _ref.read(settingsProvider.notifier).updateGqlQueryIdSource(newSource);
    // 2. state 会通过 listen 自动更新
  }

  void setSelectedOperation(String name) {
    state = state.copyWith(selectedOperationName: name);
  }

  // 更新单个自定义路径并持久化 (调用 SettingsNotifier)
  void updateCustomQueryId(String operationName, String newQueryId) {
    _ref
        .read(settingsProvider.notifier)
        .updateCustomGqlQueryId(operationName, newQueryId);
    // state 会通过 listen 自动更新
  }

  // 重置所有自定义路径到默认值 (调用 SettingsNotifier)
  void resetCustomQueryIds() {
    _ref
        .read(settingsProvider.notifier)
        .resetCustomGqlQueryIds(_getDefaultQueryIds());
    // state 会通过 listen 自动更新
  }

  // 辅助方法：获取当前选定操作的实际路径 (用于 UI 显示)
  String getCurrentQueryIdForDisplay(String operationName) {
    if (state.source == QueryIdSource.apiDocument) {
      // 如果 API 数据未加载，或者当前操作不在已加载的列表中，则显示默认路径
      final op = state.apiOperations.firstWhere(
        (e) => e.operationName == operationName,
        orElse: () => GraphQLOperation(
          operationName: '',
          queryId:
              _getDefaultQueryIds()[operationName] ??
              'N/A: API Data Not Available',
        ),
      );
      return op.queryId;
    } else {
      return state.customQueryIds[operationName] ?? '';
    }
  }

  // 辅助方法：获取当前选定操作的实际路径 (用于生成 ID)
  String getCurrentQueryIdForGeneration() {
    final selectedName = state.selectedOperationName;
    if (selectedName == null) return '';

    if (state.source == QueryIdSource.apiDocument) {
      final op = state.apiOperations.firstWhere(
        (e) => e.operationName == selectedName,
        orElse: () => GraphQLOperation(
          operationName: '',
          queryId: _getDefaultQueryIds()[selectedName] ?? '', // 失败时使用默认路径
        ),
      );
      return op.queryId;
    } else {
      return state.customQueryIds[selectedName] ?? '';
    }
  }

  DateTime? _lastSilentRefreshAt;
  static const _silentRefreshTtl = Duration(hours: 6);

  /// Silently refreshes GraphQL operations (QueryIds + feature metadata) from
  /// the TIAD API document when [QueryIdSource.apiDocument] is active.
  /// Failures are logged without clearing cached/default QueryIds.
  Future<bool> refreshApiDataSilently({bool force = false}) async {
    if (state.source != QueryIdSource.apiDocument) {
      return false;
    }
    final last = _lastSilentRefreshAt;
    if (!force &&
        state.isApiDataLoaded &&
        last != null &&
        DateTime.now().difference(last) < _silentRefreshTtl) {
      return true;
    }
    try {
      final operations = await _graphQLApiService.fetchAndParseOperations();
      if (operations.isEmpty) {
        return false;
      }
      final Map<String, String> newApiQueryIds = _ensureAllQueryIdsExist({
        for (var op in operations) op.operationName: op.queryId,
      });
      await _ref
          .read(settingsProvider.notifier)
          .updateCustomGqlQueryIds(newApiQueryIds);

      _lastSilentRefreshAt = DateTime.now();
      state = state.copyWith(
        apiOperations: operations,
        customQueryIds: newApiQueryIds,
        isLoading: false,
        error: null,
        isApiDataLoaded: true,
      );
      return true;
    } catch (e, s) {
      logger.w(
        "Silent refresh of GraphQL API paths failed; falling back to cached/default QueryIds: $e",
        error: e,
        stackTrace: s,
      );
      return false;
    }
  }

  List<String> getFeatureSwitches(String operationName) {
    for (final op in state.apiOperations) {
      if (op.operationName == operationName) {
        return op.featureSwitches;
      }
    }
    return const [];
  }

  List<String> getFieldToggles(String operationName) {
    for (final op in state.apiOperations) {
      if (op.operationName == operationName) {
        return op.fieldToggles;
      }
    }
    return const [];
  }

  List<String> get targetOperations => _targetOperations;
}

final gqlQueryIdProvider =
    StateNotifierProvider<GqlQueryIdNotifier, GqlQueryIdState>((ref) {
      return GqlQueryIdNotifier(
        ref,
        ref.read(graphQLServiceProvider), // 来自 graphql_path_service.dart
      );
    });
