class TwitterUser {
  final String restId;
  final String? name;
  final String? screenName;
  final String? avatarUrl;
  final String? avatarLocalPath;
  final String? bannerUrl;
  final String? bannerLocalPath;
  final String? bio;
  final List<Map<String, String>> bioLinks;
  final String? professionalCategory;
  final List<Map<String, String>> workExperiences;
  final String? location;
  final String? pinnedTweetIdStr;
  final String? parodyCommentaryFanLabel;
  final String? birthdateYear;
  final String? birthdateMonth;
  final String? birthdateDay;
  final String? automatedScreenName;
  final String? joinedTime;
  final String? link;
  final String? status;
  final String? keptIdsStatus;
  final bool isVerified;
  final bool isProtected;
  final int followersCount;
  final int followingCount;
  final int statusesCount;
  final int listedCount;
  final int favouritesCount;
  final int mediaCount;
  final bool isFollowing;
  final bool isFollower;
  final bool canDm;
  final bool canMediaTag;

  const TwitterUser({
    required this.restId,
    required this.screenName,
    this.name,
    this.avatarUrl,
    this.avatarLocalPath,
    this.bannerUrl,
    this.bannerLocalPath,
    this.bio,
    this.bioLinks = const [],
    this.professionalCategory,
    this.workExperiences = const [],
    this.location,
    this.pinnedTweetIdStr,
    this.parodyCommentaryFanLabel,
    this.birthdateYear,
    this.birthdateMonth,
    this.birthdateDay,
    this.automatedScreenName,
    this.joinedTime,
    this.link,
    this.status,
    this.keptIdsStatus,
    this.isVerified = false,
    this.isProtected = false,
    this.followersCount = 0,
    this.followingCount = 0,
    this.statusesCount = 0,
    this.listedCount = 0,
    this.favouritesCount = 0,
    this.mediaCount = 0,
    this.isFollowing = false,
    this.isFollower = false,
    this.canDm = false,
    this.canMediaTag = false,
  });

  factory TwitterUser.fromJson(Map<String, dynamic> json) {
    int getInt(String key) => int.tryParse(json[key]?.toString() ?? '') ?? 0;

    return TwitterUser(
      restId: json['rest_id'] as String? ?? '',
      name: json['name'] as String?,
      screenName: json['screen_name'] as String?,
      avatarUrl: json['avatar_url'] as String?,
      avatarLocalPath: json['avatar_local_path'] as String?,
      bannerUrl: json['banner_url'] as String?,
      bannerLocalPath: json['banner_local_path'] as String?,
      bio: json['bio'] as String?,
      professionalCategory: json['professional_category'] as String?,
      location: json['location'] as String?,
      pinnedTweetIdStr: json['pinned_tweet_id_str'] as String?,
      parodyCommentaryFanLabel: json['parody_commentary_fan_label'] as String?,
      birthdateYear: json['birthdate_year'] as String?,
      birthdateMonth: json['birthdate_month'] as String?,
      birthdateDay: json['birthdate_day'] as String?,
      automatedScreenName: json['automated_screen_name'] as String?,
      joinedTime: json['joined_time'] as String?,
      link: json['link'] as String?,
      isVerified: json['is_verified'] as bool? ?? false,
      isProtected: json['is_protected'] as bool? ?? false,
      followersCount: getInt('followers_count'),
      followingCount: getInt('following_count'),
      statusesCount: getInt('statuses_count'),
      listedCount: getInt('listed_count'),
      favouritesCount: getInt('favourites_count'),
      mediaCount: getInt('media_count'),
      isFollowing: json['is_following'] as bool? ?? false,
      isFollower: json['is_follower'] as bool? ?? false,
      canDm: json['can_dm'] as bool? ?? false,
      canMediaTag: json['can_media_tag'] as bool? ?? false,
      status: json['status'] as String? ?? 'normal',
      keptIdsStatus: json['kept_ids_status'] as String? ?? 'normal',
      bioLinks:
          (json['bio_links'] as List?)
              ?.map((e) => Map<String, String>.from(e))
              .toList() ??
          const [],
      workExperiences: _readWorkExperiences(json['work_experiences']),
    );
  }

