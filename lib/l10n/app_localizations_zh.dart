// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get language => '语言';

  @override
  String get app_title => 'Autonitor';

  @override
  String get app_description => '一个干翻要钱软件的自由开源 Twitter 关注者分析应用喵。';

  @override
  String get settings => '设置';

  @override
  String get home => '首页';

  @override
  String get data => '数据';

  @override
  String get accounts => '账号';

  @override
  String get switchAccount => '切换账号';

  @override
  String get followers => '关注者';

  @override
  String get following => '正在关注';

  @override
  String get new_account => '添加/更新账号';

  @override
  String get view_cookie => '查看 Cookie';

  @override
  String get close => '关闭';

  @override
  String get view_on_twitter => '在 Twitter 上查看';

  @override
  String get metadata => '统计信息';

  @override
  String get user_content => '用户内容';

  @override
  String get pinned_tweet_id => '置顶推文 ID';

  @override
  String get tweets => '推文';

  @override
  String get media_count => '媒体数量';

  @override
  String get likes => '点赞数量';

  @override
  String get listed_count => '被收录列表';

  @override
  String get identity => '身份相关';

  @override
  String get back => '返回';

  @override
  String get history => '历史';

  @override
  String get suspended => '被冻结';

  @override
  String get deactivated => '注销';

  @override
  String get profile_updates => '个人资料更新';

  @override
  String get normal_unfollowed => '被取关';

  @override
  String get followed_back => '我回关';

  @override
  String get professional_category => '职业';

  @override
  String get birthdate => '生日';

  @override
  String get all_profile_changes => '全部资料更改';

  @override
  String total_changes(int count) {
    return '共 $count 次更改';
  }

  @override
  String get former_usernames => '曾用名';

  @override
  String get switch_to_this_history => '切换到此历史';

  @override
  String get switch_history_hint =>
      '切换只是把查看基准换到该次同步，不会删除任何数据，可随时切回最新（切换期间不能同步）。回滚则会删除之后的所有记录。';

  @override
  String viewing_history_banner(String runId) {
    return '正在查看 $runId 的历史快照';
  }

  @override
  String get switch_back_latest => '切回最新';

  @override
  String selected_count(int count) {
    return '已选择 $count 项';
  }

  @override
  String get select_all => '全选';

  @override
  String get delete_selected => '删除所选';

  @override
  String delete_logs_confirm(int count) {
    return '删除 $count 条同步记录？不会影响每个用户的资料历史。';
  }

  @override
  String rollback_confirm(String runId) {
    return '删除之后的所有记录，并把状态还原到 $runId？此操作不可撤销。';
  }

  @override
  String get rollback_done => '回滚完成';

  @override
  String get viewing_history_sync_blocked => '正在查看历史快照，请先切回最新再同步';

  @override
  String get compare_with_latest => '当前历史与最新对比';

  @override
  String get all_db_history => '数据库全部历史';

  @override
  String get gained_followers => '新增粉丝';

  @override
  String get lost_followers => '减少粉丝';

  @override
  String get gained_following => '新增关注';

  @override
  String get lost_following => '减少关注';

  @override
  String get profile_changed => '资料变更';

  @override
  String get no_diff_between_runs => '两次同步之间没有差异';

  @override
  String get self_unfollowed => '我取关';

  @override
  String get be_followed_back => '被回关';

  @override
  String get mutual_unfollowed => '互关双取';

  @override
  String get oneway_unfollowed => '互关单取';

  @override
  String get new_followers_following => '新增关注';

  @override
  String get empty_list_message => '列表是空的呜呜';

  @override
  String get switch_account => '切换账号';

  @override
  String get run => '同步喵';

  @override
  String get choose_login_method => '选择登录方式';

  @override
  String get browser_login => '浏览器登录';

  @override
  String get manual_cookie => '输入Cookie';

  @override
  String joined(String date) {
    return '$date 加入';
  }

  @override
  String get im_logged_in => '咱登录了';

  @override
  String get cancel => '取消';

  @override
  String get ok => '确定';

  @override
  String get account_added_successfully => '账号添加成功耶！';

  @override
  String get saving_account => '正在保存账号...';

  @override
  String get cookie => 'Cookie';

  @override
  String get no_cookie_found => '未能找到 cookie';

  @override
  String get no_auth_token_found => '未能找到 auth_token';

  @override
  String login_cookies_incomplete(String names) {
    return '登录尚未完成，缺少：$names';
  }

  @override
  String get found_auth_token_last_check => '在上次检查中找到了 Auth Token';

  @override
  String get general => '通用';

  @override
  String get login_first => '需要登录';

  @override
  String get no_accounts_added => '未添加账号';

  @override
  String get login_first_description => '至少添加一个账号以继续哦';

  @override
  String get log_in => '登录';

  @override
  String get delete => '删除';

  @override
  String confirm_delete_account(Object accountId) {
    return '泥确定要删除账号 $accountId 嘛？操作无法撤销的呢...删除账号将永久移除所有关联数据（历史记录、关注者/关注列表等）。如果泥只想更新 Cookie，直接直接重新添加账号就好啦。';
  }

  @override
  String get copy => '复制';

  @override
  String get copied_to_clipboard => '已复制到剪贴板了哦！';

  @override
  String get export_log => '导出日志';

  @override
  String get log_exported => '日志已导出';

  @override
  String log_export_failed(String error) {
    return '导出失败: $error';
  }

  @override
  String get log_export_empty => '没有可导出的日志';

  @override
  String get no_json_data_available => '无 JSON 数据';

  @override
  String get temporarily_restricted => '暂时受限';

  @override
  String get recovered => '回归';

  @override
  String get account_load_failed => '无法加载账号。';

  @override
  String get account_delete_failed => '删除账号失败。';

  @override
  String get restore_reload_failed => '数据库已恢复，请在账号页重试加载账号。';

  @override
  String get failed_to_load_user_list => '加载用户列表失败呜呜';

  @override
  String get no_users_in_this_category => '列表是空的';

  @override
  String user_not_found(String screenName) {
    return '未在当前账号的数据中找到用户 @$screenName。';
  }

  @override
  String get open_in_autonitor => '在 Autonitor 中打开';

  @override
  String get analysis_log => '分析日志';

  @override
  String get no_active_account_error => '无法运行分析：没有活动的账号。';

  @override
  String get analysis_failed_error => '分析失败';

  @override
  String get no_analysis_data => '尚未生成分析数据';

  @override
  String get run_analysis_now => '立即运行分析';

  @override
  String last_updated_at(String date) {
    return '上次更新：$date';
  }

  @override
  String get user_history_page_title => '个人资料历史';

  @override
  String get storage_settings => '存储设置';

  @override
  String get save_avatar_history => '保存头像';

  @override
  String get save_banner_history => '保存横幅';

  @override
  String get media_save_scope => '媒体保存范围';

  @override
  String get media_save_all => '全部账号';

  @override
  String get media_save_following_only => '仅我关注的账号';

  @override
  String get media_save_mutual_only => '仅互关账号';

  @override
  String get avatar_quality => '质量';

  @override
  String get quality_low => '低';

  @override
  String get quality_high => '高';

  @override
  String get history_strategy => '历史头像/横幅存储策略';

  @override
  String get strategy_save_all => '从不删除';

  @override
  String get strategy_save_latest => '仅保留最新';

  @override
  String get strategy_save_last_n => '删除早于最近';

  @override
  String get strategy_save_last_n_suffix => '次更改的头像/横幅';

  @override
  String get theme_mode => '主题模式';

  @override
  String get theme => '主题';

  @override
  String get follow_system => '跟随系统';

  @override
  String get theme_mode_light => '浅色';

  @override
  String get theme_mode_dark => '深色';

  @override
  String get color_red => '红色';

  @override
  String get color_pink => '粉色';

  @override
  String get color_purple => '紫色';

  @override
  String get color_deepPurple => '深紫色';

  @override
  String get color_indigo => '靛青色';

  @override
  String get color_blue => '蓝色';

  @override
  String get color_lightBlue => '浅蓝色';

  @override
  String get color_cyan => '青色';

  @override
  String get color_teal => '蓝绿色';

  @override
  String get color_green => '绿色';

  @override
  String get color_lightGreen => '浅绿色';

  @override
  String get color_lime => '酸橙色';

  @override
  String get color_yellow => '黄色';

  @override
  String get color_amber => '琥珀色';

  @override
  String get color_orange => '橙色';

  @override
  String get color_deepOrange => '深橙色';

  @override
  String get color_brown => '棕色';

  @override
  String get color_grey => '灰色';

  @override
  String get color_blueGrey => '蓝灰色';

  @override
  String get log => '日志';

  @override
  String get view_log => '查看日志';

  @override
  String get clear => '清除';

  @override
  String get api_request_settings => 'API 请求设置';

  @override
  String get xclient_generator_title => 'XClientTransactionID 生成器';

  @override
  String get num_ids_to_generate => '要生成的 ID 数量：';

  @override
  String get please_enter_valid_number => '请输入有效的数字（1-100）';

  @override
  String get path_must_start_with_slash => '路径必须以 / 开头';

  @override
  String get fetching_resources => '正在获取资源';

  @override
  String generating_ids_local(int count) {
    return '正在本地生成 $count 个 ID...';
  }

  @override
  String get generation_canceled => '生成已取消。';

  @override
  String id_generation_failed(String error) {
    return 'ID 生成失败：$error';
  }

  @override
  String get generating => '正在生成...';

  @override
  String get generate => '生成';

  @override
  String load_settings_failed(String error) {
    return '加载设置失败：$error';
  }

  @override
  String get xclient_generator_source => '来源：';

  @override
  String get refresh => '刷新';

  @override
  String get reset => '重置';

  @override
  String get operation_name => '操作：';

  @override
  String get graphql_path_config => 'GQL QueryId 配置';

  @override
  String get follows_you => '关注了你';

  @override
  String get not_follow => '未关注';

  @override
  String automated_by(String automatedScreenName) {
    return '由 $automatedScreenName 自动发推';
  }

  @override
  String get automated => '自动发推';

  @override
  String get visit => '访问';

  @override
  String get save => '保存';

  @override
  String get save_error => '保存时出错: ';

  @override
  String get image_saved => '图片已保存';

  @override
  String get open_in_browser => '在浏览器中打开';

  @override
  String get search => '搜索';

  @override
  String get clear_search_history => '清除搜索历史';

  @override
  String get filter => '搜索设置 & 筛选';

  @override
  String get verified_user_only => '仅显示已认证用户';

  @override
  String get recent_searches => '最近搜索';

  @override
  String get no_recent_searches => '无最近搜索';

  @override
  String get enable_restid_searching => '启用 Rest Id 搜索';

  @override
  String get enable_restid_searching_subtitle => '通过精确 Rest Id 匹配进行搜索';

  @override
  String get search_fields => '搜索字段';

  @override
  String get attributes => '属性';

  @override
  String get apply => '应用';

  @override
  String get filters_all => '不限';

  @override
  String get filters_no => '否';

  @override
  String get filters_yes => '是';

  @override
  String get account_status => '账号状态';

  @override
  String get protected => '锁推';

  @override
  String get verified => '已认证';

  @override
  String get name => '昵称';

  @override
  String get screen_name => '用户名';

  @override
  String get bio => '简介';

  @override
  String get link => '链接';

  @override
  String get location => '位置';

  @override
  String get avatar => '头像';

  @override
  String get banner => '横幅';

  @override
  String get updated => '已更新';

  @override
  String get jump_to_page => '跳转到页面';

  @override
  String total(int total) {
    return '总计: $total';
  }

  @override
  String get changes_since_last_update => '自上次以来的更改';

  @override
  String get compare => '比较';

  @override
  String get no_visible_changes => '与上次记录相比没有可见更改。';

  @override
  String get no_history_found => '未找到历史记录';

  @override
  String get about => '关于';

  @override
  String get version => '版本';

  @override
  String get source_code => '源代码';

  @override
  String get view_on_github => '在 GitHub 上查看';

  @override
  String get report_an_issue => '报告问题';

  @override
  String get feedback_and_suggestions => '反馈与建议';

  @override
  String get license => '许可证';

  @override
  String get open_source_licenses => '开源许可证';

  @override
  String get others => '其它';

  @override
  String get no_data => '暂无数据';

  @override
  String get no_data_description => '该账号暂无数据，先同步一下数据喵！';

  @override
  String get account_suspended => '账号已冻结';

  @override
  String get account_suspended_description => '好坏！此账号已被 Twitter 冻结。';

  @override
  String get account_deactivated => '账号已注销';

  @override
  String get account_deactivated_description => '此账号已注销。';

  @override
  String get account_temporarily_restricted => '账号暂时受限';

  @override
  String get account_temporarily_restricted_description => '此账号目前处于暂时受限状态。';

  @override
  String get sync_notification_title => 'Autonitor 数据同步';

  @override
  String sync_notification_text(String screenName) {
    return '正在同步账号 @$screenName 的数据';
  }

  @override
  String sync_completed_notification_text(String screenName) {
    return '账号 @$screenName 的数据同步已完成';
  }

  @override
  String sync_failed_notification_text(String screenName) {
    return '账号 @$screenName 的数据同步失败';
  }

  @override
  String get pause => '暂停';

  @override
  String get resume => '继续';

  @override
  String get stop => '停止';

  @override
  String get comfirm_stop_sync_title => '确定要停止同步嘛？';

  @override
  String get comfirm_stop_sync_text => '停止同步将取消所有正在进行的数据获取操作，本次同步不会保存任何数据的。';

  @override
  String get paused => '已暂停';

  @override
  String get stopped_by_user => '已被用户停止';

  @override
  String get other_reasons => '其它原因';

  @override
  String get rollback_to_here => '回滚到此';

  @override
  String get open_in_app => '在App中打开';

  @override
  String get x_app_not_installed => '未安装 X 应用。';

  @override
  String get browser_via_screen_name => '浏览器（通过用户名）';

  @override
  String get browser_via_rest_id => '浏览器（通过 Rest ID）';

  @override
  String get api_request_mode => 'HTTP 请求实现';

  @override
  String get advanced_mode => '数据获取策略';

  @override
  String get advanced_mode_description => '选择账号数据的获取方式';

  @override
  String get remote_fastapi_service_url => '远程 FastAPI 服务地址';

  @override
  String get fastapi_api_key => 'FastAPI API Key';

  @override
  String get fastapi_api_key_optional => '可留空';

  @override
  String get invalid_fastapi_url => '请输入以 http:// 或 https:// 开头的有效 URL';

  @override
  String get enable_new_data_fetching_strategy => '启用新的数据获取策略';

  @override
  String get backup_and_restore => '备份与还原';

  @override
  String get backup => '备份';

  @override
  String get restore => '还原';

  @override
  String get backup_successful => '备份成功';

  @override
  String backup_failed(String error) {
    return '备份失败: $error';
  }

  @override
  String get restore_successful => '还原成功';

  @override
  String restore_failed(String error) {
    return '还原失败: $error';
  }

  @override
  String get backup_config => '备份配置文件 (.json)';

  @override
  String get backup_database => '备份数据库 (.db)';

  @override
  String get backup_medias => '备份媒体文件 (.zip)';

  @override
  String get backup_all => '备份所有数据 (.zip)';

  @override
  String get restore_config => '恢复配置';

  @override
  String get restore_database => '恢复数据库';

  @override
  String get restore_medias => '恢复媒体文件';

  @override
  String get restore_all => '恢复所有数据';

  @override
  String get backup_preparing => '正在准备备份…';

  @override
  String backup_processing_file(String fileName) {
    return '正在处理：$fileName';
  }

  @override
  String get backup_collecting_files => '正在收集文件…';

  @override
  String backup_progress(int completed, int total) {
    return '$completed / $total';
  }

  @override
  String get backup_cancelling => '正在取消备份…';

  @override
  String get backup_cancelled => '备份已取消';

  @override
  String get restored_account_cookie_required => '此恢复的账号需要重新填写 Cookie 才能使用。';

  @override
  String get restore_preparing => '正在准备恢复…';

  @override
  String restore_extracting_file(String fileName) {
    return '正在解压：$fileName';
  }

  @override
  String restore_progress(int completed, int total) {
    return '$completed / $total';
  }

  @override
  String get restore_validating_database => '正在校验数据库…';

  @override
  String get restore_importing_database => '正在导入数据库…';

  @override
  String get restore_replacing_media => '正在恢复媒体文件…';

  @override
  String get sync_overall_progress => '总体进度';

  @override
  String get sync_step_progress => '当前步骤';

  @override
  String get sync_show_logs => '展开诊断日志';

  @override
  String get sync_logs_empty => '暂时没有诊断日志';

  @override
  String get sync_stage_preparing => '正在准备同步';

  @override
  String get sync_stage_refreshing_profile => '正在刷新资料';

  @override
  String get sync_stage_initializing_services => '正在初始化服务';

  @override
  String get sync_stage_loading_existing_data => '正在加载已有数据';

  @override
  String get sync_stage_fetching_network => '正在获取关系数据';

  @override
  String get sync_stage_analyzing_changes => '正在分析变更';

  @override
  String get sync_stage_downloading_media => '正在下载媒体';

  @override
  String get sync_stage_saving_results => '正在保存结果';

  @override
  String get sync_stage_finalizing => '正在完成同步';

  @override
  String get sync_stage_completed => '同步完成';

  @override
  String get sync_stage_failed => '同步失败';

  @override
  String get sync_stage_stopped => '同步已停止';

  @override
  String sync_accounts_processed(int count, int page) {
    return '已获取 $count 个账号 · 第 $page 页';
  }

  @override
  String get sync_step_generating_run_id => '正在创建同步标识';

  @override
  String get sync_step_refreshing_owner_profile => '正在更新账号资料';

  @override
  String get sync_step_initializing_transaction_id => '正在准备请求认证';

  @override
  String get sync_step_loading_query_ids => '正在加载请求定义';

  @override
  String get sync_step_loading_existing_relations => '正在读取已保存关系';

  @override
  String get sync_step_fetching_followers => '正在获取关注者';

  @override
  String get sync_step_fetching_following => '正在获取正在关注';

  @override
  String get sync_step_enriching_profiles => '正在加载资料详情';

  @override
  String get sync_step_checking_removed_relations => '正在检查已移除关系';

  @override
  String get sync_step_comparing_profiles => '正在比较已保存资料';

  @override
  String get sync_step_checking_media => '正在检查已保存媒体';

  @override
  String get sync_step_downloading_media => '正在下载媒体文件';

  @override
  String get sync_step_preparing_database_changes => '正在准备数据库变更';

  @override
  String get sync_step_writing_database_changes => '正在写入数据库变更';

  @override
  String get sync_step_recording_sync_log => '正在记录同步结果';

  @override
  String sync_rate_limit_waiting(String time, String remaining) {
    return '请求受限，将于 $time 重试（剩余 $remaining）。';
  }

  @override
  String get sync_rate_limit_ready => '限流已解除，可以继续同步。';

  @override
  String get sync_rate_limit_reset_notification_text =>
      '限流已解除，打开 Autonitor 继续同步。';

  @override
  String get sync_keep_open_ios => '同步时请保持 Autonitor 在前台。离开应用后同步可能会暂停，回来后自动继续。';

  @override
  String get sync_suspended_notification_text => 'iOS 暂停了同步，打开 Autonitor 继续。';

  @override
  String sync_rate_limited_until(String time) {
    return '请求受限，$time 后继续';
  }

  @override
  String get sync_mode_title => '同步模式';

  @override
  String get sync_mode_fast => 'Fast';

  @override
  String get sync_mode_fast_description => '关注者使用 V1，正在关注使用 GraphQL。';

  @override
  String get sync_mode_expert => 'Expert';

  @override
  String get sync_mode_expert_description => '两个列表均使用 V1，然后加载完整资料。';

  @override
  String get sync_mode_fastest => 'Fastest';

  @override
  String get sync_mode_fastest_description => '两个列表均使用 V1，不额外加载资料。';

  @override
  String get sync_mode_requires_curl_cffi => '需要在 API 请求设置中选择 curl_cffi。';

  @override
  String get chart_chronological => '由早到晚';

  @override
  String get chart_time_all => '全部';

  @override
  String get chart_time_7d => '7 天';

  @override
  String get chart_time_30d => '30 天';

  @override
  String get chart_time_90d => '90 天';

  @override
  String get chart_time_1y => '1 年';

  @override
  String get chart_start => '起始';

  @override
  String get chart_latest => '最新';

  @override
  String get chart_change => '变化';

  @override
  String chart_data_points(int count) {
    return '$count 个观测点';
  }

  @override
  String get show_more => '显示更多';

  @override
  String get show_less => '收起';

  @override
  String get work_experience => '工作经历';

  @override
  String work_experience_summary(String company, String title) {
    return '在 $company 担任 $title';
  }

  @override
  String get compare_mode_full => '全量（全部快照累计）';

  @override
  String get compare_mode_last => '与上次快照对比（默认）';

  @override
  String get compare_mode_pick => '选择快照';

  @override
  String compare_mode_banner(String fromRunId, String toRunId) {
    return '对比：$fromRunId → $toRunId';
  }

  @override
  String get switch_back_full => '切回全量';

  @override
  String get pick_snapshot_title => '选择要对比的历史快照';

  @override
  String get no_other_snapshots => '暂无其他历史快照可供对比';

  @override
  String get protected_locked => '锁推';

  @override
  String get protected_unlocked => '解锁';

  @override
  String get scheduled_sync => '定时同步';

  @override
  String get schedule_enable => '启用定时同步';

  @override
  String get schedule_off => '已关闭';

  @override
  String schedule_next_run(String time) {
    return '下次同步：$time';
  }

  @override
  String schedule_last_run(String time, String result) {
    return '上次：$time（$result）';
  }

  @override
  String schedule_saved_next(String time) {
    return '已保存，下次同步时间：$time';
  }

  @override
  String get schedule_disabled_saved => '已关闭定时同步';

  @override
  String get schedule_mode_title => '同步周期';

  @override
  String get schedule_interval => '间隔';

  @override
  String get schedule_daily => '每天';

  @override
  String get schedule_weekly => '每周';

  @override
  String get schedule_monthly => '每月';

  @override
  String get schedule_custom_date => '自定义日期';

  @override
  String get schedule_hours => '小时';

  @override
  String get schedule_minutes => '分钟';

  @override
  String get schedule_min_interval_hint => '最小间隔为 15 分钟（系统限制）';

  @override
  String get schedule_day_of_month => '每月第几日';

  @override
  String get schedule_pick_date => '选择日期';

  @override
  String get schedule_pick_time => '选择时间';

  @override
  String get schedule_not_set => '未设置';

  @override
  String get schedule_custom_date_past => '请选择晚于当前时间的日期和时间';

  @override
  String get schedule_target_account => '同步账号';

  @override
  String get schedule_follow_active_account => '跟随当前账号';

  @override
  String schedule_summary_interval(int hours, int minutes) {
    return '每 $hours 小时 $minutes 分钟';
  }

  @override
  String schedule_summary_daily(String time) {
    return '每天 $time';
  }

  @override
  String get battery_opt_ignored => '已关闭电池优化（后台刷新正常）';

  @override
  String get battery_opt_warning_title => '请关闭电池优化';

  @override
  String get battery_opt_dialog_title => '建议关闭电池优化';

  @override
  String get battery_opt_dialog_body =>
      '开启定时同步后，为保证在未打开软件时也能在后台正常唤醒刷新，请将 Autonitor 设为「无限制 / 忽略电池优化」。';

  @override
  String get battery_opt_disable_action => '去关闭';

  @override
  String get battery_opt_later => '暂不设置';

  @override
  String get exact_alarm_hint => '允许精确闹钟可让定时同步更准时';

  @override
  String get exact_alarm_grant => '去开启';

  @override
  String get weekday_mon => '周一';

  @override
  String get weekday_tue => '周二';

  @override
  String get weekday_wed => '周三';

  @override
  String get weekday_thu => '周四';

  @override
  String get weekday_fri => '周五';

  @override
  String get weekday_sat => '周六';

  @override
  String get weekday_sun => '周日';

  @override
  String get ui_style => '界面风格';

  @override
  String get ui_style_miuix => 'Miuix（HyperOS 4 液态玻璃）';

  @override
  String get ui_style_material => 'Material 3';

  @override
  String get media_save_trusted_circle => '熟人圈子（种子账号 + 本机多账号并集）';

  @override
  String get trusted_circle_handles => '熟人种子账号';

  @override
  String get trusted_circle_handles_hint =>
      '保存本机所有账号关注者，以及下方种子账号关注的用户的媒体（缓存 7 天，最多 10 人）';

  @override
  String get trusted_circle_add_handle => '添加账号';

  @override
  String get trusted_circle_limit_hint => '输入不含 @ 的用户名，最多 10 个';

  @override
  String get oem_autostart_hint =>
      '提示：ColorOS / HyperOS / OriginOS 等国产 ROM 除忽略电池优化外，还需在系统设置中手动开启「自启动」与「允许后台高耗电」，才能在关闭软件后稳定唤醒刷新。';
}

