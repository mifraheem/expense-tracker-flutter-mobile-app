import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/formatters.dart';
import '../../../core/motion.dart';
import '../../../core/theme.dart';
import '../../../data/people.dart';
import '../../../data/providers.dart';
import '../../../data/screen_common.dart';
import '../../../data/settings_repo.dart';
import '../../account/data/account_providers.dart';
import '../../backup/ui/reconnect_drive_card.dart';
import '../../groups/data/group_providers.dart';
import '../../notifications/ui/reminder_prompt_card.dart';
import '../../shared/large_title_scaffold.dart';
import '../data/home_providers.dart';
import '../data/email_drafts.dart';
import 'widgets/ask_ai_card.dart';
import 'widgets/home_tiles.dart';
import 'widgets/month_donut.dart';
import 'widgets/recent_activity.dart';
import 'widgets/up_next_section.dart';

/// "Good evening" by the local hour.
String greetingFor(DateTime now) {
  final h = now.hour;
  if (h >= 5 && h < 12) return 'Good morning';
  if (h >= 12 && h < 17) return 'Good afternoon';
  return 'Good evening';
}

/// Home: greeting, the available-balance hero, the 2×2 bento, Up next, this
/// month's donut and recent activity by day.
///
/// The page watches only the name and the clock; every section is its own
/// `ConsumerWidget` and subscribes only to what it renders, so a new record
/// rebuilds the sections that show it rather than the whole scroll view.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(displayNameProvider).trim();
    final greeting = greetingFor(ref.watch(clockProvider)());
    final title = name.isEmpty ? greeting : '$greeting, $name';

    Widget stagger(int i, Widget child) =>
        FadeIn(delay: AppMotion.staggerDelay(i), child: child);

    return LargeTitleScaffold(
      title: title,
      compactTitle: 'Home',
      showBack: false,
      subtitle: const _HeaderSubtitle(),
      onRefresh: () async {
        ref.invalidate(dashboardStatsProvider);
        ref.invalidate(recentRecordsProvider);
        ref.invalidate(peopleLedgerProvider);
        ref.invalidate(weekCashFlowProvider);
        ref.invalidate(emailDraftsProvider);
        await ref.read(dashboardStatsProvider.future);
      },
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          sliver: SliverList.list(
            children: [
              stagger(0, const AskAiCard()),
              const SizedBox(height: AppSpacing.md),
              stagger(1, const HomeTiles()),
              const SizedBox(height: AppSpacing.md),
              const ReconnectDriveCard(),
              const ReminderPromptCard(),
              // On a desktop the right panel shows these two.
              if (!AppLayout.withPanel(context)) ...[
                stagger(2, const UpNextSection()),
                stagger(3, const MonthDonutSection()),
              ],
              stagger(4, const RecentActivitySection()),
            ],
          ),
        ),
      ],
    );
  }
}

/// "Fri 5 Dec · ✓ All synced". The sync half appears only when Groups is on
/// and someone is signed in; it is ink-secondary, never green.
class _HeaderSubtitle extends ConsumerWidget {
  const _HeaderSubtitle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final now = ref.watch(clockProvider)();
    final sync = _syncText(ref);
    final style = AppTextStyles.rowDetail.copyWith(color: p.labelSecondary);
    return Text(
      sync == null ? formatDayHeader(now) : '${formatDayHeader(now)} · $sync',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }

  static String? _syncText(WidgetRef ref) {
    if (!ref.watch(supabaseEnabledProvider) || !ref.watch(isSignedInProvider)) {
      return null;
    }
    final conn = ref.watch(connectivityProvider).valueOrNull;
    final offline =
        conn != null && conn.every((c) => c == ConnectivityResult.none);
    final pending = ref.watch(pendingOpsCountProvider).valueOrNull ?? 0;
    final failed = ref.watch(
      failedOpsProvider.select((f) => f.valueOrNull?.length ?? 0),
    );
    if (offline) return pending == 0 ? 'Offline' : 'Offline · $pending queued';
    if (failed > 0) return 'Sync problem';
    if (pending > 0) return 'Syncing $pending';
    return '✓ All synced';
  }
}
