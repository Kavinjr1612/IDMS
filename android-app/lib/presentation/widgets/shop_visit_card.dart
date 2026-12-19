import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/local/app_database.dart';

class ShopVisitCard extends StatelessWidget {
  final CachedRetailer shop;
  final bool hasPendingSync;
  final String? routeTag;
  final bool isAssignedBeat;
  final double pendingVerificationAmount;
  final VoidCallback onTakeOrder;
  final VoidCallback onCollect;

  const ShopVisitCard({
    super.key,
    required this.shop,
    required this.hasPendingSync,
    required this.onTakeOrder,
    required this.onCollect,
    this.routeTag,
    this.isAssignedBeat = true,
    this.pendingVerificationAmount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final dueBg = shop.isOverdue ? IdmsColors.errorContainer : IdmsColors.warningContainer;
    final dueFg = shop.isOverdue ? IdmsColors.onErrorContainer : IdmsColors.onWarningContainer;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: IdmsColors.surfaceLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: IdmsColors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      shop.shopName,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: IdmsColors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          size: 16,
                          color: IdmsColors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            shop.address.isNotEmpty
                                ? '${shop.address} • ${shop.beatName}'
                                : shop.beatName,
                            style: const TextStyle(
                              fontSize: 14,
                              color: IdmsColors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: hasPendingSync
                      ? IdmsColors.warningContainer
                      : IdmsColors.successContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  hasPendingSync ? 'Pending Sync' : 'Synced',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: hasPendingSync
                        ? IdmsColors.onWarningContainer
                        : IdmsColors.onSuccessContainer,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: dueBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Due: ${formatINR(shop.currentBalance)}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: dueFg,
                  ),
                ),
              ),
              if (pendingVerificationAmount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: IdmsColors.warningContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Pending Verify: ${formatINR(pendingVerificationAmount)}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: IdmsColors.onWarningContainer,
                    ),
                  ),
                ),
              if (routeTag != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isAssignedBeat
                        ? IdmsColors.primaryContainer
                        : IdmsColors.surfaceHigh,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    routeTag!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isAssignedBeat
                          ? IdmsColors.onPrimaryContainer
                          : IdmsColors.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: onTakeOrder,
                    style: FilledButton.styleFrom(
                      backgroundColor: IdmsColors.primary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.shopping_cart_outlined, size: 18),
                    label: const Text(
                      'Take Order',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: onCollect,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: IdmsColors.success,
                      side: const BorderSide(color: IdmsColors.success, width: 2),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.payments_outlined, size: 18),
                    label: const Text(
                      'Collect',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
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