/// The translations for Chinese, as used in Taiwan (`zh_TW`).
class AppLocalizationsZhTw extends AppLocalizationsZh {
  AppLocalizationsZhTw() : super('zh_TW');

  @override
  String get language => '語言';

  @override
  String get app_title => 'Autonitor';

  @override
  String get app_description => '一個優於付費替代品的自由開源 Twitter 跟隨者分析App。';

  @override
  String get settings => '設定';

  @override
  String get home => '首頁';

  @override
  String get data => '數據';

  @override
  String get accounts => '賬戶';

  @override
  String get switchAccount => '切換賬戶';

  @override
  String get followers => '跟隨者';

  @override
  String get following => '跟隨中';

  @override
  String get new_account => '添加/更新賬戶';

  @override
  String get view_cookie => '查看 Cookie';

  @override
  String get close => '關閉';

  @override
  String get view_on_twitter => '在 Twitter 上查看';

  @override
  String get metadata => '統計';

  @override
  String get user_content => '用戶內容';

  @override
  String get pinned_tweet_id => '訂選推文 ID';

  @override
  String get tweets => '推文';

  @override
  String get media_count => '媒體數量';

  @override
  String get likes => '喜歡數';

  @override
  String get listed_count => '被收錄列表';

  @override
  String get identity => '身份相關';

