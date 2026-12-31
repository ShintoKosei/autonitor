# iOS 原生界面与共享 Dart 核心

## 界面规范

通用布局和样式在 [AppUI.swift](Runner/AppUI.swift) 定义。X 风格用户列表的专用布局和样式集中在 [SocialList.swift](Runner/SocialList.swift)。页面负责传入内容、选择和操作。新增页面先按下表选组件。新样式需要说明适用场景，并在这里补充规则。

| 使用场景 | 共享组件 | 规则 |
| --- | --- | --- |
| 根页面、模态页 | `AppScreen` | 每个标签或模态内容一个系统导航栈。使用行内标题，沿用系统安全区和导航栏高度。工具栏按钮交给系统排布。 |
| 推入的详情页 | `appPage` | 复用上级导航栈和系统返回手势。标题和背景与根页面一致。 |
| 列表、表单 | `AppList`、`AppForm` | 使用系统分组样式。顶部内容边距 16 pt，组间距 24 pt。横向缩进、圆角和分隔线由系统按设备处理。 |
| 通用列表行 | `Section` 内的 `Label`、`LabeledContent`、`NavigationLink`、`Picker`、`Toggle` | 最小高度 53 pt。设置值与标题使用系统正文，次要值用系统次要色。控件与行高可随内容增长。 |
| 账号切换与资料摘要 | `PersonRow` | 默认头像 40 pt，文字和头像间隔 12 pt，双行间隔 2 pt，上下各 12 pt。默认约 64 pt，随动态字体增高。选中与加载共用尾部位置。首页点击资料查看本人，独立的切换按钮打开账号页，两个操作的触控区域不重叠。 |
| 账号与批次操作 | `AppMoreLabel`、`RunLabel`、`CookieEntry` | 更多菜单按钮至少 44 pt。日期用正文，批次 ID 用次要说明字号。账号与批次复用系统菜单。手动登录和更新凭据共用输入框。 |
| 关注列表、变更分类和搜索结果 | `SocialList`、`SocialUserRow` | 平铺列表，水平内边距 16 pt，上下各 14 pt，头像 48 pt，与正文间隔 12 pt。身份标记与关系标签随内容换行，简介最多两行。点整行打开资料，使用系统返回手势。 |
| 当前资料与历史快照 | `ProfileContent`、`ProfileImage`、`SocialStyle` | 3:1 横幅与 78 pt 重叠头像，正文距边缘 16 pt。关注关系和身份徽标复用用户列表样式。长字段、统计和元数据按可用宽度换行。 |
| 首页资料更新、历史和对比 | `ProfileChangeRow`、`ProfileTextEdit` | 字段下分两行展示修改前后值。按完整字符比较，保留组合表情。已保存的头像与横幅按时间对应的图片展示。 |
| 统计趋势 | `ProfileMetric`、`ProfileMetricChart` | 数字按钮最小高度 44 pt。统计名与图表标题共用定义，横轴按同步时间排列，起止值和变化值跟随所选范围。 |
| 手动分页 | `AppPageControls` | 底部安全区放置翻页与跳页控件，最小点击区域 44 pt。显示实际人数或历史记录数。点击中间页码，用系统数字键盘输入目标页。 |
| 整页无数据 | `AppEmptyState` | 图标、标题、说明从统一起点向下排列。可选操作放在说明下，按钮触控高度至少 44 pt。文案换行和操作数量不改变图标起点。辅助功能字号下靠上排列并允许滚动。 |
| 页面仍可操作时的提示 | `AppNotice` | 在内容上方使用系统材质和说明字号，不挡住页面和工具栏。例如登录末页跳转中断时，保留手动完成入口。 |
| 技术字段与诊断 | `appLiteralInput`、`appTechnicalText`、`appRequestAlert` | 标识符和 URL 禁用自动大写及纠错。日志和生成结果使用可选择的等宽文本。只显示本地化错误，不展示底层异常。 |
| 文件导入导出 | `SettingsImport`、`SettingsFileExporter` | 系统文件选择器负责读写授权。导入使用私有临时副本，导出面板退出后释放临时文件。 |
| 同步提示、错误 | `SyncProgressView`、`AppErrorText`、`AppFailure` | 使用系统进度指示器。局部错误用说明字号和系统红，提供操作的错误使用系统警告框或重试按钮。 |
| 底栏和搜索 | `NativeTabs`、`SearchView` | 使用系统标签、搜索角色和搜索框。滚动收起、键盘和取消由系统控制。iOS 26.1 起使用底栏配件展示同步进度。 |

