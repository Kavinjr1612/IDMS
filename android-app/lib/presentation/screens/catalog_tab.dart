import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';

class CatalogTab extends ConsumerStatefulWidget {
  const CatalogTab({super.key});

  @override
  ConsumerState<CatalogTab> createState() => _CatalogTabState();
}

class _CatalogTabState extends ConsumerState<CatalogTab> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(productsStreamProvider).valueOrNull ?? [];
    final filtered = products.where((p) {
      if (_query.isEmpty) return true;
      return p.name.toLowerCase().contains(_query.toLowerCase()) ||
          p.brandName.toLowerCase().contains(_query.toLowerCase());
    }).toList();

    return Column(
      children: [
        Container(
          width: double.infinity,
          color: IdmsColors.deepBlue,
          padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 14, 16, 14),
          child: const Text(
            'Cached Product Catalog',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: IdmsColors.onDeepBlue,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            onChanged: (v) => setState(() => _query = v.trim()),
            decoration: const InputDecoration(
              hintText: 'Search SKU or Brand...',
              prefixIcon: Icon(Icons.search),
              filled: true,
              fillColor: IdmsColors.surfaceLowest,
              border: OutlineInputBorder(),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: filtered.length,
            itemBuilder: (context, idx) {
              final p = filtered[idx];
              final stockCount = p.stockAvailableBase;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: IdmsColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: IdmsColors.outlineVariant),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                              color: IdmsColors.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${p.brandName} • HSN ${p.hsnCode} (${p.gstPercent.round()}%)',
                            style: const TextStyle(
                              fontSize: 12,
                              color: IdmsColors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${formatINR(p.sellingRate, decimals: true)} / item',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: IdmsColors.primary,
                          ),
                        ),
                        Text(
                          'Stock: $stockCount ${stockCount == 1 ? 'item' : 'items'}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: stockCount <= 15
                                ? IdmsColors.warning
                                : IdmsColors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