  @override
  String get back => '返回';

  @override
  String get history => '歷史';

  @override
  String get suspended => '遭停權';

  @override
  String get deactivated => '註銷';

  @override
  String get profile_updates => '個人資料更新';

  @override
  String get normal_unfollowed => '被取跟';

  @override
  String get followed_back => '我回跟';

  @override
  String get professional_category => '職業';

  @override
  String get birthdate => '生日';

  @override
  String get all_profile_changes => '全部資料更改';

  @override
  String total_changes(int count) {
    return '共 $count 次更改';
  }

  @override
  String get former_usernames => '曾用名';

  @override
  String get switch_to_this_history => '切換到此歷史';

  @override
  String get switch_history_hint =>
      '切換只是把檢視基準換到該次同步，不會刪除任何資料，可隨時切回最新（切換期間不能同步）。回滾則會刪除之後的所有記錄。';

  @override
  String viewing_history_banner(String runId) {
    return '正在檢視 $runId 的歷史快照';
  }

  @override
  String get switch_back_latest => '切回最新';

  @override
  String selected_count(int count) {
    return '已選擇 $count 項';
  }

  @override
  String get select_all => '全選';

  @override
  String get delete_selected => '刪除所選';

  @override
  String delete_logs_confirm(int count) {
    return '刪除 $count 條同步記錄？不會影響每個使用者的資料歷史。';
  }

