import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/local/app_database.dart';

class _CartLine {
  final String uomUsed; // 'PRIMARY' | 'SECONDARY'
  final int qty;

  const _CartLine({this.uomUsed = 'PRIMARY', this.qty = 0});

  _CartLine copyWith({String? uomUsed, int? qty}) => _CartLine(
        uomUsed: uomUsed ?? this.uomUsed,
        qty: qty ?? this.qty,
      );
}

class TakeOrderScreen extends ConsumerStatefulWidget {
  final String retailerId;

  const TakeOrderScreen({super.key, required this.retailerId});

  @override
  ConsumerState<TakeOrderScreen> createState() => _TakeOrderScreenState();
}

class _TakeOrderScreenState extends ConsumerState<TakeOrderScreen> {
  final _searchController = TextEditingController();
  final Map<String, _CartLine> _cart = {};
  String _selectedBrand = 'All';
  String _searchQuery = '';
  bool _saving = false;
  CachedRetailer? _retailer;

  @override
  void initState() {
    super.initState();
    _loadRetailer();
  }

  Future<void> _loadRetailer() async {
    final r = await ref.read(databaseProvider).getRetailer(widget.retailerId);
    if (mounted) setState(() => _retailer = r);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  double _unitRate(CachedProduct p, String uomUsed) {
    if (uomUsed == 'PRIMARY') return p.sellingRate;
    final factor = p.conversionFactor > 0 ? p.conversionFactor : 1;
    return double.parse((p.sellingRate / factor).toStringAsFixed(2));
  }

  int _freeQty(CachedProduct p, int qty) {
    if (p.schemeBuyQty <= 0 || p.schemeFreeQty <= 0 || qty < p.schemeBuyQty) return 0;
    return (qty ~/ p.schemeBuyQty) * p.schemeFreeQty;
  }

  Future<void> _saveOrder(List<CachedProduct> products) async {
    if (_saving) return;
    final activeItems = <MapEntry<CachedProduct, _CartLine>>[];
    for (final p in products) {
      final line = _cart[p.id];
      if (line != null && line.qty > 0) {
        activeItems.add(MapEntry(p, line));
      }
    }

    if (activeItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one item before saving the order.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final db = ref.read(databaseProvider);
      final clientTxId = const Uuid().v4();
      final todayStr = DateTime.now().toIso8601String().substring(0, 10);

      double orderTotal = 0;
      final itemCompanions = <LocalOrderItemsCompanion>[];

      for (final entry in activeItems) {
        final p = entry.key;
        final line = entry.value;
        final rate = _unitRate(p, line.uomUsed);
        final lineTotal = rate * line.qty;
        final free = _freeQty(p, line.qty);
        orderTotal += lineTotal;

        itemCompanions.add(
          LocalOrderItemsCompanion.insert(
            orderClientTxId: clientTxId,
            productId: p.id,
            productName: p.name,
            uomUsed: line.uomUsed,
            qty: line.qty.toDouble(),
            freeQty: Value(free.toDouble()),
            unitRate: rate,
            lineTotal: lineTotal,
          ),
        );
      }

      await db.saveOfflineOrder(
        order: LocalOrdersCompanion.insert(
          clientTxId: clientTxId,
          retailerId: widget.retailerId,
          retailerName: _retailer?.shopName ?? 'Retailer',
          orderDate: todayStr,
          estimatedTotal: orderTotal,
          syncStatus: const Value('PENDING_SYNC'),
        ),
        items: itemCompanions,
        retailerId: widget.retailerId,
      );

      // Opportunistic push if online
      var syncedNow = false;
      if (ref.read(isOnlineProvider)) {
        final res = await ref.read(syncServiceProvider).pushPendingRecords();
        syncedNow = res.error == null && res.ordersSynced > 0;
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            syncedNow
                ? 'Order saved and synced to office!'
                : 'Order saved offline (Pending Sync).',
          ),
        ),
      );
      context.pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsStreamProvider).valueOrNull ?? [];

