import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import 'all_shops_tab.dart';
import 'todays_beat_screen.dart';
import 'catalog_tab.dart';
import 'pending_sync_tab.dart';
import 'profile_tab.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final pendingCount = ref.watch(pendingSyncCountProvider);
    final failedCount = ref.watch(failedSyncCountProvider);
    final queueBadgeCount = pendingCount + failedCount;

    return Scaffold(
      backgroundColor: IdmsColors.surface,
      body: IndexedStack(
        index: _tabIndex,
        children: const [
          TodaysBeatScreen(),
          AllShopsTab(),
          CatalogTab(),
          PendingSyncTab(),
          ProfileTab(),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: IdmsColors.surfaceLowest,
          border: Border(top: BorderSide(color: IdmsColors.outlineVariant)),
        ),
        child: NavigationBar(
          selectedIndex: _tabIndex,
          backgroundColor: IdmsColors.surfaceLowest,
          indicatorColor: IdmsColors.primaryContainer,
          onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.route_outlined),
              selectedIcon: Icon(Icons.route, color: IdmsColors.primary),
              label: 'Beat',
            ),
            const NavigationDestination(
              icon: Icon(Icons.storefront_outlined),
              selectedIcon: Icon(Icons.storefront, color: IdmsColors.primary),
              label: 'Shops',
            ),
            const NavigationDestination(
              icon: Icon(Icons.inventory_2_outlined),
              selectedIcon: Icon(Icons.inventory_2, color: IdmsColors.primary),
              label: 'Catalog',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: queueBadgeCount > 0,
                backgroundColor: failedCount > 0 ? IdmsColors.error : IdmsColors.warning,
                label: Text('$queueBadgeCount'),
                child: const Icon(Icons.cloud_upload_outlined),
              ),
              selectedIcon: Badge(
                isLabelVisible: queueBadgeCount > 0,
                backgroundColor: failedCount > 0 ? IdmsColors.error : IdmsColors.warning,
                label: Text('$queueBadgeCount'),
                child: const Icon(Icons.cloud_upload, color: IdmsColors.primary),
              ),
              label: 'Pending',
            ),
            const NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person, color: IdmsColors.primary),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
}
