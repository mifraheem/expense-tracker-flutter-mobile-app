import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/currency.dart';
import '../../../../core/money_input.dart';
import '../../../../core/motion.dart';
import '../../../../core/formatters.dart';
import '../../../../core/haptics.dart';
import '../../../../core/hero.dart';
import '../../../../core/icons.dart';
import '../../../../core/theme.dart';
import '../../../../core/widgets/rolling_money.dart' show kHiddenAmountMask;
import '../../../../data/database.dart';
import '../../../../data/providers.dart';
import '../../../../data/screen_common.dart';
import '../../../../data/settings_repo.dart';
import '../../../records/ui/add_record_sheet.dart';
import '../../../records/ui/record_form_page.dart';
import '../../../shared/app_dialogs.dart';
import '../../../shared/app_list_row.dart';
import '../../../shared/category_glyph.dart';
import '../../../shared/empty_state.dart';
import '../../../shared/grouped_section.dart';
import '../../../shared/island/island.dart';
import '../../../shared/loading.dart';
import '../../../shared/section_header.dart';
import '../../data/email_drafts.dart';
import '../home_nav.dart';
import 'up_next_section.dart' show SeeAllLink;

/// The latest records (`recentRecordsProvider`, 8), one grouped card per day.
class RecentActivitySection extends ConsumerWidget {
  const RecentActivitySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentRecordsProvider);
    final remoteDrafts = ref.watch(emailDraftsProvider).valueOrNull ?? const [];
    final local = kIsWeb && remoteDrafts.isNotEmpty ? ref.watch(savedDraftIdsProvider).valueOrNull : const <String>{};
    final drafts = [
      if (local != null)
        for (final draft in remoteDrafts)
          if (!local.contains(draft.id)) draft,
    ];
    final now = ref.watch(clockProvider)();
    final p = context.palette;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.xs, 0, AppSpacing.xs, 0),
      child: SectionHeader(
        'Recent activity',
        trailing: recent.valueOrNull?.isNotEmpty == true
            ? SeeAllLink(onTap: () => openActivity(context, ref))
            : null,
      ),
    );

    final Widget body = recent.when(
      loading: () => const DelayedVisible(child: SkeletonRows(rows: 4)),
      error: (_, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Text(
          "Couldn't load recent activity. Pull to retry.",
          style: AppTextStyles.rowDetail.copyWith(color: p.labelSecondary),
        ),
      ),
      data: (items) {
        if (items.isEmpty && drafts.isNotEmpty) return const SizedBox.shrink();
        if (items.isEmpty) {
          return EmptyState(
            illustration: 'assets/illustrations/track.svg',
            boxed: true,
            compact: true,
            title: 'Nothing tracked yet',
            message: 'Log an expense or income to get started.',
            actionLabel: 'Add first record',
            onAction: () => openAddRecordSheet(context),
          );
        }
        final days = <DateTime, List<RecordRow>>{};
        for (final r in items) {
          (days[dayOf(r.occurredAt)] ??= []).add(r);
        }
        final today = dayOf(now);
        return HeroScope(
          name: 'home',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final e in days.entries)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: GroupedSection(
                    margin: EdgeInsets.zero,
                    header: _dayLabel(e.key, today),
                    children: [
                      for (final r in e.value)
                        HomeRecordRow(key: ValueKey(r.id), record: r),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (drafts.isNotEmpty) _DraftsSection(drafts: drafts),
          body,
        ],
      ),
    );
  }

  static String _dayLabel(DateTime day, DateTime today) {
    final diff = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(DateTime.utc(day.year, day.month, day.day)).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return formatDayHeader(day);
  }
}

