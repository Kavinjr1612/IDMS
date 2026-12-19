import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/error_messages.dart';
import '../local/app_database.dart';

class SyncResult {
  final int ordersSynced;
  final int paymentsSynced;
  final bool pullCompleted;
  final String? error;

  const SyncResult({
    this.ordersSynced = 0,
    this.paymentsSynced = 0,
    this.pullCompleted = false,
    this.error,
  });
}

class SyncService {
  final AppDatabase db;
  final SupabaseClient supabase;

  SyncService({required this.db, required this.supabase});

  /// Morning Pull Sync: downloads assigned Beats, Retailers, Catalog, Stock & Open Invoices into SQLite
  Future<SyncResult> morningPullSync() async {
    try {
      final user = supabase.auth.currentUser;
      if (user == null) {
        return const SyncResult(error: 'Not signed in.');
      }

      final profileRes = await supabase
          .from('profiles')
          .select('full_name, territory_code')
          .eq('id', user.id)
          .maybeSingle();

      if (profileRes != null) {
        await db.setMeta('salesman_name', (profileRes['full_name'] ?? 'Salesman').toString());
        await db.setMeta('territory_code', (profileRes['territory_code'] ?? 'FIELD').toString());
      }

      // Pull assigned beats, all active retailers (for All Shops + Today's Beat), catalog, stock & open invoices
      final results = await Future.wait([
        supabase.from('beats').select('id, name, code, day_of_week, salesman_id').eq('is_active', true),
        supabase.from('retailer_balances_view').select('*').eq('is_active', true),
        supabase.from('products').select('*, brand:brands(id, name)').eq('is_active', true),
        supabase.from('product_batches').select('product_id, qty_available_base').eq('is_active', true),
        supabase
            .from('invoices')
            .select('id, retailer_id, invoice_no, invoice_date, grand_total, paid_amount')
            .eq('status', 'FINAL'),
      ]);

      final allBeatsData = List<Map<String, dynamic>>.from(results[0] as List);
      final beatsData = allBeatsData.where((b) => b['salesman_id'] == user.id).toList();
      final retailersData = List<Map<String, dynamic>>.from(results[1] as List);
      final productsData = List<Map<String, dynamic>>.from(results[2] as List);
      final batchesData = List<Map<String, dynamic>>.from(results[3] as List);
      final invoicesData = List<Map<String, dynamic>>.from(results[4] as List);

      // Pull cross-location beat_retailers links if migration 0004/0005 is applied
      final extraLinksByBeat = <String, List<String>>{};
      try {
        final linksRes = await supabase.from('beat_retailers').select('beat_id, retailer_id');
        for (final row in List<Map<String, dynamic>>.from(linksRes as List)) {
          final bid = row['beat_id'] as String?;
          final rid = row['retailer_id'] as String?;
          if (bid == null || rid == null) continue;
          extraLinksByBeat.putIfAbsent(bid, () => []).add(rid);
        }
      } catch (_) {
        // Ignore if beat_retailers table is not created yet
      }
      await db.setMeta('beat_extra_retailers_json', jsonEncode(extraLinksByBeat));

      // Aggregate available base stock per product across all active batches
      final stockByProduct = <String, int>{};
      for (final b in batchesData) {
        final pid = b['product_id'] as String;
        final qty = (b['qty_available_base'] as num?)?.toInt() ?? 0;
        stockByProduct[pid] = (stockByProduct[pid] ?? 0) + qty;
      }

      final beatsComp = beatsData
          .map(
            (b) => CachedBeatsCompanion.insert(
              id: b['id'] as String,
              name: b['name'] as String,
              code: Value(b['code'] as String?),
              dayOfWeek: Value(b['day_of_week'] as String?),
            ),
          )
          .toList();

      final retailersComp = retailersData
          .map(
            (r) => CachedRetailersCompanion.insert(
              id: r['id'] as String,
              beatId: r['beat_id'] as String,
              beatName: (r['beat_name'] ?? '') as String,
              shopName: r['shop_name'] as String,
              ownerName: Value((r['owner_name'] ?? '') as String),
              phone: Value((r['phone'] ?? '') as String),
              address: Value((r['address'] ?? '') as String),
              gstin: Value((r['gstin'] ?? '') as String),
              creditLimit: Value((r['credit_limit'] as num?)?.toDouble() ?? 0),
              creditDays: Value((r['credit_days'] as num?)?.toInt() ?? 14),
              currentBalance: Value((r['current_balance'] as num?)?.toDouble() ?? 0),
              overdueDays: Value((r['overdue_days'] as num?)?.toInt() ?? 0),
              isOverdue: Value((r['is_overdue'] as bool?) ?? false),
            ),
          )
          .toList();

      final productsComp = productsData.map((p) {
        final brand = p['brand'] as Map<String, dynamic>?;
        final pid = p['id'] as String;
        return CachedProductsCompanion.insert(
          id: pid,
          brandId: p['brand_id'] as String,
          brandName: (brand?['name'] ?? 'General') as String,
          skuCode: Value(p['sku_code'] as String?),
          name: p['name'] as String,
          hsnCode: (p['hsn_code'] ?? '') as String,
          gstPercent: (p['gst_percent'] as num?)?.toDouble() ?? 0,
          mrp: (p['mrp'] as num?)?.toDouble() ?? 0,
          sellingRate: (p['selling_rate'] as num?)?.toDouble() ?? 0,
          primaryUom: (p['primary_uom'] ?? 'Item') as String,
          secondaryUom: (p['secondary_uom'] ?? 'Item') as String,
          conversionFactor: (p['conversion_factor'] as num?)?.toInt() ?? 1,
          stockAvailableBase: Value(stockByProduct[pid] ?? 0),
          schemeBuyQty: Value((p['scheme_buy_qty'] as num?)?.toInt() ?? 0),
          schemeFreeQty: Value((p['scheme_free_qty'] as num?)?.toInt() ?? 0),
        );
      }).toList();

      final openInvoicesComp = <CachedOpenInvoicesCompanion>[];
      for (final inv in invoicesData) {
        final grand = (inv['grand_total'] as num?)?.toDouble() ?? 0;
        final paid = (inv['paid_amount'] as num?)?.toDouble() ?? 0;
        final due = grand - paid;
        if (due > 0.01) {
          openInvoicesComp.add(
            CachedOpenInvoicesCompanion.insert(
              id: inv['id'] as String,
              retailerId: inv['retailer_id'] as String,
              invoiceNo: inv['invoice_no'] as String,
              invoiceDate: inv['invoice_date'].toString(),
              balanceDue: due,
            ),
          );
        }
      }

      await db.replaceMorningSnapshot(
        beats: beatsComp,
        retailers: retailersComp,
        products: productsComp,
        openInvoices: openInvoicesComp,
      );

      await supabase.from('sync_logs').insert({
        'user_id': user.id,
        'direction': 'PULL',
        'records_count': retailersComp.length + productsComp.length,
      });

      return const SyncResult(pullCompleted: true);
    } catch (e) {
      return SyncResult(error: friendlyErrorMessage(e));
    }
  }