  // [新增] 专门用于处理 UsersByRestIds 接口的深层嵌套结构
  factory TwitterUser.fromUsersByRestIds(Map<String, dynamic> raw) {
    // 1. 直接尝试获取 result
    // 批量接口 (UsersByRestIds) 返回的结构是: { "result": { ... } }
    dynamic result = raw['result'];

    // 兼容逻辑：万一传入的是已经解包的一层，或者其他结构
    result ??= raw;

    // 2. 异常处理：如果 result 依然为空或者不是 Map
    if (result == null || result is! Map) {
      return const TwitterUser(
        restId: '',
        screenName: 'Unknown',
        name: 'Unknown',
      );
    }

    // 3. 异常处理：如果是 UserUnavailable (账号被封禁或注销)
    if (result['__typename'] == 'UserUnavailable') {
      final String? message = result['message']?.toString();
      String status = 'unavailable';

      if (message == 'User is suspended') {
        status = 'suspended';
      } else if (message == 'User is deactivated') {
        status = 'deactivated';
      }

      return TwitterUser(
        restId: '',
        screenName: 'Unavailable',
        name: 'User Unavailable',
        status: status,
      );
    }

    // 4. 核心复用：传给 fromGraphQL 进行通用解析
    // 注意：我们将 result 传进去，fromGraphQL 会处理内部字段
    return TwitterUser.fromGraphQL(result as Map<String, dynamic>, '');
  }

  factory TwitterUser.fromGraphQLUsersByScreenNames(
    Map<String, dynamic> raw,
    String runId,
  ) {
    dynamic result = raw['result'];
    result ??= raw;

    if (result == null || result is! Map) {
      return const TwitterUser(
        restId: '',
        screenName: 'Unknown',
        name: 'Unknown',
      );
    }

    if (result['__typename'] == 'UserUnavailable') {
      final String? message = result['message']?.toString();
      String status = 'unavailable';

      if (message == 'User is suspended') {
        status = 'suspended';
      } else if (message == 'User is deactivated') {
        status = 'deactivated';
      }

      return TwitterUser(
        restId: '',
        screenName: 'Unavailable',
        name: 'User Unavailable',
        status: status,
      );
    }

    return TwitterUser.fromGraphQL(result as Map<String, dynamic>, runId);
  }

