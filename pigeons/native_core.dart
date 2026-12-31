import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/native/core.g.dart',
    swiftOut: 'ios/Runner/Core.g.swift',
    dartPackageName: 'autonitor',
  ),
)
enum SyncPlan { fast, expert, fastest }

enum SessionStatus {
  idle,
  running,
  pausing,
  paused,
  stopping,
  completed,
  failed,
  stopped,
}

enum Appearance { system, light, dark }

enum AppLanguage { system, english, simplifiedChinese, traditionalChinese }

enum AppAccent {
  defaultThemeColor,
  red,
  pink,
  purple,
  deepPurple,
  indigo,
  blue,
  lightBlue,
  cyan,
  teal,
  green,
  lightGreen,
  lime,
  yellow,
  amber,
  orange,
  deepOrange,
  brown,
  grey,
  blueGrey,
}

enum ImageQuality { low, high }

enum MediaScope { all, followingOnly, mutualOnly, trustedCircle }

enum RelationFilter { all, yes, no }

enum RelationBadge {
  none,
  following,
  followsYou,
  mutual,
  youFollowed,
  newMutual,
}

class NativePerson {
  NativePerson({
    required this.id,
    required this.name,
    required this.handle,
    this.avatarPath,
    this.bio,
    required this.isFollower,
    required this.isFollowing,
    this.isVerified = false,
    this.isProtected = false,
    this.isAutomated = false,
    this.parodyLabel,
    this.badge = RelationBadge.none,
    this.change,
  });
  String id;
  String name;
  String handle;
  String? avatarPath;
  String? bio;
  bool isFollower;
  bool isFollowing;
  bool isVerified;
  bool isProtected;
  bool isAutomated;
  String? parodyLabel;
  RelationBadge badge;
  NativeChange? change;
}

class NativeEdit {
  NativeEdit({
    required this.field,
    required this.before,
    required this.after,
    this.beforePath,
    this.afterPath,
  });
  String field;
  String before;
  String after;
  String? beforePath;
  String? afterPath;
}

class NativeChange {
  NativeChange({required this.timestampMs, required this.edits});
  int timestampMs;
  List<NativeEdit> edits;
}

class NativeJob {
  NativeJob({
    required this.title,
    required this.company,
    this.kind,
    this.start,
    this.end,
    this.duration,
  });
  String title;
  String company;
  String? kind;
  String? start;
  String? end;
  String? duration;
}

class NativeProfile {
  NativeProfile({
    required this.person,
    this.bannerPath,
    this.avatarUrl,
    this.bannerUrl,
    this.location,
    this.link,
    this.profession,
    this.joined,
    this.birthday,
    this.automatedBy,
    this.status,
    this.pinnedId,
    required this.canDm,
    required this.canMediaTag,
    required this.formerHandles,
    required this.jobs,
    required this.counts,
    required this.json,
    this.timestampMs,
    this.runId,
  });
  NativePerson person;
  String? bannerPath;
  String? avatarUrl;
  String? bannerUrl;
  String? location;
  String? link;
  String? profession;
  String? joined;
  String? birthday;
  String? automatedBy;
  String? status;
  String? pinnedId;
  bool canDm;
  bool canMediaTag;
  List<String> formerHandles;
  List<NativeJob> jobs;
  Map<String, int> counts;
  String json;
  int? timestampMs;
  String? runId;
}

class NativeProfilePage {
  NativeProfilePage({
    required this.profiles,
    required this.page,
    required this.pageCount,
    required this.totalCount,
  });
  List<NativeProfile> profiles;
  int page;
  int pageCount;
  int totalCount;
}

class NativeSample {
  NativeSample({required this.timestampMs, required this.value});
  int timestampMs;
  int value;
}