  @override
  String rollback_confirm(String runId) {
    return '刪除之後的所有記錄，並把狀態還原到 $runId？此操作無法復原。';
  }

  @override
  String get rollback_done => '回滾完成';

  @override
  String get viewing_history_sync_blocked => '正在檢視歷史快照，請先切回最新再同步';

  @override
  String get compare_with_latest => '目前歷史與最新對比';

  @override
  String get all_db_history => '資料庫全部歷史';

  @override
  String get gained_followers => '新增粉絲';

  @override
  String get lost_followers => '減少粉絲';

  @override
  String get gained_following => '新增跟隨';

  @override
  String get lost_following => '減少跟隨';

  @override
  String get profile_changed => '資料變更';

  @override
  String get no_diff_between_runs => '兩次同步之間沒有差異';

  @override
  String get self_unfollowed => '我取跟';

  @override
  String get be_followed_back => '被回跟';

  @override
  String get mutual_unfollowed => '互跟雙取';

  @override
  String get oneway_unfollowed => '互跟單取';

  @override
  String get new_followers_following => '新增跟隨';

  @override
  String get empty_list_message => '空列表';

  @override
  String get switch_account => '切換賬戶';

  @override
  String get run => '同步';

  @override
  String get choose_login_method => '選擇登入方式';

