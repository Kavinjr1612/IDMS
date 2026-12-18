import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    CachedBeats,
    CachedRetailers,
    CachedProducts,
    CachedOpenInvoices,
    LocalOrders,
    LocalOrderItems,
    LocalPayments,
    SyncMetadata,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  @override
  int get schemaVersion => 1;

  // --- Metadata Helpers ---
  Future<String?> getMeta(String key) async {
    final row = await (select(syncMetadata)..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setMeta(String key, String value) async {
    await into(syncMetadata).insertOnConflictUpdate(
      SyncMetadataCompanion(key: Value(key), value: Value(value)),
    );
  }

  // --- Morning Pull Atomic Replace ---
  Future<void> replaceMorningSnapshot({
    required List<CachedBeatsCompanion> beats,
    required List<CachedRetailersCompanion> retailers,
    required List<CachedProductsCompanion> products,
    required List<CachedOpenInvoicesCompanion> openInvoices,
  }) async {
    await transaction(() async {
      await delete(cachedBeats).go();
      await delete(cachedRetailers).go();
      await delete(cachedProducts).go();
      await delete(cachedOpenInvoices).go();

      await batch((b) {
        b.insertAll(cachedBeats, beats);
        b.insertAll(cachedRetailers, retailers);
        b.insertAll(cachedProducts, products);
        b.insertAll(cachedOpenInvoices, openInvoices);
      });

      await setMeta('last_pull_sync_at', DateTime.now().toUtc().toIso8601String());
    });
  }

  // --- Beat & Shop Queries ---
  Stream<List<CachedBeat>> watchBeats() => select(cachedBeats).watch();

  Stream<List<CachedRetailer>> watchRetailers() =>
      (select(cachedRetailers)..orderBy([(t) => OrderingTerm.asc(t.shopName)])).watch();

  Future<CachedRetailer?> getRetailer(String id) =>
      (select(cachedRetailers)..where((t) => t.id.equals(id))).getSingleOrNull();

  // --- Product Catalog ---
  Stream<List<CachedProduct>> watchProducts() =>
      (select(cachedProducts)..orderBy([(t) => OrderingTerm.asc(t.name)])).watch();

  Future<List<CachedOpenInvoice>> getOpenInvoicesForRetailer(String retailerId) =>
      (select(cachedOpenInvoices)
            ..where((t) => t.retailerId.equals(retailerId))
            ..orderBy([(t) => OrderingTerm.asc(t.invoiceDate)]))
          .get();

  // --- Offline Order Booking ---
  Future<void> saveOfflineOrder({
    required LocalOrdersCompanion order,
    required List<LocalOrderItemsCompanion> items,
    required String retailerId,
  }) async {
    await transaction(() async {
      await into(localOrders).insert(order);
      await batch((b) {
        b.insertAll(localOrderItems, items);
      });
      await (update(cachedRetailers)..where((t) => t.id.equals(retailerId)))
          .write(const CachedRetailersCompanion(visitedToday: Value(true)));
    });
  }

  // --- Offline Payment Collection ---
  Future<void> saveOfflinePayment({
    required LocalPaymentsCompanion payment,
    required String retailerId,
    required double paidAmount,
  }) async {
    await transaction(() async {
      await into(localPayments).insert(payment);
      final r = await getRetailer(retailerId);
      if (r != null) {
        final nextBal = (r.currentBalance - paidAmount).clamp(0.0, double.infinity);
        await (update(cachedRetailers)..where((t) => t.id.equals(retailerId))).write(
          CachedRetailersCompanion(
            currentBalance: Value(nextBal),
            visitedToday: const Value(true),
          ),
        );
      }
    });
  }

  // --- Pending Sync Queries ---
  Future<List<LocalOrder>> getPendingOrders() =>
      (select(localOrders)..where((t) => t.syncStatus.equals('PENDING_SYNC'))).get();

  Future<List<LocalOrderItem>> getOrderItems(String orderClientTxId) =>
      (select(localOrderItems)..where((t) => t.orderClientTxId.equals(orderClientTxId))).get();

  Future<List<LocalPayment>> getPendingPayments() =>
      (select(localPayments)..where((t) => t.syncStatus.equals('PENDING_SYNC'))).get();

  Stream<List<LocalOrder>> watchAllOrders() =>
      (select(localOrders)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).watch();

  Stream<List<LocalPayment>> watchAllPayments() =>
      (select(localPayments)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).watch();

  Future<void> markOrderSynced(String clientTxId, String serverOrderId) async {
    await (update(localOrders)..where((t) => t.clientTxId.equals(clientTxId))).write(
      LocalOrdersCompanion(
        syncStatus: const Value('SYNCED'),
        serverOrderId: Value(serverOrderId),
        syncedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  Future<void> markPaymentSynced(String clientTxId, String serverPaymentId) async {
    await (update(localPayments)..where((t) => t.clientTxId.equals(clientTxId))).write(
      LocalPaymentsCompanion(
        syncStatus: const Value('SYNCED'),
        serverPaymentId: Value(serverPaymentId),
        syncedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'idms_field_offline.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