class NativePreferences {
  NativePreferences({
    required this.language,
    required this.accent,
    required this.appearance,
    required this.saveAvatars,
    required this.saveBanners,
    required this.quality,
    required this.scope,
    required this.seedHandles,
    required this.seedLimit,
  });
  AppLanguage language;
  AppAccent accent;
  Appearance appearance;
  bool saveAvatars;
  bool saveBanners;
  ImageQuality quality;
  MediaScope scope;
  List<String> seedHandles;
  int seedLimit;
}

class NativeLicense {
  NativeLicense({required this.packages, required this.text});
  List<String> packages;
  String text;
}

class CoreSnapshot {
  CoreSnapshot({
    required this.accounts,
    required this.loginCookieNames,
    this.activeId,
    required this.preferences,
    required this.plan,
    required this.availablePlans,
    this.lastUpdate,
    this.viewingRun,
    required this.counts,
    required this.session,
  });
  List<NativePerson> accounts;
  List<String> loginCookieNames;
  String? activeId;
  NativePreferences preferences;
  SyncPlan plan;
  List<SyncPlan> availablePlans;
  String? lastUpdate;
  String? viewingRun;
  Map<String, int> counts;
  NativeSession session;
}

enum ScheduleFrequency { interval, daily, weekly, monthly, customDate }

class NativeSchedule {
  NativeSchedule({
    required this.enabled,
    required this.frequency,
    required this.intervalMinutes,
    required this.hour,
    required this.minute,
    required this.weekdays,
    required this.dayOfMonth,
    this.customDateMs,
    this.accountId,
    this.nextRunMs,
    this.lastRunMs,
    this.lastResult,
  });

  bool enabled;
  ScheduleFrequency frequency;
  int intervalMinutes;
  int hour;
  int minute;
  List<int> weekdays;
  int dayOfMonth;
  int? customDateMs;
  String? accountId;
  int? nextRunMs;
  int? lastRunMs;
  String? lastResult;
}

class NativeSession {
  NativeSession({
    required this.status,
    required this.stage,
    this.completed,
    this.total,
    this.resumeAt,
    this.scheduledOwnerId,
    this.step,
    this.currentItemName,
    this.currentBatch,
    this.overall,
    this.stages,
    this.completedStages,
    this.generation,
  });
  SessionStatus status;
  String stage;
  int? completed;
  int? total;
  int? resumeAt;
  String? scheduledOwnerId;
  String? step;
  String? currentItemName;
  int? currentBatch;
  double? overall;
  List<String>? stages;
  int? completedStages;

  /// Guards acknowledgement against a new run starting while a sheet closes.
  int? generation;
}

class NativeRun {
  NativeRun({
    required this.id,
    required this.timestampMs,
    required this.status,
  });
  String id;
  int timestampMs;
  int status;
}

enum RunOperation { view, rollback, delete }

class NativeComparison {
  NativeComparison({
    required this.fromId,
    required this.toId,
    required this.counts,
  });
  String fromId;
  String toId;
  Map<String, int> counts;
}

class NativeRefresh {
  NativeRefresh({required this.snapshot, required this.failedIds});
  CoreSnapshot snapshot;
  List<String> failedIds;
}

enum NativeField { restId, screenName, name, bio, location, link }

enum NativeStatus { normal, suspended, deactivated, temporarilyRestricted }

class NativeSearch {
  NativeSearch({
    required this.fields,
    required this.protectedOnly,
    required this.statuses,
  });
  List<NativeField> fields;
  RelationFilter protectedOnly;
  List<NativeStatus> statuses;
}

class PeopleRequest {
  PeopleRequest({
    required this.ownerId,
    required this.text,
    required this.following,
    required this.follower,
    required this.verified,
    required this.page,
    this.category,
    this.comparison,
    this.filters,
  });
  String ownerId;
  String text;
  RelationFilter following;
  RelationFilter follower;
  RelationFilter verified;

  /// One-based. The core owns the page size and translates it to a database offset.
  int page;
  String? category;
  NativeComparison? comparison;
  NativeSearch? filters;
}

class PeoplePage {
  PeoplePage({
    required this.people,
    required this.hasMore,
    required this.page,
    this.totalCount,
    this.pageCount,
    this.snapshots,
  });
  List<NativePerson> people;