  // [修改] 增强版 fromGraphQL：集成了 bioLinks 和 生日解析
  factory TwitterUser.fromGraphQL(Map<String, dynamic> raw, String runId) {
    final result = _unwrapGraphQLUser(raw);

    final legacy = _asStringKeyedMap(result['legacy']);
    final core = _asStringKeyedMap(result['core']);
    final relationship = _asStringKeyedMap(result['relationship_perspectives']);
    final dm = _asStringKeyedMap(result['dm_permissions']);
    final media = _asStringKeyedMap(result['media_permissions']);
    final relationshipCounts = _asStringKeyedMap(result['relationship_counts']);
    final tweetCounts = _asStringKeyedMap(result['tweet_counts']);
    final actionCounts = _asStringKeyedMap(result['action_counts']);
    final profileBio = _asStringKeyedMap(result['profile_bio']);

    String? professionalCategory;
    final professionalCategories = result['professional']?['category'];
    if (professionalCategories is List) {
      for (final category in professionalCategories) {
        if (category is! Map || category['display'] == false) {
          continue;
        }
        final name = category['name']?.toString();
        if (name != null && name.isNotEmpty) {
          professionalCategory = name;
          break;
        }
      }
    }

    int getInt(
      String legacyKey, {
      Map<String, dynamic>? fallback,
      String? fallbackKey,
    }) {
      final value = legacy[legacyKey] ?? fallback?[fallbackKey ?? legacyKey];
      return int.tryParse(value?.toString() ?? '0') ?? 0;
    }

    String? getString(String key) => legacy[key] as String?;

    // --- 1. 生日解析 (Birthdate) [新增] ---
    // 路径: result -> legacy_extended_profile -> birthdate
    final birthdateObj = result['legacy_extended_profile']?['birthdate'];
    String? bYear;
    String? bMonth;
    String? bDay;

    if (birthdateObj is Map) {
      bYear = birthdateObj['year']?.toString();
      bMonth = birthdateObj['month']?.toString();
      bDay = birthdateObj['day']?.toString();
    }
    // ------------------------------------

    // --- 2. 简介 (Bio) 和 链接提取 (BioLinks) ---
    String? description = legacy['description'] as String?;
    description ??= profileBio['description'] as String?;

    // 2.1 统一获取 URL 列表
    final legacyEntities = _asStringKeyedMap(legacy['entities']);
    final profileBioEntities = _asStringKeyedMap(profileBio['entities']);
    final entities = legacyEntities.isNotEmpty
        ? legacyEntities
        : profileBioEntities;
    final descriptionEntities = _asStringKeyedMap(entities['description']);
    final List descUrlList = _asList(descriptionEntities['urls']);

    // 2.2 提取 bioLinks (优先提取，保持数据纯净)
    final List<Map<String, String>> extractedLinks = [];
    if (descUrlList.isNotEmpty) {
      for (final entry in descUrlList) {
        if (entry is! Map) continue;
        final String? expanded = entry['expanded_url']?.toString();
        if (expanded != null && expanded.isNotEmpty) {
          extractedLinks.add({'expanded_url': expanded});
        }
      }
    }

    // 2.3 替换简介文本中的 t.co 链接
    description = _expandBioUrls(description, descUrlList);

    // --- 3. 其他字段解析 ---
    String? link;
    final urlEntities = _asList(_asStringKeyedMap(entities['url'])['urls']);
    for (final entity in urlEntities) {
      if (entity is! Map) continue;
      final expandedUrl = entity['expanded_url']?.toString();
      if (expandedUrl != null && expandedUrl.isNotEmpty) {
        link = expandedUrl;
        break;
      }
    }
    link = link ?? getString('url');
    if (link == null || link.isEmpty) {
      final websiteUrl = _asStringKeyedMap(
        result['website'],
      )['url']?.toString().trim();
      link = (websiteUrl != null && websiteUrl.isNotEmpty) ? websiteUrl : null;
    }

    return TwitterUser(
      restId: result['rest_id']?.toString() ?? '',
      name: core['name'] as String?,
      screenName: core['screen_name'] as String?,
      avatarUrl: result['avatar']?['image_url'] as String?,
      avatarLocalPath: null,
      bannerUrl:
          legacy['profile_banner_url'] as String? ??
          _asStringKeyedMap(result['banner'])['image_url'] as String?,
      bannerLocalPath: null,
      bio: description,
      bioLinks: extractedLinks, // 传入提取的链接
      professionalCategory: professionalCategory,
      workExperiences: _extractWorkExperiences(result, legacy),
      location: result['location']?['location'] as String?,
      pinnedTweetIdStr:
          (legacy['pinned_tweet_ids_str'] as List?)?.isNotEmpty == true
          ? (legacy['pinned_tweet_ids_str'] as List).first?.toString()
          : _asList(
              _asStringKeyedMap(result['pinned_items'])['tweet_ids_str'],
            ).firstOrNull?.toString(),
      // 传入解析的生日信息
      birthdateYear: bYear,
      birthdateMonth: bMonth,
      birthdateDay: bDay,

      joinedTime: _extractJoinedTime(core),
      link: link,
      isVerified:
          (result['is_blue_verified'] == true) ||
          (result['verification']?['is_blue_verified'] == true) ||
          (result['verification']?['verified'] == true),
      isProtected:
          (result['privacy']?['protected'] == true) ||
          (legacy['protected'] == true),
      followersCount: getInt(
        'followers_count',
        fallback: relationshipCounts,
        fallbackKey: 'followers',
      ),
      followingCount: getInt(
        'friends_count',
        fallback: relationshipCounts,
        fallbackKey: 'following',
      ),
      statusesCount: getInt(
        'statuses_count',
        fallback: tweetCounts,
        fallbackKey: 'tweets',
      ),
      listedCount: _extractListedCount(
        legacy,
        result,
        actionCounts,
        relationshipCounts,
      ),
      favouritesCount: getInt(
        'favourites_count',
        fallback: actionCounts,
        fallbackKey: 'favorites_count',
      ),
      mediaCount: getInt(
        'media_count',
        fallback: tweetCounts,
        fallbackKey: 'media_tweets',
      ),
      isFollowing: relationship['following'] == true,
      isFollower: relationship['followed_by'] == true,
      canDm: dm['can_dm'] == true,
      canMediaTag: media['can_media_tag'] == true,
      parodyCommentaryFanLabel: result['parody_commentary_fan_label']
          ?.toString(),
      automatedScreenName:
          (result['affiliates_highlighted_label']?['label']?['longDescription']?['entities']
                      as List?)
                  ?.first?['ref']?['mention_results']?['result']?['core']?['screen_name']
              as String?,
    );
  }

