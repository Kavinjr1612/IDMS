import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/error_messages.dart';
import '../local/app_database.dart';

class SyncResult {
  final int ordersSynced;
  final int paymentsSynced;
  final int failedCount;
  final bool pullCompleted;
  final String? error;

  const SyncResult({
    this.ordersSynced = 0,
    this.paymentsSynced = 0,
    this.failedCount = 0,
    this.pullCompleted = false,
    this.error,
  });
}

abstract class RemoteSyncGateway {
  String? get currentUserId;
  Future<Map<String, dynamic>?> fetchProfile(String userId);
  Future<List<Map<String, dynamic>>> fetchActiveBeats();
  Future<List<Map<String, dynamic>>> fetchActiveRetailerBalances();
  Future<List<Map<String, dynamic>>> fetchActiveProducts();
  Future<List<Map<String, dynamic>>> fetchActiveBatches();
  Future<List<Map<String, dynamic>>> fetchFinalInvoices();
  Future<List<Map<String, dynamic>>> fetchPendingRecordedPayments();
  Future<void> logSyncPull(String userId, int recordsCount);
  Future<String> pushSalesmanOrder(Map<String, dynamic> params);
  Future<String> pushPaymentAllocation(Map<String, dynamic> params);
}

class SupabaseRemoteSyncGateway implements RemoteSyncGateway {
  final SupabaseClient supabase;

  SupabaseRemoteSyncGateway(this.supabase);

  @override
  String? get currentUserId => supabase.auth.currentUser?.id;

  @override
  Future<Map<String, dynamic>?> fetchProfile(String userId) {
    return supabase
        .from('profiles')
        .select('full_name, territory_code')
        .eq('id', userId)
        .maybeSingle();
  }

