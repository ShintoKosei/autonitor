part of 'native_core.dart';

final _metrics = <String, int Function(TwitterUser)>{
  'following_count': (u) => u.followingCount,
  'followers_count': (u) => u.followersCount,
  'statuses_count': (u) => u.statusesCount,
  'media_count': (u) => u.mediaCount,
  'favourites_count': (u) => u.favouritesCount,
  'listed_count': (u) => u.listedCount,
};

final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
final _handlePattern = RegExp(r'^@?[a-zA-Z0-9_]{1,64}$');

extension _ProfileQueries on NativeCoreAdapter {
  Future<T> _profileQuery<T>(
    String ownerId,
    String userId,
    Future<T> Function() read, {
    String? handle,
  }) => _safe(() async {
    final name = handle?.trim() ?? '';
    if (!_idPattern.hasMatch(ownerId) ||
        (name.isEmpty
            ? !_idPattern.hasMatch(userId)
            : !_handlePattern.hasMatch(name))) {
      throw const _Rejected('invalid_request');
    }
    await _initialize();
    _owner(ownerId);
    try {
      return await read().timeout(timeout);
    } finally {
      _owner(ownerId);
    }
  });

  Future<NativeProfile> _profile(
    String owner,
    String id,
    String? handle,
  ) async {
    final search = _providers.read(searchRepositoryProvider);
    final name = handle?.trim() ?? '';
    final user = await (name.isEmpty
        ? search.findUserById(owner, id)
        : search.findUserByScreenName(owner, name));
    if (user == null) throw const _Rejected('profile_not_found');
    final (directory, handles) = await (
      _providers.read(appSupportDirProvider.future),
      search.getFormerScreenNames(owner, user.restId),
    ).wait;
    final media = _ProfileMedia(directory);
    final profile = media.profile(user, handles);
    await media.resolve(_providers);
    return profile;
  }

  Future<List<NativePerson>> _changes(String owner, String id) async {
    final (directory, changes) = await (
      _providers.read(appSupportDirProvider.future),
      _providers.read(historyRepositoryProvider).getAllRelevantDiffs(owner, id),
    ).wait;
    final media = _ProfileMedia(directory);
    final result = <NativePerson>[];
    for (final item in changes) {
      final saved = _object(item['fullJson']);
      if (saved == null) continue;
      final TwitterUser user;
      try {
        user = TwitterUser.fromJson({...saved, 'rest_id': id});
      } on TypeError {
        // One unreadable legacy record must not hide the remaining changes.
        continue;
      }
      final change = media.change(
        _object(item['diffJson']),
        item['timestampMs'],
      );
      if (change == null) continue;
      final person = _person(directory, user, category: 'profile_update')
        ..avatarPath = null
        ..change = change;
      media.avatar(person, user.avatarUrl);
      result.add(person);
    }
    await media.resolve(_providers);
    return result;
  }

  Future<NativeProfilePage> _history(String owner, String id, int page) async {
    if (page < 1 || page > 0x7fffffffffffffff ~/ profileHistoryPageSize) {
      throw const _Rejected('invalid_request');
    }
    final repository = _providers.read(historyRepositoryProvider);
    Future<HistoryPagedResult> fetch(int number) =>
        repository.getFilteredHistory(
          owner,
          id,
          _settings,
          page: number,
          pageSize: profileHistoryPageSize,
          // Resolve both sides of the edits together for the visible page.
          includeMediaPaths: false,
        );
    var result = await fetch(page);
    final pages = result.totalCount == 0
        ? 1
        : 1 + (result.totalCount - 1) ~/ profileHistoryPageSize;
    final current = page.clamp(1, pages);
    if (current != page && result.totalCount != 0) {
      result = await fetch(current);
    }
    final profiles = <NativeProfile>[];
    if (result.snapshots.isNotEmpty) {
      final (directory, handles) = await (
        _providers.read(appSupportDirProvider.future),
        _providers
            .read(searchRepositoryProvider)
            .getFormerScreenNames(owner, id),
      ).wait;
      final media = _ProfileMedia(directory);
      for (final snapshot in result.snapshots) {
        final entry = snapshot.entry;
        final timestamp = entry.timestamp.millisecondsSinceEpoch;
        profiles.add(
          media.profile(
            snapshot.user.copyWith(restId: id),
            handles,
            timestampMs: timestamp,
            runId: entry.runId,
            change: media.change(_object(entry.reverseDiffJson), timestamp),
          ),
        );
      }
      await media.resolve(_providers);
    }
    return NativeProfilePage(
      profiles: profiles,
      page: current,
      pageCount: pages,
      totalCount: result.totalCount,
    );
  }

