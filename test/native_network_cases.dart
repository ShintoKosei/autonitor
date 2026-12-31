part of 'native_core_test.dart';

class _QueryDocument extends Fake implements GraphQLService {
  int calls = 0;
  Future<List<GraphQLOperation>> Function() fetch = () async => [];

  @override
  Future<List<GraphQLOperation>> fetchAndParseOperations() {
    calls++;
    return fetch();
  }
}

class _TransactionService extends Fake implements XClientTransactionService {
  int calls = 0;

  @override
  String generateTransactionId({
    required String method,
    required String url,
    int? timeNowOverride,
  }) => '$method $url ${++calls}';
}

void _networkCases() {
  const endpoint = 'https://remote.example/proxy';
  const other = 'https://other.example/proxy';
  const key = 'fake-network-key';
  const op = 'Followers';
  late _QueryDocument document;
  late _TransactionService transactions;
  late int bootstraps;

  setUp(() {
    document = _QueryDocument();
    transactions = _TransactionService();
    bootstraps = 0;
  });

  _Fixture fixture({bool failFirst = false, Duration? timeout}) => _Fixture(
    timeout: timeout ?? const Duration(seconds: 3),
    extraOverrides: [
      graphQLServiceProvider.overrideWithValue(document),
      xctServiceProvider.overrideWith((_) async {
        bootstraps++;
        if (failFirst && bootstraps == 1) {
          throw PlatformException(code: 'unsafe', message: key, details: key);
        }
        return transactions;
      }),
    ],
  );

  test('reading network settings is local and never returns the key', () async {
    final f = fixture();
    final settings = AppSettings(
      apiRequestMode: 'native',
      remoteFastApiUrl: endpoint,
      fastApiApiKey: key,
      syncFetchMode: SyncFetchMode.expert,
    );
    f.settings.value = settings;
    final network = await f.core.network();
    expect(network.mode, 'native');
    expect(network.remoteURL, endpoint);
    expect(network.hasKey, isTrue);
    expect(network.toString(), isNot(contains(key)));
    expect(network.operations, contains(op));
    expect(network.defaults.keys, unorderedEquals(network.operations));
    expect(network.queryIds, network.defaults);
    expect(network.customIds, network.defaults);
    expect(f.settings.value, same(settings));
    expect(document.calls, 0);
    expect(bootstraps, 0);
  });

  test(
    'changes transport and key atomically and normalizes the sync plan',
    () async {
      final f = fixture();
      f.settings.value = AppSettings(
        apiRequestMode: 'native',
        syncFetchMode: SyncFetchMode.fastest,
        historyLimitN: 9,
      );
      final remote = await f.core.saveNetwork(
        'curl_cffi',
        ' $endpoint ',
        ' $key ',
      );
      expect(remote.plan, SyncPlan.fastest);
      expect(remote.toString(), isNot(contains(key)));
      expect(f.settings.value.fastApiApiKey, key);
      expect(f.settings.value.remoteFastApiUrl, endpoint);
      final local = await f.core.saveNetwork('dio', endpoint, null);
      expect(local.plan, SyncPlan.fast);
      expect(local.availablePlans, [SyncPlan.fast]);
      expect(f.settings.value.syncFetchMode, SyncFetchMode.fast);
      expect(f.settings.value.fastApiApiKey, key);
      expect(f.settings.value.historyLimitN, 9);
      await f.core.saveNetwork('native', endpoint, '');
      expect((await f.core.network()).hasKey, isFalse);
      expect(f.settings.value.fastApiApiKey, isEmpty);
      expect(bootstraps, 0);
      expect(document.calls, 0);
    },
  );

  test('changing endpoints cannot silently forward an existing key', () async {
    final f = fixture();
    await f.core.saveNetwork('curl_cffi', endpoint, key);
    await expectLater(
      f.core.saveNetwork('curl_cffi', other, null),
      _failure('invalid_request'),
    );
    expect(f.settings.value.remoteFastApiUrl, endpoint);
    expect(f.settings.value.fastApiApiKey, key);
    await f.core.saveNetwork('curl_cffi', other, 'second-key');
    expect(f.settings.value.fastApiApiKey, 'second-key');
    await f.core.saveNetwork('native', endpoint, null);
    expect(f.settings.value.fastApiApiKey, isEmpty);
  });

  test('invalid remote settings are rejected without partial saves', () async {
    final f = fixture();
    final original = f.settings.value;
    for (final (mode, url, secret) in [
      ('unknown', endpoint, key),
      ('curl_cffi', '', key),
      ('curl_cffi', endpoint, ''),
      ('curl_cffi', endpoint, 'invalid\nkey'),
      ('curl_cffi', 'http:///missing-host', key),
      ('native', 'file:///path', key),
      ('dio', 'https://bad host/', key),
      ('curl_cffi', 'https://name:pass@remote.example/', key),
      ('curl_cffi', 'https://remote.example/?apikey=$key', key),
    ]) {
      await expectLater(
        f.core.saveNetwork(mode, url, secret),
        _failure('invalid_request'),
      );
    }
    expect(f.settings.value, same(original));
  });

  test('migrates retired IDs while preserving genuine custom IDs', () async {
    final f = fixture();
    f.settings.value = AppSettings.fromJson({
      'gqlQueryIdSource': QueryIdSource.custom.name,
      'customGqlQueryIds': {
        'Followers': 'Xe3y9_ndZ9-RtWz8zd_wpg',
        'Following': 'eDqlbOS46zda8jDT8dEQ_Q',
        'UserByRestId': 'user-override',
      },
    });
    final network = await f.core.network();
    expect(network.custom, isTrue);
    for (final name in ['Followers', 'Following']) {
      expect(network.customIds[name], network.defaults[name]);
    }
    expect(network.customIds['UserByRestId'], 'user-override');
    expect(document.calls, 0);
  });

  test(
    'legacy settings preserve the active source and migrate on round trip',
    () {
      for (final source in QueryIdSource.values) {
        final settings = AppSettings.fromJson({
          'gqlQueryIdSource': source.name,
          'customGqlQueryIds': {op: 'legacy'},
        });
        expect(settings.customGqlQueryIds[op], 'legacy');
        expect(
          settings.apiGqlQueryIds[op],
          source == QueryIdSource.apiDocument ? 'legacy' : null,
        );
        final restored = AppSettings.fromJson(settings.toJson());
        expect(restored.gqlQueryIdSource, source);
        expect(restored.customGqlQueryIds, settings.customGqlQueryIds);
        expect(restored.apiGqlQueryIds, settings.apiGqlQueryIds);
      }
    },
  );

  test(
    'custom edits, forced refreshes and defaults remain independent',
    () async {
      final f = fixture();
      final initial = await f.core.network();
      final saved = await f.core.saveQueries(true, {
        op: ' custom-id_1 ',
        'Following': 'second',
      });
      expect(saved.custom, isTrue);
      expect(saved.customIds[op], 'custom-id_1');
      expect(saved.queryIds, initial.defaults);
      final queries = f.providers.read(gqlQueryIdProvider.notifier);
      expect(queries.getCurrentQueryIdForDisplay(op), 'custom-id_1');
      document.fetch = () async => [
        GraphQLOperation(
          operationName: op,
          queryId: 'doc-${document.calls}',
          featureSwitches: const ['flag'],
        ),
      ];
      final refreshed = await f.core.refreshQueries();
      expect(refreshed.custom, isTrue);
      expect(refreshed.queryIds[op], 'doc-1');
      expect(refreshed.customIds, saved.customIds);
      expect(refreshed.queryIds['Following'], initial.defaults['Following']);
      expect(queries.getCurrentQueryIdForDisplay(op), 'custom-id_1');
      final switched = await f.core.saveQueries(false, {op: 'ignored'});
      expect(switched.custom, isFalse);
      expect(switched.customIds, saved.customIds);
      expect(queries.getCurrentQueryIdForDisplay(op), 'doc-1');
      expect(queries.getFeatureSwitches(op), ['flag']);
      final fresh = await f.core.refreshQueries();
      expect(fresh.queryIds[op], 'doc-2');
      expect(document.calls, 2);
      final reopened = fixture();
      reopened.settings.value = AppSettings.fromJson(f.settings.value.toJson());
      final reloaded = await reopened.core.network();
      expect(reloaded.queryIds, fresh.queryIds);
      expect(reloaded.customIds, saved.customIds);
      final reset = await reopened.core.saveQueries(true, reloaded.defaults);
      expect(reset.customIds, initial.defaults);
      expect(reset.queryIds, fresh.queryIds);
    },
  );

  test('invalid batches and failed refreshes retain both saved maps', () async {
    final f = fixture();
    await f.core.saveQueries(true, {op: 'original'});
    final before = f.settings.value;
    for (final invalid in [
      {'Unknown': 'id'},
      {op: ' '},
      {op: 'path/id'},
    ]) {
      await expectLater(
        f.core.saveQueries(true, {'Following': 'new', ...invalid}),
        _failure('invalid_request'),
      );
    }
    await expectLater(
      f.core.refreshQueries(),
      _failure('query_refresh_failed'),
    );
    document.fetch = () async =>
        throw PlatformException(code: 'unsafe', message: 'raw response');
    await expectLater(
      f.core.refreshQueries(),
      _failure('query_refresh_failed'),
    );
    expect(f.settings.value, same(before));
    expect((await f.core.network()).customIds[op], 'original');
  });

  test('a timed-out document cannot overwrite a later refresh', () async {
    final f = fixture(timeout: const Duration(milliseconds: 250));
    final gate = Completer<List<GraphQLOperation>>();
    document.fetch = () => gate.future;
    await expectLater(
      f.core.refreshQueries(),
      _failure('query_refresh_failed'),
    );
    document.fetch = () async => [
      GraphQLOperation(operationName: op, queryId: 'new'),
    ];
    await f.core.refreshQueries();
    gate.complete([GraphQLOperation(operationName: op, queryId: 'stale')]);
    await pumpEventQueue();
    expect((await f.core.network()).queryIds[op], 'new');
    expect(f.settings.value.apiGqlQueryIds[op], 'new');
  });

  test(
    'generation validates before bootstrapping and reuses the service',
    () async {
      final f = fixture();
      for (final (method, url, count) in [
        ('PUT', endpoint, 1),
        ('GET', '/relative', 1),
        ('GET', 'file:///local', 1),
        ('GET', endpoint, 0),
        ('POST', endpoint, 51),
      ]) {
        await expectLater(
          f.core.generateIds(method, url, count),
          _failure('invalid_request'),
        );
      }
      expect(bootstraps, 0);
      expect(await f.core.generateIds('GET', endpoint, 1), ['GET $endpoint 1']);
      final ids = await f.core.generateIds('POST', '$other?q=1', 50);
      expect(ids, hasLength(50));
      expect(ids.last, 'POST $other?q=1 51');
      expect(bootstraps, 1);
      expect(document.calls, 0);
    },
  );

  test(
    'bootstrap failure leaks no exception details and retry works',
    () async {
      final f = fixture(failFirst: true);
      await expectLater(
        f.core.generateIds('POST', endpoint, 1),
        _failure('generation_failed'),
      );
      expect(await f.core.generateIds('POST', endpoint, 1), [
        'POST $endpoint 1',
      ]);
      expect(bootstraps, 2);
    },
  );
}
