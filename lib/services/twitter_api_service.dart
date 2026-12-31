import 'package:autonitor/services/native_http.dart';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'log_service.dart';

final twitterApiServiceProvider = Provider((ref) => TwitterApiService());

/// Truncates a GraphQL payload before it reaches the log.
///
/// A single 50-user `Following` page stringifies to ~10 KB, so logging every
/// response verbatim turned a 2-run session into 4 337 lines and buried the
/// real errors. 600 chars keep the shape of the payload without the noise.
String _previewResponse(Object? data, {int maxChars = 600}) {
  final text = data?.toString() ?? '';
  if (text.length <= maxChars) return text;
  return '${text.substring(0, maxChars)}… '
      '[truncated, ${text.length} chars total]';
}

/// Preserves the reset time returned by X instead of losing it in a generic
/// networking exception. The value is the Unix timestamp from
/// `x-rate-limit-reset`.
class GraphQlRateLimitException implements Exception {
  GraphQlRateLimitException({required this.endpoint, this.resetAt});

  final String endpoint;
  final DateTime? resetAt;

  @override
  String toString() => resetAt == null
      ? 'GraphQL rate limit reached for $endpoint (reset header unavailable)'
      : 'GraphQL rate limit reached for $endpoint until $resetAt';
}

/// Raised for a non-200 GraphQL response.
///
/// The HTTP status and the raw body are kept so callers can log *what X
/// actually answered*. Collapsing this into a generic `Exception` made a hard
/// API regression indistinguishable from a per-user data problem.
class GraphQlHttpException implements Exception {
  GraphQlHttpException({
    required this.endpoint,
    required this.statusCode,
    this.body,
  });

  final String endpoint;
  final int? statusCode;
  final Object? body;

  String get bodySnippet {
    final text = body?.toString() ?? '';
    return text.length > 400 ? '${text.substring(0, 400)}…' : text;
  }

  @override
  String toString() =>
      'GraphQL HTTP $statusCode on $endpoint${body == null ? '' : ': $bodySnippet'}';
}

class UserListResultGql {
  final List<Map<String, dynamic>> users;
  final String? nextCursor;
  UserListResultGql({required this.users, this.nextCursor});
}

class TwitterApiService {
  final Dio _dio;
  int? lastProfilesByIdsRemaining;

  TwitterApiService() : _dio = Dio();

  String? _parseCsrfToken(String cookie) {
    try {
      final parts = cookie.split(';');
      final csrfPart = parts.firstWhere(
        (part) => part.trim().startsWith('ct0='),
        orElse: () => '',
      );
      if (csrfPart.isNotEmpty) {
        final token = csrfPart.split('=')[1].trim();
        return token.isNotEmpty ? token : null;
      }
    } catch (e, s) {
      logger.e("Parsing the ct0 token failed: $e", error: e, stackTrace: s);
    }
    return null;
  }