### 字体与颜色

字号为默认内容大小下的参考值。代码使用语义字体，随动态字体变化。禁止在页面中手调字号、设置固定行高、按机型补顶部留白或为单页指定背景色。

| 内容 | 字体和参考字号 | 颜色 |
| --- | --- | --- |
| 行内导航标题、分组标题与页脚 | 系统导航栏、Section 的 header 与 footer | 由系统处理层级和对比度 |
| 行标题、操作 | body，17 pt 常规 | primary，操作用 tint |
| 账号名、账号标识 | headline，17 pt 半粗体，subheadline，15 pt 常规 | primary、secondary |
| 用户列表 | 名字用 16 pt 半粗体 callout，用户名 14 pt，标签用 12 pt 中等字重 caption，简介用 15 pt subheadline | 名字、简介用 primary，用户名和标签用 secondary，认证用系统蓝色，匹配片段用 tint 加粗 |
| 资料详情与变更 | 姓名 title2 粗体，简介 body，其余资料与变更值 subheadline，时间和前后标签 footnote | 用户列表和详情共用 systemBackground。变更同时用前后标签、删除线和加粗标记，颜色只作辅助。 |
| 空状态 | 44 pt 可缩放 SF Symbol，title3 半粗体 20 pt，callout 16 pt | secondary、primary、secondary |
| 正文背景和分组 | systemGroupedBackground 和系统分组单元格 | 随明暗外观切换，保留系统玻璃导航层 |

无 Mac 时可运行 [组件边界检查](../test/native_ui_contract_test.dart)，检测页面中直接写导航栈、列表、表单、字体及固定间距等常见问题。

改动后在同一部手机上检查三个空页面的标题、图标与说明起点，再与设置页比较底色。复查有账号时的双行用户、长名称和尾部控件。切换深色、大字并弹出搜索键盘，确保列表可以滚动到末项。

## 用户列表与分页

- [PeopleView](Runner/PeopleView.swift) 把账号、分类、关键词和筛选项交给 [PeoplePager](Runner/PeoplePaging.swift)。每次查询或数据版本切换会重建分页状态，旧响应不能修改新列表。列表和详情共享头像加载。认证、保护、自动化图标引用仓库原有 SVG。
- 首页所有分类都使用从 1 开始的页码。Dart 核心统一确定每页 20 条、可见总数和有效页码，直接在数据库定位目标页。仅替换列表时回到顶部，从详情返回保留原位置。失败时保留原页和重试入口。全局搜索沿用连续追加模式，不记录页码。
- 系统偏好只在取页成功后写入实际页码，按账号和分类隔离。关注者与正在关注跨同步保留页码，页数减少时退到最后一页。变更报告按同步版本重置，历史快照使用独立位置，每类只保留最近一次历史位置。
- 关系标签由 Dart 根据分类及关系数据生成，Swift 仅映射文案。当前关注关系使用数据库列，新增关注沿用当时的快照，缺失方向时不推断。页面不要另算关系、人数或偏移量。
- [真机回归](RunnerTests/RunnerTests.swift) 使用合成资料、临时偏好域和隔离窗口。检查直接跳到第 5 页、切换分类与账号、失败重试、页数减少、重进和大字号。数据库排序与协议字段由 [Dart 测试](../test/native_core_test.dart) 覆盖。

## 同步进度