  /// Dated records keyed by the row in this page. A user may appear twice.
  Map<int, NativeProfile>? snapshots;
  bool hasMore;

  /// Actual page after clamping. Counts are available for manual pagination only.
  int page;
  int? totalCount;
  int? pageCount;
}

enum ArchiveKind { config, database, media, all }

class NativeTransfer {
  NativeTransfer({
    required this.stage,
    required this.completed,
    required this.total,
  });
  String stage;
  int completed;
  int total;
}

class NativeNetwork {
  NativeNetwork({
    required this.mode,
    required this.remoteURL,
    required this.hasKey,
    required this.custom,
    required this.operations,
    required this.queryIds,
    required this.customIds,
    required this.defaults,
  });
  String mode;
  String remoteURL;
  bool hasKey;
  bool custom;
  List<String> operations;
  Map<String, String> queryIds;
  Map<String, String> customIds;
  Map<String, String> defaults;
}

class NativeLogPage {
  NativeLogPage({required this.first, required this.next, required this.lines});
  int first;
  int next;
  List<String> lines;
}

@FlutterApi()
abstract class NativeCore {
  @async
  CoreSnapshot snapshot();
  @async
  List<NativeRun> runs(String ownerId);
  @async
  NativeComparison compareRuns(String ownerId, String? fromId);
  @async
  CoreSnapshot changeRuns(
    String ownerId,
    RunOperation operation,
    List<String> runIds,
    String expectedLatest,
  );
  @async
  NativeRefresh refreshAccounts();
  @async
  CoreSnapshot removeAccount(String id);
  @async
  CoreSnapshot replaceCookie(String id, String cookie);
  @async
  String accountCookie(String id);
  @async
  List<NativePerson> recentPeople(String ownerId, List<String> ids);
  @async
  CoreSnapshot selectAccount(String id);
  @async
  CoreSnapshot returnToLatest(String ownerId);
  @async
  CoreSnapshot addAccount(String cookie);
  @async
  CoreSnapshot savePreferences(NativePreferences preferences);
  @async
  List<NativeLicense> licenses();
  @async
  NativeNetwork network();
  @async
  CoreSnapshot saveNetwork(String mode, String remoteURL, String? apiKey);
  @async
  NativeNetwork saveQueries(bool custom, Map<String, String> queryIds);
  @async
  NativeNetwork refreshQueries();
  @async
  List<String> generateIds(String method, String url, int count);
  @async
  NativeLogPage logs(int since);
  @async
  NativeLogPage syncLogs(String ownerId, int since);
  @async
  void clearLogs();
  @async
  String exportLogs();
  @async
  void releaseLogs();
  @async
  String createArchive(ArchiveKind kind);
  @async
  CoreSnapshot restoreArchive(ArchiveKind kind, String path);
  @async
  void cancelArchive();
  @async
  void releaseArchive();
  @async
  PeoplePage people(PeopleRequest request);
  @async
  NativeProfile profile(String ownerId, String userId, String? handle);
  @async
  List<NativePerson> profileChanges(String ownerId, String userId);
  @async
  NativeProfilePage profileHistory(String ownerId, String userId, int page);
  @async
  List<NativeSample> profileMetric(String ownerId, String userId, String field);
  @async
  NativeSchedule loadSchedule();
  @async
  NativeSchedule saveSchedule(NativeSchedule schedule);
  @async
  NativeSchedule runScheduledSync(String requestId);
  @async
  void expireScheduledSync(String requestId);
  @async
  void startSync(String ownerId, SyncPlan plan);
  @async
  void togglePause();
  @async
  void stopSync();
  @async
  void acknowledgeSync(int generation);
}

@HostApi()
abstract class CoreEvents {
  void ready();
  void scheduleChanged(NativeSchedule schedule);
  void sessionChanged(NativeSession session);
  void transferChanged(NativeTransfer progress);
}
