import 'package:drift/drift.dart';

/// Cached assigned Beats for the logged-in salesman
class CachedBeats extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get code => text().nullable()();
  TextColumn get dayOfWeek => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Cached Retailers on assigned Beats (with running balance & credit limits)
class CachedRetailers extends Table {
  TextColumn get id => text()();
  TextColumn get beatId => text()();
  TextColumn get beatName => text()();
  TextColumn get shopName => text()();
  TextColumn get ownerName => text().withDefault(const Constant(''))();
  TextColumn get phone => text().withDefault(const Constant(''))();
  TextColumn get address => text().withDefault(const Constant(''))();
  TextColumn get gstin => text().withDefault(const Constant(''))();
  RealColumn get creditLimit => real().withDefault(const Constant(0))();
  IntColumn get creditDays => integer().withDefault(const Constant(14))();
  RealColumn get currentBalance => real().withDefault(const Constant(0))();
  IntColumn get overdueDays => integer().withDefault(const Constant(0))();
  BoolColumn get isOverdue => boolean().withDefault(const Constant(false))();
  BoolColumn get visitedToday => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Cached Active Products & Available Stock (no purchase_rate ever synced to mobile)
class CachedProducts extends Table {
  TextColumn get id => text()();
  TextColumn get brandId => text()();
  TextColumn get brandName => text()();
  TextColumn get skuCode => text().nullable()();
  TextColumn get name => text()();
  TextColumn get hsnCode => text()();
  RealColumn get gstPercent => real()();
  RealColumn get mrp => real()();
  RealColumn get sellingRate => real()();
  TextColumn get primaryUom => text()();
  TextColumn get secondaryUom => text()();
  IntColumn get conversionFactor => integer()();
  IntColumn get stockAvailableBase => integer().withDefault(const Constant(0))();
  IntColumn get schemeBuyQty => integer().withDefault(const Constant(0))();
  IntColumn get schemeFreeQty => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Cached unpaid invoices per retailer (used for optional bill linking during Collection)
class CachedOpenInvoices extends Table {
  TextColumn get id => text()();
  TextColumn get retailerId => text()();
  TextColumn get invoiceNo => text()();
  TextColumn get invoiceDate => text()();
  RealColumn get balanceDue => real()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Offline-first Sales Orders booked on device (NEVER generates GST invoice numbers)
class LocalOrders extends Table {
  TextColumn get clientTxId => text()();
  TextColumn get retailerId => text()();
  TextColumn get retailerName => text()();
  TextColumn get orderDate => text()();
  RealColumn get estimatedTotal => real()();
  TextColumn get notes => text().withDefault(const Constant(''))();
  TextColumn get syncStatus => text().withDefault(const Constant('PENDING_SYNC'))(); // PENDING_SYNC | SYNCED | FAILED
  TextColumn get lastError => text().nullable()();
  TextColumn get serverOrderId => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get syncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {clientTxId};
}

class LocalOrderItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get orderClientTxId => text().references(LocalOrders, #clientTxId, onDelete: KeyAction.cascade)();
  TextColumn get productId => text()();
  TextColumn get productName => text()();
  TextColumn get uomUsed => text()(); // PRIMARY | SECONDARY
  RealColumn get qty => real()();
  RealColumn get freeQty => real().withDefault(const Constant(0))();
  RealColumn get unitRate => real()();
  RealColumn get lineTotal => real()();
}

/// Offline-first Payment Collections recorded in the field
class LocalPayments extends Table {
  TextColumn get clientTxId => text()();
  TextColumn get retailerId => text()();
  TextColumn get retailerName => text()();
  TextColumn get paymentDate => text()();
  TextColumn get paymentMode => text()(); // Cash | UPI | Cheque | Bank Transfer
  RealColumn get amount => real()();
  TextColumn get referenceNo => text().withDefault(const Constant(''))();
  TextColumn get linkedInvoiceIdsJson => text().withDefault(const Constant('[]'))();
  TextColumn get syncStatus => text().withDefault(const Constant('PENDING_SYNC'))(); // PENDING_SYNC | SYNCED | FAILED
  TextColumn get lastError => text().nullable()();
  TextColumn get serverPaymentId => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get syncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {clientTxId};
}

/// Key-value metadata (last_pull_sync_at, active_salesman_name, territory_code)
class SyncMetadata extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}