  Future<List<NativeSample>> _metric(
    String owner,
    String id,
    String field,
  ) async {
    if (!_metrics.containsKey(field)) throw const _Rejected('invalid_request');
    final records = await _providers
        .read(historyRepositoryProvider)
        .getFieldHistory(ownerId: owner, userId: id, targetKey: field);
    final samples = <NativeSample>[];
    for (final record in records) {
      final timestamp = record['timestamp'];
      final value = record['value'];
      if (timestamp is int && timestamp > 0 && value is num && value.isFinite) {
        samples.add(NativeSample(timestampMs: timestamp, value: value.toInt()));
      }
    }
    return samples..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));
  }
}

Map<String, dynamic>? _object(Object? input) {
  if (input is Map<String, dynamic>) return input;
  if (input is! String || input.isEmpty) return null;
  try {
    final value = jsonDecode(input);
    return value is Map<String, dynamic> ? value : null;
  } on FormatException {
    return null;
  }
}

String? _localMediaPath(String directory, String? relative) {
  if (!p.isAbsolute(directory) ||
      relative == null ||
      relative.isEmpty ||
      relative.contains(RegExp(r'[:\\\x00-\x1f]')) ||
      p.split(relative).contains('..')) {
    return null;
  }
  final path = p.normalize(p.join(directory, relative));
  return p.isWithin(directory, path) ? path : null;
}

