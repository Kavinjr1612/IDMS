import 'dart:convert';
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

class RecordCollectionScreen extends ConsumerStatefulWidget {
  final String retailerId;

  const RecordCollectionScreen({super.key, required this.retailerId});

  @override
  ConsumerState<RecordCollectionScreen> createState() => _RecordCollectionScreenState();
}

class _RecordCollectionScreenState extends ConsumerState<RecordCollectionScreen> {
  final _amountController = TextEditingController();
  final _notesController = TextEditingController();

  CachedRetailer? _retailer;
  List<CachedOpenInvoice> _openInvoices = [];
  final Set<String> _selectedInvoiceIds = {};
  String _paymentMode = 'Cash';
  bool _saving = false;

  static const _modes = [
    ('Cash', Icons.payments_outlined),
    ('UPI', Icons.qr_code_2),
    ('Cheque', Icons.receipt_long_outlined),
    ('Bank Transfer', Icons.account_balance_outlined),
  ];

  @override
  void initState() {
    super.initState();
    _amountController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadData();
  }

  double _computeMaxCollectable(double unverifiedPending) {
    final officialDue = _retailer?.currentBalance ?? 0;
    final remainingAfterPending = (officialDue - unverifiedPending).clamp(0.0, officialDue);
    if (_selectedInvoiceIds.isNotEmpty) {
      final sum = _openInvoices
          .where((x) => _selectedInvoiceIds.contains(x.id))
          .fold<double>(0, (s, x) => s + x.balanceDue);
      return sum < remainingAfterPending ? sum : remainingAfterPending;
    }
    return remainingAfterPending;
  }