  /// Push Sync: uploads all PENDING_SYNC orders & payments idempotently via client_tx_id
  Future<SyncResult> pushPendingRecords() async {
    int ordersSynced = 0;
    int paymentsSynced = 0;
    try {
      final pendingOrders = await db.getPendingOrders();
      for (final ord in pendingOrders) {
        final items = await db.getOrderItems(ord.clientTxId);
        final payload = items
            .map(
              (it) => {
                'product_id': it.productId,
                'uom_used': it.uomUsed,
                'qty': it.qty,
                'free_qty': it.freeQty,
                'unit_rate': it.unitRate,
                'discount_percent': 0,
              },
            )
            .toList();

        final serverId = await supabase.rpc('sync_salesman_order', params: {
          'p_client_tx_id': ord.clientTxId,
          'p_retailer_id': ord.retailerId,
          'p_order_date': ord.orderDate,
          'p_notes': ord.notes,
          'p_items': payload,
        });

        await db.markOrderSynced(ord.clientTxId, serverId.toString());
        ordersSynced++;
      }

      final pendingPayments = await db.getPendingPayments();
      for (final pay in pendingPayments) {
        final invoiceIds = (jsonDecode(pay.linkedInvoiceIdsJson) as List)
            .map((e) => e.toString())
            .toList();

        final serverId = await supabase.rpc('record_payment_with_allocations', params: {
          'p_retailer_id': pay.retailerId,
          'p_payment_mode': pay.paymentMode,
          'p_amount': pay.amount,
          'p_payment_date': pay.paymentDate,
          'p_reference_no': pay.referenceNo,
          'p_notes': '',
          'p_client_tx_id': pay.clientTxId,
          'p_invoice_ids': invoiceIds,
        });

        await db.markPaymentSynced(pay.clientTxId, serverId.toString());
        paymentsSynced++;
      }

      return SyncResult(ordersSynced: ordersSynced, paymentsSynced: paymentsSynced);
    } catch (e) {
      return SyncResult(
        ordersSynced: ordersSynced,
        paymentsSynced: paymentsSynced,
        error: friendlyErrorMessage(e),
      );
    }
  }

  /// Combined Sync Now: Push pending offline items first, then Pull fresh balances/stock
  Future<SyncResult> syncAll() async {
    final pushRes = await pushPendingRecords();
    if (pushRes.error != null) return pushRes;
    final pullRes = await morningPullSync();
    return SyncResult(
      ordersSynced: pushRes.ordersSynced,
      paymentsSynced: pushRes.paymentsSynced,
      pullCompleted: pullRes.pullCompleted,
      error: pullRes.error,
    );
  }
}
