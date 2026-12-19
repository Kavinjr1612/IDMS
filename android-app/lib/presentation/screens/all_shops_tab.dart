import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/local/app_database.dart';
import '../widgets/shop_visit_card.dart';

enum _ShopSort {
  nameAsc('Name (A → Z)'),
  nameDesc('Name (Z → A)'),
  locationAsc('Location / Area (A → Z)'),
  beatAsc('Beat / Route (A → Z)'),
  balanceDesc('Balance (High → Low)'),
  overdueFirst('Overdue First');

  final String label;
  const _ShopSort(this.label);
}

enum _ShopFilter {
  all('All'),
  myBeats('My Beats'),
  otherBeats('Other Beats'),
  overdue('Overdue');

  final String label;
  const _ShopFilter(this.label);
}

class AllShopsTab extends ConsumerStatefulWidget {
  const AllShopsTab({super.key});

  @override
  ConsumerState<AllShopsTab> createState() => _AllShopsTabState();
}

class _AllShopsTabState extends ConsumerState<AllShopsTab> {
  final _searchController = TextEditingController();
  String _query = '';
  _ShopSort _sort = _ShopSort.nameAsc;
  _ShopFilter _filter = _ShopFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  int _compareShops(CachedRetailer a, CachedRetailer b) {
    switch (_sort) {
      case _ShopSort.nameAsc:
        return a.shopName.toLowerCase().compareTo(b.shopName.toLowerCase());
      case _ShopSort.nameDesc:
        return b.shopName.toLowerCase().compareTo(a.shopName.toLowerCase());
      case _ShopSort.locationAsc:
        final locA = (a.address.isNotEmpty ? a.address : a.beatName).toLowerCase();
        final locB = (b.address.isNotEmpty ? b.address : b.beatName).toLowerCase();
        final cmp = locA.compareTo(locB);
        return cmp != 0 ? cmp : a.shopName.toLowerCase().compareTo(b.shopName.toLowerCase());
      case _ShopSort.beatAsc:
        final cmp = a.beatName.toLowerCase().compareTo(b.beatName.toLowerCase());
        return cmp != 0 ? cmp : a.shopName.toLowerCase().compareTo(b.shopName.toLowerCase());
      case _ShopSort.balanceDesc:
        final cmp = b.currentBalance.compareTo(a.currentBalance);
        return cmp != 0 ? cmp : a.shopName.toLowerCase().compareTo(b.shopName.toLowerCase());
      case _ShopSort.overdueFirst:
        if (a.isOverdue != b.isOverdue) return a.isOverdue ? -1 : 1;
        final daysCmp = b.overdueDays.compareTo(a.overdueDays);
        if (daysCmp != 0) return daysCmp;
        return b.currentBalance.compareTo(a.currentBalance);
    }
  }

  @override
  Widget build(BuildContext context) {
    final beats = ref.watch(beatsStreamProvider).valueOrNull ?? [];
    final allRetailers = ref.watch(retailersStreamProvider).valueOrNull ?? [];
    final extraLinksByBeat = ref.watch(beatExtraRetailersProvider).valueOrNull ?? {};
    final orders = ref.watch(localOrdersStreamProvider).valueOrNull ?? [];
    final payments = ref.watch(localPaymentsStreamProvider).valueOrNull ?? [];

    final assignedBeatIds = beats.map((b) => b.id).toSet();
    final extraAssignedShopIds = <String>{};
    for (final bid in assignedBeatIds) {
      extraAssignedShopIds.addAll(extraLinksByBeat[bid] ?? const <String>{});
    }

    bool isInMyBeats(CachedRetailer r) =>
        assignedBeatIds.contains(r.beatId) || extraAssignedShopIds.contains(r.id);

    final pendingRetailerIds = <String>{
      ...orders.where((o) => o.syncStatus == 'PENDING_SYNC').map((o) => o.retailerId),
      ...payments.where((p) => p.syncStatus == 'PENDING_SYNC').map((p) => p.retailerId),
    };

    final filtered = allRetailers.where((r) {
      if (_filter == _ShopFilter.myBeats && !isInMyBeats(r)) return false;
      if (_filter == _ShopFilter.otherBeats && isInMyBeats(r)) return false;
      if (_filter == _ShopFilter.overdue && !r.isOverdue) return false;
      if (_query.isEmpty) return true;
      final q = _query.toLowerCase();
      return r.shopName.toLowerCase().contains(q) ||
          r.address.toLowerCase().contains(q) ||
          r.beatName.toLowerCase().contains(q) ||
          r.ownerName.toLowerCase().contains(q) ||
          r.phone.toLowerCase().contains(q);
    }).toList()
      ..sort(_compareShops);

    return Column(
      children: [
        Container(
          width: double.infinity,
          color: IdmsColors.deepBlue,
          padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 14, 16, 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'All Shops Directory',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: IdmsColors.onDeepBlue,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: IdmsColors.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${filtered.length} Shops',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: IdmsColors.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),

        // Search + Sort + Filters
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          decoration: const BoxDecoration(
            color: IdmsColors.surfaceLowest,
            border: Border(bottom: BorderSide(color: IdmsColors.outlineVariant)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _query = v.trim()),
                      decoration: InputDecoration(
                        hintText: 'Search shop, location, beat...',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        suffixIcon: _query.isNotEmpty
                            ? IconButton(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _query = '');
                                },
                                icon: const Icon(Icons.close, size: 18),
                              )
                            : null,
                        filled: true,
                        fillColor: IdmsColors.surface,
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PopupMenuButton<_ShopSort>(
                    initialValue: _sort,
                    onSelected: (val) => setState(() => _sort = val),
                    tooltip: 'Sort Shops',
                    itemBuilder: (context) => _ShopSort.values
                        .map(
                          (s) => PopupMenuItem<_ShopSort>(
                            value: s,
                            child: Row(
                              children: [
                                if (_sort == s)
                                  const Icon(Icons.check, size: 18, color: IdmsColors.primary)
                                else
                                  const SizedBox(width: 18),
                                const SizedBox(width: 8),
                                Text(s.label),
                              ],
                            ),
                          ),
                        )
                        .toList(),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: IdmsColors.surface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: IdmsColors.outlineVariant),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.sort, size: 18, color: IdmsColors.primary),
                          SizedBox(width: 4),
                          Text(
                            'Sort',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: IdmsColors.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ..._ShopFilter.values.map((f) {
                      final active = _filter == f;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(f.label),
                          selected: active,
                          onSelected: (_) => setState(() => _filter = f),
                          selectedColor: IdmsColors.primaryContainer,
                          labelStyle: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: active
                                ? IdmsColors.onPrimaryContainer
                                : IdmsColors.onSurfaceVariant,
                          ),
                        ),
                      );
                    }),
                    Text(
                      'Sorted: ${_sort.label}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: IdmsColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Shop Cards
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      allRetailers.isEmpty
                          ? 'No shops cached yet. Tap Sync Now when online to pull all active shops.'
                          : 'No shops match your current search or filter.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: IdmsColors.onSurfaceVariant),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  itemCount: filtered.length,
                  itemBuilder: (context, idx) {
                    final shop = filtered[idx];
                    final mine = isInMyBeats(shop);
                    return ShopVisitCard(
                      shop: shop,
                      hasPendingSync: pendingRetailerIds.contains(shop.id),
                      routeTag: mine ? 'My Beat: ${shop.beatName}' : 'Beat: ${shop.beatName}',
                      isAssignedBeat: mine,
                      onTakeOrder: () => context.push('/take-order/${shop.id}'),
                      onCollect: () => context.push('/collect/${shop.id}'),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
