part of 'native_core_test.dart';

class _DelayedLookup extends Fake implements SearchRepository {
  final requested = Completer<void>();
  final response = Completer<TwitterUser?>();

  @override
  Future<TwitterUser?> findUserById(String ownerId, String userId) {
    requested.complete();
    return response.future;
  }

  @override
  Future<List<String>> getFormerScreenNames(
    String ownerId,
    String userId,
  ) async => [];
}

void _profileCases() {
  const contact = '900';
  const latest = 'https://pbs.twimg.com/profile_images/900/latest_normal.jpg';
  const middle = 'https://pbs.twimg.com/profile_images/900/middle_normal.jpg';
  const earliest = 'https://pbs.twimg.com/profile_images/900/earliest.jpg';
  const banner = 'https://pbs.twimg.com/profile_banners/900/1234';
  const secret = 'not-for-the-bridge';

  Future<_Fixture> setup({SearchRepository? search}) async {
    final f = _Fixture(storedReports: true, search: search);
    final db = f.db;
    addTearDown(f.providers.read(historyWorkerProvider).dispose);
    for (final owner in ['101', '202']) {
      await db
          .into(db.loggedAccounts)
          .insert(
            LoggedAccountsCompanion.insert(
              id: owner,
              screenName: Value('owner$owner'),
              latestRawJson: Value(
                jsonEncode({
                  'rest_id': 'stale',
                  'name': 'Owner $owner',
                  'screen_name': 'owner$owner',
                  'birthdate_year': '1990',
                  'auth_token': secret,
                  'followers_count': 123,
                }),
              ),
            ),
          );
    }
    return f;
  }

  Future<void> put(
    _Fixture f,
    Map<String, dynamic> raw, {
    String owner = '101',
    String id = contact,
    String? avatarPath,
    String? bannerPath,
  }) async {
    await f.db
        .into(f.db.followUsers)
        .insert(
          FollowUsersCompanion.insert(
            ownerId: owner,
            userId: id,
            screenName: Value(raw['screen_name'] as String?),
            avatarUrl: Value(raw['avatar_url'] as String?),
            avatarLocalPath: Value(avatarPath),
            bannerLocalPath: Value(bannerPath),
            isFollower: const Value(true),
            latestRawJson: Value(jsonEncode(raw)),
            runId: const Value('R4'),
          ),
        );
  }

  Future<void> cache(
    _Fixture f,
    String url,
    String relative, {
    String kind = 'avatar',
  }) async {
    await f.db
        .into(f.db.mediaHistory)
        .insert(
          MediaHistoryCompanion.insert(
            mediaType: kind,
            remoteUrl: url,
            localFilePath: relative,
          ),
        );
  }

  test(
    'current, former and self lookups use owner-scoped row IDs and public fields',
    () async {
      final f = await setup();
      final db = f.db;
      await put(
        f,
        {
          'rest_id': 999,
          'screen_name': 'renamed',
          'name': 'Current',
          'is_follower': false,
          'is_following': true,
          'location': 'Here',
          'avatar_url': latest,
          'banner_url': banner,
          'avatar_local_path': '/elsewhere',
          'banner_local_path': '../elsewhere',
          'birthdate_year': '2004',
          'birthdate_month': 2,
          'birthdate_day': '9',
          'link': 'https://example.org/about',
          'professional_category': 'Writer',
          'automated_screen_name': 'publisher',
          'pinned_tweet_id_str': '123456',
          'can_dm': true,
          'can_media_tag': true,
          'kept_ids_status': 'temporarily_restricted',
          'followers_count': 1,
          'following_count': 2,
          'media_count': 3,
          'statuses_count': 4,
          'favourites_count': 5,
          'listed_count': 6,
          'joined_time': '2011-01-02',
          'cookie': secret,
          'legacy': {'key': secret},
          'work_experiences': [
            {
              'title': 'Developer',
              'company': 'Studio',
              'employment_type': 'Full time',
              'start_date': '2023',
              'end_date': '2025',
              'duration': '2y',
              'secret': secret,
            },
          ],
          'bio_links': [
            {'expanded_url': 'https://example.org/about', 'private': secret},
          ],
        },
        avatarPath: 'media_history/current.jpg',
        bannerPath: 'media_history/banner.jpg',
      );
      await put(f, {
        'rest_id': contact,
        'screen_name': 'other',
        'name': 'Other owner',
      }, owner: '202');
      for (final (index, name) in [
        'older',
        'OLDER',
        'previous',
        'other_owner',
      ].indexed) {
        await db
            .into(db.screenNameHistory)
            .insert(
              ScreenNameHistoryCompanion.insert(
                ownerId: name == 'other_owner' ? '202' : '101',
                userId: contact,
                screenName: name,
                changedAt: DateTime.utc(2025, 1, index + 1),
              ),
            );
      }
      final found = await f.core.profile('101', contact, null);
      expect(found.person.id, contact);
      expect(found.person.name, 'Current');
      expect(found.person.badge, RelationBadge.followsYou);
      expect(found.person.avatarPath, '/app/Support/media_history/current.jpg');
      expect(found.bannerPath, '/app/Support/media_history/banner.jpg');
      expect((found.avatarUrl, found.bannerUrl), (latest, banner));
      expect(found.birthday, '2004-02-09');
      expect(found.status, 'temporarily_restricted');
      expect(found.formerHandles, ['previous', 'OLDER']);
      expect(
        (found.location, found.link, found.profession),
        ('Here', 'https://example.org/about', 'Writer'),
      );
      expect(
        (found.joined, found.pinnedId, found.automatedBy),
        ('2011-01-02', '123456', 'publisher'),
      );
      expect(found.canDm && found.canMediaTag, isTrue);
      expect(
        found.jobs.single,
        NativeJob(
          title: 'Developer',
          company: 'Studio',
          kind: 'Full time',
          start: '2023',
          end: '2025',
          duration: '2y',
        ),
      );
      expect(found.counts, {
        'followers_count': 1,
        'following_count': 2,
        'media_count': 3,
        'statuses_count': 4,
        'favourites_count': 5,
        'listed_count': 6,
      });
      expect(found.json, contains('\n  "rest_id"'));
      expect(jsonDecode(found.json)['rest_id'], contact);
      expect(found.json, isNot(contains('_local_path')));
      expect(found.toString(), isNot(contains(secret)));
      expect(await f.core.profile('101', '', '@PRevious'), found);
      expect(await f.core.profile('101', '101', 'renamed'), found);
      await expectLater(
        f.core.profile('101', '', 'other_owner'),
        _failure('profile_not_found'),
      );
      await expectLater(
        f.core.profile('101', '202', null),
        _failure('profile_not_found'),
      );
      final self = await f.core.profile('101', '101', null);
      expect(self.person.id, '101');
      expect(self.birthday, '1990');
      expect(self.json, isNot(contains(secret)));
      expect(await f.core.profile('101', '', '@owner101'), self);
      await f.core.selectAccount('202');
      expect(
        (await f.core.profile('202', contact, null)).person.name,
        'Other owner',
      );
      await expectLater(
        f.core.profile('101', contact, null),
        _failure('account_changed'),
      );
    },
  );

  test(
    'unsafe image origins and out-of-container paths never reach Swift',
    () async {
      final f = await setup();
      for (final (index, url) in [
        'http://pbs.twimg.com/image.jpg',
        'https://pbs.twimg.com.invalid/image.jpg',
        'https://$secret@pbs.twimg.com/image.jpg',
        'https://pbs.twimg.com:4040/image.jpg',
        'https://pbs.twimg.com/image.jpg?auth_token=$secret',
        'file:///private/data.jpg',
      ].indexed) {
        final id = 'url$index';
        await put(
          f,
          {
            'rest_id': id,
            'screen_name': 'test',
            'avatar_url': url,
            'banner_url': url,
            'link': 'javascript:alert(1)',
            'birthdate_month': '2',
            'birthdate_day': '29',
          },
          id: id,
          avatarPath: '../Support-copy/a.jpg',
          bannerPath: '/app/Support-other/b.jpg',
        );
        final profile = await f.core.profile('101', id, null);
        expect(profile.birthday, '02-29');
        expect(profile.person.avatarPath, isNull);
        expect(profile.bannerPath, isNull);
        expect(profile.avatarUrl, isNull);
        expect(profile.bannerUrl, isNull);
        expect(profile.link, isNull);
        expect(profile.json, isNot(contains(url)));
        expect(profile.json, isNot(contains(secret)));
      }
    },
  );

  test(
    'profile reports use the saved person and inline edits without a history lookup',
    () async {
      final f = await setup();
      await put(f, {
        'rest_id': contact,
        'name': 'Today',
        'avatar_url': latest,
      }, avatarPath: 'media_history/today.jpg');
      await cache(
        f,
        middle.replaceFirst('_normal', '_400x400'),
        'media_history/middle.jpg',
      );
      await cache(f, earliest, 'media_history/early.jpg');
      final when = DateTime.utc(2024, 1, 1);
      await f.db
          .into(f.db.changeReports)
          .insert(
            ChangeReportsCompanion.insert(
              ownerId: '101',
              userId: contact,
              changeType: 'profile_update',
              timestamp: when,
              userSnapshotJson: Value(
                jsonEncode({
                  'user': {
                    'name': 'At change',
                    'screen_name': 'then',
                    'rest_id': contact,
                    'avatar_url': middle,
                    'avatar_local_path': 'not-current.jpg',
                  },
                  'diff': {
                    'name': {'old': 'Before', 'new': 'At change'},
                    'avatar_url': {'old': earliest, 'new': middle},
                    'cookie': {'old': secret, 'new': 'test'},
                    'bio': {
                      'old': {'secret': secret},
                      'new': 'After',
                    },
                  },
                }),
              ),
            ),
          );
      final page = await f.core.people(_request(category: 'profile_update'));
      final report = page.people.single;
      final snapshot = page.snapshots![0]!;
      expect(snapshot.timestampMs, when.millisecondsSinceEpoch);
      expect(snapshot.person.name, 'At change');
      expect(snapshot.person.avatarPath, report.avatarPath);
      expect(snapshot.json, isNot(contains(secret)));
      expect(snapshot.json, isNot(contains('not-current.jpg')));
      expect(report.name, 'At change');
      expect(report.avatarPath, '/app/Support/media_history/middle.jpg');
      expect(report.change!.timestampMs, when.millisecondsSinceEpoch);
      final avatar = report.change!.edits.singleWhere(
        (e) => e.field == 'avatar',
      );
      expect(avatar.beforePath, '/app/Support/media_history/early.jpg');
      expect(avatar.afterPath, '/app/Support/media_history/middle.jpg');
      expect(report.toString(), isNot(contains(secret)));
      expect(
        report.change!.edits.first,
        NativeEdit(field: 'name', before: 'Before', after: 'At change'),
      );
    },
  );

  group('work experience and profession', () {
    const jobs = [
      {
        'title': 'Engineer',
        'company': 'Studio',
        'employment_type': 'Contract',
        'start_date': '2020',
        'end_date': '2022',
        'private_note': secret,
      },
      {'title': 'Advisor', 'company': 'Labs'},
    ];
    const jobText =
        'Engineer · Studio · Contract (2020 - 2022)\nAdvisor · Labs';

    Future<PeoplePage> people(PeopleRequest request) async {
      const codec = NativeCore.pigeonChannelCodec;
      final reply = await TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .handlePlatformMessage(
            'dev.flutter.pigeon.autonitor.NativeCore.people',
            codec.encodeMessage([request]),
            null,
          );
      return (codec.decodeMessage(reply) as List).single as PeoplePage;
    }

    test(
      'reports carry legacy arrays, nulls and formatted lines through Pigeon',
      () async {
        final f = await setup();
        addTearDown(() => NativeCore.setUp(null));
        await f.core.register();
        await put(f, {'rest_id': contact, 'name': 'Current'});
        const text = 'Designer · Bureau\nWriter · Journal';
        const cases = <(Object?, Object?, String, String)>[
          (null, jobs, '', jobText),
          (jobs, null, jobText, ''),
          (jobs, text, jobText, text),
          (text, jobText, text, jobText),
          (jobs, jobText, jobText, jobText),
          (null, [], '', ''),
        ];
        for (final (i, values) in cases.indexed) {
          final diff = {
            'work_experiences': {'old': values.$1, 'new': values.$2},
            'unknown_attribute': {'old': secret, 'new': 'internal'},
          };
          await f.db
              .into(f.db.changeReports)
              .insert(
                ChangeReportsCompanion.insert(
                  ownerId: '101',
                  userId: contact,
                  changeType: 'profile_update',
                  timestamp: DateTime.utc(2025, 1, cases.length - i),
                  userSnapshotJson: Value(
                    jsonEncode(
                      i < 3
                          ? diff
                          : {
                              'user': {
                                'rest_id': contact,
                                'work_experiences': jobs,
                              },
                              'diff': diff,
                            },
                    ),
                  ),
                ),
              );
        }
        final result = await people(_request(category: 'profile_update'));
        expect(result.people, hasLength(cases.length));
        for (final (i, values) in cases.indexed) {
          final change = result.people[i].change;
          expect(result.snapshots![i]!.person.change, change);
          if (values.$3 == values.$4) {
            expect(change, isNull);
          } else {
            expect(
              change!.edits.single,
              NativeEdit(
                field: 'work_experiences',
                before: values.$3,
                after: values.$4,
              ),
            );
          }
        }
        expect(result.toString(), isNot(contains(secret)));
        expect(result.toString(), isNot(contains('unknown_attribute')));
      },
    );

    test(
      'history keeps job-only changes, discards equivalent arrays and preserves structured jobs',
      () async {
        final f = await setup();
        for (var i = 1; i <= 4; i++) {
          await f.logRun(i);
        }
        await put(f, {
          'rest_id': contact,
          'professional_category': 'Technology',
          'work_experiences': jobs,
        });
        await _runPatch(f, contact, 'R3', 4, {'work_experiences': jobs});
        await _runPatch(f, contact, 'R2', 3, {
          'work_experiences': [
            {'title': 'Intern', 'company': 'Studio'},
          ],
        });
        await _runPatch(f, contact, 'R1', 2, {
          'work_experiences': null,
          'professional_category': 'Student',
        });
        final changes = await f.core.profileChanges('101', contact);
        expect(changes, hasLength(2));
        expect(
          changes.first.change!.edits.single,
          NativeEdit(
            field: 'work_experiences',
            before: 'Intern · Studio',
            after: jobText,
          ),
        );
        expect(
          changes.last.change!.edits,
          unorderedEquals([
            NativeEdit(
              field: 'professional_category',
              before: 'Student',
              after: 'Technology',
            ),
            NativeEdit(
              field: 'work_experiences',
              before: '',
              after: 'Intern · Studio',
            ),
          ]),
        );
        final page = await f.core.profileHistory('101', contact, 1);
        expect(page.profiles.map((p) => p.runId), ['R2', 'R1']);
        final middle = page.profiles.first;
        expect(middle.profession, 'Technology');
        expect(
          middle.jobs.single,
          NativeJob(title: 'Intern', company: 'Studio'),
        );
        expect(middle.person.change!.edits, changes.last.change!.edits);
        expect(page.profiles.last.jobs, isEmpty);
        expect(page.profiles.last.profession, 'Student');
        expect(changes.toString(), isNot(contains(secret)));
        expect(page.toString(), isNot(contains(secret)));
      },
    );

    test(
      'job filtering ignores equal lists, preformatted text and empty values',
      () async {
        final f = await setup();
        final worker = f.providers.read(historyWorkerProvider);
        final payload = {
          'userId': contact,
          'latestRawJson': jsonEncode({'work_experiences': jobs}),
          'mediaHistory': [],
          'filterField': 'work_experiences',
          'historyEntries': [
            for (final (index, value) in [jobs, jobText, null, []].indexed)
              {
                'id': index,
                'timestampMs': 10 - index,
                'reverseDiffJson': jsonEncode({'work_experiences': value}),
              },
          ],
        };
        final history = await worker.run(payload) as Map;
        expect(history['total'], 1);
        expect((history['items'] as List).single['entryId'], 2);
        final latest =
            await worker.run({...payload, 'action': 'fetch_latest_diff'})
                as Map;
        expect(latest['timestampMs'], 8);
        expect(jsonDecode(latest['diffJson'] as String), {
          'work_experiences': {'old': '', 'new': jobText},
        });
      },
    );

    test(
      'snapshot comparisons expose both edits and the ending profile in both categories',
      () async {
        final f = await _runFixture();
        addTearDown(() => NativeCore.setUp(null));
        await f.core.register();
        await _runUser(
          f,
          contact,
          'R3',
          follower: true,
          fields: {
            'professional_category': 'Technology',
            'work_experiences': jobs,
            'internal': secret,
          },
        );
        await _runPatch(f, contact, 'R2', 3, {
          'professional_category': 'Student',
          'work_experiences': null,
          'internal': 'different',
        });
        for (final viewing in [false, true]) {
          if (viewing) {
            await f.core.changeRuns('101', RunOperation.view, ['R2'], 'R3');
          }
          final comparison = await f.core.compareRuns(
            '101',
            viewing ? null : 'R2',
          );
          for (final category in ['profile_update', 'profile_changed']) {
            expect(comparison.counts[category], 1);
            final page = await people(
              _request(category: category)..comparison = comparison,
            );
            final change = page.people.single.change!;
            expect(
              change.edits,
              unorderedEquals([
                NativeEdit(
                  field: 'professional_category',
                  before: 'Student',
                  after: 'Technology',
                ),
                NativeEdit(
                  field: 'work_experiences',
                  before: '',
                  after: jobText,
                ),
              ]),
            );
            final snapshot = page.snapshots![0]!;
            expect(snapshot.runId, 'R3');
            expect(snapshot.person.change, change);
            expect(snapshot.profession, 'Technology');
            expect(snapshot.jobs.map((j) => j.title), ['Engineer', 'Advisor']);
            expect(page.toString(), isNot(contains(secret)));
          }
        }
      },
    );
  });

  test(
    'legacy diffs reconstruct only known changes and never borrow a later picture',
    () async {
      final f = await setup();
      await put(f, {
        'name': 'Today',
        'location': 'Current location',
        'bio': 'Current biography',
        'avatar_url': latest,
      }, avatarPath: 'media_history/today.jpg');
      await cache(f, middle, 'media_history/middle.jpg');
      for (final avatarChanged in [false, true]) {
        await f.db
            .into(f.db.changeReports)
            .insert(
              ChangeReportsCompanion.insert(
                ownerId: '101',
                userId: contact,
                changeType: 'profile_update',
                timestamp: DateTime.utc(2024, 2, avatarChanged ? 2 : 1),
                userSnapshotJson: Value(
                  jsonEncode({
                    'name': {'old': 'Before', 'new': 'Saved'},
                    if (avatarChanged)
                      'avatar': {'old': earliest, 'new': middle},
                    'link': {
                      'old': 'file:///$secret',
                      'new': 'https://example.org/path',
                    },
                  }),
                ),
              ),
            );
      }
      final page = await f.core.people(_request(category: 'profile_update'));
      final people = page.people;
      expect(page.snapshots!.length, 2);
      for (final index in [0, 1]) {
        final snapshot = page.snapshots![index]!;
        expect(snapshot.person.id, contact);
        expect(snapshot.person.bio, isNull);
        expect(snapshot.location, isNull);
        expect(snapshot.link, 'https://example.org/path');
        expect(
          snapshot.timestampMs,
          DateTime.utc(2024, 2, 2 - index).millisecondsSinceEpoch,
        );
        expect(snapshot.person.avatarPath, people[index].avatarPath);
        expect(snapshot.json, isNot(contains(secret)));
      }
      expect(people.map((p) => p.name), everyElement('Saved'));
      expect(people.first.avatarPath, '/app/Support/media_history/middle.jpg');
      expect(people.last.avatarPath, isNull);
      expect(people.toString(), isNot(contains(secret)));
    },
  );

  test(
    'first concurrent history reads preserve business times, birthdays and each historical image',
    () async {
      final f = await setup();
      final db = f.db;
      await put(f, {
        'rest_id': contact,
        'screen_name': 'screen',
        'name': 'Current',
        'followers_count': 40,
        'birthdate_year': '1999',
        'birthdate_month': '8',
        'birthdate_day': '9',
        'avatar_url': latest,
        'avatar_local_path': 'media_history/current.jpg',
        'banner_url': banner,
        'banner_local_path': 'media_history/current-banner.jpg',
        'cookie': secret,
      }, avatarPath: 'media_history/current.jpg');
      await cache(f, latest, 'media_history/current.jpg');
      await cache(f, middle, 'media_history/middle.jpg');
      await cache(f, earliest, '../bad.jpg');
      await cache(f, earliest, 'media_history/wrong-kind.jpg', kind: 'banner');
      await cache(
        f,
        banner,
        'media_history/current-banner.jpg',
        kind: 'banner',
      );
      for (var i = 1; i <= 4; i++) {
        await f.logRun(i);
        // The same run ID is legal for another owner.
        await db
            .into(db.syncLogs)
            .insert(
              SyncLogsCompanion.insert(
                ownerId: const Value('202'),
                runId: 'R$i',
                timestamp: DateTime.utc(2026, 5, i),
                status: 1,
              ),
            );
      }
      final patches = [
        {
          'name': 'First',
          'avatar_url': earliest,
          'banner_url': null,
          'followers_count': 10,
        },
        {'birthdate_day': '8', 'followers_count': 20},
        {'name': 'Middle', 'avatar_url': middle, 'followers_count': 30},
      ];
      for (final (index, patch) in patches.indexed) {
        final run = index + 1;
        await db
            .into(db.followUsersHistory)
            .insert(
              FollowUsersHistoryCompanion.insert(
                ownerId: '101',
                userId: contact,
                reverseDiffJson: jsonEncode(patch),
                timestamp: DateTime.utc(2025, 1, run + 1),
                runId: Value('R$run'),
              ),
            );
      }
      final (changes, page, metric) = await (
        f.core.profileChanges('101', contact),
        f.core.profileHistory('101', contact, 1),
        f.core.profileMetric('101', contact, 'followers_count'),
      ).wait;
      expect(metric.map((sample) => sample.value), [10, 20, 30, 40]);
      expect(metric.map((sample) => sample.timestampMs), [
        for (var i = 1; i <= 4; i++)
          DateTime.utc(2025, 1, i).millisecondsSinceEpoch,
      ]);
      expect(changes.map((p) => p.name), ['Current', 'Middle', 'Middle']);
      expect(changes[1].change!.edits.single.field, 'birthdate');
      expect(changes[1].change!.edits.single.before, '1999-08-08');
      expect(changes[1].change!.edits.single.after, '1999-08-09');
      expect(
        changes.first.change!.timestampMs,
        DateTime.utc(2025, 1, 4).millisecondsSinceEpoch,
      );
      final avatar = changes.first.change!.edits.singleWhere(
        (e) => e.field == 'avatar',
      );
      expect((avatar.before, avatar.after), (middle, latest));
      expect(avatar.beforePath, '/app/Support/media_history/middle.jpg');
      expect(avatar.afterPath, '/app/Support/media_history/current.jpg');
      expect(changes.last.avatarPath, '/app/Support/media_history/middle.jpg');
      expect(
        changes.last.change!.edits
            .singleWhere((e) => e.field == 'banner')
            .afterPath,
        '/app/Support/media_history/current-banner.jpg',
      );
      expect((page.page, page.pageCount, page.totalCount), (1, 1, 3));
      expect(page.profiles.map((p) => p.runId), ['R3', 'R2', 'R1']);
      expect(
        page.profiles.first.timestampMs,
        DateTime.utc(2025, 1, 3).millisecondsSinceEpoch,
      );
      expect(
        page.profiles.first.person.change!.timestampMs,
        page.profiles.first.timestampMs,
      );
      expect(
        page.profiles.first.person.change!.edits.single.field,
        'birthdate',
      );
      expect(
        page.profiles.first.person.avatarPath,
        '/app/Support/media_history/middle.jpg',
      );
      expect(page.profiles.last.person.avatarPath, isNull);
      expect(page.profiles.last.bannerPath, isNull);
      expect(page.profiles.last.avatarUrl, earliest);
      expect(page.profiles.last.person.name, 'First');
      expect(page.profiles.last.birthday, '1999-08-08');
      expect(page.toString(), isNot(contains(secret)));
      expect(page.profiles.last.json, isNot(contains('current.jpg')));
    },
  );

  test(
    'account snapshots paginate after filtering, clamp and retain only relevant changes',
    () async {
      final f = await setup();
      final db = f.db;
      await f.logRun(28);
      for (var i = 1; i <= profileHistoryPageSize + 1; i++) {
        await db
            .into(db.accountProfileHistory)
            .insert(
              AccountProfileHistoryCompanion.insert(
                ownerId: '101',
                reverseDiffJson: jsonEncode({'name': 'Version $i'}),
                timestamp: DateTime.utc(2025, 1, i),
              ),
            );
      }
      await db
          .into(db.accountProfileHistory)
          .insert(
            AccountProfileHistoryCompanion.insert(
              ownerId: '101',
              reverseDiffJson: '{"followers_count":90}',
              timestamp: DateTime.utc(2025, 1, 25),
            ),
          );
      final first = await f.core.profileHistory('101', '101', 1);
      expect(
        (first.totalCount, first.pageCount),
        (profileHistoryPageSize + 1, 2),
      );
      expect(first.profiles, hasLength(profileHistoryPageSize));
      final last = await f.core.profileHistory('101', '101', 8);
      expect(last.page, 2);
      expect(last.profiles.single.person.name, 'Version 1');
      expect(last.profiles.single.person.id, '101');
      expect(last.profiles.single.runId, isNull);
      expect(last.profiles.single.person.change, isNotNull);
      final empty = await f.core.profileHistory('101', 'no_history', 2);
      expect((empty.page, empty.pageCount, empty.totalCount), (1, 1, 0));
      expect(empty.profiles, isEmpty);
      expect(await f.core.profileChanges('101', 'no_history'), isEmpty);
      final followers = await f.core.profileMetric(
        '101',
        '101',
        'followers_count',
      );
      expect(followers.last.value, 123);
      expect(
        followers.last.timestampMs,
        DateTime.utc(2025, 1, 28).millisecondsSinceEpoch,
      );
    },
  );

  test(
    'malformed input, private metrics and stale account responses are rejected safely',
    () async {
      final lookup = _DelayedLookup();
      final f = await setup(search: lookup);
      await expectLater(
        f.core.profile('101', '', null),
        _failure('invalid_request'),
      );
      await expectLater(
        f.core.profile('101', contact, '@bad/name'),
        _failure('invalid_request'),
      );
      await expectLater(
        f.core.profileHistory('101', contact, 0),
        _failure('invalid_request'),
      );
      await expectLater(
        f.core.profileChanges('101', '../user'),
        _failure('invalid_request'),
      );
      await expectLater(
        f.core.profileMetric('101', contact, 'cookie'),
        _failure('invalid_request'),
      );
      await expectLater(
        f.core.profileMetric('202', contact, 'media_count'),
        _failure('account_changed'),
      );
      final pending = f.core.profile('101', contact, null);
      await lookup.requested.future;
      await f.core.selectAccount('202');
      lookup.response.complete(
        const TwitterUser(restId: contact, screenName: 'old-owner'),
      );
      await expectLater(pending, _failure('account_changed'));
      expect(f.accounts.logins, 0);
      expect(f.sync.starts, isEmpty);
    },
  );
}
