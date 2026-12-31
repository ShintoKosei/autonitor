import 'package:autonitor/models/app_settings.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

/// Root inherited scope holding the active UI engine (`miuix` vs `material`).
class AppUiStyleScope extends InheritedWidget {
  final UiStyle uiStyle;

  const AppUiStyleScope({
    super.key,
    required this.uiStyle,
    required super.child,
  });

  static UiStyle of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppUiStyleScope>();
    return scope?.uiStyle ?? UiStyle.miuix;
  }

  static bool isMiuix(BuildContext context) => of(context) == UiStyle.miuix;

  @override
  bool updateShouldNotify(AppUiStyleScope oldWidget) =>
      oldWidget.uiStyle != uiStyle;
}

/// Dual-engine Scaffold:
/// - **Miuix OS4**: `MiuixScaffold` + `MiuixLayerBackdropCapture` + floating
///   liquid-glass `MiuixGlassTopAppBar` (with `MiuixGlassIconButton` back/actions).
/// - **Material 3**: standard `Scaffold` + `AppBar`.
class DualScaffold extends StatefulWidget {
  final String? title;
  final Widget? titleWidget;
  final List<Widget> actions;
  final Widget body;
  final Widget? floatingActionButton;
  final Widget? bottomBar;
  final bool showBackButton;
  final bool showAppBar;
  final bool progressiveBlur;
  final VoidCallback? onBack;

  const DualScaffold({
    super.key,
    this.title,
    this.titleWidget,
    this.actions = const [],
    required this.body,
    this.floatingActionButton,
    this.bottomBar,
    this.showBackButton = true,
    this.showAppBar = true,
    this.progressiveBlur = true,
    this.onBack,
  });

  @override
  State<DualScaffold> createState() => _DualScaffoldState();
}

class _DualScaffoldState extends State<DualScaffold> {
  final MiuixLayerBackdrop _backdrop = MiuixLayerBackdrop();

  @override
  Widget build(BuildContext context) {
    final isMiuix = AppUiStyleScope.isMiuix(context);
    if (!isMiuix) {
      return Scaffold(
        appBar: widget.showAppBar
            ? AppBar(
                title: widget.titleWidget ?? Text(widget.title ?? ''),
                actions: widget.actions.isEmpty ? null : widget.actions,
              )
            : null,
        body: widget.body,
        floatingActionButton: widget.floatingActionButton,
        bottomNavigationBar: widget.bottomBar,
      );
    }

    final colors = MiuixTheme.of(context).colors;
    final canPop = widget.showBackButton && Navigator.canPop(context);
    final topPadding = MediaQuery.paddingOf(context).top;
    final appBarReserve = widget.showAppBar ? (topPadding + 56.0) : 0.0;

    return MiuixScaffold(
      containerColor: colors.background,
      topBar: widget.showAppBar
          ? MiuixGlassTopAppBar(
              title: widget.title ?? '',
              backdrop: _backdrop,
              progressiveBlur: widget.progressiveBlur,
              navigationIcon: canPop
                  ? MiuixGlassIconButton(
                      onPressed:
                          widget.onBack ?? () => Navigator.maybePop(context),
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 20,
                        color: colors.onSurface,
                      ),
                    )
                  : null,
              actions: widget.actions,
            )
          : null,
      bottomBar: widget.bottomBar,
      floatingActionButton: widget.floatingActionButton,
      content: (padding) => MiuixLayerBackdropCapture(
        backdrop: _backdrop,
        child: ColoredBox(
          color: colors.background,
          child: Padding(
            padding: EdgeInsets.only(top: appBarReserve),
            child: widget.body,
          ),
        ),
      ),
    );
  }
}

/// Compact glass icon button in Miuix OS4 mode, standard IconButton in M3 mode.
class DualIconButton extends StatelessWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  const DualIconButton({
    super.key,
    required this.icon,
    this.tooltip,
    this.onPressed,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    if (AppUiStyleScope.isMiuix(context)) {
      final colors = MiuixTheme.of(context).colors;
      return MiuixGlassIconButton(
        onPressed: onPressed ?? () {},
        tooltip: tooltip,
        child: Icon(icon, size: 22, color: color ?? colors.onSurface),
      );
    }
    return IconButton(
      icon: Icon(icon, color: color),
      tooltip: tooltip,
      onPressed: onPressed,
    );
  }
}

/// Compact 56dp circular FAB (no bulky text) across both engines.
class DualSyncFab extends StatelessWidget {
  final VoidCallback onPressed;
  final String tooltip;
  final IconData icon;

  const DualSyncFab({
    super.key,
    required this.onPressed,
    required this.tooltip,
    this.icon = Icons.sync_rounded,
  });

