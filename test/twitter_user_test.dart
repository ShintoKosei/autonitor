import 'dart:convert';
import 'package:autonitor/core/new_network_data_fetcher.dart';
import 'package:autonitor/models/twitter_user.dart';
import 'package:autonitor/services/database.dart' show FollowUser;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fromGraphQL normalizes empty website.url to null and parses 2026 counters', () {
    final user = TwitterUser.fromGraphQL({
      '__typename': 'User',
      'rest_id': '2092667492531605504',
      'core': {
        'created_at': 'Wed Aug 26 17:37:45 +0000 2026',
        'name': 'Test User',
        'screen_name': 'aginlab12',
      },
      'action_counts': {'favorites_count': 43331},
      'relationship_counts': {'followers': 2162, 'following': 1938},
      'tweet_counts': {'media_tweets': 67, 'tweets': 5596},
      'pinned_items': {
        'tweet_ids_str': ['2106861676662493388'],
      },
      'website': {'url': ''},
    }, 'run1');

    expect(user.link, isNull);
    expect(user.followersCount, 2162);
    expect(user.followingCount, 1938);
    expect(user.statusesCount, 5596);
    expect(user.mediaCount, 67);
    expect(user.favouritesCount, 43331);
    expect(user.pinnedTweetIdStr, '2106861676662493388');
  });

  test('fromGraphQL parses WorkExperienceEntryFragment schema and round-trips JSON', () {
    final user = TwitterUser.fromGraphQL({
      '__typename': 'User',
      'rest_id': '123',
      'core': {'name': 'Test', 'screen_name': 'test'},
      'work_experience': {
        'entries': [
          {
            'id': '1',
            'title': 'igpt领袖',
            'company_name': '来自月球的igpt境外势力',
            'employment_type': 'FREELANCE',
            'start_year': 1989,
            'start_month': 6,
            'company_image': {
              'result': {
                'media_info': {
                  'original_img_url': 'https://pbs.twimg.com/media/example.jpg',
                },
              },
            },
          },
        ],
      },
    }, 'run1');

    expect(user.workExperiences, hasLength(1));
    final exp = user.workExperiences.first;
    expect(exp['title'], 'igpt领袖');
    expect(exp['company'], '来自月球的igpt境外势力');
    expect(exp['employment_type'], '自由职业');
    expect(exp['start_date'], '1989年6月');
    expect(exp['end_date'], '至今');
    expect(exp['duration'], isNotEmpty);
    expect(exp['icon_url'], 'https://pbs.twimg.com/media/example.jpg');

    final roundTrip = TwitterUser.fromJson(user.toJson());
    expect(roundTrip.workExperiences, equals(user.workExperiences));
  });

  test('retainUnavailableExpertFieldsFrom preserves listedCount and workExperiences', () {
    const previous = TwitterUser(
      restId: '1',
      screenName: 'a',
      listedCount: 42,
      workExperiences: [
        {'title': 'Engineer', 'company': 'X'},
      ],
    );
    const incoming = TwitterUser(restId: '1', screenName: 'a');

    final merged = incoming.retainUnavailableExpertFieldsFrom(previous);
    expect(merged.listedCount, 42);
    expect(merged.workExperiences, equals(previous.workExperiences));
  });

  test('fromGraphQL parses created_at_ms and verification.is_blue_verified from GetUserProfilesByIds', () {
    final user = TwitterUser.fromGraphQL({
      '__typename': 'User',
      'rest_id': '2092667492531605504',
      'core': {
        'created_at_ms': 1787765865650,
        'name': 'Test',
        'screen_name': 'aginlab12',
      },
      'verification': {'is_blue_verified': true, 'verified': false},
    }, 'run1');

    expect(user.isVerified, isTrue);
    expect(user.joinedTime, '2026-08-26T17:37:45.650Z');
  });

  test('retainUnavailableExpertFieldsFrom preserves isVerified and pinnedTweetIdStr', () {
    const previous = TwitterUser(
      restId: '1',
      screenName: 'a',
      isVerified: true,
      pinnedTweetIdStr: '999',
      professionalCategory: 'Creator',
      listedCount: 10,
      workExperiences: [
        {'title': 'Lead', 'company': 'X'},
      ],
    );
    const incoming = TwitterUser(restId: '1', screenName: 'a');

    final merged = incoming.retainUnavailableExpertFieldsFrom(previous);
    expect(merged.isVerified, isTrue);
    expect(merged.pinnedTweetIdStr, '999');
    expect(merged.professionalCategory, 'Creator');
    expect(merged.listedCount, 10);
    expect(merged.workExperiences, equals(previous.workExperiences));
  });

  test('buildEnrichmentPlan prioritizes new/changed, orders stale oldest-first, skips fresh', () {
    FollowUser oldRow(String id, TwitterUser u) => FollowUser(
      ownerId: 'owner',
      userId: id,
      latestRawJson: jsonEncode(u.toJson()),
      name: u.name,
      screenName: u.screenName,
      avatarUrl: u.avatarUrl,
      bannerUrl: u.bannerUrl,
      bio: u.bio,
      isFollower: true,
      isFollowing: false,
    );

    const now = 1000000;
    const ttl = 7 * 86400;
    const freshUser = TwitterUser(restId: 'fresh', screenName: 'fresh', name: 'Fresh');
    const staleOldest = TwitterUser(restId: 'stale1', screenName: 's1', name: 'S1');
    const staleNever = TwitterUser(restId: 'never', screenName: 'n1', name: 'N1');
    const changedOld = TwitterUser(restId: 'changed', screenName: 'c1', name: 'Old');
    const changedNew = TwitterUser(restId: 'changed', screenName: 'c1', name: 'New');
    const brandNew = TwitterUser(restId: 'new', screenName: 'new', name: 'New');

    final plan = NewNetworkDataFetcher.buildEnrichmentPlan(
      fetchedUsers: {
        'fresh': freshUser,
        'stale1': staleOldest,
        'never': staleNever,
        'changed': changedNew,
        'new': brandNew,
      },
      oldRelationsMap: {
        'fresh': oldRow('fresh', freshUser),
        'stale1': oldRow('stale1', staleOldest),
        'never': oldRow('never', staleNever),
        'changed': oldRow('changed', changedOld),
      },
      enrichedAtSeconds: {
        'fresh': now - 60,
        'stale1': now - ttl - 100,
        'changed': now - 60,
      },
      nowSeconds: now,
      refreshTtlSeconds: ttl,
    );

    expect(plan.highPriorityIds, containsAll(['new', 'changed']));
    expect(plan.highPriorityIds, hasLength(2));
    // Never-enriched (timestamp 0) must come before stale1.
    expect(plan.rotationIds, equals(['never', 'stale1']));
    expect(plan.skippedIds, equals({'fresh'}));
  });

  test('formatWorkExperiences and fromJson handle null values safely', () {
    final user = TwitterUser.fromJson({
      'rest_id': '1',
      'work_experiences': [
        {
          'title': 'Engineer',
          'company': 'Acme',
          'employment_type': null,
          'start_date': '2024年1月',
          'end_date': '至今',
        },
      ],
    });
    expect(user.workExperiences, hasLength(1));
    expect(user.workExperiences.first['employment_type'], '');
    expect(
      TwitterUser.formatWorkExperiences(user.workExperiences),
      'Engineer · Acme (2024年1月 - 至今)',
    );
    expect(TwitterUser.formatWorkExperiences(const []), '');
  });
}
