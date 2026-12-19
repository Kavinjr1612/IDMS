import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/local/app_database.dart';

class TakeOrderScreen extends ConsumerStatefulWidget {
  final String retailerId;

  const TakeOrderScreen({super.key, required this.retailerId});

  @override
  ConsumerState<TakeOrderScreen> createState() => _TakeOrderScreenState();
}

class _TakeOrderScreenState extends ConsumerState<TakeOrderScreen> {
  final _searchController = TextEditingController();
  final Map<String, int> _cartQty = {};
  final Map<String, TextEditingController> _qtyControllers = {};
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
    for (final c in _qtyControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(String productId) {
    return _qtyControllers.putIfAbsent(
      productId,
      () => TextEditingController(text: '${_cartQty[productId] ?? 0}'),
    );
  }

  void _setProductQty(String productId, int nextQty, {bool syncText = true}) {
    final clamped = nextQty.clamp(0, 999999);
    setState(() {
      _cartQty[productId] = clamped;
    });
    if (syncText) {
      final ctrl = _controllerFor(productId);
      final text = '$clamped';
      ctrl.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
  }

  int _freeQty(CachedProduct p, int qty) {
    if (p.schemeBuyQty <= 0 || p.schemeFreeQty <= 0 || qty < p.schemeBuyQty) return 0;
    return (qty ~/ p.schemeBuyQty) * p.schemeFreeQty;
  }

  Future<void> _saveOrder(List<CachedProduct> products) async {
    if (_saving) return;
    final activeItems = <MapEntry<CachedProduct, int>>[];
    for (final p in products) {
      final qty = _cartQty[p.id] ?? 0;
      if (qty > 0) {
        activeItems.add(MapEntry(p, qty));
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
        final qty = entry.value;
        final rate = p.sellingRate;
        final lineTotal = rate * qty;
        final free = _freeQty(p, qty);
        orderTotal += lineTotal;

        itemCompanions.add(
          LocalOrderItemsCompanion.insert(
            orderClientTxId: clientTxId,
            productId: p.id,
            productName: p.name,
            uomUsed: 'PRIMARY',
            qty: qty.toDouble(),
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
      final qty = _cartQty[p.id] ?? 0;
      if (qty > 0) {
        totalItems += qty;
        estTotal += qty * p.sellingRate;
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
                final qty = _cartQty[p.id] ?? 0;
                final free = _freeQty(p, qty);
                final totalUsed = qty + free;
                final remainingStock = (p.stockAvailableBase - totalUsed).clamp(0, p.stockAvailableBase);
                final exceedsStock = totalUsed > p.stockAvailableBase;
                final isLowStock = remainingStock <= 15;
                final qtyCtrl = _controllerFor(p.id);

                final stockBg = exceedsStock
                    ? IdmsColors.errorContainer
                    : isLowStock
                        ? IdmsColors.warningContainer
                        : IdmsColors.successContainer;
                final stockFg = exceedsStock
                    ? IdmsColors.onErrorContainer
                    : isLowStock
                        ? IdmsColors.onWarningContainer
                        : IdmsColors.onSuccessContainer;
                final stockLabel = exceedsStock
                    ? 'Only ${p.stockAvailableBase} items'
                    : 'Stock: $remainingStock items';

                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: IdmsColors.surfaceLowest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: exceedsStock ? IdmsColors.error : IdmsColors.outlineVariant,
                    ),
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
                                  '${p.brandName} • HSN ${p.hsnCode} • ${p.gstPercent.round()}% GST',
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
                              color: stockBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              stockLabel,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: stockFg,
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
                                '${formatINR(p.sellingRate, decimals: true)} / item',
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: IdmsColors.onSurface,
                                ),
                              ),
                              if (qty > 0)
                                Text(
                                  'Line: ${formatINR(qty * p.sellingRate, decimals: true)}${free > 0 ? ' (+$free free)' : ''}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: IdmsColors.primary,
                                  ),
                                ),
                            ],
                          ),
                          // Stepper + Direct Keyboard Quantity Entry
                          Container(
                            decoration: BoxDecoration(
                              color: IdmsColors.surfaceLow,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: IdmsColors.outlineVariant),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _StepperButton(
                                  label: '-',
                                  onTap: () => _setProductQty(p.id, qty - 1),
                                ),
                                SizedBox(
                                  width: 64,
                                  height: 48,
                                  child: TextField(
                                    controller: qtyCtrl,
                                    keyboardType: TextInputType.number,
                                    textAlign: TextAlign.center,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                    ],
                                    onTap: () {
                                      qtyCtrl.selection = TextSelection(
                                        baseOffset: 0,
                                        extentOffset: qtyCtrl.text.length,
                                      );
                                    },
                                    onChanged: (val) {
                                      final parsed = int.tryParse(val) ?? 0;
                                      _setProductQty(p.id, parsed, syncText: false);
                                    },
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: IdmsColors.onSurface,
                                    ),
                                    decoration: const InputDecoration(
                                      border: InputBorder.none,
                                      contentPadding: EdgeInsets.symmetric(horizontal: 4),
                                    ),
                                  ),
                                ),
                                _StepperButton(
                                  label: '+',
                                  onTap: () => _setProductQty(p.id, qty + 1),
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
                      '$totalItems ${totalItems == 1 ? 'Item' : 'Items'} | Est. ${formatINR(estTotal)}',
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
