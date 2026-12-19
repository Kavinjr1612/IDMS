import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class ProfileTab extends ConsumerWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(supabaseProvider).auth.currentUser;
    final selectedDay = ref.watch(selectedBeatDayStreamProvider).valueOrNull ?? 'AUTO';
    final effectiveDay = resolveEffectiveBeatDay(selectedDay);
    final todayName = todayWeekdayName();

    final dayOptions = <(String, String)>[
      ('AUTO', 'Auto (Today — $todayName)'),
      ...beatWeekdays.map((d) => (d, d)),
      ('Daily', 'Daily Beats Only'),
      ('ALL', 'All Assigned Beats'),
    ];

    return Column(
      children: [
        Container(
          width: double.infinity,
          color: IdmsColors.deepBlue,
          padding: EdgeInsets.fromLTRB(16, MediaQuery.of(context).padding.top + 14, 16, 14),
          child: const Text(
            'Salesman Profile & Settings',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: IdmsColors.onDeepBlue,
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: IdmsColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: IdmsColors.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Signed In Account',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: IdmsColors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      user?.email ?? 'Offline Cached Session',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: IdmsColors.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Beat Day Override Setting
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: IdmsColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: IdmsColors.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.calendar_today_outlined, size: 18, color: IdmsColors.primary),
                        SizedBox(width: 8),
                        Text(
                          "Today's Beat Day Setting",
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: IdmsColors.onSurface,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Pick a specific day if you want to run Monday’s beat on Tuesday or switch your active route day.',
                      style: TextStyle(
                        fontSize: 13,
                        color: IdmsColors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: dayOptions.map((opt) {
                        final active = selectedDay == opt.$1;
                        return ChoiceChip(
                          label: Text(opt.$2),
                          selected: active,
                          selectedColor: IdmsColors.primaryContainer,
                          labelStyle: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: active
                                ? IdmsColors.onPrimaryContainer
                                : IdmsColors.onSurfaceVariant,
                          ),
                          onSelected: (_) async {
                            await ref.read(databaseProvider).setMeta('selected_beat_day', opt.$1);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text("Today's Beat set to: ${opt.$2}")),
                            );
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      selectedDay == 'ALL'
                          ? 'Currently showing all beats assigned to you.'
                          : selectedDay == 'AUTO'
                              ? 'Currently showing $effectiveDay & Daily beats (Auto).'
                              : 'Override active: showing $effectiveDay & Daily beats.',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: IdmsColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              SizedBox(
                height: 48,
                child: FilledButton.icon(
                  onPressed: () async {
                    final res = await ref.read(syncServiceProvider).morningPullSync();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          res.error != null
                              ? res.error!
                              : 'Beats, all shops & product catalog updated.',
                        ),
                      ),
                    );
                  },
                  style: FilledButton.styleFrom(backgroundColor: IdmsColors.primary),
                  icon: const Icon(Icons.download),
                  label: const Text('Run Morning Pull Sync'),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await ref.read(supabaseProvider).auth.signOut();
                    if (context.mounted) context.go('/login');
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: IdmsColors.error,
                    side: const BorderSide(color: IdmsColors.error),
                  ),
                  icon: const Icon(Icons.logout),
                  label: const Text('Sign Out'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