  @override
  String get browser_login => '透過瀏覽器登入';

  @override
  String get manual_cookie => '鍵入Cookie';

  @override
  String joined(String date) {
    return '$date 加入';
  }

  @override
  String get im_logged_in => '我已登入';

  @override
  String get cancel => '取消';

  @override
  String get ok => '確定';

  @override
  String get account_added_successfully => '賬戶添加成功！';

  @override
  String get saving_account => '正在保存賬戶...';

  @override
  String get cookie => 'Cookie';

  @override
  String get no_cookie_found => '未能找到 cookie';

  @override
  String get no_auth_token_found => '未能找到 auth_token';

  @override
  String login_cookies_incomplete(String names) {
    return '登入尚未完成，缺少：$names';
  }

  @override
  String get found_auth_token_last_check => '在上次檢查中找到了 Auth Token';

  @override
  String get general => '通用';

  @override
  String get login_first => '需要登入';

  @override
  String get no_accounts_added => '未添加賬戶';

  @override
  String get login_first_description => '請至少添加一個帳戶以繼續';

  @override
  String get log_in => '登入';

  @override
  String get delete => '刪除';

  @override
  String confirm_delete_account(Object accountId) {
    return '您確定要刪除賬戶 $accountId 嗎？此操作無法撤銷。刪除賬戶將永久移除其所有關聯數據（歷史紀錄、跟隨者/跟隨列表等）。如果您只想更新 Cookie，請直接重新添加該賬戶。';
  }

  @override
  String get copy => '拷貝';

  @override
  String get copied_to_clipboard => '已拷貝到剪貼簿！';

  @override
  String get export_log => '匯出日誌';

  @override
  String get log_exported => '日誌已匯出';

  @override
  String log_export_failed(String error) {
    return '匯出失敗: $error';
  }

  @override
  String get log_export_empty => '沒有可匯出的日誌';

  @override
  String get no_json_data_available => '無 JSON 數據';

  @override
  String get temporarily_restricted => '暫時受限';

  @override
  String get recovered => '回歸';

  @override
  String get account_load_failed => '無法載入帳號。';

  @override
  String get account_delete_failed => '刪除帳號失敗。';

  @override
  String get restore_reload_failed => '資料庫已還原，請在帳號頁重新載入帳號。';

  @override
  String get failed_to_load_user_list => '載入用戶列表失敗';

  @override
  String get no_users_in_this_category => '空列表';

  @override
  String user_not_found(String screenName) {
    return '未在目前帳戶的資料中找到使用者 @$screenName。';
  }

  @override
  String get open_in_autonitor => '在 Autonitor 中開啟';

  @override
  String get analysis_log => '分析日誌';

  @override
  String get no_active_account_error => '無法運行分析：沒有活動的賬戶。';

  @override
  String get analysis_failed_error => '分析失敗';

  @override
  String get no_analysis_data => '尚未生成分析數據';

  @override
  String get run_analysis_now => '立即運行分析';

  @override
  String last_updated_at(String date) {
    return '上次更新：$date';
  }

  @override
  String get user_history_page_title => '個人資料歷史';