/// One record as a grouped row. The sign follows cash direction: income and
/// money borrowed came in ("+"), expenses and money lent went out ("−").
/// Only income is green; borrowed cash is in hand but is a debt, so ink.
class HomeRecordRow extends ConsumerWidget {
  const HomeRecordRow({super.key, required this.record});
  final RecordRow record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final r = record;
    final currency = ref.watch(currencyProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    final isLoan =
        r.type == RecordType.loanGiven || r.type == RecordType.loanTaken;
    final catId = r.categoryId;
    final catName = (isLoan || catId == null)
        ? null
        : ref.watch(categoryMapProvider.select((m) => m[catId]))?.name;

    final title = isLoan
        ? (r.counterparty?.trim().isNotEmpty == true
              ? r.counterparty!.trim()
              : (r.type == RecordType.loanTaken ? 'Loan taken' : 'Loan given'))
        : (r.description?.trim().isNotEmpty == true
              ? r.description!.trim()
              : (r.type == RecordType.expense ? 'Expense' : 'Income'));
    final detail = switch (r.type) {
      RecordType.loanGiven => 'You lent',
      RecordType.loanTaken => 'You borrowed',
      _ => [
        catName ?? (r.type == RecordType.income ? 'Income' : 'Uncategorised'),
        if (r.groupExpenseId != null) 'Group split',
      ].join(' · '),
    };
    final cashIn =
        r.type == RecordType.income || r.type == RecordType.loanTaken;
    final money = formatMoney(r.amountMinor, currency);
    final amount = hidden ? kHiddenAmountMask : '${cashIn ? '+' : '−'} $money';

    final heroTag = HeroTags.record(HeroScope.maybeOf(context), r.id);
    final IconData? icon = switch (r.type) {
      RecordType.loanGiven => AppIcons.loanGiven,
      RecordType.loanTaken => AppIcons.loanTaken,
      _ =>
        catName == null
            ? (r.type == RecordType.expense
                  ? AppIcons.expense
                  : AppIcons.income)
            : null,
    };

    return AppListRow(
      leading: MaybeHero(
        tag: heroTag,
        child: CategoryGlyph(name: catName, icon: icon),
      ),
      title: title,
      detail: detail,
      amount: amount,
      amountColor: r.type == RecordType.income ? p.positive : p.label,
      semanticLabel:
          '$title, $detail, ${hidden ? 'amount hidden' : '${cashIn ? 'plus' : 'minus'} $money'}',
      onTap: () {
        AppHaptics.light();
        openRecordForm(context, type: r.type, existing: r);
      },
    );
  }
}

/// Entries the email agent drafted, first in Recent activity until the user
/// adds a purpose. They are not records and count in no total.
class _DraftsSection extends ConsumerWidget {
  const _DraftsSection({required this.drafts});
  final List<EmailDraft> drafts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final currency = ref.watch(currencyProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: GroupedSection(
        margin: EdgeInsets.zero,
        header: 'From email · add a purpose',
        children: [
          for (final d in drafts)
            if (d.isNotice)
              _DraftSwipe(
                key: ValueKey(d.id),
                onDismiss: () => _confirmDismiss(context, ref, d),
                builder: (toggle) => AppListRow(
                  leading: const CategoryGlyph(icon: AppIcons.info),
                  title: d.merchant,
                  detail: [
                    formatDraftDateTime(d.receivedAt),
                    d.note ?? 'Tap to dismiss',
                  ].join(' · '),
                  showChevron: true,
                  onTap: () => _dismiss(context, ref, d),
                  onLongPress: toggle,
                ),
              )
            else
              _DraftSwipe(
                key: ValueKey(d.id),
                onDismiss: () => _confirmDismiss(context, ref, d),
                builder: (toggle) => AppListRow(
                  leading: const CategoryGlyph(icon: AppIcons.mail),
                  title: d.merchant,
                  detail: [
                    d.suggestedCategory ?? 'Needs a purpose',
                    if (d.account != null) d.account!,
                  ].join(' · '),
                  amount: hidden
                      ? kHiddenAmountMask
                      : d.foreignCurrency != null
                      ? '${d.cashIn ? '+' : '−'} ${d.foreignCurrency} ${minorToInputText(d.amountMinor, currency)}'
                      : '${d.cashIn ? '+' : '−'} ${formatMoney(d.amountMinor, currency)}',
                  amountColor: d.cashIn ? p.positive : p.label,
                  amountDetail: formatDraftDateTime(d.receivedAt),
                  showChevron: true,
                  semanticLabel: 'Draft from email, ${d.merchant}',
                  onTap: () => _review(context, ref, d),
                  onLongPress: toggle,
                ),
              ),
        ],
      ),
    );
  }
}