String? _webLink(String? value) {
  if (value == null ||
      value.isEmpty ||
      value.contains(RegExp(r'[\s\\\x00-\x1f]'))) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !{'https', 'http'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  if (uri.hasQuery &&
      RegExp(
        r'(?:^|&)(?:auth_token|token|access_token|ct0|twid|cookie|api_key|session)=',
        caseSensitive: false,
      ).hasMatch(uri.query)) {
    return null;
  }
  return uri.toString();
}

String? _remoteImage(String? value) {
  final web = _webLink(value);
  if (web == null) return null;
  final uri = Uri.parse(web);
  if (uri.scheme != 'https' ||
      uri.hasPort ||
      !{'pbs.twimg.com', 'abs.twimg.com'}.contains(uri.host) ||
      uri.pathSegments.isEmpty ||
      uri.pathSegments.any(
        (part) => !RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(part),
      )) {
    return null;
  }
  // No arbitrary query strings, fragments, user info or non-X origins.
  return Uri.https(uri.host, uri.path).toString();
}

String? _birthday(TwitterUser user) {
  final year = int.tryParse(user.birthdateYear ?? '');
  final month = int.tryParse(user.birthdateMonth ?? '');
  final day = int.tryParse(user.birthdateDay ?? '');
  final y = year != null && year > 0 && year < 10000
      ? year.toString().padLeft(4, '0')
      : null;
  if (month == null ||
      day == null ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      day > DateTime.utc(y == null ? 2000 : year!, month + 1, 0).day) {
    return y;
  }
  return [
    ?y,
    month.toString().padLeft(2, '0'),
    day.toString().padLeft(2, '0'),
  ].join('-');
}

const _editFields = {
  'name',
  'screen_name',
  'bio',
  'location',
  'link',
  'url',
  'professional_category',
  'work_experiences',
  'parody_commentary_fan_label',
  'automated_screen_name',
  'birthdate',
  'is_protected',
  'is_verified',
  'avatar',
  'banner',
};

const _jobKeys = [
  'title',
  'company',
  'employment_type',
  'start_date',
  'end_date',
  'duration',
];

/// Resolve only media actually referenced by a result. A reverse patch can
/// carry a newer local path unchanged, so historical pictures require a
/// matching media type and URL in the cache.
class _ProfileMedia {
  _ProfileMedia(this.directory);
  final String directory;
  final _pending = <(String, String), List<void Function(String)>>{};
  final _urls = <String>{};
  static final _size = RegExp(r'_(normal|bigger|400x400)(?=\.[^./]+$)');

  void _bind(String kind, String? url, void Function(String) attach) {
    if (url == null) return;
    final key = url.replaceFirst(_size, '');
    (_pending[(kind, key)] ??= []).add(attach);
    _urls.addAll([url, key]);
    if (kind == 'avatar') {
      final extension = p.extension(key);
      if (extension.isNotEmpty) {
        final base = p.withoutExtension(key);
        for (final size in ['_normal', '_bigger', '_400x400']) {
          _urls.add('$base$size$extension');
        }
      }
    }
  }

  void avatar(NativePerson person, String? url) {
    if (person.avatarPath == null) {
      _bind('avatar', _remoteImage(url), (path) => person.avatarPath = path);
    }
  }

  Future<void> resolve(ProviderContainer providers) async {
    if (_urls.isEmpty) return;
    final records = await providers
        .read(historyRepositoryProvider)
        .mediaForUrls(_urls);
    for (final row in records) {
      final path = _localMediaPath(directory, row.localFilePath);
      if (path == null) continue;
      final key = (row.mediaType, row.remoteUrl.replaceFirst(_size, ''));
      for (final attach in _pending.remove(key) ?? const []) {
        attach(path);
      }
    }
  }

  NativeChange? change(Object? diff, Object? at) {
    final fields = _object(diff);
    final timestamp = at is int
        ? at
        : at is String
        ? DateTime.tryParse(at)?.millisecondsSinceEpoch
        : null;
    if (fields == null || timestamp == null) return null;
    final edits = <NativeEdit>[];
    for (final entry in fields.entries) {
      final key = switch (entry.key) {
        'avatar_url' => 'avatar',
        'banner_url' => 'banner',
        _ => entry.key,
      };
      if (!_editFields.contains(key)) continue;
      final values = _object(entry.value);
      if (values == null ||
          (!values.containsKey('old') && !values.containsKey('new'))) {
        continue;
      }
      final image = key == 'avatar' || key == 'banner';
      String display(Object? value) {
        if (key == 'work_experiences') {
          // Reports store display text, while older history patches carry
          // lists. Never stringify a raw job map or its unrecognized fields.
          return TwitterUser.formatWorkExperiences(value);
        }
        if (image) return value is String ? _remoteImage(value) ?? '' : '';
        if (key == 'url' || key == 'link') {
          return value is String ? _webLink(value) ?? '' : '';
        }
        if (value is String || value is bool || value is num) {
          return value.toString();
        }
        return '';
      }

      final before = display(values['old']);
      final after = display(values['new']);
      if (before == after) continue;
      final edit = NativeEdit(field: key, before: before, after: after);
      if (image) {
        if (before.isNotEmpty) {
          _bind(key, before, (path) => edit.beforePath = path);
        }
        if (after.isNotEmpty) {
          _bind(key, after, (path) => edit.afterPath = path);
        }
      }
      edits.add(edit);
    }
    return edits.isEmpty
        ? null
        : NativeChange(timestampMs: timestamp, edits: edits);
  }

  NativeProfile profile(
    TwitterUser user,
    List<String> handles, {
    int? timestampMs,
    String? runId,
    NativeChange? change,
  }) {
    final person = _person(directory, user)..change = change;
    if (timestampMs != null) person.avatarPath = null;
    avatar(person, user.avatarUrl);
    final avatarUrl = _remoteImage(user.avatarUrl);
    final bannerUrl = _remoteImage(user.bannerUrl);
    final link = _webLink(user.link);
    // Re-serialize the typed public model, including only known keys inside
    // its two free-form lists. Never serialize a database row or a raw patch.
    final jobs = [
      for (final item in user.workExperiences)
        {
          for (final key in _jobKeys)
            if (item[key] != null) key: item[key]!,
        },
    ];
    final json = user.toJson()
      ..remove('avatar_local_path')
      ..remove('banner_local_path')
      ..['avatar_url'] = avatarUrl
      ..['banner_url'] = bannerUrl
      ..['link'] = link
      ..['work_experiences'] = jobs
      ..['bio_links'] = [
        for (final item in user.bioLinks)
          if (_webLink(item['expanded_url']) case final url?)
            {'expanded_url': url},
      ];
    final profile = NativeProfile(
      person: person,
      bannerPath: timestampMs == null
          ? _localMediaPath(directory, user.bannerLocalPath)
          : null,
      avatarUrl: avatarUrl,
      bannerUrl: bannerUrl,
      location: user.location,
      link: link,
      profession: user.professionalCategory,
      joined: user.joinedTime,
      birthday: _birthday(user),
      automatedBy: user.automatedScreenName,
      status: user.keptIdsStatus == 'temporarily_restricted'
          ? user.keptIdsStatus
          : user.status,
      pinnedId: user.pinnedTweetIdStr,
      canDm: user.canDm,
      canMediaTag: user.canMediaTag,
      formerHandles: handles,
      jobs: [
        for (final job in jobs)
          if (job['title']?.isNotEmpty == true ||
              job['company']?.isNotEmpty == true)
            NativeJob(
              title: job['title'] ?? '',
              company: job['company'] ?? '',
              kind: job['employment_type'],
              start: job['start_date'],
              end: job['end_date'],
              duration: job['duration'],
            ),
      ],
      counts: {
        for (final entry in _metrics.entries) entry.key: entry.value(user),
      },
      json: const JsonEncoder.withIndent('  ').convert(json),
      timestampMs: timestampMs,
      runId: runId,
    );
    if (profile.bannerPath == null) {
      _bind('banner', bannerUrl, (path) => profile.bannerPath = path);
    }
    return profile;
  }
}