  @override
  String get storage_settings => '儲存設定';

  @override
  String get save_avatar_history => '儲存頭像';

  @override
  String get save_banner_history => '儲存橫幅';

  @override
  String get media_save_scope => '媒體儲存範圍';

  @override
  String get media_save_all => '全部帳戶';

  @override
  String get media_save_following_only => '僅我跟隨的帳戶';

  @override
  String get media_save_mutual_only => '僅互相跟隨賬戶';

  @override
  String get avatar_quality => '品質';

  @override
  String get quality_low => '低';

  @override
  String get quality_high => '高';

  @override
  String get history_strategy => '歷史頭像/橫幅儲存策略';

  @override
  String get strategy_save_all => '從不刪除';

  @override
  String get strategy_save_latest => '僅保留最新';

  @override
  String get strategy_save_last_n => '刪除早於最近';

  @override
  String get strategy_save_last_n_suffix => '次更改的頭像/橫幅';

  @override
  String get theme_mode => '主題模式';

  @override
  String get theme => '主題';

  @override
  String get follow_system => '跟隨系統';

  @override
  String get theme_mode_light => '淺色';

  @override
  String get theme_mode_dark => '深色';

  @override
  String get color_red => '紅色';

  @override
  String get color_pink => '粉色';

  @override
  String get color_purple => '紫色';

  @override
  String get color_deepPurple => '深紫色';

  @override
  String get color_indigo => '靛青色';

  @override
  String get color_blue => '藍色';

  @override
  String get color_lightBlue => '淺藍色';

  @override
  String get color_cyan => '青色';

  @override
  String get color_teal => '藍綠色';

  @override
  String get color_green => '綠色';

  @override
  String get color_lightGreen => '淺綠色';

  @override
  String get color_lime => '酸橙色';

  @override
  String get color_yellow => '黃色';

  @override
  String get color_amber => '琥珀色';

  @override
  String get color_orange => '橙色';

  @override
  String get color_deepOrange => '深橙色';

  @override
  String get color_brown => '棕色';

  @override
  String get color_grey => '灰色';

  @override
  String get color_blueGrey => '藍灰色';

  @override
  String get log => '日誌';

  @override
  String get view_log => '查看日誌';

  @override
  String get clear => '清除';

  @override
  String get api_request_settings => 'API 請求設定';

  @override
  String get xclient_generator_title => 'XClientTransactionID 產生器';

  @override
  String get num_ids_to_generate => '要產生的 ID 數量：';

  @override
  String get please_enter_valid_number => '請輸入有效的數字（1-100）';

  @override
  String get path_must_start_with_slash => '路徑必須以 / 開頭';

  @override
  String get fetching_resources => '正在取得資源';

  @override
  String generating_ids_local(int count) {
    return '正在本地產生 $count 個 ID...';
  }

  @override
  String get generation_canceled => '產生已取消。';

  @override
  String id_generation_failed(String error) {
    return 'ID 產生失敗：$error';
  }

  @override
  String get generating => '正在產生...';

  @override
  String get generate => '產生';

  @override
  String load_settings_failed(String error) {
    return '載入設定失敗：$error';
  }

  @override
  String get xclient_generator_source => '來源：';

  @override
  String get refresh => '刷新';

  @override
  String get reset => '重設';

  @override
  String get operation_name => '操作：';

  @override
  String get graphql_path_config => 'GQL QueryId 配置';

  @override
  String get follows_you => '跟隨了你';

  @override
  String get not_follow => '未跟隨';

  @override
  String automated_by(String automatedScreenName) {
    return '由 $automatedScreenName 自動發推';
  }

  @override
  String get automated => '自動發推';

  @override
  String get visit => '訪問';

  @override
  String get save => '儲存';

  @override
  String get save_error => '儲存時出錯: ';

  @override
  String get image_saved => '圖片已儲存';

  @override
  String get open_in_browser => '在瀏覽器中打開';

  @override
  String get search => '搜索';

  @override
  String get clear_search_history => '清除搜索歷史';

  @override
  String get filter => '搜索設定 & 篩選';

  @override
  String get verified_user_only => '只列出已驗證用戶';

  @override
  String get recent_searches => '最近搜索';

  @override
  String get no_recent_searches => '無最近搜索';

  @override
  String get enable_restid_searching => '啟用 Rest Id 搜索';

  @override
  String get enable_restid_searching_subtitle => '通過精確 Rest Id 匹配進行搜索';

  @override
  String get search_fields => '搜索字段';

  @override
  String get attributes => '屬性';

  @override
  String get apply => '套用';

  @override
  String get filters_all => '不限';

  @override
  String get filters_no => '否';

  @override
  String get filters_yes => '是';

  @override
  String get account_status => '帳戶狀態';

  @override
  String get protected => '鎖推';

  @override
  String get verified => '已驗證';

  @override
  String get name => '暱稱';

  @override
  String get screen_name => '使用者名稱';

  @override
  String get bio => '簡介';

  @override
  String get link => '鏈接';

  @override
  String get location => '位置';

  @override
  String get avatar => '頭像';

  @override
  String get banner => '橫幅';

  @override
  String get updated => '已更新';

  @override
  String get jump_to_page => '跳轉到頁面';

  @override
  String total(int total) {
    return '總數: $total';
  }

  @override
  String get changes_since_last_update => '自上次以來的更改';

  @override
  String get compare => '比較';

  @override
  String get no_visible_changes => '與上次記錄相比沒有可見變更。';

  @override
  String get no_history_found => '未找到歷史紀錄';

  @override
  String get about => '關於';

  @override
  String get version => '版本';

  @override
  String get source_code => '原始碼';

  @override
  String get view_on_github => '在 GitHub 上查看';

  @override
  String get report_an_issue => '回報問題';

  @override
  String get feedback_and_suggestions => '回饋與建議';

  @override
  String get license => '授權條款';

  @override
  String get open_source_licenses => '開源授權條款';

  @override
  String get others => '其它';

  @override
  String get no_data => '尚無資料';

  @override
  String get no_data_description => '此賬戶尚無資料，執行首次同步喵！';

  @override
  String get account_suspended => '帳戶遭停權';

  @override
  String get account_suspended_description => '此帳戶已遭 Twitter 停權。';

  @override
  String get account_deactivated => '帳戶已註銷';

  @override
  String get account_deactivated_description => '此帳戶已註銷。';

  @override
  String get account_temporarily_restricted => '帳戶暫時受限';

  @override
  String get account_temporarily_restricted_description => '此帳戶目前處於暫時受限狀態。';

