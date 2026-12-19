import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/local/app_database.dart';
import '../../data/sync/sync_service.dart';

const List<String> beatWeekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String todayWeekdayName() => beatWeekdays[DateTime.now().weekday - 1];

/// Resolves stored beat day setting ('AUTO', 'ALL', 'Daily', or weekday) to an effective filter label
String resolveEffectiveBeatDay(String setting) {
  if (setting.isEmpty || setting == 'AUTO') {
    return todayWeekdayName();
  }
  return setting;
}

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

/// Saved Beat Day setting ('AUTO', 'Monday'..'Sunday', 'Daily', 'ALL')
final selectedBeatDayStreamProvider = StreamProvider<String>((ref) {
  return ref
      .watch(databaseProvider)
      .watchMeta('selected_beat_day')
      .map((val) => (val == null || val.isEmpty) ? 'AUTO' : val);
});

final pendingSyncCountProvider = Provider<int>((ref) {
  final orders = ref.watch(localOrdersStreamProvider).valueOrNull ?? [];
  final payments = ref.watch(localPaymentsStreamProvider).valueOrNull ?? [];
  final pOrders = orders.where((o) => o.syncStatus == 'PENDING_SYNC').length;
  final pPayments = payments.where((p) => p.syncStatus == 'PENDING_SYNC').length;
  return pOrders + pPayments;
});

final failedSyncCountProvider = Provider<int>((ref) {
  final orders = ref.watch(localOrdersStreamProvider).valueOrNull ?? [];
  final payments = ref.watch(localPaymentsStreamProvider).valueOrNull ?? [];
  final fOrders = orders.where((o) => o.syncStatus == 'FAILED').length;
  final fPayments = payments.where((p) => p.syncStatus == 'FAILED').length;
  return fOrders + fPayments;
});

final serverUnverifiedPaymentsProvider = StreamProvider<Map<String, double>>((ref) {
  return ref.watch(databaseProvider).watchMeta('unverified_payments_json').map((raw) {
    if (raw == null || raw.isEmpty) return <String, double>{};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, (v as num).toDouble()));
    } catch (_) {
      return <String, double>{};
    }
  });
});

/// Total unverified collection amount per retailer (offline PENDING_SYNC + synced RECORDED awaiting Owner confirm)
final unverifiedByRetailerProvider = Provider<Map<String, double>>((ref) {
  final serverMap = ref.watch(serverUnverifiedPaymentsProvider).valueOrNull ?? {};
  final localPays = ref.watch(localPaymentsStreamProvider).valueOrNull ?? [];

  final combined = Map<String, double>.from(serverMap);
  for (final p in localPays) {
    if (p.syncStatus == 'PENDING_SYNC') {
      combined[p.retailerId] = (combined[p.retailerId] ?? 0) + p.amount;
    }
  }
  return combined;
});
