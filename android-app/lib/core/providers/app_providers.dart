import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/local/app_database.dart';
import '../../data/sync/sync_service.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final supabaseProvider = Provider<SupabaseClient>((ref) {
  return Supabase.instance.client;
});

final syncServiceProvider = Provider<SyncService>((ref) {
  return SyncService(
    db: ref.watch(databaseProvider),
    supabase: ref.watch(supabaseProvider),
  );
});

/// Real device connectivity stream
final deviceConnectivityProvider = StreamProvider<bool>((ref) async* {
  final connectivity = Connectivity();
  final initial = await connectivity.checkConnectivity();
  yield !initial.contains(ConnectivityResult.none);
  await for (final results in connectivity.onConnectivityChanged) {
    yield !results.contains(ConnectivityResult.none);
  }
});

/// Optional manual offline toggle for field testing (defaults to true = follow device)
final manualOnlineOverrideProvider = StateProvider<bool?>((ref) => null);

final isOnlineProvider = Provider<bool>((ref) {
  final override = ref.watch(manualOnlineOverrideProvider);
  if (override != null) return override;
  return ref.watch(deviceConnectivityProvider).valueOrNull ?? true;
});

final beatsStreamProvider = StreamProvider<List<CachedBeat>>((ref) {
  return ref.watch(databaseProvider).watchBeats();
});

final retailersStreamProvider = StreamProvider<List<CachedRetailer>>((ref) {
  return ref.watch(databaseProvider).watchRetailers();
});

final productsStreamProvider = StreamProvider<List<CachedProduct>>((ref) {
  return ref.watch(databaseProvider).watchProducts();
});

final localOrdersStreamProvider = StreamProvider<List<LocalOrder>>((ref) {
  return ref.watch(databaseProvider).watchAllOrders();
});

final localPaymentsStreamProvider = StreamProvider<List<LocalPayment>>((ref) {
  return ref.watch(databaseProvider).watchAllPayments();
});

final pendingSyncCountProvider = Provider<int>((ref) {
  final orders = ref.watch(localOrdersStreamProvider).valueOrNull ?? [];
  final payments = ref.watch(localPaymentsStreamProvider).valueOrNull ?? [];
  final pOrders = orders.where((o) => o.syncStatus == 'PENDING_SYNC').length;
  final pPayments = payments.where((p) => p.syncStatus == 'PENDING_SYNC').length;
  return pOrders + pPayments;
});
