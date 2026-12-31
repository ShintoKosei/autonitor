import 'dart:convert';

import 'package:autonitor/services/database.dart';
import 'package:autonitor/services/twitter_api_v1_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TrustedCircleService {
  TrustedCircleService._();

  static const String _cacheKey = 'trusted_circle_cache_v1';
  static const int _cacheTtlSeconds = 7 * 86400;
  static const int maxSeedHandles = 10;

  static List<String> normalizeHandles(Iterable<String> raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      final cleaned = item.trim().replaceFirst(RegExp(r'^@+'), '');
      if (cleaned.isEmpty) continue;
      final lower = cleaned.toLowerCase();
      if (seen.add(lower)) {
        result.add(cleaned);
        if (result.length >= maxSeedHandles) break;
      }
    }
    return result;
  }

  /// Resolves the "trusted circle" user IDs:
  /// 1. Union of all locally logged-in accounts' following lists (0 API calls).
  /// 2. Following IDs of up to 10 seed handles, cached for 7 days each.
  static Future<Set<String>> resolveTrustedCircleIds({
    required AppDatabase database,
    required TwitterApiV1Service apiV1,
    required String cookie,
    required List<String> seedHandles,
    required String apiRequestMode,
    String? cffiUrl,
    String? cffiApiKey,
    void Function(String)? log,
  }) async {
    final ids = <String>{};

    // 1. Local multi-account following union.
    try {
      final rows = await database
          .customSelect(
            'SELECT DISTINCT user_id FROM follow_users WHERE is_following = 1',
          )
          .get();
      for (final row in rows) {
        final uid = row.read<String>('user_id');
        if (uid.isNotEmpty) ids.add(uid);
      }
      log?.call(
        'Trusted circle: loaded ${ids.length} IDs from local accounts following union.',
      );
    } catch (e) {
      log?.call('Trusted circle: failed loading local following union ($e).');
    }

    final seeds = normalizeHandles(seedHandles);
    if (seeds.isEmpty) return ids;

    // 2. Seed handles with 7-day SharedPreferences cache.
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic> cache = {};
    final rawCache = prefs.getString(_cacheKey);
    if (rawCache != null && rawCache.isNotEmpty) {
      try {
        cache = Map<String, dynamic>.from(jsonDecode(rawCache) as Map);
      } catch (_) {
        cache = {};
      }
    }

    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    bool cacheDirty = false;
    for (final handle in seeds) {
      final key = handle.toLowerCase();
      final entry = cache[key];
      if (entry is Map) {
        final fetchedAt = int.tryParse(entry['fetchedAt']?.toString() ?? '') ?? 0;
        final cachedIds = entry['ids'];
        if (cachedIds is List && (nowSec - fetchedAt) < _cacheTtlSeconds) {
          for (final id in cachedIds) {
            final s = id.toString();
            if (s.isNotEmpty) ids.add(s);
          }
          log?.call(
            'Trusted circle: using cached following for @$handle (${cachedIds.length} IDs).',
          );
          continue;
        }
      }
      try {
        final fetchedIds = await apiV1.getFriendIdsByScreenName(
          handle,
          cookie,
          apiRequestMode: apiRequestMode,
          cffiUrl: cffiUrl,
          cffiApiKey: cffiApiKey,
        );
        cache[key] = {'fetchedAt': nowSec, 'ids': fetchedIds};
        cacheDirty = true;
        ids.addAll(fetchedIds.where((s) => s.isNotEmpty));
        log?.call(
          'Trusted circle: fetched following for @$handle (${fetchedIds.length} IDs).',
        );
      } catch (e) {
        log?.call('Trusted circle: failed fetching @$handle ($e); skipping.');
      }
    }

    if (cacheDirty) {
      await prefs.setString(_cacheKey, jsonEncode(cache));
    }
    return ids;
  }
}