  @override
  String get sync_notification_title => 'Autonitor 資料同步';

  @override
  String sync_notification_text(String screenName) {
    return '正在同步帳戶 @$screenName 的資料';
  }

  @override
  String sync_completed_notification_text(String screenName) {
    return '帳戶 @$screenName 的資料同步已完成';
  }

  @override
  String sync_failed_notification_text(String screenName) {
    return '帳戶 @$screenName 的資料同步失敗';
  }

  @override
  String get pause => '暫停';

  @override
  String get resume => '繼續';

  @override
  String get stop => '停止';

  @override
  String get comfirm_stop_sync_title => '確定要停止同步嘛？';

  @override
  String get comfirm_stop_sync_text => '停止同步將取消所有進行中的資料擷取作業，本次同步不會儲存任何資料。';

  @override
  String get paused => '已暫停';

  @override
  String get stopped_by_user => '已由使用者停止';

  @override
  String get other_reasons => '其它原因';

  @override
  String get rollback_to_here => '回滾到此';

  @override
  String get open_in_app => '在App中打開';

  @override
  String get x_app_not_installed => '未安裝 X 應用程式。';

  @override
  String get browser_via_screen_name => '瀏覽器（透過用戶名）';

  @override
  String get browser_via_rest_id => '瀏覽器（透過 Rest ID）';

  @override
  String get api_request_mode => 'HTTP 請求實現';

  @override
  String get advanced_mode => '資料取得策略';

  @override
  String get advanced_mode_description => '選擇帳號資料的取得方式';

  @override
  String get remote_fastapi_service_url => '遠端 FastAPI 服務地址';

  @override
  String get fastapi_api_key => 'FastAPI API Key';

  @override
  String get fastapi_api_key_optional => '可留空';

  @override
  String get invalid_fastapi_url => '請輸入以 http:// 或 https:// 開頭的有效 URL';

  @override
  String get enable_new_data_fetching_strategy => '啟用新的資料取得策略';

  @override
  String get backup_and_restore => '備份與還原';

  @override
  String get backup => '備份';

  @override
  String get restore => '還原';

  @override
  String get backup_successful => '備份成功';

  @override
  String backup_failed(String error) {
    return '備份失敗: $error';
  }

  @override
  String get restore_successful => '還原成功';

  @override
  String restore_failed(String error) {
    return '還原失敗: $error';
  }

  @override
  String get backup_config => '備份設定檔 (.json)';

  @override
  String get backup_database => '備份資料庫 (.db)';

  @override
  String get backup_medias => '備份媒體檔案 (.zip)';

  @override
  String get backup_all => '備份所有資料 (.zip)';

  @override
  String get restore_config => '還原設定';

  @override
  String get restore_database => '還原資料庫';

  @override
  String get restore_medias => '還原媒體檔案';

  @override
  String get restore_all => '還原所有資料';

  @override
  String get backup_preparing => '正在準備備份…';

  @override
  String backup_processing_file(String fileName) {
    return '正在處理：$fileName';
  }

  @override
  String get backup_collecting_files => '正在收集檔案…';

  @override
  String backup_progress(int completed, int total) {
    return '$completed / $total';
  }

  @override
  String get backup_cancelling => '正在取消備份…';

  @override
  String get backup_cancelled => '備份已取消';

  @override
  String get restored_account_cookie_required => '此還原的帳戶需要重新填寫 Cookie 才能使用。';

  @override
  String get restore_preparing => '正在準備還原…';

  @override
  String restore_extracting_file(String fileName) {
    return '正在解壓縮：$fileName';
  }

  @override
  String restore_progress(int completed, int total) {
    return '$completed / $total';
  }

  @override
  String get restore_validating_database => '正在驗證資料庫…';

  @override
  String get restore_importing_database => '正在匯入資料庫…';

  @override
  String get restore_replacing_media => '正在還原媒體檔案…';

  @override
  String get sync_overall_progress => '整體進度';

  @override
  String get sync_step_progress => '目前步驟';

  @override
  String get sync_show_logs => '展開診斷日誌';

  @override
  String get sync_logs_empty => '暫無診斷日誌';

  @override
  String get sync_stage_preparing => '正在準備同步';

  @override
  String get sync_stage_refreshing_profile => '正在重新整理資料';

  @override
  String get sync_stage_initializing_services => '正在初始化服務';

  @override
  String get sync_stage_loading_existing_data => '正在載入既有資料';

  @override
  String get sync_stage_fetching_network => '正在取得關係資料';

  @override
  String get sync_stage_analyzing_changes => '正在分析變更';

  @override
  String get sync_stage_downloading_media => '正在下載媒體';

  @override
  String get sync_stage_saving_results => '正在儲存結果';

  @override
  String get sync_stage_finalizing => '正在完成同步';

  @override
  String get sync_stage_completed => '同步完成';

  @override
  String get sync_stage_failed => '同步失敗';

  @override
  String get sync_stage_stopped => '同步已停止';

  @override
  String sync_accounts_processed(int count, int page) {
    return '已取得 $count 個帳戶 · 第 $page 頁';
  }

  @override
  String get sync_step_generating_run_id => '正在建立同步識別碼';

  @override
  String get sync_step_refreshing_owner_profile => '正在更新帳戶資料';

  @override
  String get sync_step_initializing_transaction_id => '正在準備請求驗證';

  @override
  String get sync_step_loading_query_ids => '正在載入請求定義';

  @override
  String get sync_step_loading_existing_relations => '正在讀取已儲存關係';

  @override
  String get sync_step_fetching_followers => '正在取得跟隨者';

  @override
  String get sync_step_fetching_following => '正在取得正在跟隨';

  @override
  String get sync_step_enriching_profiles => '正在載入資料詳情';

  @override
  String get sync_step_checking_removed_relations => '正在檢查已移除關係';

  @override
  String get sync_step_comparing_profiles => '正在比較已儲存資料';

  @override
  String get sync_step_checking_media => '正在檢查已儲存媒體';

  @override
  String get sync_step_downloading_media => '正在下載媒體檔案';

  @override
  String get sync_step_preparing_database_changes => '正在準備資料庫變更';

  @override
  String get sync_step_writing_database_changes => '正在寫入資料庫變更';

  @override
  String get sync_step_recording_sync_log => '正在記錄同步結果';

  @override
  String sync_rate_limit_waiting(String time, String remaining) {
    return '請求受限，將於 $time 重試（剩餘 $remaining）。';
  }

  @override
  String get sync_rate_limit_ready => '限流已解除，可以繼續同步。';