- 手动和定时同步共用 [SyncProgressMeter](../lib/core/sync_progress_meter.dart)。阶段顺序、完成数和总进度由 Dart 提供，SwiftUI 只翻译阶段和步骤，在[同步面板](Runner/SyncView.swift)显示计数、批次、当前条目和倒计时。新增阶段时同时检查实际事件顺序、进度权重和三种语言的显示名。并发请求限流时，前台与系统提醒都以最后一个解除时间为准。
- 运行中点「完成」或下滑只收起面板。结束后点「完成」按任务序号确认当前结果。确认不清空日志、不改写定时结果，也不提前释放同步写锁。相关回归见[同步进度测试](../test/sync_progress_meter_test.dart)和[原生接口测试](../test/native_core_test.dart)。

## 定时同步

- [定时设置](Runner/SchedulePreferences.swift) 复用系统表单和日期选择器。间隔、每日、每周、每月和单次计划都通过 [Dart 定时接口](../lib/native/native_schedule.dart) 读写同一份计划。调整重复规则时修改 [SyncSchedule.computeNextRun](../lib/models/sync_schedule.dart)，并检查 Android 和 SwiftUI 两边的用例。
- [ScheduleCoordinator](Runner/ScheduleCoordinator.swift) 负责前台计时和 BGProcessingTask。在应用启动时注册，冷启动与前台共用同一个引擎。iOS 根据 [最早可运行时间](https://developer.apple.com/documentation/backgroundtasks/bgtaskrequest/earliestbegindate) 自行安排后台唤醒，回到前台会检查错过的计划，最多补跑一次。手动同步保留原有实时活动和后台续跑。
- 到期后 Dart 先保存下一次时间和中断标记，再核对目标账号、凭据和历史状态。指定账号不会改变当前选择。手动同步或恢复占用写锁时稍后重试。过期时只停止对应请求，等待任务实际退出后再释放写锁。
- 后台结果通知按设备保存，默认关闭。用户打开开关时才申请权限，保存后生效。只改通知偏好不重算下次同步时间。后台任务写入新结果后，使用应用语言通知，不附带账号、凭据或日志。重复唤醒、写锁重试和前台补跑不发送通知。通知失败不重跑同步。
- [Dart 定时测试](../test/native_schedule_cases.dart) 使用模拟账号和内存数据库。[ScheduleTests](RunnerTests/RunnerTests.swift) 注入模拟唤醒、通知和时钟，检查冷启动、重复触发、过期、重试与取消。它们不验证系统在实际锁屏期间会何时唤醒应用。

## 同步历史、账号与搜索

- [首页](Runner/HomeView.swift) 和 [同步历史](Runner/RunHistory.swift) 共用 [批次接口](../lib/native/native_runs.dart)。完整列表始终打开当前查看的关注数据。对比列表使用已校验的起止批次，分页位置独立于完整列表。切换账号、同步、切换快照或变更历史时使旧对比失效。新增分类需同时更新 Dart 核心分类、Swift 的 `Report` 和 [批次用例](../test/native_run_cases.dart)。
- 在 [数据库](../lib/services/database.dart) 中，查看、对比与回滚只使用成功批次，共用反向补丁回放。账号状态看起止快照，累计报告只用于首页。Flutter 的资料变更卡片和 SwiftUI 的比较页共用同一份字段差异。查看先备份，回滚会删除之后的记录。删除时间线条目保留仍被补丁引用的批次顺序。旧数据没有历史排序时，把恢复的关注放到原有顺序之后。批量操作在事务内重新验证账号、最新批次和每个目标。确认框应明确区分临时查看、永久回滚和移除时间线记录。
- [账号管理](../lib/native/native_accounts.dart) 负责账号校验、切换和刷新。仅在用户要求查看且通过本机身份验证后，才取回目标账号的 Cookie。明文仅保留在[当前弹层](Runner/AccountCredentials.swift)，切到后台时清除。复制仅限本机并设一分钟过期。替换会检查必要字段、账号归属和钥匙串回读，不保证服务器仍接受这次登录。
- 搜索范围、关系和状态通过 [PeopleFilters](Runner/PeopleView.swift) 交给 [共享查询](../lib/repositories/search_repository.dart)。范围决定关键词匹配哪些字段，关系和状态可单独筛选。[最近记录](Runner/RecentSearches.swift) 按账号保存最多 20 个已提交的关键词与 12 个资料 ID。显示时重查本地数据，删除账号后清理对应偏好。不要存储完整用户对象或复用其他账号的搜索记录。

## 用户详情与历史

- [ProfileView](Runner/ProfileView.swift) 管理推入页面、弹层、外部跳转和加载状态。[ProfileContent](Runner/ProfileContent.swift) 共用同一套展示与交互回调。当前资料按用户 ID 加载，简介中的提及可按当前或曾用用户名查找本地资料。历史快照直接使用 Dart 重建的资料，不重查当前用户。
- 资料变更列表和批次对比使用 PeoplePage.snapshots，键是当页从零开始的行号。同一个人可以在一页出现多次。点击资料变更打开那次记录，点击对比项打开结束批次，即使用户仍在查看起始批次。普通关注列表和搜索仍按 ID 查询。
- [Dart 资料接口](../lib/native/native_profiles.dart) 在查询前后验证当前账号。资料更新列表从报告里的 `diff` 读取本次变更。详情页的「资料变更对比」按需调用 `getAllRelevantDiffs`，历史页面按页调用 `getFilteredHistory`，两者的字段渲染统一由 [ProfileChangeRow](Runner/ProfileChanges.swift) 处理。切换页码和失败重试沿用 [PageLoader](Runner/PeoplePaging.swift)。
- 工作经历默认展开，可手动收起。职业类别与工作经历都参与变更比较。同步、快照比较和历史重建统一调用 [TwitterUser.formatWorkExperiences](../lib/models/twitter_user.dart)，兼容旧数组和新文本。资料变更卡片省略时间，历史记录保留日期。
- 新增统计项时，修改 Dart 的 `_metrics`、[ProfileMetric](Runner/ProfileMetricChart.swift) 和详情中的按钮位置。图表读取 `getFieldHistory`，时间窗口止于最后一次有效观测。新增变更字段时，检查历史重建、Dart 的 `_editFields` 和 Swift 的显示名称。
- 曾用用户名按 Dart 返回的顺序展示。只有一个时直接提供复制与访问菜单，有多个时显示最近一个和其余数量，进入列表后可逐个复制或访问。
- [ProfileMedia](Runner/ProfileMedia.swift) 只异步读取本机已保存的图片，历史图片须匹配媒体记录。存储到「文件」时，只接收媒体目录里的本地图片，按内容确定扩展名，将原始字节以通用文件名交给系统，导出或取消后删除临时副本。打开网页和分享图片均由用户发起。可复制的 JSON 由公开资料模型生成，不包含登录信息、原始响应或本机文件路径。
- 通过 [ProfileTests](RunnerTests/RunnerTests.swift) 检查合成资料、趋势、账号隔离、复合表情与历史页面。通过 [资料查询测试](../test/native_profile_cases.dart) 检查数据库与历史重建。

## 设置与文件

- [语言与主题色](Runner/AppAppearance.swift) 共用原版存储的语言和色系。[NativeTabs](Runner/NativeTabs.swift) 在根视图统一设置语言、明暗与强调色。优先把翻译键直接交给 SwiftUI。需要给系统 API 或错误消息传字符串时，使用当前语言的 `localized`。用户资料、认证和破坏性操作保留各自的语义色。
- [网络设置](Runner/NetworkPreferences.swift) 只管理输入草稿和系统确认框。[Dart 网络接口](../lib/native/native_network.dart) 校验配置、保存密钥，沿用原有请求服务。密钥不会回传界面。换地址后必须重新填写远程密钥，文档刷新不会改动手填的 Query ID。
- 媒体保存范围沿用 Dart 的四个选项。熟人圈子的去重、上限和顺序共用 [用户名规则](../lib/utils/trusted_circle_handles.dart)。[开源许可](Runner/AboutPreferences.swift) 按需读取 Flutter 登记的许可，按包索引，不在启动时解析正文。
- [日志页](Runner/LogViewer.swift) 在前台按游标读取最近 2,000 行。界面、复制和完整文件导出共用 [日志过滤](../lib/native/native_logs.dart)。只在用户确认后清空内存和文件。
- [同步进度](Runner/SyncView.swift) 复用日志页，按同步目标读取当前任务最近 500 条记录，最新在前。全局日志与任务日志共用增量读取和脱敏。只有设置里的日志页可以导出完整文件或清空记录。
- [备份与恢复](Runner/BackupPreferences.swift) 支持设置、数据库、媒体和完整归档。导入前确认替换范围。[Dart 文件接口](../lib/native/native_backups.dart) 只接收 [SettingsImport](Runner/SettingsFiles.swift) 暂存的普通文件。数据库和媒体在替换失败时回滚。账号和设置在数据库提交后刷新。数据库恢复还会清除受影响账号的分页位置和最近搜索。账号重新加载失败时清空旧会话，重试只重新读库，避免重复导入。
- 登录写入由 [账号仓库](../lib/repositories/account_repository.dart) 统一处理。资料事务提交前回读钥匙串，异常时回滚资料与历史并尝试还原凭据。已经发出的钥匙串写入不能取消，超时时须等待操作完成后再补偿。故障用例见 [账号持久化测试](../test/account_persistence_test.dart)。
- 回归请用 [模拟网络](../test/native_network_cases.dart)、[原生备份测试](../test/native_backup_cases.dart) 和 [临时归档](../test/backup_restore_test.dart)。不要在实际账号上做覆盖恢复测试。

## 代码边界

iOS 26 起由 [AppDelegate](Runner/AppDelegate.swift) 持有一个 FlutterEngine。它从 [nativeMain](../lib/main.dart) 启动 Dart 服务，UIHostingController 显示 SwiftUI。低于 iOS 26 的设备仍启动 Flutter 界面。Android 与桌面沿用原来的入口。

- 页面只通过 [AppStore](Runner/AppStore.swift) 读快照、收进度和发送命令。界面文案在 [Localizable.xcstrings](Runner/Localizable.xcstrings)，默认跟随系统，也可选择英文、简体中文或繁体中文。Swift 不直接读写数据库或钥匙串。
- [NativeCoreAdapter](../lib/native/native_core.dart) 在一个 Riverpod 容器里调用既有仓库和同步服务。账号归属、同步模式、历史保护与查询在 Dart 判断。增加命令时同时补充 [无界面回归测试](../test/native_core_test.dart)。
- [协议](../pigeons/native_core.dart) 是生成两端接口的唯一来源。登录 Cookie 只在用户确认登录、替换或主动验证身份查看时通过专用接口传递。禁止把它放进快照、错误详情或诊断输出。
- [网页登录](Runner/WebLoginView.swift) 为每个窗口创建独立的临时 WebKit 存储。网页跳转结果与登录状态分开判断。只在用户点“完成”时检查本次窗口的 X 会话。必需字段名由 Dart 的 `requiredLoginCookies` 提供，快照只携带字段名。真实账号校验仍在 Dart。使用 `LoginBrowserTests` 和合成数据复测重定向中断、离线、延迟写入及窗口隔离。
- 原生界面覆盖首页分类、用户资料、个人历史快照和统计趋势、同步历史与批次对比、搜索筛选与最近记录、账号管理、手动和定时同步、外观与媒体保存、网络配置、日志和备份恢复。保留 Dart 运行时仍有内存、启动和打包成本。

### 无 Mac 时的维护

在仓库根目录执行以下命令。生成后一起提交两份接口。单独修改 SwiftUI 布局无需重新生成。

```sh
flutter pub get
dart run pigeon --input pigeons/native_core.dart
dart format lib/native/core.g.dart
git diff --exit-code -- lib/native/core.g.dart ios/Runner/Core.g.swift
flutter analyze --no-pub
flutter test --no-pub
```

原有 Linux 工作流以 Flutter 应用为校验目标。SwiftUI 的打包和启动还需单独验证。用含 iOS 26.1 或更新 SDK 的 Xcode 打开 Runner 工作区，选择已连接的真机。运行 RunnerTests 查看四个标签的空账号截图、设置详情、不同语言和合成资料截图。使用正常签名的 Release 版本再次启动，确认首次数据加载完成。登录和同步需操作者明确发起。
