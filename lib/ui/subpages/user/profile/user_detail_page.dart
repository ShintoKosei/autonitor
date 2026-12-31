import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:autonitor/l10n/app_localizations.dart';
import 'package:autonitor/models/twitter_user.dart';
import 'package:autonitor/providers/media_provider.dart';
import 'package:autonitor/repositories/history_repository.dart';
import 'package:autonitor/services/log_service.dart';
import 'package:autonitor/ui/components/dual_ui.dart';
import 'package:autonitor/ui/components/full_screen_image_viewer.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:autonitor/ui/components/profile_change_card.dart';
import 'package:autonitor/ui/subpages/user/user_history_page.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:autonitor/providers/history_provider.dart';
import 'package:autonitor/providers/search_provider.dart';
import 'package:autonitor/theme/app_theme.dart';
part 'user_detail_page_utils.dart';
part 'user_detail_page_logic.dart';
part 'user_detail_page_header_widgets.dart';
part 'user_detail_page_info_widgets.dart';
part 'user_detail_page_stat_widgets.dart';
part 'user_detail_page_misc_widgets.dart';

class UserDetailPage extends ConsumerStatefulWidget {
  final TwitterUser user;
  final String ownerId;
  final bool isFromHistory;
  final String? snapshotJson;
  final String? snapshotId;
  final DateTime? snapshotTimestamp;
  final String? heroTag;

  const UserDetailPage({
    super.key,
    required this.user,
    required this.ownerId,
    this.isFromHistory = false,
    this.snapshotJson,
    this.snapshotId,
    this.snapshotTimestamp,
    this.heroTag,
  });

  @override
  ConsumerState<UserDetailPage> createState() => _UserDetailPageState();
}

class _UserDetailPageState extends ConsumerState<UserDetailPage>
    with TickerProviderStateMixin {
  final List<Widget Function(BuildContext)> _builders = [];

  // 0: Banner+Avatar (Hero) - Static
  // 1: Spacing - Static
  // 2: UserInfo - Animated Start
  int _visibleCount = 2;
  final List<AnimationController?> _fadeControllers = [];
  bool _isCheckingHistory = false;
  bool _workExpExpanded = false;

  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    _prepareBuilders();
    _ensureControllersList();
    _startRenderLoop();
  }

  @override
  void dispose() {
    for (final c in _fadeControllers) {
      try {
        c?.dispose();
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.paddingOf(context).top;
    return Scaffold(
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.zero,
            children: List.generate(_visibleCount.clamp(0, _builders.length), (
              index,
            ) {
              Widget child = _builders[index](context);

              // 大屏适配适配：内容居中，最大宽度限制为 800
              Widget content = Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: SizedBox(width: double.infinity, child: child),
                ),
              );

              if (index < 2) {
                return content;
              }

              final controller = _fadeControllers.length > index
                  ? _fadeControllers[index]
                  : null;

              if (controller != null) {
                return FadeTransition(
                  opacity: controller.drive(CurveTween(curve: Curves.easeOut)),
                  child: SlideTransition(
                    position: controller.drive(
                      Tween<Offset>(
                        begin: const Offset(0, 0.03),
                        end: Offset.zero,
                      ).chain(CurveTween(curve: Curves.easeOut)),
                    ),
                    child: content,
                  ),
                );
              } else {
                return content;
              }
            }),
          ),
          Positioned(
            top: topPadding + 8,
            left: 12,
            child: AppUiStyleScope.isMiuix(context)
                ? MiuixGlassIconButton(
                    onPressed: () => Navigator.maybePop(context),
                    size: 38,
                    child: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                  )
                : Material(
                    color: Colors.black.withValues(alpha: 0.45),
                    shape: const CircleBorder(),
                    child: IconButton(
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      onPressed: () => Navigator.maybePop(context),
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      padding: EdgeInsets.zero,
                      iconSize: 20,
                    ),
                  ),
          ),
          Positioned(
            top: topPadding + 8,
            right: 12,
            child: Material(
              color: Colors.black.withValues(alpha: 0.45),
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: PopupMenuButton<String>(
                offset: const Offset(0, 40),
                child: const SizedBox(
                  width: 36,
                  height: 36,
                  child: Center(
                    child: Icon(Icons.more_horiz, color: Colors.white, size: 20),
                  ),
                ),
                onSelected: (value) {
                  if (value == 'compare') {
                    _showLatestDiff(context);
                  }
                  if (value == 'json') {
                    final l10n = AppLocalizations.of(context)!;
                    _showJsonDialog(context, l10n);
                  }
                },
                itemBuilder: (context) {
                  final l10n = AppLocalizations.of(context)!;
                  return [
                    if (!widget.isFromHistory)
                      PopupMenuItem(
                        value: 'compare',
                        child: Row(
                          children: [
                            Icon(
                              Icons.history_edu_outlined,
                              size: 20,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                            const SizedBox(width: 8),
                            Text(l10n.compare),
                          ],
                        ),
                      ),
                    PopupMenuItem(
                      value: 'json',
                      child: Row(
                        children: [
                          Icon(
                            Icons.code_outlined,
                            size: 20,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          const SizedBox(width: 8),
                          const Text('JSON'),
                        ],
                      ),
                    ),
                  ];
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