  @override
  String get sync_rate_limit_reset_notification_text =>
      '限流已解除，開啟 Autonitor 繼續同步。';

  @override
  String get sync_keep_open_ios =>
      '同步時請讓 Autonitor 保持在前景。離開應用程式後同步可能會暫停，返回後自動繼續。';

  @override
  String get sync_suspended_notification_text => 'iOS 暫停了同步，開啟 Autonitor 繼續。';

  @override
  String sync_rate_limited_until(String time) {
    return '請求受限，$time 後繼續';
  }

  @override
  String get sync_mode_title => '同步模式';

  @override
  String get sync_mode_fast => 'Fast';

  @override
  String get sync_mode_fast_description => '跟隨者使用 V1，正在跟隨使用 GraphQL。';

  @override
  String get sync_mode_expert => 'Expert';

  @override
  String get sync_mode_expert_description => '兩個列表均使用 V1，然後載入完整資料。';

  @override
  String get sync_mode_fastest => 'Fastest';

  @override
  String get sync_mode_fastest_description => '兩個列表均使用 V1，不額外載入資料。';

  @override
  String get sync_mode_requires_curl_cffi => '需要在 API 請求設定中選擇 curl_cffi。';

  @override
  String get chart_chronological => '由早到晚';

  @override
  String get chart_time_all => '全部';

  @override
  String get chart_time_7d => '7 天';

  @override
  String get chart_time_30d => '30 天';

  @override
  String get chart_time_90d => '90 天';

  @override
  String get chart_time_1y => '1 年';

  @override
  String get chart_start => '起始';

  @override
  String get chart_latest => '最新';

  @override
  String get chart_change => '變化';

  @override
  String chart_data_points(int count) {
    return '$count 個觀測點';
  }

  @override
  String get show_more => '顯示更多';

  @override
  String get show_less => '收起';

  @override
  String get work_experience => '工作經歷';

  @override
  String work_experience_summary(String company, String title) {
    return '在 $company 擔任 $title';
  }

  @override
  String get compare_mode_full => '全量（全部快照累計）';

  @override
  String get compare_mode_last => '與上次快照對比（預設）';

  @override
  String get compare_mode_pick => '選擇快照';

  @override
  String compare_mode_banner(String fromRunId, String toRunId) {
    return '對比：$fromRunId → $toRunId';
  }

  @override
  String get switch_back_full => '切回全量';

  @override
  String get pick_snapshot_title => '選擇要對比的歷史快照';

  @override
  String get no_other_snapshots => '暫無其他歷史快照可供對比';

  @override
  String get protected_locked => '鎖推';

  @override
  String get protected_unlocked => '解鎖';

  @override
  String get scheduled_sync => '定時同步';

  @override
  String get schedule_enable => '啟用定時同步';

  @override
  String get schedule_off => '已關閉';

  @override
  String schedule_next_run(String time) {
    return '下次同步：$time';
  }

  @override
  String schedule_last_run(String time, String result) {
    return '上次：$time（$result）';
  }

  @override
  String schedule_saved_next(String time) {
    return '已儲存，下次同步時間：$time';
  }

  @override
  String get schedule_disabled_saved => '已關閉定時同步';

  @override
  String get schedule_mode_title => '同步週期';

  @override
  String get schedule_interval => '間隔';

  @override
  String get schedule_daily => '每天';

  @override
  String get schedule_weekly => '每週';

  @override
  String get schedule_monthly => '每月';

  @override
  String get schedule_custom_date => '自訂日期';

  @override
  String get schedule_hours => '小時';

  @override
  String get schedule_minutes => '分鐘';

  @override
  String get schedule_min_interval_hint => '最小間隔為 15 分鐘（系統限制）';

  @override
  String get schedule_day_of_month => '每月第幾日';

  @override
  String get schedule_pick_date => '選擇日期';

  @override
  String get schedule_pick_time => '選擇時間';

  @override
  String get schedule_not_set => '未設定';

  @override
  String get schedule_custom_date_past => '請選擇晚於目前時間的日期與時間';

  @override
  String get schedule_target_account => '同步帳號';

  @override
  String get schedule_follow_active_account => '跟隨目前帳號';

  @override
  String schedule_summary_interval(int hours, int minutes) {
    return '每 $hours 小時 $minutes 分鐘';
  }

  @override
  String schedule_summary_daily(String time) {
    return '每天 $time';
  }

  @override
  String get battery_opt_ignored => '已關閉電池最佳化（背景重新整理正常）';

  @override
  String get battery_opt_warning_title => '請關閉電池最佳化';

  @override
  String get battery_opt_dialog_title => '建議關閉電池最佳化';

  @override
  String get battery_opt_dialog_body =>
      '開啟定時同步後，為保證在未開啟軟體時也能在背景正常喚醒重新整理，請將 Autonitor 設為「無限制 / 忽略電池最佳化」。';

  @override
  String get battery_opt_disable_action => '去關閉';

  @override
  String get battery_opt_later => '暫不設定';

  @override
  String get exact_alarm_hint => '允許精確鬧鐘可讓定時同步更準時';

  @override
  String get exact_alarm_grant => '去開啟';

  @override
  String get weekday_mon => '週一';

  @override
  String get weekday_tue => '週二';

  @override
  String get weekday_wed => '週三';

  @override
  String get weekday_thu => '週四';

  @override
  String get weekday_fri => '週五';

  @override
  String get weekday_sat => '週六';

  @override
  String get weekday_sun => '週日';

  @override
  String get ui_style => '介面風格';

  @override
  String get ui_style_miuix => 'Miuix（HyperOS 4 液態玻璃）';

  @override
  String get ui_style_material => 'Material 3';

  @override
  String get media_save_trusted_circle => '熟人圈子（種子帳號 + 本機多帳號聯集）';

  @override
  String get trusted_circle_handles => '熟人種子帳號';

  @override
  String get trusted_circle_handles_hint =>
      '儲存本機所有帳號關注者，以及下方種子帳號關注的使用者的媒體（快取 7 天，最多 10 人）';

  @override
  String get trusted_circle_add_handle => '新增帳號';

  @override
  String get trusted_circle_limit_hint => '輸入不含 @ 的使用者名稱，最多 10 個';

  @override
  String get oem_autostart_hint =>
      '提示：ColorOS / HyperOS / OriginOS 等國產 ROM 除忽略電池最佳化外，還需在系統設定中手動開啟「自啟動」與「允許背景高耗電」，才能在關閉軟體後穩定喚醒重新整理。';
}
