import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idms_salesman_app/data/local/app_database.dart';
import 'package:idms_salesman_app/data/sync/sync_service.dart';

class FakeRemoteSyncGateway implements RemoteSyncGateway {
  bool online = false;
  int orderRpcCalls = 0;
  int paymentRpcCalls = 0;
  final List<String> receivedOrderTxIds = [];
  final Map<String, String> serverIdsByTxId = {};

  @override
  String? get currentUserId => 'salesman-test-1';

  @override
  Future<Map<String, dynamic>?> fetchProfile(String userId) async {
    if (!online) throw Exception('Failed to fetch: offline');
    return {'full_name': 'Test Salesman', 'territory_code': 'E2E'};
  }

  @override
  Future<List<Map<String, dynamic>>> fetchActiveBeats() async => [
        {
          'id': 'beat-1',
          'name': 'Monday Market',
          'code': 'MM-01',
          'day_of_week': 'Monday',
          'salesman_id': 'salesman-test-1',
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchActiveRetailerBalances() async => [
        {
          'id': 'ret-1',
          'beat_id': 'beat-1',
          'beat_name': 'Monday Market',
          'shop_name': 'Patel Kirana',
          'owner_name': 'Mahesh',
          'phone': '9999999999',
          'address': 'Main Road',
          'gstin': '',
          'credit_limit': 50000,
          'credit_days': 14,
          'current_balance': 500,
          'overdue_days': 0,
          'is_overdue': false,
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchActiveProducts() async => [
        {
          'id': 'prod-1',
          'brand_id': 'brand-1',
          'brand': {'id': 'brand-1', 'name': 'Tata Consumer'},
          'sku_code': 'TS-1KG',
          'name': 'Tata Salt 1kg',
          'hsn_code': '2501',
          'gst_percent': 5,
          'mrp': 28,
          'selling_rate': 24,
          'primary_uom': 'Item',
          'secondary_uom': 'Item',
          'conversion_factor': 1,
          'scheme_buy_qty': 0,
          'scheme_free_qty': 0,
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchActiveBatches() async => [
        {'product_id': 'prod-1', 'qty_available_base': 100},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchFinalInvoices() async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchPendingRecordedPayments() async => [];

  @override
  Future<void> logSyncPull(String userId, int recordsCount) async {}

  @override
  Future<String> pushSalesmanOrder(Map<String, dynamic> params) async {
    if (!online) throw Exception('NetworkError: connection dropped');
    orderRpcCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final txId = params['p_client_tx_id'] as String;
    receivedOrderTxIds.add(txId);
    return serverIdsByTxId.putIfAbsent(txId, () => 'srv-order-${receivedOrderTxIds.length}');
  }

  @override
  Future<String> pushPaymentAllocation(Map<String, dynamic> params) async {
    if (!online) throw Exception('NetworkError: connection dropped');
    paymentRpcCalls++;
    final txId = params['p_client_tx_id'] as String;
    return serverIdsByTxId.putIfAbsent(txId, () => 'srv-pay-$paymentRpcCalls');
  }
}

void main() {
  late AppDatabase db;
  late FakeRemoteSyncGateway gateway;
  late SyncService syncService;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    gateway = FakeRemoteSyncGateway();
    syncService = SyncService(db: db, gateway: gateway);

    // Seed initial morning pull snapshot while online
    gateway.online = true;
    final pullRes = await syncService.morningPullSync();
    expect(pullRes.pullCompleted, isTrue);
  });

  tearDown(() async {
    await db.close();
  });

  test('saves order offline as PENDING_SYNC, pushes when online, and prevents duplicate sync on double tap', () async {
    // 1. Go offline and save an order locally in SQLite
    gateway.online = false;
    const txId = '11111111-1111-4111-8111-111111111111';

    await db.saveOfflineOrder(
      order: LocalOrdersCompanion.insert(
        clientTxId: txId,
        retailerId: 'ret-1',
        retailerName: 'Patel Kirana',
        orderDate: '2026-12-19',
        estimatedTotal: 600,
        notes: const Value('Offline test order'),
      ),
      items: [
        LocalOrderItemsCompanion.insert(
          orderClientTxId: txId,
          productId: 'prod-1',
          productName: 'Tata Salt 1kg',
          uomUsed: 'PRIMARY',
          qty: 25,
          freeQty: const Value(0),
          unitRate: 24,
          lineTotal: 600,
        ),
      ],
      retailerId: 'ret-1',
    );

    // Verify local SQLite state offline: PENDING_SYNC + stock immediately deducted (100 - 25 = 75)
    final pendingBefore = await db.getPendingOrders();
    expect(pendingBefore, hasLength(1));
    expect(pendingBefore.first.syncStatus, 'PENDING_SYNC');

    final prodAfterOrder = (await db.watchProducts().first).first;
    expect(prodAfterOrder.stockAvailableBase, 75);

    // Attempting push while offline fails gracefully without losing PENDING_SYNC
    final offlinePush = await syncService.pushPendingRecords();
    expect(offlinePush.error, isNotNull);
    expect(gateway.orderRpcCalls, 0);
    expect(await db.getPendingOrders(), hasLength(1));

    // 2. Come back online and tap "Sync" twice concurrently (double-tap simulation)
    gateway.online = true;
    final results = await Future.wait([
      syncService.pushPendingRecords(),
      syncService.pushPendingRecords(),
    ]);

    expect(results[0].error, isNull);
    expect(results[1].error, isNull);
    expect(gateway.orderRpcCalls, 1);
    expect(gateway.receivedOrderTxIds, [txId]);

    // 3. Tapping "Sync" again sequentially after sync does NOT re-upload the order
    final thirdPush = await syncService.pushPendingRecords();
    expect(thirdPush.ordersSynced, 0);
    expect(gateway.orderRpcCalls, 1);

    // Verify local SQLite queue is now empty (marked SYNCED)
    expect(await db.getPendingOrders(), isEmpty);
    final allOrders = await db.watchAllOrders().first;
    expect(allOrders.single.syncStatus, 'SYNCED');
    expect(allOrders.single.serverOrderId, 'srv-order-1');
  });

  test('offline payment collection keeps official shop Due unchanged until owner verification',
      () async {
    const payTxId = '22222222-2222-4222-8222-222222222222';
    final before = await db.getRetailer('ret-1');
    expect(before!.currentBalance, 500);

    await db.saveOfflinePayment(
      payment: LocalPaymentsCompanion.insert(
        clientTxId: payTxId,
        retailerId: 'ret-1',
        retailerName: 'Patel Kirana',
        paymentDate: '2026-12-19',
        paymentMode: 'Cash',
        amount: 300,
      ),
      retailerId: 'ret-1',
      paidAmount: 300,
    );

    final after = await db.getRetailer('ret-1');
    expect(after!.currentBalance, 500); // Official Due must remain unchanged until Owner confirms
    expect(after.visitedToday, isTrue);
  });
}
