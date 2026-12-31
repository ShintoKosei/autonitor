part of 'native_core.dart';

extension _NetworkSettings on NativeCoreAdapter {
  Future<NativeNetwork> _network() async {
    final settings = _settings;
    final queries = _providers.read(gqlQueryIdProvider.notifier);
    final state = _providers.read(gqlQueryIdProvider);
    final remote = settings.remoteFastApiUrl.trim();
    return NativeNetwork(
      mode: settings.apiRequestMode,
      // Old settings may contain embedded credentials. Never echo those.
      remoteURL: _validHttpURL(remote, endpoint: true) ? remote : '',
      hasKey: settings.fastApiApiKey.isNotEmpty,
      custom: state.source == QueryIdSource.custom,
      operations: queries.targetOperations,
      queryIds: queries.apiQueryIds,
      customIds: {
        for (final name in queries.targetOperations)
          name: state.customQueryIds[name]!,
      },
      defaults: queries.defaultQueryIds,
    );
  }

  Future<CoreSnapshot> _saveNetwork(
    String mode,
    String remoteURL,
    String? apiKey,
  ) async {
    final current = _settings;
    final remote = remoteURL.trim();
    // A retained key is scoped to the exact endpoint where it was entered.
    final key =
        apiKey?.trim() ??
        (remote == current.remoteFastApiUrl ? current.fastApiApiKey : '');
    if (!const {'dio', 'native', 'curl_cffi'}.contains(mode) ||
        (remote.isNotEmpty && !_validHttpURL(remote, endpoint: true)) ||
        (mode == 'curl_cffi' && (remote.isEmpty || key.isEmpty)) ||
        key.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw const _Rejected('invalid_request');
    }
    await _saveNetworkSettings(
      current.copyWith(
        apiRequestMode: mode,
        remoteFastApiUrl: remote,
        fastApiApiKey: key,
      ),
    );
    return _snapshot();
  }

  Future<NativeNetwork> _saveQueries(
    bool custom,
    Map<String, String> queryIds,
  ) async {
    final current = _settings;
    final ids = {...current.customGqlQueryIds};
    if (custom) {
      final operations = _providers
          .read(gqlQueryIdProvider.notifier)
          .targetOperations;
      for (final entry in queryIds.entries) {
        final id = entry.value.trim();
        if (!operations.contains(entry.key) ||
            !GqlQueryIdNotifier.isValidQueryId(id)) {
          throw const _Rejected('invalid_request');
        }
        ids[entry.key] = id;
      }
    }
    await _saveNetworkSettings(
      current.copyWith(
        gqlQueryIdSource: custom
            ? QueryIdSource.custom
            : QueryIdSource.apiDocument,
        customGqlQueryIds: ids,
      ),
    );
    return _network();
  }

  Future<void> _saveNetworkSettings(AppSettings updated) =>
      withPrivateLogValues(
        [_settings.fastApiApiKey, updated.fastApiApiKey],
        () => _providers
            .read(settingsProvider.notifier)
            .restoreSettings(updated)
            .timeout(timeout),
      );

  Future<NativeNetwork> _refreshQueries() async {
    final refreshed = await withPrivateLogValues([_settings.fastApiApiKey], () {
      return _providers
          .read(gqlQueryIdProvider.notifier)
          .refreshApiDataSilently(force: true, timeout: timeout);
    });
    if (!refreshed) throw const _Rejected('query_refresh_failed');
    return _network();
  }

  Future<List<String>> _generateIds(
    String method,
    String url,
    int count,
  ) async {
    final target = url.trim();
    if ((method != 'GET' && method != 'POST') ||
        count < 1 ||
        count > 50 ||
        !_validHttpURL(target)) {
      throw const _Rejected('invalid_request');
    }
    final provider = xctServiceProvider;
    try {
      final service = await _providers.read(provider.future).timeout(timeout);
      return List.generate(
        count,
        (_) => service.generateTransactionId(method: method, url: target),
      );
    } catch (_) {
      // A failed bootstrap is cached by FutureProvider until invalidated.
      _providers.invalidate(provider);
      throw const _Rejected('generation_failed');
    }
  }
}

bool _validHttpURL(String text, {bool endpoint = false}) {
  if (text.contains(RegExp(r'[\x00-\x20\x7f\\]'))) return false;
  final uri = Uri.tryParse(text);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      (!uri.hasPort || (uri.port > 0 && uri.port <= 65535)) &&
      (!endpoint || (!uri.hasQuery && !uri.hasFragment));
}
