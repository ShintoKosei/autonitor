import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';
import 'components/dual_ui.dart';
import 'home/home_page.dart';
import 'search_page.dart';
import 'accounts/accounts_page.dart';
import 'settings/settings_page.dart';
import '../l10n/app_localizations.dart';

class MainScaffold extends StatefulWidget {
  const MainScaffold({super.key});

  @override
  State<MainScaffold> createState() => _MainScaffoldState();
}

class _MainScaffoldState extends State<MainScaffold> {
  int _selectedIndex = 0;
  final GlobalKey<SearchPageState> _searchPageKey = GlobalKey();
  late final PageController _pageController;
  final MiuixLayerBackdrop _navBackdrop = MiuixLayerBackdrop();

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _selectedIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _onItemTapped(int index) {
    if (_selectedIndex == index) {
      if (index == 1) {
        _searchPageKey.currentState?.requestSearchFocus();
      }
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();

    setState(() {
      _selectedIndex = index;
    });

    _pageController.jumpToPage(index);
  }

  void _onPageChanged(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final bool useSideNav = MediaQuery.of(context).size.width >= 640;
    final bool isMiuix = AppUiStyleScope.isMiuix(context);

    final List<Widget> pages = <Widget>[
      HomePage(onNavigateToAccounts: () => _onItemTapped(2)),
      SearchPage(key: _searchPageKey),
      AccountsPage(useSideNav: useSideNav),
      const SettingsPage(),
    ];

    final pageView = PageView(
      controller: _pageController,
      onPageChanged: _onPageChanged,
      physics: const NeverScrollableScrollPhysics(),
      children: pages,
    );

    if (isMiuix) {
      final colors = MiuixTheme.of(context).colors;
      final bottomInset = MediaQuery.paddingOf(context).bottom;
      return MiuixScaffold(
        containerColor: colors.background,
        bottomBar: useSideNav
            ? null
            : Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 10),
                child: MiuixGlassNavigationBar(
                  backdrop: _navBackdrop,
                  selectedIndex: _selectedIndex,
                  onSelect: _onItemTapped,
                  items: [
                    MiuixGlassNavigationItem(
                      icon: Icon(
                        _selectedIndex == 0
                            ? Icons.home_rounded
                            : Icons.home_outlined,
                      ),
                      label: l10n.home,
                    ),
                    MiuixGlassNavigationItem(
                      icon: const Icon(Icons.search_rounded),
                      label: l10n.search,
                    ),
                    MiuixGlassNavigationItem(
                      icon: Icon(
                        _selectedIndex == 2
                            ? Icons.people_alt_rounded
                            : Icons.people_alt_outlined,
                      ),
                      label: l10n.accounts,
                    ),
                    MiuixGlassNavigationItem(
                      icon: Icon(
                        _selectedIndex == 3
                            ? Icons.settings_rounded
                            : Icons.settings_outlined,
                      ),
                      label: l10n.settings,
                    ),
                  ],
                ),
              ),
        content: (_) => Row(
          children: [
            if (useSideNav)
              MiuixNavigationRail(
                children: [
                  MiuixNavigationRailItem(
                    selected: _selectedIndex == 0,
                    onPressed: () => _onItemTapped(0),
                    icon: const Icon(Icons.home_rounded),
                    label: l10n.home,
                  ),
                  MiuixNavigationRailItem(
                    selected: _selectedIndex == 1,
                    onPressed: () => _onItemTapped(1),
                    icon: const Icon(Icons.search_rounded),
                    label: l10n.search,
                  ),
                  MiuixNavigationRailItem(
                    selected: _selectedIndex == 2,
                    onPressed: () => _onItemTapped(2),
                    icon: const Icon(Icons.people_alt_rounded),
                    label: l10n.accounts,
                  ),
                  MiuixNavigationRailItem(
                    selected: _selectedIndex == 3,
                    onPressed: () => _onItemTapped(3),
                    icon: const Icon(Icons.settings_rounded),
                    label: l10n.settings,
                  ),
                ],
              ),
            Expanded(
              child: MiuixLayerBackdropCapture(
                backdrop: _navBackdrop,
                child: pageView,
              ),
            ),
          ],
        ),
      );
    }

    final Color navigationBackgroundColor =
        theme.navigationBarTheme.backgroundColor ??
        theme.colorScheme.surfaceContainer;

    return Scaffold(
      body: Row(
        children: [
          if (useSideNav)
            LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: IntrinsicHeight(
                      child: NavigationRail(
                        backgroundColor: navigationBackgroundColor,
                        selectedIndex: _selectedIndex,
                        onDestinationSelected: _onItemTapped,
                        labelType: NavigationRailLabelType.all,
                        groupAlignment: -1.0,
                        destinations: [
                          NavigationRailDestination(
                            icon: const Icon(Icons.home_outlined),
                            selectedIcon: const Icon(Icons.home),
                            label: Text(l10n.home),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.search_outlined),
                            selectedIcon: const Icon(Icons.search),
                            label: Text(l10n.search),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.people_alt_outlined),
                            selectedIcon: const Icon(Icons.people_alt),
                            label: Text(l10n.accounts),
                          ),
                          NavigationRailDestination(
                            icon: const Icon(Icons.settings_outlined),
                            selectedIcon: const Icon(Icons.settings),
                            label: Text(l10n.settings),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          Expanded(child: pageView),
        ],
      ),
      bottomNavigationBar: useSideNav
          ? null
          : NavigationBar(
              selectedIndex: _selectedIndex,
              onDestinationSelected: _onItemTapped,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              backgroundColor: navigationBackgroundColor,
              destinations: <NavigationDestination>[
                NavigationDestination(
                  icon: const Icon(Icons.home_outlined),
                  selectedIcon: const Icon(Icons.home),
                  label: l10n.home,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.search_outlined),
                  selectedIcon: const Icon(Icons.search),
                  label: l10n.search,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.people_alt_outlined),
                  selectedIcon: const Icon(Icons.people_alt),
                  label: l10n.accounts,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.settings_outlined),
                  selectedIcon: const Icon(Icons.settings),
                  label: l10n.settings,
                ),
              ],
            ),
    );
  }
}
