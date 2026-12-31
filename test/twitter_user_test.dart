import 'package:autonitor/models/twitter_user.dart';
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
}
