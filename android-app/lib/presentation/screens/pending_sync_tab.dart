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
              ? res.error!
              : 'Uploaded ${res.ordersSynced} orders & ${res.paymentsSynced} collections.',
        ),
      ),
    );
  }

  Future<void> _retryOrder(String clientTxId) async {
    if (_pushing) return;
    await ref.read(databaseProvider).retryOrder(clientTxId);
    await _pushNow();
  }

  Future<void> _discardOrder(String clientTxId, String label) async {
    final ok = await _confirmDiscard('Discard failed order for $label?');
    if (!ok || !mounted) return;
    await ref.read(databaseProvider).discardOrder(clientTxId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Discarded failed order from offline queue.')),
    );
  }

  Future<void> _retryPayment(String clientTxId) async {
    if (_pushing) return;
    await ref.read(databaseProvider).retryPayment(clientTxId);
    await _pushNow();
  }

  Future<void> _discardPayment(String clientTxId, String label) async {
    final ok = await _confirmDiscard('Discard failed collection for $label?');
    if (!ok || !mounted) return;
    await ref.read(databaseProvider).discardPayment(clientTxId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Discarded failed collection from offline queue.')),
    );
  }

  Future<bool> _confirmDiscard(String message) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard Queued Item?'),
        content: Text('$message\n\nThis removes the unsynced entry from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: IdmsColors.error),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return res == true;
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
                    errorText: o.lastError,
                    onRetry: o.syncStatus == 'FAILED' ? () => _retryOrder(o.clientTxId) : null,
                    onDiscard: o.syncStatus == 'FAILED'
                        ? () => _discardOrder(o.clientTxId, o.retailerName)
                        : null,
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
                    errorText: p.lastError,
                    onRetry: p.syncStatus == 'FAILED' ? () => _retryPayment(p.clientTxId) : null,
                    onDiscard: p.syncStatus == 'FAILED'
                        ? () => _discardPayment(p.clientTxId, p.retailerName)
                        : null,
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
  final String? errorText;
  final VoidCallback? onRetry;
  final VoidCallback? onDiscard;

  const _QueueTile({
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.status,
    this.errorText,
    this.onRetry,
    this.onDiscard,
  });

  @override
  Widget build(BuildContext context) {
    final isSynced = status == 'SYNCED';
    final isFailed = status == 'FAILED';
    final badgeBg = isSynced
        ? IdmsColors.successContainer
        : isFailed
            ? IdmsColors.errorContainer
            : IdmsColors.warningContainer;
    final badgeFg = isSynced
        ? IdmsColors.onSuccessContainer
        : isFailed
            ? IdmsColors.onErrorContainer
            : IdmsColors.onWarningContainer;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: IdmsColors.surfaceLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isFailed ? IdmsColors.error : IdmsColors.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(subtitle,
                        style: const TextStyle(
                            fontSize: 12, color: IdmsColors.onSurfaceVariant)),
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
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      status,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: badgeFg,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (isFailed) ...[
            if (errorText != null && errorText!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: IdmsColors.errorContainer,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  errorText!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: IdmsColors.onErrorContainer,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: onDiscard,
                  style: TextButton.styleFrom(foregroundColor: IdmsColors.error),
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('Discard'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: onRetry,
                  style: FilledButton.styleFrom(
                    backgroundColor: IdmsColors.primary,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