  @override
  Widget build(BuildContext context) {
    if (AppUiStyleScope.isMiuix(context)) {
      final colors = MiuixTheme.of(context).colors;
      return Tooltip(
        message: tooltip,
        child: MiuixFloatingActionButton(
          onPressed: onPressed,
          minWidth: 56,
          minHeight: 56,
          child: Icon(icon, color: colors.onPrimary, size: 26),
        ),
      );
    }
    return FloatingActionButton(
      onPressed: onPressed,
      tooltip: tooltip,
      shape: const CircleBorder(),
      child: Icon(icon),
    );
  }
}

/// Section header: `MiuixSmallTitle` (`28dp` horizontal) vs M3 section label.
class DualSectionTitle extends StatelessWidget {
  final String text;

  const DualSectionTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    if (AppUiStyleScope.isMiuix(context)) {
      return MiuixSmallTitle(text);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// Grouped content card following Miuix `12dp` outer horizontal/bottom gutter.
class DualCard extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry insideMargin;
  final Color? color;

  const DualCard({
    super.key,
    required this.child,
    this.onTap,
    this.margin,
    this.insideMargin = EdgeInsets.zero,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    if (AppUiStyleScope.isMiuix(context)) {
      final colors = MiuixTheme.of(context).colors;
      return Padding(
        padding: margin ?? const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: MiuixCard(
          insideMargin: insideMargin,
          onPressed: onTap,
          colors: color != null
              ? MiuixCardColors(color: color!, contentColor: colors.onSurface)
              : null,
          child: child,
        ),
      );
    }
    return Padding(
      padding: margin ?? const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Card(
        margin: EdgeInsets.zero,
        color: color,
        clipBehavior: Clip.antiAlias,
        child: onTap != null
            ? InkWell(onTap: onTap, child: child)
            : Padding(padding: insideMargin, child: child),
      ),
    );
  }
}

/// Switch preference row (`MiuixSwitchPreference` vs `SwitchListTile`).
class DualSwitchTile extends StatelessWidget {
  final String title;
  final String? summary;
  final Widget? leading;
  final bool value;
  final ValueChanged<bool> onChanged;

  const DualSwitchTile({
    super.key,
    required this.title,
    this.summary,
    this.leading,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (AppUiStyleScope.isMiuix(context)) {
      return MiuixSwitchPreference(
        title: title,
        summary: summary,
        startAction: leading,
        value: value,
        onChanged: onChanged,
      );
    }
    return SwitchListTile(
      secondary: leading,
      title: Text(title),
      subtitle: summary != null ? Text(summary!) : null,
      value: value,
      onChanged: onChanged,
    );
  }
}

/// Arrow/navigation preference row (`MiuixArrowPreference` vs `ListTile`).
class DualArrowTile extends StatelessWidget {
  final String title;
  final String? summary;
  final Widget? leading;
  final List<Widget>? endActions;
  final VoidCallback? onTap;

  const DualArrowTile({
    super.key,
    required this.title,
    this.summary,
    this.leading,
    this.endActions,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (AppUiStyleScope.isMiuix(context)) {
      return MiuixArrowPreference(
        title: title,
        summary: summary,
        startAction: leading,
        endActions: endActions,
        onClick: onTap,
      );
    }
    return ListTile(
      leading: leading,
      title: Text(title),
      subtitle: summary != null ? Text(summary!) : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...?endActions,
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// Dropdown preference row (`MiuixOverlayDropdownPreference` vs M3 dialog/menu).
class DualDropdownTile<T> extends StatelessWidget {
  final String title;
  final String? summary;
  final IconData icon;
  final T currentValue;
  final Map<T, String> options;
  final ValueChanged<T?> onChanged;

  const DualDropdownTile({
    super.key,
    required this.title,
    this.summary,
    required this.icon,
    required this.currentValue,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final entries = options.entries.toList();
    final selectedIndex = entries
        .indexWhere((e) => e.key == currentValue)
        .clamp(0, entries.isEmpty ? 0 : entries.length - 1);

    if (AppUiStyleScope.isMiuix(context)) {
      final colors = MiuixTheme.of(context).colors;
      return MiuixOverlayDropdownPreference(
        title: title,
        summary: summary,
        startAction: Icon(icon, color: colors.onSurfaceVariantActions, size: 22),
        items: entries.map((e) => e.value).toList(),
        selectedIndex: selectedIndex,
        onSelectedIndexChange: (idx) {
          if (idx >= 0 && idx < entries.length) {
            onChanged(entries[idx].key);
          }
        },
      );
    }

    return ListTile(
      leading: Icon(icon, color: Theme.of(context).colorScheme.onSurfaceVariant),
      title: Text(title),
      subtitle: Text(summary ?? options[currentValue] ?? ''),
      trailing: const Icon(Icons.arrow_drop_down),
      onTap: () async {
        final picked = await showDialog<T>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: Text(title),
            children: [
              for (final e in entries)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, e.key),
                  child: Row(
                    children: [
                      Expanded(child: Text(e.value)),
                      if (e.key == currentValue)
                        Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: Theme.of(ctx).colorScheme.primary,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
        if (picked != null) onChanged(picked);
      },
    );
  }
}