  // --- 核心改造：网络请求分发器 ---
  Future<Response<dynamic>> _executeRequest({
    required String endpoint,
    required Map<String, dynamic> queryParameters,
    required Map<String, String> headers,
    required String apiRequestMode,
    String? cffiUrl,
    String? cffiApiKey,
  }) async {
    if (apiRequestMode == 'native') {
      final targetUrl = Uri.parse(endpoint)
          .replace(
            queryParameters: queryParameters.map(
              (k, v) => MapEntry(k, v.toString()),
            ),
          )
          .toString();
      final response = await NativeHttp.get(targetUrl, headers);
      if (response.statusCode == 429) {
        // 内置传输能直接读到响应头，不需要像 FastAPI 代理那样再请求一次。
        final resetSeconds = int.tryParse(
          response.headers.value('x-rate-limit-reset') ?? '',
        );
        throw GraphQlRateLimitException(
          endpoint: endpoint,
          resetAt: resetSeconds == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(resetSeconds * 1000),
        );
      }
      return response;
    }
    if (apiRequestMode == 'curl_cffi') {
      if (cffiUrl == null ||
          cffiApiKey == null ||
          cffiUrl.isEmpty ||
          cffiApiKey.isEmpty) {
        throw Exception(
          "cffiUrl and cffiApiKey must be provided when using curl_cffi mode",
        );
      }

      // 保证所有的 value 都是字符串以避免 Uri.replace 抛出异常
      final safeQueryParams = queryParameters.map(
        (k, v) => MapEntry(k, v.toString()),
      );
      final targetUrl = Uri.parse(
        endpoint,
      ).replace(queryParameters: safeQueryParams).toString();

      final proxyQueryParams = {
        'target_url': targetUrl,
        'req_headers': jsonEncode(headers),
        'apikey': cffiApiKey,
      };

      final response = await _dio.get(
        cffiUrl,
        queryParameters: proxyQueryParams,
      );

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data;
        if (data['proxy_status'] == 'success') {
          final b64Str = data['raw_response_base64'] ?? '';
          final decodedBytes = base64Decode(b64Str);
          final decodedStr = utf8.decode(decodedBytes);

          dynamic responseData;
          try {
            responseData = jsonDecode(decodedStr);
          } catch (_) {
            responseData = decodedStr;
          }

          final targetStatusCode = data['target_status_code'] as int?;
          if (targetStatusCode == 429) {
            // The proxy protocol supplies the target status but not target
            // headers. Read the reset timestamp from the same GQL endpoint;
            // this is only used to obtain x-rate-limit-reset and never as a
            // fallback request path.
            DateTime? resetAt;
            try {
              final rateLimitResponse = await _dio.get(
                endpoint,
                queryParameters: queryParameters,
                options: Options(headers: headers, validateStatus: (_) => true),
              );
              final rawReset = rateLimitResponse.headers.value(
                'x-rate-limit-reset',
              );
              final resetSeconds = int.tryParse(rawReset ?? '');
              if (resetSeconds != null) {
                resetAt = DateTime.fromMillisecondsSinceEpoch(
                  resetSeconds * 1000,
                );
              }
            } catch (_) {}
            throw GraphQlRateLimitException(
              endpoint: endpoint,
              resetAt: resetAt,
            );
          }

          return Response(
            requestOptions: RequestOptions(path: endpoint),
            statusCode: targetStatusCode,
            data: responseData,
          );
        } else {
          throw Exception("FastAPI Proxy returned error: ${data['detail']}");
        }
      } else {
        throw Exception(
          "Failed to connect to FastAPI proxy. Status: ${response.statusCode}",
        );
      }
    } else {
      // Dio default logic
      final response = await _dio.get(
        endpoint,
        queryParameters: queryParameters,
        options: Options(headers: headers, validateStatus: (_) => true),
      );
      if (response.statusCode == 429) {
        final rawReset = response.headers.value('x-rate-limit-reset');
        final resetSeconds = int.tryParse(rawReset ?? '');
        throw GraphQlRateLimitException(
          endpoint: endpoint,
          resetAt: resetSeconds == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(resetSeconds * 1000),
        );
      }
      return response;
    }
  }

  Map<String, bool> _mergeBooleanFlags(
    Map<String, bool> base,
    List<String>? extraKeys, {
    bool defaultValue = false,
  }) {
    if (extraKeys == null || extraKeys.isEmpty) return base;
    final merged = Map<String, bool>.from(base);
    for (final key in extraKeys) {
      merged.putIfAbsent(key, () => defaultValue);
    }
    return merged;
  }

  Future<Map<String, dynamic>> getUserByRestId(
    String userId,
    String cookie,
    String queryId, {
    String? transactionId,
    List<String>? extraFeatureSwitches,
    List<String>? extraFieldToggles,
    String apiRequestMode = 'dio',
    String? cffiUrl,
    String? cffiApiKey,
  }) async {
    final csrfToken = _parseCsrfToken(cookie);
    if (csrfToken == null) {
      throw Exception("Unable to parse x-csrf-token (ct0) from Cookie");
    }

    final variables = {
      "userId": userId,
      "withGrokTranslatedBio": true,
      "withSafetyModeUserFields": true,
    };

    final features = _mergeBooleanFlags({
      "hidden_profile_subscriptions_enabled": true,
      "profile_label_improvements_pcf_label_in_post_enabled": true,
      "responsive_web_profile_redirect_enabled": true,
      "rweb_tipjar_consumption_enabled": true,
      "verified_phone_label_enabled": true,
      "subscriptions_verification_info_is_identity_verified_enabled": true,
      "subscriptions_verification_info_verified_since_enabled": true,
      "highlights_tweets_tab_ui_enabled": true,
      "responsive_web_twitter_article_notes_tab_enabled": true,
      "subscriptions_feature_can_gift_premium": true,
      "creator_subscriptions_tweet_preview_api_enabled": true,
      "responsive_web_graphql_skip_user_profile_image_extensions_enabled": true,
      "responsive_web_graphql_timeline_navigation_enabled": true,
      "payments_enabled": true,
      "responsive_web_graphql_exclude_directive_enabled": true,
    }, extraFeatureSwitches);

    final fieldToggles = _mergeBooleanFlags({
      "withPayments": true,
      "withDmBlocks": true,
      "withAuxiliaryUserLabels": true,
    }, extraFieldToggles);

    final queryParameters = {
      'variables': jsonEncode(variables),
      'features': jsonEncode(features),
      'fieldToggles': jsonEncode(fieldToggles),
    };

    final headers = {
      'authorization':
          'Bearer AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA',
      'x-csrf-token': csrfToken,
      'Cookie': cookie,
      'x-twitter-active-user': 'yes',
      'x-twitter-auth-type': 'OAuth2Session',
      'x-twitter-client-language': 'en',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
      'Referer': 'https://api.x.com/',
    };
    if (transactionId != null && transactionId.isNotEmpty) {
      headers['x-client-transaction-id'] = transactionId;
    }

    final String url = 'https://api.x.com/graphql/$queryId/UserByRestId';

    try {
      final response = await _executeRequest(
        endpoint: url,
        queryParameters: queryParameters,
        headers: headers,
        apiRequestMode: apiRequestMode,
        cffiUrl: cffiUrl,
        cffiApiKey: cffiApiKey,
      );

      if (response.statusCode == 200 && response.data != null) {
        logger.d("Response data: ${_previewResponse(response.data)}");
        return response.data as Map<String, dynamic>;
      } else {
        throw GraphQlHttpException(
          endpoint: url,
          statusCode: response.statusCode,
          body: response.data,
        );
      }
    } on GraphQlRateLimitException {
      rethrow;
    } on GraphQlHttpException {
      rethrow;
    } on DioException catch (e, s) {
      logger.e(
        "Dio Error on getUserByRestId: ${e.response?.data}",
        error: e,
        stackTrace: s,
      );
      throw Exception('Network request failed: ${e.message}');
    } catch (e, s) {
      logger.e("Unknown error on getUserByRestId", error: e, stackTrace: s);
      throw Exception('getUserByRestId failed: $e');
    }
  }

  Future<Map<String, dynamic>> getUsersByRestIds(
    List<String> userIds,
    String cookie,
    String queryId,
    String? transactionId, {
    List<String>? extraFeatureSwitches,
    List<String>? extraFieldToggles,
    String apiRequestMode = 'dio',
    String? cffiUrl,
    String? cffiApiKey,
  }) async {
    final csrfToken = _parseCsrfToken(cookie);
    if (csrfToken == null) {
      throw Exception("Unable to parse x-csrf-token (ct0) from Cookie");
    }

    final variables = {
      "userIds": userIds,
      "withGrokTranslatedBio": true,
      "withSafetyModeUserFields": true,
    };

    final features = _mergeBooleanFlags({
      "hidden_profile_subscriptions_enabled": true,
      "profile_label_improvements_pcf_label_in_post_enabled": true,
      "responsive_web_profile_redirect_enabled": false,
      "rweb_tipjar_consumption_enabled": false,
      "verified_phone_label_enabled": false,
      "highlights_tweets_tab_ui_enabled": true,
      "responsive_web_twitter_article_notes_tab_enabled": true,
      "subscriptions_feature_can_gift_premium": true,
      "creator_subscriptions_tweet_preview_api_enabled": true,
      "responsive_web_graphql_skip_user_profile_image_extensions_enabled":
          false,
      "responsive_web_graphql_timeline_navigation_enabled": true,
      "responsive_web_grok_annotations_enabled": false,
      "post_ctas_fetch_enabled": false,
    }, extraFeatureSwitches);

    final fieldToggles = _mergeBooleanFlags({
      "withPayments": true,
      "withDmBlocks": true,
      "withAuxiliaryUserLabels": true,
    }, extraFieldToggles);

    final queryParameters = {
      'variables': jsonEncode(variables),
      'features': jsonEncode(features),
      'fieldToggles': jsonEncode(fieldToggles),
    };

    final headers = {
      'authorization':
          'Bearer AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA',
      'x-csrf-token': csrfToken,
      'Cookie': cookie,
      'x-twitter-active-user': 'yes',
      'x-twitter-auth-type': 'OAuth2Session',
      'x-twitter-client-language': 'en',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
      'Referer': 'https://api.x.com/',
    };
    if (transactionId != null && transactionId.isNotEmpty) {
      headers['x-client-transaction-id'] = transactionId;
    }

    final String url = 'https://api.x.com/graphql/$queryId/UsersByRestIds';

    try {
      final response = await _executeRequest(
        endpoint: url,
        queryParameters: queryParameters,
        headers: headers,
        apiRequestMode: apiRequestMode,
        cffiUrl: cffiUrl,
        cffiApiKey: cffiApiKey,
      );

      if (response.statusCode == 200 && response.data != null) {
        logger.d("Response data: ${_previewResponse(response.data)}");
        return response.data as Map<String, dynamic>;
      } else {
        throw GraphQlHttpException(
          endpoint: url,
          statusCode: response.statusCode,
          body: response.data,
        );
      }
    } on GraphQlRateLimitException {
      rethrow;
    } on GraphQlHttpException {
      rethrow;
    } on DioException catch (e, s) {
      logger.e(
        "Dio Error on getUsersByRestIds: ${e.response?.data}",
        error: e,
        stackTrace: s,
      );
      throw Exception('Network request failed: ${e.message}');
    } catch (e, s) {
      logger.e("Unknown error on getUsersByRestIds", error: e, stackTrace: s);
      throw Exception('getUsersByRestIds failed: $e');
    }
  }

  Future<Map<String, dynamic>> getUsersByScreenNames(
    List<String> screenNames,
    String cookie,
    String queryId,
    String? transactionId, {
    List<String>? extraFeatureSwitches,
    List<String>? extraFieldToggles,
    String apiRequestMode = 'curl_cffi',
    String? cffiUrl,
    String? cffiApiKey,
  }) async {
    final csrfToken = _parseCsrfToken(cookie);
    if (csrfToken == null) {
      throw Exception("Unable to parse x-csrf-token (ct0) from Cookie");
    }

    final variables = {
      "screen_names": screenNames,
      "withSafetyModeUserFields": true,
    };

    final features = _mergeBooleanFlags({
      "hidden_profile_subscriptions_enabled": true,
      "profile_label_improvements_pcf_label_in_post_enabled": true,
      "responsive_web_profile_redirect_enabled": false,
      "rweb_tipjar_consumption_enabled": false,
      "verified_phone_label_enabled": false,
      "subscriptions_verification_info_is_identity_verified_enabled": true,
      "subscriptions_verification_info_verified_since_enabled": true,
      "highlights_tweets_tab_ui_enabled": true,
      "responsive_web_twitter_article_notes_tab_enabled": true,
      "subscriptions_feature_can_gift_premium": true,
      "creator_subscriptions_tweet_preview_api_enabled": true,
      "responsive_web_graphql_exclude_directive_enabled": true,
      "responsive_web_graphql_skip_user_profile_image_extensions_enabled":
          false,
      "responsive_web_graphql_timeline_navigation_enabled": true,
    }, extraFeatureSwitches);

    final fieldToggles = _mergeBooleanFlags({
      "withPayments": false,
      "withDmBlocks": false,
      "withAuxiliaryUserLabels": true,
    }, extraFieldToggles);

    final queryParameters = {
      'variables': jsonEncode(variables),
      'features': jsonEncode(features),
      'fieldToggles': jsonEncode(fieldToggles),
    };

    final headers = {
      'authorization':
          'Bearer AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA',
      'x-csrf-token': csrfToken,
      'Cookie': cookie,
      'x-twitter-active-user': 'yes',
      'x-twitter-auth-type': 'OAuth2Session',
      'x-twitter-client-language': 'en',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
      'Referer': 'https://api.x.com/',
    };
    if (transactionId != null && transactionId.isNotEmpty) {
      headers['x-client-transaction-id'] = transactionId;
    }

    final String url = 'https://api.x.com/graphql/$queryId/UsersByScreenNames';

    try {
      final response = await _executeRequest(
        endpoint: url,
        queryParameters: queryParameters,
        headers: headers,
        apiRequestMode: apiRequestMode,
        cffiUrl: cffiUrl,
        cffiApiKey: cffiApiKey,
      );

      if (response.statusCode == 200 && response.data != null) {
        logger.d("Response data: ${_previewResponse(response.data)}");
        return response.data as Map<String, dynamic>;
      } else {
        throw GraphQlHttpException(
          endpoint: url,
          statusCode: response.statusCode,
          body: response.data,
        );
      }
    } on GraphQlRateLimitException {
      rethrow;
    } on DioException catch (e, s) {
      logger.e(
        "Dio Error on getUsersByScreenNames: ${e.response?.data}",
        error: e,
        stackTrace: s,
      );
      throw Exception('Network request failed: ${e.message}');
    } catch (e, s) {
      logger.e(
        "Unknown error on getUsersByScreenNames",
        error: e,
        stackTrace: s,
      );
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getUserProfilesByIds(
    List<String> restIds,
    String cookie,
    String? transactionId, {
    String queryId = 'OzdQ891uBS8RAfTfBM6c8w',
    String apiRequestMode = 'dio',
    String? cffiUrl,
    String? cffiApiKey,
  }) async {
    String? csrfToken;
    final ct0Match = RegExp(r'ct0=([^;]+)').firstMatch(cookie);
    if (ct0Match != null) {
      csrfToken = ct0Match.group(1);
    } else {
      throw Exception('CSRF token (ct0) not found in cookie.');
    }

    final variables = {
      'ids': restIds,
      'include_profile_info': true,
      'include_can_pay': false,
      'include_work_experience': true,
    };
    final features = {
      'x_lite_profile_work_experience_enabled': true,
      'android_profile_dark_images_fetch_enabled': false,
      'immersive_video_status_linkable_timestamps': false,
      'subscriptions_feature_can_gift_premium': false,
    };
    final queryParameters = {
      'variables': jsonEncode(variables),
      'features': jsonEncode(features),
    };
    final headers = {
      'authorization':
          'Bearer AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA',
      'x-csrf-token': csrfToken!,
      'Cookie': cookie,
      'x-twitter-active-user': 'yes',
      'x-twitter-auth-type': 'OAuth2Session',
      'x-twitter-client-language': 'en',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
      'Referer': 'https://api.x.com/',
    };
    if (transactionId != null && transactionId.isNotEmpty) {
      headers['x-client-transaction-id'] = transactionId;
    }

    final String url =
        'https://api.x.com/graphql/$queryId/GetUserProfilesByIds';
    try {
      final response = await _executeRequest(
        endpoint: url,
        queryParameters: queryParameters,
        headers: headers,
        apiRequestMode: apiRequestMode,
        cffiUrl: cffiUrl,
        cffiApiKey: cffiApiKey,
      );
      lastProfilesByIdsRemaining =
          int.tryParse(response.headers.value('x-rate-limit-remaining') ?? '') ??
          lastProfilesByIdsRemaining;
      if (response.statusCode == 200 && response.data != null) {
        logger.d("Response data: ${_previewResponse(response.data)}");
        return response.data as Map<String, dynamic>;
      }
      throw GraphQlHttpException(
        endpoint: url,
        statusCode: response.statusCode,
        body: response.data,
      );
    } on GraphQlRateLimitException {
      lastProfilesByIdsRemaining = 0;
      rethrow;
    } on DioException catch (e, s) {
      logger.e(
        "Dio Error on getUserProfilesByIds: ${e.response?.data}",
        error: e,
        stackTrace: s,
      );
      throw Exception('Network request failed: ${e.message}');
    } catch (e, s) {
      logger.e(
        "Unknown error on getUserProfilesByIds",
        error: e,
        stackTrace: s,
      );
      rethrow;
    }
  }

  static const Map<String, bool> _timelineDefaultFeatures = {
    "rweb_video_screen_enabled": true,
    "rweb_cashtags_enabled": true,
    "profile_label_improvements_pcf_label_in_post_enabled": true,
    "responsive_web_profile_redirect_enabled": true,
    "rweb_tipjar_consumption_enabled": true,
    "verified_phone_label_enabled": true,
    "creator_subscriptions_tweet_preview_api_enabled": true,
    "responsive_web_graphql_timeline_navigation_enabled": true,
    "premium_content_api_read_enabled": true,
    "communities_web_enable_tweet_community_results_fetch": true,
    "c9s_tweet_anatomy_moderator_badge_enabled": true,
    "responsive_web_grok_analyze_button_fetch_trends_enabled": true,
    "responsive_web_grok_analyze_post_followups_enabled": true,
    "rweb_cashtags_composer_attachment_enabled": true,
    "responsive_web_jetfuel_frame": true,
    "rweb_sports_post_context_enabled": true,
    "x_elections_post_context_enabled": true,
    "responsive_web_grok_share_attachment_enabled": true,
    "responsive_web_grok_annotations_enabled": false,
    "articles_preview_enabled": true,
    "responsive_web_edit_tweet_api_enabled": true,
    "rweb_conversational_replies_downvote_enabled": true,
    "graphql_is_translatable_rweb_tweet_is_translatable_enabled": true,
    "view_counts_everywhere_api_enabled": true,
    "longform_notetweets_consumption_enabled": true,
    "responsive_web_twitter_article_tweet_consumption_enabled": true,
    "content_disclosure_indicator_enabled": true,
    "content_disclosure_ai_generated_indicator_enabled": true,
    "responsive_web_grok_show_grok_translated_post": true,
    "responsive_web_grok_analysis_button_from_backend": true,
    "post_ctas_fetch_enabled": false,
    "freedom_of_speech_not_reach_fetch_enabled": true,
    "standardized_nudges_misinfo": true,
    "tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled":
        true,
    "longform_notetweets_rich_text_read_enabled": true,
    "longform_notetweets_inline_media_enabled": true,
    "responsive_web_nested_quote_preview_enabled": true,
    "responsive_web_grok_image_annotation_enabled": true,
    "responsive_web_grok_imagine_annotation_enabled": true,
    "responsive_web_made_on_x_label_enabled": true,
    "responsive_web_grok_community_note_auto_translation_is_enabled": true,
    "responsive_web_enhance_cards_enabled": true,
    "hidden_profile_subscriptions_enabled": true,
    "responsive_web_graphql_exclude_directive_enabled": true,
    "highlights_tweets_tab_ui_enabled": true,
    "responsive_web_graphql_skip_user_profile_image_extensions_enabled": true,
    "subscriptions_feature_can_gift_premium": true,
    "payments_enabled": true,
    "responsive_web_twitter_article_notes_tab_enabled": true,
    "tweet_awards_web_tipping_enabled": true,
    "creator_subscriptions_quote_tweet_preview_enabled": true,
  };

  static const Map<String, bool> _timelineDefaultFieldToggles = {
    "withPayments": false,
    "withDmBlocks": false,
    "withAuxiliaryUserLabels": true,
    "withArticleRichContentState": true,
    "withArticlePlainText": false,
    "withArticleSummaryText": true,
    "withArticleVoiceOver": true,
    "withGrokAnalyze": false,
    "withDisallowedReplyControls": false,
  };

  Future<UserListResultGql> getFollowers(
    String userId,
    String cookie,
    String? transactionId,
    String cursor,
    String queryId, {
    List<String>? extraFeatureSwitches,
    List<String>? extraFieldToggles,
    String apiRequestMode = 'dio',
    String? cffiUrl,
    String? cffiApiKey,
  }) async {
    final csrfToken = _parseCsrfToken(cookie);
    if (csrfToken == null) {
      throw Exception("Unable to parse x-csrf-token (ct0) from Cookie");
    }

    final variables = {
      "userId": userId,
      "count": 100,
      "includePromotedContent": false,
      "withGrokTranslatedBio": false,
      "cursor": cursor,
    };

    final features = _mergeBooleanFlags(
      _timelineDefaultFeatures,
      extraFeatureSwitches,
    );
    final fieldToggles = _mergeBooleanFlags(
      _timelineDefaultFieldToggles,
      extraFieldToggles,
    );

    final queryParameters = {
      'variables': jsonEncode(variables),
      'features': jsonEncode(features),
      'fieldToggles': jsonEncode(fieldToggles),
    };

    final headers = {
      'authorization':
          'Bearer AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA',
      'x-csrf-token': csrfToken,
      'Cookie': cookie,
      'x-twitter-active-user': 'yes',
      'x-twitter-auth-type': 'OAuth2Session',
      'x-twitter-client-language': 'en',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
      'Referer': 'https://api.x.com/',
    };
    if (transactionId != null && transactionId.isNotEmpty) {
      headers['x-client-transaction-id'] = transactionId;
    }

    final String url = 'https://api.x.com/graphql/$queryId/Followers';

    try {
      final response = await _executeRequest(
        endpoint: url,
        queryParameters: queryParameters,
        headers: headers,
        apiRequestMode: apiRequestMode,
        cffiUrl: cffiUrl,
        cffiApiKey: cffiApiKey,
      );

      if (response.statusCode == 200 && response.data != null) {
        logger.d("Response data: ${_previewResponse(response.data)}");
        return _parseUserListResponse(
          response.data as Map<String, dynamic>,
          'getFollowers',
        );
      } else {
        throw GraphQlHttpException(
          endpoint: url,
          statusCode: response.statusCode,
          body: response.data,
        );
      }
    } on GraphQlRateLimitException {
      rethrow;
    } on GraphQlHttpException {
      rethrow;
    } on DioException catch (e, s) {
      logger.e(
        "Dio Error on getFollowers: ${e.response?.data}",
        error: e,
        stackTrace: s,
      );
      throw Exception('Network request failed: ${e.message}');
    } catch (e, s) {
      logger.e("Unknown error on getFollowers", error: e, stackTrace: s);
      throw Exception('getFollowers failed: $e');
    }
  }

  /// Parses a `Followers` / `Following` GraphQL response into user entries.
  ///
  /// X has served three shapes for these timelines over time: a direct
  /// `data.users` list, `timeline.timeline.instructions` and
  /// `timeline_v2.timeline.instructions`. Keeping the parsing in one place
  /// means both directions survive the next shape change together.
  UserListResultGql _parseUserListResponse(
    Map<String, dynamic> data,
    String label,
  ) {
    final directUsers = data['data']?['users'];
    if (directUsers is List) {
      final users = directUsers
          .whereType<Map>()
          .where((user) => user['result'] is Map)
          .map((user) => Map<String, dynamic>.from(user))
          .toList();
      logger.d('$label: Parsed ${users.length} direct users.');
      return UserListResultGql(users: users, nextCursor: null);
    }

    final dynamic userResult = data['data']?['user']?['result'];
    final List<dynamic>? instructions =
        (userResult?['timeline']?['timeline']?['instructions'] ??
                userResult?['timeline']?['instructions'] ??
                userResult?['timeline_v2']?['timeline']?['instructions'])
            as List<dynamic>?;

    if (instructions == null) {
      logger.w("$label: Could not find 'instructions' array in response.");
      return UserListResultGql(users: [], nextCursor: null);
    }

    final Map<String, dynamic>? addEntriesInstruction = instructions
        .firstWhere(
          (inst) =>
              inst is Map<String, dynamic> &&
              inst['type'] == 'TimelineAddEntries',
          orElse: () => null,
        );

    if (addEntriesInstruction == null) {
      logger.w("$label: Could not find 'TimelineAddEntries' instruction.");
      return UserListResultGql(users: [], nextCursor: null);
    }

    final List<dynamic>? entries =
        addEntriesInstruction['entries'] as List<dynamic>?;

    if (entries == null || entries.isEmpty) {
      logger.w("$label: 'TimelineAddEntries' instruction has no 'entries'.");
      return UserListResultGql(users: [], nextCursor: null);
    }

    final dynamic nextCursorValue = (entries.lastWhere(
      (e) =>
          e is Map<String, dynamic> &&
          e['content']?['entryType'] == 'TimelineTimelineCursor' &&
          e['content']?['cursorType'] == 'Bottom',
      orElse: () => null,
    ))?['content']?['value'];

    final List<Map<String, dynamic>> usersMapList = entries
        .where(
          (e) =>
              e is Map<String, dynamic> &&
              e['content']?['entryType'] == 'TimelineTimelineItem' &&
              e['content']?['itemContent']?['itemType'] == 'TimelineUser' &&
              e['content']?['itemContent']?['user_results'] != null,
        )
        .map<Map<String, dynamic>>(
          (e) =>
              e['content']['itemContent']['user_results'] as Map<String, dynamic>,
        )
        .toList();

    final String? nextCursor = nextCursorValue?.toString();
    logger.d(
      "$label: Parsed ${usersMapList.length} users, nextCursor: $nextCursor",
    );
    return UserListResultGql(users: usersMapList, nextCursor: nextCursor);
  }

  Future<UserListResultGql> getFollowing(
    String userId,
    String cookie,
    String? transactionId,
    String cursor,
    String queryId, {
    List<String>? extraFeatureSwitches,
    List<String>? extraFieldToggles,
    String apiRequestMode = 'dio',
    String? cffiUrl,
    String? cffiApiKey,
  }) async {
    final csrfToken = _parseCsrfToken(cookie);
    if (csrfToken == null) {
      throw Exception("Unable to parse x-csrf-token (ct0) from Cookie");
    }

    final variables = {
      "userId": userId,
      "count": 100,
      "includePromotedContent": false,
      "withGrokTranslatedBio": false,
      "cursor": cursor,
    };

    final features = _mergeBooleanFlags(
      _timelineDefaultFeatures,
      extraFeatureSwitches,
    );
    final fieldToggles = _mergeBooleanFlags(
      _timelineDefaultFieldToggles,
      extraFieldToggles,
    );

    final queryParameters = {
      'variables': jsonEncode(variables),
      'features': jsonEncode(features),
      'fieldToggles': jsonEncode(fieldToggles),
    };

    final headers = {
      'authorization':
          'Bearer AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA',
      'x-csrf-token': csrfToken,
      'Cookie': cookie,
      'x-twitter-active-user': 'yes',
      'x-twitter-auth-type': 'OAuth2Session',
      'x-twitter-client-language': 'en',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/123.0.0.0 Safari/537.36',
      'Referer': 'https://api.x.com/',
    };
    if (transactionId != null && transactionId.isNotEmpty) {
      headers['x-client-transaction-id'] = transactionId;
    }

    final String url = 'https://api.x.com/graphql/$queryId/Following';

    try {
      final response = await _executeRequest(
        endpoint: url,
        queryParameters: queryParameters,
        headers: headers,
        apiRequestMode: apiRequestMode,
        cffiUrl: cffiUrl,
        cffiApiKey: cffiApiKey,
      );

      if (response.statusCode == 200 && response.data != null) {
        logger.d("Response data: ${_previewResponse(response.data)}");
        return _parseUserListResponse(
          response.data as Map<String, dynamic>,
          'getFollowing',
        );
      } else {
        throw GraphQlHttpException(
          endpoint: url,
          statusCode: response.statusCode,
          body: response.data,
        );
      }
    } on GraphQlRateLimitException {
      rethrow;
    } on GraphQlHttpException {
      rethrow;
    } on DioException catch (e, s) {
      logger.e(
        "Dio Error on getFollowing: ${e.response?.data}",
        error: e,
        stackTrace: s,
      );
      throw Exception('Network request failed: ${e.message}');
    } catch (e, s) {
      logger.e("Unknown error on getFollowing", error: e, stackTrace: s);
      throw Exception('getFollowing failed: $e');
    }
  }
}