  factory TwitterUser.fromV1(Map<String, dynamic> raw, String runId) {
    bool getBool(String key) => raw[key] == true || raw[key] == 'true';
    int getInt(String key) => int.tryParse(raw[key]?.toString() ?? '0') ?? 0;
    String? getString(String key) => raw[key] as String?;

    String? description = getString('description');

    // [修复] 1. 统一获取 URL 列表，确保不为空
    final List descUrlList =
        (raw['entities']?['description']?['urls'] as List?) ?? [];

    // [修复] 2. 提前定义 extractedLinks，确保作用域覆盖整个方法
    final List<Map<String, String>> extractedLinks = [];

    // [修复] 3. 提取链接逻辑 (先提取，保证数据纯净)
    if (descUrlList.isNotEmpty) {
      for (final entry in descUrlList) {
        final String? expanded = entry['expanded_url']?.toString();
        if (expanded != null && expanded.isNotEmpty) {
          extractedLinks.add({'expanded_url': expanded});
        }
      }
    }

    // [逻辑保持] 4. 简介文本替换逻辑 (用于显示 expanded_url)
    description = _expandBioUrls(description, descUrlList);

    return TwitterUser(
      restId: getString('id_str') ?? raw['id']?.toString() ?? '',
      name: getString('name'),
      screenName: getString('screen_name'),
      avatarUrl: getString('profile_image_url_https'),
      avatarLocalPath: null,
      bannerUrl: getString('profile_banner_url'),
      bannerLocalPath: null,
      bio: description,
      bioLinks: extractedLinks, // [修复] 5. 确保传入 extractedLinks
      location: getString('location'),
      joinedTime: getString('created_at'),
      link:
          (raw['entities']?['url']?['urls'] as List?)
                  ?.firstOrNull?['expanded_url']
              as String? ??
          getString('url'),
      isVerified: getBool('verified') == true,
      isProtected: getBool('protected') == true,
      followersCount: getInt('followers_count'),
      followingCount: getInt('friends_count'),
      statusesCount: getInt('statuses_count'),
      listedCount: getInt('listed_count'),
      favouritesCount: getInt('favourites_count'),
      mediaCount: getInt('media_count'),
      isFollowing: getBool('following') == true,
      isFollower: getBool('followed_by') == true,
      canDm: getBool('can_dm') == true,
      canMediaTag: getBool('can_media_tag') == true,
    );
  }

