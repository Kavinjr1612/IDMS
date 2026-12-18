import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';

class PendingSyncTab extends ConsumerStatefulWidget {
  const PendingSyncTab({super.key});

  @override
  ConsumerState<PendingSyncTab> createState() => _PendingSyncTabState();
}

class _PendingSyncTabState extends ConsumerState<PendingSyncTab> {
  bool _pushing = false;

  Future<void> _pushNow() async {
    if (_pushing) return;
    setState(() => _pushing = true);
    final res = await ref.read(syncServiceProvider).pushPendingRecords();
    if (!mounted) return;
    setState(() => _pushing = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.error != null
              ? 'Push error: ${res.error}'
              : 'Uploaded ${res.ordersSynced} orders & ${res.paymentsSynced} collections.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final orders = ref.watch(localOrdersStreamProvider).valueOrNull ?? [];
    final payments = ref.watch(localPaymentsStreamProvider).valueOrNull ?? [];

    return Column(
      children: [
        Container(
          width: double.infinity,
          color: IdmsColors.deepBlue,
          padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 14, 16, 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Offline Sync Queue',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: IdmsColors.onDeepBlue,
                ),
              ),
              FilledButton.icon(
                onPressed: _pushing ? null : _pushNow,
                style: FilledButton.styleFrom(backgroundColor: IdmsColors.success),
                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: Text(_pushing ? 'Pushing...' : 'Push All'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Field Orders',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (orders.isEmpty)
                const Text('No orders recorded on this device.',
                    style: TextStyle(color: IdmsColors.onSurfaceVariant))
              else
                ...orders.map(
                  (o) => _QueueTile(
                    title: o.retailerName,
                    subtitle: 'Order • ${o.orderDate}',
                    amount: formatINR(o.estimatedTotal),
                    status: o.syncStatus,
                  ),
                ),
              const SizedBox(height: 20),
              const Text(
                'Payment Collections',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (payments.isEmpty)
                const Text('No collections recorded on this device.',
                    style: TextStyle(color: IdmsColors.onSurfaceVariant))
              else
                ...payments.map(
                  (p) => _QueueTile(
                    title: p.retailerName,
                    subtitle: '${p.paymentMode} • ${p.paymentDate}',
                    amount: formatINR(p.amount),
                    status: p.syncStatus,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _QueueTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final String amount;
  final String status;

  const _QueueTile({
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.status,
  });

  @override
  Widget build(BuildContext context) {
    final isSynced = status == 'SYNCED';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: IdmsColors.surfaceLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: IdmsColors.outlineVariant),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(subtitle,
                    style: const TextStyle(fontSize: 12, color: IdmsColors.onSurfaceVariant)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(amount, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: isSynced ? IdmsColors.successContainer : IdmsColors.warningContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  isSynced ? 'SYNCED' : 'PENDING_SYNC',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isSynced
                        ? IdmsColors.onSuccessContainer
                        : IdmsColors.onWarningContainer,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
