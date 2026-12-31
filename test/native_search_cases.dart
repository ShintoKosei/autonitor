part of 'native_core_test.dart';

void _searchCases() {
  late _Fixture f;
  setUp(() async {
    f = _Fixture();
    for (final (owner, id, status, kept) in [
      ('101', '1', null, null),
      ('101', '2', 'normal', 'temporarily_restricted'),
      ('101', '3', 'deactivated', null),
      ('101', '4', 'suspended', null),
      ('202', '5', 'normal', null),
      ('202', '1', 'normal', null),
    ]) {
      await f.db
          .into(f.db.followUsers)
          .insert(
            FollowUsersCompanion.insert(
              ownerId: owner,
              userId: id,
              name: Value('Title $id'),
              screenName: Value('user$id'),
              bio: Value('Bio $id'),
              latestRawJson: Value(
                const JsonEncoder.withIndent('  ').convert({
                  'rest_id': 'old',
                  'name': '$owner $id',
                  'screen_name': 'user$id',
                  'location': 'Town $id',
                  'link': 'url$id',
                  'bio': 'Bio $id',
                  'status': status,
                  'kept_ids_status': kept,
                  'is_verified': true,
                  'is_protected': id == '1',
                }),
              ),
            ),
          );
    }
  });

  Future<List<String>> search({
    String text = '',
    NativeField? field,
    List<NativeStatus> statuses = const [],
    RelationFilter protection = RelationFilter.all,
  }) async {
    final result = await f.core.people(
      PeopleRequest(
        ownerId: '101',
        text: text,
        page: 1,
        following: RelationFilter.all,
        follower: RelationFilter.all,
        verified: RelationFilter.yes,
        filters: NativeSearch(
          fields: [?field],
          statuses: statuses,
          protectedOnly: protection,
        ),
      ),
    );
    return result.people.map((p) => p.id).toList();
  }

  test('Pigeon transports nested criteria and preserves enum values', () async {
    addTearDown(() => NativeCore.setUp(null));
    await f.core.register();
    final request = PeopleRequest(
      ownerId: '101',
      text: 'Town',
      page: 1,
      following: RelationFilter.all,
      follower: RelationFilter.all,
      verified: RelationFilter.yes,
      filters: NativeSearch(
        fields: [NativeField.location],
        statuses: [NativeStatus.normal, NativeStatus.suspended],
        protectedOnly: RelationFilter.no,
      ),
    );
    const codec = NativeCore.pigeonChannelCodec;
    final reply = await TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger
        .handlePlatformMessage(
          'dev.flutter.pigeon.autonitor.NativeCore.people',
          codec.encodeMessage([request]),
          null,
        );
    final result = (codec.decodeMessage(reply) as List).single as PeoplePage;
    expect(result.people.single.id, '4');
  });

  test('scopes text to one of six fields even for formatted JSON', () async {
    for (final (field, query) in [
      (NativeField.restId, '1'),
      (NativeField.name, 'title 1'),
      (NativeField.screenName, 'User1'),
      (NativeField.bio, 'bio 1'),
      (NativeField.location, 'Town 1'),
      (NativeField.link, 'url1'),
    ]) {
      expect(await search(text: query, field: field), ['1']);
    }
    expect(await search(text: 'url1', field: NativeField.location), isEmpty);
    expect(await search(text: 'bio 1', field: NativeField.link), isEmpty);
    expect(await search(text: 'user1'), ['1']);
    expect(await search(statuses: NativeStatus.values), await search());
  });

  test(
    'status and protection work without text and normal excludes restrictions',
    () async {
      expect(await search(statuses: [NativeStatus.normal]), ['1']);
      expect(await search(statuses: [NativeStatus.temporarilyRestricted]), [
        '2',
      ]);
      expect(
        await search(
          statuses: [NativeStatus.suspended, NativeStatus.deactivated],
        ),
        ['3', '4'],
      );
      expect(await search(protection: RelationFilter.yes), ['1']);
      expect(await search(protection: RelationFilter.no), ['2', '3', '4']);
    },
  );

  test(
    'recents respect owner, order, deletion, deduplication and bounds',
    () async {
      final result = await f.core.recentPeople('101', [
        '5',
        '2',
        '1',
        '2',
        'missing',
      ]);
      expect(result.map((p) => p.name), ['101 2', '101 1']);
      await expectLater(
        f.core.recentPeople('202', ['1']),
        _failure('account_changed'),
      );
      await expectLater(
        f.core.recentPeople('101', List.filled(13, '2')),
        _failure('invalid_request'),
      );
    },
  );
}
