import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/local/app_database.dart';

class TodaysBeatScreen extends ConsumerStatefulWidget {
  const TodaysBeatScreen({super.key});

  @override
  ConsumerState<TodaysBeatScreen> createState() => _TodaysBeatScreenState();
}

class _TodaysBeatScreenState extends ConsumerState<TodaysBeatScreen> {
  bool _syncing = false;
  String _salesmanName = 'Field Salesman';
  String _territory = 'BEAT';
  DateTime? _lastSync;

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final db = ref.read(databaseProvider);
    final name = await db.getMeta('salesman_name');
    final terr = await db.getMeta('territory_code');
    final last = await db.getMeta('last_pull_sync_at');
    if (!mounted) return;
    setState(() {
      if (name != null && name.isNotEmpty) _salesmanName = name;
      if (terr != null && terr.isNotEmpty) _territory = terr;
      if (last != null) _lastSync = DateTime.tryParse(last);
    });
  }

  Future<void> _handleSyncNow() async {
    if (_syncing) return;
    final isOnline = ref.read(isOnlineProvider);
    if (!isOnline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Currently in Offline Mode. Connect to sync.')),
      );
      return;
    }

    setState(() => _syncing = true);
    final res = await ref.read(syncServiceProvider).syncAll();
    await _loadMeta();
    if (!mounted) return;
    setState(() => _syncing = false);

    final msg = res.error != null
        ? res.error!
        : 'Synced ${res.ordersSynced} orders & ${res.paymentsSynced} collections.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final isOnline = ref.watch(isOnlineProvider);
    final pendingCount = ref.watch(pendingSyncCountProvider);
    final beats = ref.watch(beatsStreamProvider).valueOrNull ?? [];
    final retailers = ref.watch(retailersStreamProvider).valueOrNull ?? [];
    final orders = ref.watch(localOrdersStreamProvider).valueOrNull ?? [];
    final payments = ref.watch(localPaymentsStreamProvider).valueOrNull ?? [];

    final todayStr = DateTime.now().toIso8601String().substring(0, 10);
    final todayOrdersTotal = orders
        .where((o) => o.orderDate == todayStr)
        .fold<double>(0, (s, o) => s + o.estimatedTotal);
    final todayCollectionsTotal = payments
        .where((p) => p.paymentDate == todayStr)
        .fold<double>(0, (s, p) => s + p.amount);

    final visitedCount = retailers.where((r) => r.visitedToday).length;
    final totalShops = retailers.length;
    final progressRatio = totalShops > 0 ? visitedCount / totalShops : 0.0;
    final activeBeat = beats.isNotEmpty ? beats.first : null;
    final beatHeader = activeBeat != null
        ? '${activeBeat.dayOfWeek ?? 'Today'} — ${activeBeat.name}'
        : 'No Assigned Beat Synced';

    final pendingRetailerIds = <String>{
      ...orders.where((o) => o.syncStatus == 'PENDING_SYNC').map((o) => o.retailerId),
      ...payments.where((p) => p.syncStatus == 'PENDING_SYNC').map((p) => p.retailerId),
    };

    return Column(
      children: [
        // Deep Blue Header
        Container(
          color: IdmsColors.deepBlue,
          padding: EdgeInsets.fromLTRB(
            16,
            MediaQuery.of(context).padding.top + 12,
            16,
            12,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.local_shipping, color: IdmsColors.onDeepBlue, size: 24),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'IDMS Field App',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: IdmsColors.onDeepBlue,
                        ),
                      ),
                      Text(
                        '$_salesmanName • Territory $_territory',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: IdmsColors.primaryContainer,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () {
                  ref.read(manualOnlineOverrideProvider.notifier).state = !isOnline;
                },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: IdmsColors.surfaceLowest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: isOnline ? IdmsColors.success : IdmsColors.warning,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isOnline ? 'Online' : 'Offline',
                        style: const TextStyle(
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
        ),

        // Top Status Banner
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: isOnline ? IdmsColors.surfaceLowest : IdmsColors.warningContainer,
            border: Border(
              bottom: BorderSide(
                color: isOnline ? IdmsColors.outlineVariant : IdmsColors.warning,
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: isOnline ? IdmsColors.success : IdmsColors.warning,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        isOnline ? 'Online' : 'Offline Mode',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: isOnline ? IdmsColors.onSurface : IdmsColors.onWarningContainer,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    formatTimeShort(_lastSync),
                    style: const TextStyle(
                      fontSize: 13,
                      color: IdmsColors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              SizedBox(
                height: 44,
                child: FilledButton.icon(
                  onPressed: _syncing ? null : _handleSyncNow,
                  style: FilledButton.styleFrom(
                    backgroundColor: IdmsColors.primary,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  icon: _syncing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.sync, size: 18),
                  label: Text(
                    'Sync Now ($pendingCount Pending)',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Scrollable Beat Summary + Assigned Shops
        Expanded(
          child: RefreshIndicator(
            onRefresh: _handleSyncNow,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                // Today's Beat Summary Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: IdmsColors.surfaceLowest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: IdmsColors.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  beatHeader,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: IdmsColors.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '$visitedCount / $totalShops Shops Visited',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    color: IdmsColors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: IdmsColors.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${(progressRatio * 100).round()}%',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: IdmsColors.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progressRatio,
                          minHeight: 8,
                          backgroundColor: IdmsColors.surfaceHigh,
                          valueColor: const AlwaysStoppedAnimation(IdmsColors.primary),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Divider(height: 1, color: IdmsColors.outlineVariant),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  "Today's Order Value",
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: IdmsColors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  formatINR(todayOrdersTotal),
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: IdmsColors.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Cash/UPI Collected',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: IdmsColors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  formatINR(todayCollectionsTotal),
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: IdmsColors.success,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // Shop List Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Assigned Shops',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: IdmsColors.onSurface,
                      ),
                    ),
                    Text(
                      '${(totalShops - visitedCount).clamp(0, totalShops)} Remaining',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: IdmsColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                if (retailers.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: IdmsColors.surfaceLowest,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: IdmsColors.outlineVariant),
                    ),
                    child: const Text(
                      'No shops cached offline yet. Tap Sync Now when online to pull your assigned Beat.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: IdmsColors.onSurfaceVariant),
                    ),
                  )
                else
                  ...retailers.map((shop) {
                    final hasPending = pendingRetailerIds.contains(shop.id);
                    return _ShopCard(
                      shop: shop,
                      hasPendingSync: hasPending,
                      onTakeOrder: () => context.push('/take-order/${shop.id}'),
                      onCollect: () => context.push('/collect/${shop.id}'),
                    );
                  }),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ShopCard extends StatelessWidget {
  final CachedRetailer shop;
  final bool hasPendingSync;
  final VoidCallback onTakeOrder;
  final VoidCallback onCollect;

  const _ShopCard({
    required this.shop,
    required this.hasPendingSync,
    required this.onTakeOrder,
    required this.onCollect,
  });

  @override
  Widget build(BuildContext context) {
    final dueBg = shop.isOverdue ? IdmsColors.errorContainer : IdmsColors.warningContainer;
    final dueFg = shop.isOverdue ? IdmsColors.onErrorContainer : IdmsColors.onWarningContainer;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: IdmsColors.surfaceLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: IdmsColors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      shop.shopName,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: IdmsColors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          size: 16,
                          color: IdmsColors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            shop.address.isNotEmpty
                                ? '${shop.address} • ${shop.beatName}'
                                : shop.beatName,
                            style: const TextStyle(
                              fontSize: 14,
                              color: IdmsColors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: hasPendingSync
                      ? IdmsColors.warningContainer
                      : IdmsColors.successContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  hasPendingSync ? 'Pending Sync' : 'Synced',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: hasPendingSync
                        ? IdmsColors.onWarningContainer
                        : IdmsColors.onSuccessContainer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: dueBg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              'Due: ${formatINR(shop.currentBalance)}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: dueFg,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: onTakeOrder,
                    style: FilledButton.styleFrom(
                      backgroundColor: IdmsColors.primary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.shopping_cart_outlined, size: 18),
                    label: const Text(
                      'Take Order',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: onCollect,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: IdmsColors.success,
                      side: const BorderSide(color: IdmsColors.success, width: 2),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.payments_outlined, size: 18),
                    label: const Text(
                      'Collect',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