    final brands = <String>{'All', ...products.map((p) => p.brandName)}.toList();
    final filtered = products.where((p) {
      if (_selectedBrand != 'All' && p.brandName != _selectedBrand) return false;
      if (_searchQuery.isNotEmpty &&
          !p.name.toLowerCase().contains(_searchQuery.toLowerCase()) &&
          !(p.skuCode ?? '').toLowerCase().contains(_searchQuery.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();

    int totalItems = 0;
    double estTotal = 0;
    for (final p in products) {
      final line = _cart[p.id];
      if (line != null && line.qty > 0) {
        totalItems += line.qty;
        estTotal += line.qty * _unitRate(p, line.uomUsed);
      }
    }

    final overLimit = _retailer != null &&
        _retailer!.creditLimit > 0 &&
        (_retailer!.currentBalance + estTotal) > _retailer!.creditLimit;

    return Scaffold(
      backgroundColor: IdmsColors.surface,
      body: Column(
        children: [
          // Contextual Deep Blue Top App Bar
          Container(
            color: IdmsColors.deepBlue,
            padding: EdgeInsets.fromLTRB(
              8,
              MediaQuery.of(context).padding.top + 8,
              16,
              10,
            ),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => context.pop(),
                  icon: const Icon(Icons.arrow_back, color: IdmsColors.onDeepBlue),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _retailer?.shopName ?? 'Take Order',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: IdmsColors.onDeepBlue,
                        ),
                      ),
                      Text(
                        'New Order • ${_retailer?.beatName ?? 'Beat'}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: IdmsColors.primaryContainer,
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
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.offline_pin, size: 15, color: IdmsColors.onPrimaryContainer),
                      SizedBox(width: 4),
                      Text(
                        'Offline Ready',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: IdmsColors.onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Sticky Search & Brand Chips
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: const BoxDecoration(
              color: IdmsColors.surfaceLowest,
              border: Border(bottom: BorderSide(color: IdmsColors.outlineVariant)),
            ),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _searchQuery = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Search product...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: IdmsColors.surfaceLow,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: IdmsColors.outlineVariant),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: brands.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, idx) {
                      final b = brands[idx];
                      final selected = _selectedBrand == b;
                      return ChoiceChip(
                        label: Text(b),
                        selected: selected,
                        onSelected: (_) => setState(() => _selectedBrand = b),
                        selectedColor: IdmsColors.primary,
                        backgroundColor: IdmsColors.surfaceContainer,
                        labelStyle: TextStyle(
                          color: selected ? IdmsColors.onPrimary : IdmsColors.onSurface,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          if (overLimit)
            Container(
              width: double.infinity,
              color: IdmsColors.warningContainer,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                'Soft Warning: Balance (${formatINR(_retailer!.currentBalance)}) + Order exceeds Credit Limit (${formatINR(_retailer!.creditLimit)}).',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: IdmsColors.onWarningContainer,
                ),
              ),
            ),

          // Product List
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              itemCount: filtered.length,
              itemBuilder: (context, idx) {
                final p = filtered[idx];
                final line = _cart[p.id] ?? const _CartLine();
                final rate = _unitRate(p, line.uomUsed);
                final primaryStock = p.stockAvailableBase ~/ (p.conversionFactor > 0 ? p.conversionFactor : 1);
                final isLowStock = primaryStock <= 10;

                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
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
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 6,
                                  children: [
                                    Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        color: IdmsColors.onSurface,
                                      ),
                                    ),
                                    if (p.schemeBuyQty > 0 && p.schemeFreeQty > 0)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: IdmsColors.warningContainer,
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          '+${p.schemeFreeQty} Free on ${p.schemeBuyQty}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: IdmsColors.onWarningContainer,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${p.conversionFactor} ${p.secondaryUom}s / ${p.primaryUom} • ${p.brandName}',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: IdmsColors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: isLowStock
                                  ? IdmsColors.warningContainer
                                  : IdmsColors.successContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${isLowStock ? 'Low' : 'Stock'}: $primaryStock',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: isLowStock
                                    ? IdmsColors.onWarningContainer
                                    : IdmsColors.onSuccessContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(height: 1, color: IdmsColors.outlineVariant),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                formatINR(rate),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: IdmsColors.onSurface,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: IdmsColors.surfaceContainer,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _UnitToggleButton(
                                      label: p.primaryUom,
                                      selected: line.uomUsed == 'PRIMARY',
                                      onTap: () => setState(() {
                                        _cart[p.id] = line.copyWith(uomUsed: 'PRIMARY');
                                      }),
                                    ),
                                    const SizedBox(width: 4),
                                    _UnitToggleButton(
                                      label: p.secondaryUom,
                                      selected: line.uomUsed == 'SECONDARY',
                                      onTap: () => setState(() {
                                        _cart[p.id] = line.copyWith(uomUsed: 'SECONDARY');
                                      }),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          // Large One-Handed 48dp Stepper
                          Container(
                            decoration: BoxDecoration(
                              color: IdmsColors.surfaceLow,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: IdmsColors.outlineVariant),
                            ),
                            child: Row(
                              children: [
                                _StepperButton(
                                  label: '-',
                                  onTap: () => setState(() {
                                    final next = (line.qty - 1).clamp(0, 9999);
                                    _cart[p.id] = line.copyWith(qty: next);
                                  }),
                                ),
                                SizedBox(
                                  width: 48,
                                  child: Text(
                                    '${line.qty}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: IdmsColors.onSurface,
                                    ),
                                  ),
                                ),
                                _StepperButton(
                                  label: '+',
                                  onTap: () => setState(() {
                                    _cart[p.id] = line.copyWith(qty: line.qty + 1);
                                  }),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),

          // Sticky Dark Bottom Cart Bar
          Container(
            color: IdmsColors.onSurface,
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              MediaQuery.of(context).padding.bottom + 12,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Order Summary',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: IdmsColors.outlineVariant,
                      ),
                    ),
                    Text(
                      '$totalItems Items | Est. ${formatINR(estTotal)}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: IdmsColors.surfaceLowest,
                      ),
                    ),
                  ],
                ),
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : () => _saveOrder(products),
                    style: FilledButton.styleFrom(
                      backgroundColor: IdmsColors.success,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.check_circle_outline, size: 18),
                    label: Text(
                      _saving ? 'Saving...' : 'Save Order',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UnitToggleButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _UnitToggleButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? IdmsColors.primary : IdmsColors.surfaceLowest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? IdmsColors.onPrimary : IdmsColors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _StepperButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _StepperButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        color: IdmsColors.surfaceContainer,
        alignment: Alignment.center,
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: IdmsColors.onSurface,
          ),
        ),
      ),
    );
  }
}