  static String? _extractJoinedTime(Map<String, dynamic> core) {
    final createdAt = core['created_at']?.toString();
    if (createdAt != null && createdAt.isNotEmpty) return createdAt;
    final ms = int.tryParse(core['created_at_ms']?.toString() ?? '');
    if (ms != null && ms > 0) {
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
          .toIso8601String();
    }
    return null;
  }

  static int _extractListedCount(
    Map<String, dynamic> legacy,
    Map<String, dynamic> result,
    Map<String, dynamic> actionCounts,
    Map<String, dynamic> relationshipCounts,
  ) {
    int parse(dynamic value) => int.tryParse(value?.toString() ?? '') ?? 0;
    for (final candidate in [
      legacy['listed_count'],
      result['listed_count'],
      actionCounts['listed_count'],
      actionCounts['lists_count'],
      relationshipCounts['listed_count'],
      relationshipCounts['lists'],
    ]) {
      final parsed = parse(candidate);
      if (parsed > 0) return parsed;
    }
    return 0;
  }

  static List<Map<String, String>> _extractWorkExperiences(
    Map<String, dynamic> result,
    Map<String, dynamic> legacy,
  ) {
    final professional = _asStringKeyedMap(result['professional']);
    final candidates = [
      result['work_experiences'],
      result['work_experience'],
      result['profile_work_experience'],
      professional['work_experiences'],
      professional['work_experience'],
      legacy['work_experiences'],
    ];

    List<dynamic> rawItems = const [];
    for (final candidate in candidates) {
      if (candidate is List && candidate.isNotEmpty) {
        rawItems = candidate;
        break;
      }
      if (candidate is Map) {
        final nested =
            candidate['entries'] ??
            candidate['items'] ??
            candidate['work_experience_items'];
        if (nested is List && nested.isNotEmpty) {
          rawItems = nested;
          break;
        }
        if (candidate.containsKey('title') ||
            candidate.containsKey('role') ||
            candidate.containsKey('company') ||
            candidate.containsKey('company_name') ||
            candidate.containsKey('organization')) {
          rawItems = [candidate];
          break;
        }
      }
    }

    String pick(Map<String, dynamic> m, List<String> keys) {
      for (final k in keys) {
        final v = m[k]?.toString().trim();
        if (v != null && v.isNotEmpty) return v;
      }
      return '';
    }

    String mapEmploymentType(String raw) {
      return switch (raw.toUpperCase()) {
        'FULL_TIME' => '全职',
        'PART_TIME' => '兼职',
        'SELF_EMPLOYED' => '自由职业',
        'FREELANCE' => '自由职业',
        'CONTRACT' => '合同工',
        'INTERNSHIP' => '实习',
        _ => raw,
      };
    }

    final now = DateTime.now();
    final parsed = <Map<String, String>>[];
    for (final item in rawItems) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final title = pick(m, const ['title', 'role', 'job_title']);
      final companyUserResult = _asStringKeyedMap(
        _asStringKeyedMap(m['company_user'])['result'],
      );
      final companyUserCore = _asStringKeyedMap(companyUserResult['core']);
      var company = pick(m, const [
        'company',
        'company_name',
        'organization',
        'employer',
      ]);
      if (company.isEmpty) {
        company = companyUserCore['name']?.toString().trim() ?? '';
      }
      if (title.isEmpty && company.isEmpty) continue;

      final startYear = int.tryParse(m['start_year']?.toString() ?? '');
      final startMonth = int.tryParse(m['start_month']?.toString() ?? '');
      final endYear = int.tryParse(m['end_year']?.toString() ?? '');
      final endMonth = int.tryParse(m['end_month']?.toString() ?? '');

      var startDate = pick(m, const ['start_date']);
      if (startDate.isEmpty && startYear != null) {
        startDate = startMonth != null
            ? '$startYear年$startMonth月'
            : '$startYear年';
      }
      var endDate = pick(m, const ['end_date']);
      if (endDate.isEmpty && startYear != null) {
        endDate = endYear != null
            ? (endMonth != null ? '$endYear年$endMonth月' : '$endYear年')
            : '至今';
      }
      var duration = pick(m, const ['duration']);
      if (duration.isEmpty && startYear != null) {
        final sM = startMonth ?? 1;
        final eY = endYear ?? now.year;
        final eM = endMonth ?? now.month;
        final totalMonths = (eY - startYear) * 12 + (eM - sM);
        if (totalMonths > 0) {
          final years = totalMonths ~/ 12;
          final months = totalMonths % 12;
          duration = [
            if (years > 0) '$years 年',
            if (months > 0) '$months 个月',
          ].join(' ');
        }
      }

      var iconUrl = pick(m, const [
        'icon_url',
        'logo_url',
        'image_url',
        'company_icon_url',
      ]);
      if (iconUrl.isEmpty) {
        final companyImageResult = _asStringKeyedMap(
          _asStringKeyedMap(m['company_image'])['result'],
        );
        final mediaInfo = _asStringKeyedMap(companyImageResult['media_info']);
        iconUrl = mediaInfo['original_img_url']?.toString().trim() ?? '';
      }
      if (iconUrl.isEmpty) {
        iconUrl =
            _asStringKeyedMap(
              companyUserResult['avatar'],
            )['image_url']?.toString().trim() ??
            '';
      }

      parsed.add({
        'title': title,
        'company': company,
        'employment_type': mapEmploymentType(
          pick(m, const ['employment_type', 'type']),
        ),
        'start_date': startDate,
        'end_date': endDate,
        'duration': duration,
        'icon_url': iconUrl,
      });
    }
    return parsed;
  }

  /// Unwraps the distinct GraphQL user containers until it reaches the node
  /// that actually owns `legacy`.  Reading a wrapper's missing `legacy` was
  /// the reason valid profile counters were serialized as zero.
  static Map<String, dynamic> _unwrapGraphQLUser(Map<String, dynamic> raw) {
    Map<String, dynamic> current = raw;
    for (var depth = 0; depth < 8; depth++) {
      if (current['legacy'] is Map) return current;

      final directResult = current['result'];
      final userResults = current['user_results'];
      final data = current['data'];
      final user = data is Map ? data['user'] : null;
      final next = directResult is Map
          ? directResult
          : userResults is Map
          ? userResults
          : user is Map
          ? user
          : null;
      if (next is! Map) break;
      current = Map<String, dynamic>.from(next);
    }
    return current;
  }

  static Map<String, dynamic> _asStringKeyedMap(dynamic value) {
    return value is Map ? Map<String, dynamic>.from(value) : const {};
  }

  static List _asList(dynamic value) => value is List ? value : const [];

  /// X sometimes returns a t.co URL in `description` that is not byte-for-
  /// byte identical to its URL entity.  First use exact entity pairs, then
  /// replace any remaining t.co URLs in entity order.
  static String? _expandBioUrls(String? description, List urlEntities) {
    if (description == null || urlEntities.isEmpty) return description;

    var expandedDescription = description;
    final unmatchedExpansions = <String>[];
    for (final entity in urlEntities) {
      if (entity is! Map) continue;
      final shortUrl = entity['url']?.toString();
      final expandedUrl =
          entity['expanded_url']?.toString() ??
          entity['display_url']?.toString();
      if (expandedUrl == null || expandedUrl.isEmpty) continue;

      if (shortUrl != null &&
          shortUrl.isNotEmpty &&
          expandedDescription.contains(shortUrl)) {
        expandedDescription = expandedDescription.replaceAll(
          shortUrl,
          expandedUrl,
        );
      } else {
        unmatchedExpansions.add(expandedUrl);
      }
    }

    expandedDescription = expandedDescription.replaceAllMapped(
      RegExp(r'https?://t\.co/[A-Za-z0-9]+'),
      (match) => unmatchedExpansions.isEmpty
          ? match.group(0)!
          : unmatchedExpansions.removeAt(0),
    );
    return expandedDescription.trim();
  }

  Map<String, dynamic> toJson() {
    return {
      'rest_id': restId,
      'name': name,
      'screen_name': screenName,
      'avatar_url': avatarUrl,
      'avatar_local_path': avatarLocalPath,
      'banner_url': bannerUrl,
      'banner_local_path': bannerLocalPath,
      'bio': bio,
      'bio_links': bioLinks,
      'professional_category': professionalCategory,
      'work_experiences': workExperiences,
      'location': location,
      'pinned_tweet_id_str': pinnedTweetIdStr,
      'parody_commentary_fan_label': parodyCommentaryFanLabel,
      'birthdate_year': birthdateYear,
      'birthdate_month': birthdateMonth,
      'birthdate_day': birthdateDay,
      'automated_screen_name': automatedScreenName,
      'joined_time': joinedTime,
      'link': link,
      'status': status,
      'kept_ids_status': keptIdsStatus,
      'is_verified': isVerified,
      'is_protected': isProtected,
      'followers_count': followersCount,
      'following_count': followingCount,
      'statuses_count': statusesCount,
      'listed_count': listedCount,
      'favourites_count': favouritesCount,
      'media_count': mediaCount,
      'is_following': isFollowing,
      'is_follower': isFollower,
      'can_dm': canDm,
      'can_media_tag': canMediaTag,
    };
  }

  static List<Map<String, String>> _readWorkExperiences(Object? raw) {
    if (raw is List<Map<String, String>>) return raw;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (e) => e.map((k, v) => MapEntry(k.toString(), v?.toString() ?? '')),
        )
        .toList();
  }

  /// Old reverse patches store arrays, newer reports store formatted lines.
  static String formatWorkExperiences(Object? items) {
    if (items is String) return items;
    return _readWorkExperiences(items)
        .map((e) {
          final title = (e['title'] ?? '').trim();
          final company = (e['company'] ?? '').trim();
          final empType = (e['employment_type'] ?? '').trim();
          final start = (e['start_date'] ?? '').trim();
          final end = (e['end_date'] ?? '').trim();
          final head = [title, company, empType]
              .where((s) => s.isNotEmpty)
              .join(' · ');
          final range = [start, end].where((s) => s.isNotEmpty).join(' - ');
          if (head.isEmpty) return range;
          return range.isEmpty ? head : '$head ($range)';
        })
        .where((s) => s.isNotEmpty)
        .join('\n');
  }

  /// Keeps metadata which lower-fidelity fetch plans do not reliably return.
  /// Expert syncs bypass this method so a real removal is persisted.
  TwitterUser retainUnavailableExpertFieldsFrom(TwitterUser previous) {
    var merged = this;
    if (merged.professionalCategory == null &&
        previous.professionalCategory != null) {
      merged = merged.copyWith(
        professionalCategory: previous.professionalCategory,
      );
    }
    if (merged.birthdateYear == null && previous.birthdateYear != null) {
      merged = merged.copyWith(birthdateYear: previous.birthdateYear);
    }
    if (merged.birthdateMonth == null && previous.birthdateMonth != null) {
      merged = merged.copyWith(birthdateMonth: previous.birthdateMonth);
    }
    if (merged.birthdateDay == null && previous.birthdateDay != null) {
      merged = merged.copyWith(birthdateDay: previous.birthdateDay);
    }
    if (merged.listedCount == 0 && previous.listedCount > 0) {
      merged = merged.copyWith(listedCount: previous.listedCount);
    }
    if (merged.workExperiences.isEmpty && previous.workExperiences.isNotEmpty) {
      merged = merged.copyWith(workExperiences: previous.workExperiences);
    }
    if (merged.pinnedTweetIdStr == null && previous.pinnedTweetIdStr != null) {
      merged = merged.copyWith(pinnedTweetIdStr: previous.pinnedTweetIdStr);
    }
    if (merged.parodyCommentaryFanLabel == null &&
        previous.parodyCommentaryFanLabel != null) {
      merged = merged.copyWith(
        parodyCommentaryFanLabel: previous.parodyCommentaryFanLabel,
      );
    }
    if (merged.automatedScreenName == null &&
        previous.automatedScreenName != null) {
      merged = merged.copyWith(
        automatedScreenName: previous.automatedScreenName,
      );
    }
    if (!merged.isVerified && previous.isVerified) {
      merged = merged.copyWith(isVerified: true);
    }
    return merged;
  }

  TwitterUser copyWith({
    String? restId,
    String? name,
    String? screenName,
    String? avatarUrl,
    String? avatarLocalPath,
    String? bannerUrl,
    String? bannerLocalPath,
    String? bio,
    String? professionalCategory,
    String? location,
    String? pinnedTweetIdStr,
    String? parodyCommentaryFanLabel,
    String? birthdateYear,
    String? birthdateMonth,
    String? birthdateDay,
    String? automatedScreenName,
    String? joinedTime,
    String? link,
    String? status,
    String? keptIdsStatus,
    bool? isVerified,
    bool? isProtected,
    int? followersCount,
    int? followingCount,
    int? statusesCount,
    int? listedCount,
    int? favouritesCount,
    int? mediaCount,
    bool? isFollowing,
    bool? isFollower,
    bool? canDm,
    bool? canMediaTag,
    List<Map<String, String>>? bioLinks,
    List<Map<String, String>>? workExperiences,
  }) {
    return TwitterUser(
      restId: restId ?? this.restId,
      name: name ?? this.name,
      screenName: screenName ?? this.screenName,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      avatarLocalPath: avatarLocalPath ?? this.avatarLocalPath,
      bannerUrl: bannerUrl ?? this.bannerUrl,
      bannerLocalPath: bannerLocalPath ?? this.bannerLocalPath,
      bio: bio ?? this.bio,
      bioLinks: bioLinks ?? this.bioLinks,
      professionalCategory: professionalCategory ?? this.professionalCategory,
      workExperiences: workExperiences ?? this.workExperiences,
      location: location ?? this.location,
      pinnedTweetIdStr: pinnedTweetIdStr ?? this.pinnedTweetIdStr,
      parodyCommentaryFanLabel:
          parodyCommentaryFanLabel ?? this.parodyCommentaryFanLabel,
      birthdateYear: birthdateYear ?? this.birthdateYear,
      birthdateMonth: birthdateMonth ?? this.birthdateMonth,
      birthdateDay: birthdateDay ?? this.birthdateDay,
      automatedScreenName: automatedScreenName ?? this.automatedScreenName,
      joinedTime: joinedTime ?? this.joinedTime,
      link: link ?? this.link,
      status: status ?? this.status,
      keptIdsStatus: keptIdsStatus ?? this.keptIdsStatus,
      isVerified: isVerified ?? this.isVerified,
      isProtected: isProtected ?? this.isProtected,
      followersCount: followersCount ?? this.followersCount,
      followingCount: followingCount ?? this.followingCount,
      statusesCount: statusesCount ?? this.statusesCount,
      listedCount: listedCount ?? this.listedCount,
      favouritesCount: favouritesCount ?? this.favouritesCount,
      mediaCount: mediaCount ?? this.mediaCount,
      isFollowing: isFollowing ?? this.isFollowing,
      isFollower: isFollower ?? this.isFollower,
      canDm: canDm ?? this.canDm,
      canMediaTag: canMediaTag ?? this.canMediaTag,
    );
  }
}