  Future<void> _loadData() async {
    final db = ref.read(databaseProvider);
    final r = await db.getRetailer(widget.retailerId);
    final invoices = await db.getOpenInvoicesForRetailer(widget.retailerId);
    if (!mounted) return;
    setState(() {
      _retailer = r;
      _openInvoices = invoices;
    });
    final unverified = ref.read(unverifiedByRetailerProvider)[widget.retailerId] ?? 0;
    final maxCap = _computeMaxCollectable(unverified);
    if (maxCap > 0) {
      _amountController.text = maxCap.toStringAsFixed(maxCap.truncateToDouble() == maxCap ? 0 : 2);
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _toggleInvoice(CachedOpenInvoice inv, bool checked) {
    setState(() {
      if (checked) {
        _selectedInvoiceIds.add(inv.id);
      } else {
        _selectedInvoiceIds.remove(inv.id);
      }

      if (_selectedInvoiceIds.isNotEmpty) {
        final unverified = ref.read(unverifiedByRetailerProvider)[widget.retailerId] ?? 0;
        final cap = _computeMaxCollectable(unverified);
        _amountController.text =
            cap > 0 ? cap.toStringAsFixed(cap.truncateToDouble() == cap ? 0 : 2) : '0';
      }
    });
  }

  Future<void> _saveCollection(double maxCollectable) async {
    if (_saving) return;
    final amt = double.tryParse(_amountController.text.trim()) ?? 0;
    if (amt <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter an amount greater than ₹0.')),
      );
      return;
    }

    if (amt > maxCollectable + 0.01) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Amount Exceeds Pending Due'),
          content: Text(
            'You entered ${formatINR(amt, decimals: true)}, but maximum collectable due is ${formatINR(maxCollectable, decimals: true)}.\n\nPlease enter an amount within the pending balance.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Fix Amount'),
            ),
          ],
        ),
      );
      return;
    }

    final officialDue = _retailer?.currentBalance ?? 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Collection'),
        content: Text(
          'Record ${formatINR(amt, decimals: true)} via $_paymentMode from ${_retailer?.shopName ?? 'Retailer'}?\n\nOfficial shop Due (${formatINR(officialDue, decimals: true)}) will stay unchanged until the Owner verifies this payment.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm & Save'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    try {
      final db = ref.read(databaseProvider);
      final clientTxId = const Uuid().v4();
      final todayStr = DateTime.now().toIso8601String().substring(0, 10);

      await db.saveOfflinePayment(
        payment: LocalPaymentsCompanion.insert(
          clientTxId: clientTxId,
          retailerId: widget.retailerId,
          retailerName: _retailer?.shopName ?? 'Retailer',
          paymentDate: todayStr,
          paymentMode: _paymentMode,
          amount: amt,
          referenceNo: Value(_notesController.text.trim()),
          linkedInvoiceIdsJson: Value(jsonEncode(_selectedInvoiceIds.toList())),
          syncStatus: const Value('PENDING_SYNC'),
        ),
        retailerId: widget.retailerId,
        paidAmount: amt,
      );

      var syncedNow = false;
      if (ref.read(isOnlineProvider)) {
        final res = await ref.read(syncServiceProvider).pushPendingRecords();
        syncedNow = res.error == null && res.paymentsSynced > 0;
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            syncedNow
                ? 'Collection synced — awaiting Owner verification.'
                : 'Collection saved offline (Pending Sync & Owner verification).',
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
    final unverifiedPending = ref.watch(unverifiedByRetailerProvider)[widget.retailerId] ?? 0;
    final maxCollectable = _computeMaxCollectable(unverifiedPending);
    final typedAmt = double.tryParse(_amountController.text.trim()) ?? 0;
    final exceedsDue = typedAmt > maxCollectable + 0.01;
    return Scaffold(
      backgroundColor: IdmsColors.surface,
      body: Column(
        children: [
          // Deep Blue Top Bar
          Container(
            color: IdmsColors.deepBlue,
            padding: EdgeInsets.fromLTRB(
              8,
              MediaQuery.of(context).padding.top + 8,
              16,
              10,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => context.pop(),
                      icon: const Icon(Icons.arrow_back, color: IdmsColors.onDeepBlue),
                    ),
                    const Text(
                      'Record Collection',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: IdmsColors.onDeepBlue,
                      ),
                    ),
                  ],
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
                        'Offline Safe',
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

          // Scrollable Form Content
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                // Shop Name & Total Outstanding Card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: IdmsColors.surfaceLowest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: IdmsColors.outlineVariant),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _retailer?.shopName ?? 'Loading...',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: IdmsColors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _retailer?.address ?? _retailer?.beatName ?? '',
                              style: const TextStyle(
                                fontSize: 14,
                                color: IdmsColors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: IdmsColors.errorContainer,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Total Due: ${formatINR(_retailer?.currentBalance ?? 0)}',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: IdmsColors.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Large Numeric Input
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: IdmsColors.surfaceLowest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: exceedsDue ? IdmsColors.error : IdmsColors.outlineVariant,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Amount Received (₹)',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: IdmsColors.onSurface,
                            ),
                          ),
                          if (maxCollectable > 0)
                            TextButton(
                              onPressed: () {
                                _amountController.text = maxCollectable.toStringAsFixed(
                                  maxCollectable.truncateToDouble() == maxCollectable ? 0 : 2,
                                );
                              },
                              child: Text('Fill Max (${formatINR(maxCollectable)})'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: IdmsColors.surfaceLow,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: exceedsDue ? IdmsColors.error : IdmsColors.outlineVariant,
                            width: 2,
                          ),
                        ),
                        child: Row(
                          children: [
                            const Text(
                              '₹',
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                color: IdmsColors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _amountController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                inputFormatters: [
                                  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                                ],
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                  color: exceedsDue ? IdmsColors.error : IdmsColors.onSurface,
                                ),
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  hintText: '0',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (exceedsDue)
                        Text(
                          'Cannot exceed pending collectable balance of ${formatINR(maxCollectable, decimals: true)}.',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: IdmsColors.error,
                          ),
                        )
                      else
                        Text(
                          'Collectable limit: ${formatINR(maxCollectable, decimals: true)}${unverifiedPending > 0 ? ' (${formatINR(unverifiedPending)} already awaiting Owner verification)' : ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: IdmsColors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Payment Mode 2x2 Grid
                const Text(
                  'Payment Mode',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: IdmsColors.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 2.6,
                  children: _modes.map((m) {
                    final selected = _paymentMode == m.$1;
                    return InkWell(
                      onTap: () => setState(() => _paymentMode = m.$1),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: selected
                              ? IdmsColors.primaryContainer
                              : IdmsColors.surfaceLowest,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: selected ? IdmsColors.primary : IdmsColors.outlineVariant,
                            width: selected ? 2 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              m.$2,
                              color: selected
                                  ? IdmsColors.onPrimaryContainer
                                  : IdmsColors.onSurface,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                m.$1,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: selected
                                      ? IdmsColors.onPrimaryContainer
                                      : IdmsColors.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),

                const SizedBox(height: 16),

                // Optional Link to Invoice Checklist
                if (_openInvoices.isNotEmpty)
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
                        const Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Link to Invoice',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: IdmsColors.onSurface,
                              ),
                            ),
                            Text(
                              'Optional',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: IdmsColors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ..._openInvoices.map((inv) {
                          final checked = _selectedInvoiceIds.contains(inv.id);
                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            decoration: BoxDecoration(
                              color: checked
                                  ? IdmsColors.primaryContainer
                                  : IdmsColors.surfaceLow,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: checked
                                    ? IdmsColors.primary
                                    : IdmsColors.outlineVariant,
                              ),
                            ),
                            child: CheckboxListTile(
                              value: checked,
                              onChanged: (v) => _toggleInvoice(inv, v ?? false),
                              title: Text(
                                inv.invoiceNo,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(formatDateShort(inv.invoiceDate)),
                              secondary: Text(
                                formatINR(inv.balanceDue),
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),

                const SizedBox(height: 16),

                // Notes / UPI Reference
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
                      const Text(
                        'Notes / UPI Reference',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: IdmsColors.onSurface,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _notesController,
                        decoration: InputDecoration(
                          hintText: 'Enter UPI Ref ID, Cheque #, or remarks...',
                          filled: true,
                          fillColor: IdmsColors.surfaceLow,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(color: IdmsColors.outlineVariant),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Full-Width Sticky Primary Bottom Action
          Container(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              MediaQuery.of(context).padding.bottom + 12,
            ),
            decoration: const BoxDecoration(
              color: IdmsColors.surfaceLowest,
              border: Border(top: BorderSide(color: IdmsColors.outlineVariant)),
            ),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                onPressed: (_saving || exceedsDue || maxCollectable <= 0)
                    ? null
                    : () => _saveCollection(maxCollectable),
                style: FilledButton.styleFrom(
                  backgroundColor: IdmsColors.primary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                icon: const Icon(Icons.verified_user_outlined, size: 18),
                label: Text(
                  _saving
                      ? 'Saving Offline...'
                      : maxCollectable <= 0
                          ? 'No Pending Due to Collect'
                          : 'Review & Save Collection',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
