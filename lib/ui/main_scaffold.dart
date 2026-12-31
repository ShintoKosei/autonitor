import 'package:material_ui/material_ui.dart';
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

class _MainScaffoldState extends State<MainScaffold>
    with SingleTickerProviderStateMixin {
  int _selectedIndex = 0;
  final GlobalKey<SearchPageState> _searchPageKey = GlobalKey();
  late final AnimationController _tabAnimController;
  late final Animation<double> _tabFadeAnim;
  late final Animation<double> _tabScaleAnim;

  @override
  void initState() {
    super.initState();
    _tabAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: 1.0,
    );
    final curved = CurvedAnimation(
      parent: _tabAnimController,
      curve: Curves.easeOutCubic,
    );
    _tabFadeAnim = Tween<double>(begin: 0.25, end: 1.0).animate(curved);
    _tabScaleAnim = Tween<double>(begin: 0.985, end: 1.0).animate(curved);
  }

  @override
  void dispose() {
    _tabAnimController.dispose();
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

    if (MediaQuery.disableAnimationsOf(context)) {
      _tabAnimController.value = 1.0;
    } else {
      _tabAnimController.forward(from: 0.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final bool useSideNav = MediaQuery.of(context).size.width >= 640;

    final List<Widget> pages = <Widget>[
      HomePage(onNavigateToAccounts: () => _onItemTapped(2)),
      SearchPage(key: _searchPageKey),
      AccountsPage(useSideNav: useSideNav),
      const SettingsPage(),
    ];

    final pageView = FadeTransition(
      opacity: _tabFadeAnim,
      child: ScaleTransition(
        scale: _tabScaleAnim,
        child: IndexedStack(index: _selectedIndex, children: pages),
      ),
    );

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
              animationDuration: const Duration(milliseconds: 350),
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