  @override
  Future<List<Map<String, dynamic>>> fetchActiveBeats() async {
    final res = await supabase
        .from('beats')
        .select('id, name, code, day_of_week, salesman_id')
        .eq('is_active', true);
    return List<Map<String, dynamic>>.from(res as List);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchActiveRetailerBalances() async {
    final res = await supabase.from('retailer_balances_view').select('*').eq('is_active', true);
    return List<Map<String, dynamic>>.from(res as List);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchActiveProducts() async {
    final res = await supabase
        .from('products')
        .select('*, brand:brands(id, name)')
        .eq('is_active', true);
    return List<Map<String, dynamic>>.from(res as List);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchActiveBatches() async {
    final res = await supabase
        .from('product_batches')
        .select('product_id, qty_available_base')
        .eq('is_active', true);
    return List<Map<String, dynamic>>.from(res as List);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchFinalInvoices() async {
    final res = await supabase
        .from('invoices')
        .select('id, retailer_id, invoice_no, invoice_date, grand_total, paid_amount')
        .eq('status', 'FINAL');
    return List<Map<String, dynamic>>.from(res as List);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchPendingRecordedPayments() async {
    final res = await supabase
        .from('payments')
        .select('retailer_id, amount')
        .eq('status', 'RECORDED');
    return List<Map<String, dynamic>>.from(res as List);
  }

  @override
  Future<void> logSyncPull(String userId, int recordsCount) async {
    await supabase.from('sync_logs').insert({
      'user_id': userId,
      'direction': 'PULL',
      'records_count': recordsCount,
    });
  }

  @override
  Future<String> pushSalesmanOrder(Map<String, dynamic> params) async {
    final serverId = await supabase.rpc('sync_salesman_order', params: params);
    return serverId.toString();
  }

  @override
  Future<String> pushPaymentAllocation(Map<String, dynamic> params) async {
    final serverId = await supabase.rpc('record_payment_with_allocations', params: params);
    return serverId.toString();
  }
}

class SyncService {
  final AppDatabase db;
  final RemoteSyncGateway gateway;
  Future<SyncResult>? _activePushFuture;

  SyncService({
    required this.db,
    SupabaseClient? supabase,
    RemoteSyncGateway? gateway,
  }) : gateway = gateway ?? SupabaseRemoteSyncGateway(supabase ?? Supabase.instance.client);

  /// Morning Pull Sync: downloads assigned Beats, all active Retailers, Catalog, Stock & Open Invoices into SQLite
  Future<SyncResult> morningPullSync() async {
    try {
      final userId = gateway.currentUserId;
      if (userId == null) {
        return const SyncResult(error: 'Not signed in.');
      }

      final profileRes = await gateway.fetchProfile(userId);
      if (profileRes != null) {
        await db.setMeta('salesman_name', (profileRes['full_name'] ?? 'Salesman').toString());
        await db.setMeta('territory_code', (profileRes['territory_code'] ?? 'FIELD').toString());
      }

      final results = await Future.wait([
        gateway.fetchActiveBeats(),
        gateway.fetchActiveRetailerBalances(),
        gateway.fetchActiveProducts(),
        gateway.fetchActiveBatches(),
        gateway.fetchFinalInvoices(),
      ]);

      final allBeatsData = results[0];
      final beatsData = allBeatsData.where((b) => b['salesman_id'] == userId).toList();
      final retailersData = results[1];
      final productsData = results[2];
      final batchesData = results[3];
      final invoicesData = results[4];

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

      // Track synced collections still awaiting Owner verification
      final unverifiedByRetailer = <String, double>{};
      try {
        final recordedRes = await gateway.fetchPendingRecordedPayments();
        for (final p in recordedRes) {
          final rid = p['retailer_id'] as String?;
          final amt = (p['amount'] as num?)?.toDouble() ?? 0;
          if (rid == null || amt <= 0) continue;
          unverifiedByRetailer[rid] = (unverifiedByRetailer[rid] ?? 0) + amt;
        }
      } catch (_) {
        // Ignore if payments query is unavailable
      }
      await db.setMeta('unverified_payments_json', jsonEncode(unverifiedByRetailer));

      await gateway.logSyncPull(userId, retailersComp.length + productsComp.length);
      return const SyncResult(pullCompleted: true);
    } catch (e) {
      return SyncResult(error: friendlyErrorMessage(e));
    }
  }

  /// Push Sync: uploads all PENDING_SYNC orders & payments idempotently via client_tx_id
  Future<SyncResult> pushPendingRecords() {
    if (_activePushFuture != null) {
      return _activePushFuture!;
    }
    final future = _runPushPendingRecords().whenComplete(() {
      _activePushFuture = null;
    });
    _activePushFuture = future;
    return future;
  }

  bool _isNetworkError(Object error) {
    if (error is SocketException) return true;
    final lower = error.toString().toLowerCase();
    return lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('connection dropped') ||
        lower.contains('timed out') ||
        lower.contains('clientexception') ||
        lower.contains('failed to fetch') ||
        lower.contains('networkerror');
  }

  Future<SyncResult> _runPushPendingRecords() async {
    int ordersSynced = 0;
    int paymentsSynced = 0;
    int failedCount = 0;
    String? lastFailure;

    final pendingOrders = await db.getPendingOrders();
    for (final ord in pendingOrders) {
      try {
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

        final serverId = await gateway.pushSalesmanOrder({
          'p_client_tx_id': ord.clientTxId,
          'p_retailer_id': ord.retailerId,
          'p_order_date': ord.orderDate,
          'p_notes': ord.notes,
          'p_items': payload,
        });

        await db.markOrderSynced(ord.clientTxId, serverId);
        ordersSynced++;
      } catch (e) {
        final msg = friendlyErrorMessage(e);
        if (_isNetworkError(e)) {
          return SyncResult(
            ordersSynced: ordersSynced,
            paymentsSynced: paymentsSynced,
            failedCount: failedCount,
            error: msg,
          );
        }
        await db.markOrderFailed(ord.clientTxId, msg);
        failedCount++;
        lastFailure = msg;
      }
    }

    final pendingPayments = await db.getPendingPayments();
    for (final pay in pendingPayments) {
      try {
        final invoiceIds = (jsonDecode(pay.linkedInvoiceIdsJson) as List)
            .map((e) => e.toString())
            .toList();

        final serverId = await gateway.pushPaymentAllocation({
          'p_retailer_id': pay.retailerId,
          'p_payment_mode': pay.paymentMode,
          'p_amount': pay.amount,
          'p_payment_date': pay.paymentDate,
          'p_reference_no': pay.referenceNo,
          'p_notes': '',
          'p_client_tx_id': pay.clientTxId,
          'p_invoice_ids': invoiceIds,
        });

        await db.markPaymentSynced(pay.clientTxId, serverId);
        paymentsSynced++;
      } catch (e) {
        final msg = friendlyErrorMessage(e);
        if (_isNetworkError(e)) {
          return SyncResult(
            ordersSynced: ordersSynced,
            paymentsSynced: paymentsSynced,
            failedCount: failedCount,
            error: msg,
          );
        }
        await db.markPaymentFailed(pay.clientTxId, msg);
        failedCount++;
        lastFailure = msg;
      }
    }

    return SyncResult(
      ordersSynced: ordersSynced,
      paymentsSynced: paymentsSynced,
      failedCount: failedCount,
      error: failedCount > 0 ? '$failedCount item(s) failed: $lastFailure' : null,
    );
  }

  /// Combined Sync Now: Push pending offline items first, then Pull fresh balances/stock
  Future<SyncResult> syncAll() async {
    final pushRes = await pushPendingRecords();
    if (pushRes.error != null && pushRes.failedCount == 0) return pushRes;
    final pullRes = await morningPullSync();
    return SyncResult(
      ordersSynced: pushRes.ordersSynced,
      paymentsSynced: pushRes.paymentsSynced,
      failedCount: pushRes.failedCount,
      pullCompleted: pullRes.pullCompleted,
      error: pushRes.error ?? pullRes.error,
    );
  }
}