/// Opens the usual record form, filled in from the draft. Saving it marks
/// the draft done; closing the form leaves the draft for later.
void _review(BuildContext context, WidgetRef ref, EmailDraft d) {
  AppHaptics.light();
  final container = ProviderScope.containerOf(context, listen: false);
  openRecordForm(
    context,
    type: d.cashIn ? RecordType.income : RecordType.expense,
    prefill: RecordPrefill(
      amountMinor: d.amountMinor,
      note: d.merchant,
      occurredAt: d.occurredAt ?? d.receivedAt,
      draftCreatedAt: d.receivedAt,
      categoryName: d.suggestedCategory,
      emailDraftId: kIsWeb ? d.id : null,
      onSaved: kIsWeb ? null : () => setDraftStatus(container, d.id, 'done'),
    ),
  );
}

Future<void> _confirmDismiss(
  BuildContext context,
  WidgetRef ref,
  EmailDraft d,
) async {
  final ok = await confirmDestructive(
    context,
    title: 'Dismiss this draft?',
    message: 'It is removed and never added to your records.',
    confirmLabel: 'Dismiss',
  );
  if (ok && context.mounted) _dismiss(context, ref, d);
}

/// A draft row that slides left (drag, or long-press) to show a Dismiss
/// button on its right. Tapping the row while open closes it.
class _DraftSwipe extends StatefulWidget {
  const _DraftSwipe({
    super.key,
    required this.builder,
    required this.onDismiss,
  });

  /// Builds the row; `toggle` opens or closes it (wire it to long-press).
  final Widget Function(VoidCallback toggle) builder;
  final VoidCallback onDismiss;

  @override
  State<_DraftSwipe> createState() => _DraftSwipeState();
}

class _DraftSwipeState extends State<_DraftSwipe>
    with SingleTickerProviderStateMixin {
  static const double _width = AppSpacing.tapTarget * 1.5;
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: AppMotion.med,
  );

  void _to(double v) => _c.animateTo(v, curve: AppMotion.enter);

  void _toggle() {
    AppHaptics.light();
    _to(_c.value > 0.5 ? 0 : 1);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (e) =>
          _c.value = (_c.value - e.primaryDelta! / _width).clamp(0.0, 1.0),
      onHorizontalDragEnd: (e) =>
          _to((e.primaryVelocity ?? 0) < -300 || _c.value > 0.5 ? 1 : 0),
      child: Stack(
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: _width,
                child: IconButton(
                  tooltip: 'Dismiss',
                  onPressed: () {
                    _to(0);
                    widget.onDismiss();
                  },
                  icon: Icon(
                    AppIcons.delete,
                    size: AppIconSize.md,
                    color: p.negative,
                  ),
                ),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _c,
            builder: (context, child) => Transform.translate(
              offset: Offset(-_width * _c.value, 0),
              child: child,
            ),
            child: ColoredBox(
              color: p.card,
              child: Stack(
                children: [
                  widget.builder(_toggle),
                  // While open, a tap anywhere on the row closes it.
                  AnimatedBuilder(
                    animation: _c,
                    builder: (context, _) => _c.value > 0
                        ? Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _to(0),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void _dismiss(BuildContext context, WidgetRef ref, EmailDraft d) {
  AppHaptics.light();
  final container = ProviderScope.containerOf(context, listen: false);
  setDraftStatus(container, d.id, 'dismissed');
  ref.read(islandProvider.notifier).showInfo(AppIcons.mail, 'Draft dismissed');
}
