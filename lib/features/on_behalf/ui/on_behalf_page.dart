import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/currency.dart';
import '../../../core/formatters.dart';
import '../../../core/haptics.dart';
import '../../../core/icons.dart';
import '../../../core/money_input.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/tap_target.dart';
import '../../../core/widgets/rolling_money.dart' show kHiddenAmountMask;
import '../../../data/database.dart';
import '../../../data/providers.dart';
import '../../../data/settings_repo.dart';
import '../../money/ui/money_common.dart';
import '../../money/ui/payment_drawer.dart';
import '../../shared/app_list_row.dart';
import '../../shared/category_glyph.dart';
import '../../shared/empty_state.dart';
import '../../shared/grouped_section.dart';
import '../../shared/large_title_scaffold.dart';
import '../../shared/loading.dart';
import '../../shared/money.dart';
import '../../shared/stat_tile.dart';
import '../data/on_behalf.dart';
import '../data/on_behalf_providers.dart';

const _uuid = Uuid();

class OnBehalfBoard extends ConsumerWidget {
  const OnBehalfBoard({super.key, this.query});

  final String? query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(onBehalfPurchasesProvider);
    final currency = ref.watch(currencyProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    if (async.hasError) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: EmptyState(
          icon: AppIcons.errorOutline,
          title: "Couldn't load on-behalf purchases",
          message: 'Your data is safe on this phone. Try again.',
          actionLabel: 'Retry',
          onAction: () => ref.invalidate(onBehalfPurchasesProvider),
          compact: true,
        ),
      );
    }
    if (!async.hasValue) {
      return const DelayedVisible(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: AppSpacing.xl),
          child: SkeletonRows(rows: 4),
        ),
      );
    }

    final all = async.value!;
    final needle = query?.toLowerCase();
    final rows = needle == null
        ? all
        : all
              .where(
                (x) => '${x.person} ${x.purpose} ${x.note ?? ''}'
                    .toLowerCase()
                    .contains(needle),
              )
              .toList();
    final toReturn = all.fold<int>(
      0,
      (sum, x) => sum + (x.returnMinor > 0 ? x.settlementRemainingMinor : 0),
    );
    final dueFromOthers = all.fold<int>(
      0,
      (sum, x) =>
          sum + (x.reimbursementMinor > 0 ? x.settlementRemainingMinor : 0),
    );
    final open = all.where((x) => !x.isSettled).length;

    if (all.isEmpty) {
      return Padding(
        key: const ValueKey('on-behalf-empty'),
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xxl,
          AppSpacing.lg,
          0,
        ),
        child: EmptyState(
          icon: AppIcons.person,
          title: 'No on-behalf purchases yet',
          message:
              'Track advances, purchases, and what happens to the balance.',
          actionLabel: 'New purchase',
          onAction: () => _openForm(context),
          compact: true,
        ),
      );
    }

    return Column(
      key: const ValueKey('on-behalf-board'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Row(
            children: [
              Expanded(
                child: StatTile(
                  label: 'To return',
                  valueWidget: _money(
                    context,
                    toReturn,
                    currency,
                    hidden,
                    color: toReturn > 0 ? context.palette.negative : null,
                  ),
                  note: '$open open',
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: StatTile(
                  label: 'Due from others',
                  valueWidget: _money(
                    context,
                    dueFromOthers,
                    currency,
                    hidden,
                    color: dueFromOthers > 0 ? context.palette.positive : null,
                  ),
                  note: '${all.length} ${all.length == 1 ? 'case' : 'cases'}',
                ),
              ),
            ],
          ),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xl,
              AppSpacing.lg,
              0,
            ),
            child: EmptyState(
              icon: AppIcons.noResults,
              title: 'No purchases match "$query"',
              message: 'Try another person or purpose.',
              compact: true,
            ),
          )
        else ...[
          const SizedBox(height: AppSpacing.xl),
          GroupedSection(
            header: 'On behalf',
            children: [
              for (final row in rows)
                AppListRow(
                  leading: const CategoryGlyph(icon: AppIcons.person),
                  title: row.purpose,
                  detail: '${row.person} · ${row.statusLabel}',
                  amount: hidden
                      ? kHiddenAmountMask
                      : formatMoney(row.purchaseMinor, currency),
                  amountColor: context.palette.label,
                  amountDetail: row.isSettled
                      ? 'Settled'
                      : row.reimbursementMinor > 0
                      ? 'Reimbursement due'
                      : 'Return pending',
                  showChevron: true,
                  semanticLabel:
                      '${row.purpose} for ${row.person}, ${row.statusLabel}',
                  onTap: () => _openDetail(context, row),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _money(
    BuildContext context,
    int minor,
    CurrencyOption currency,
    bool hidden, {
    Color? color,
  }) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: hidden
          ? Text(
              kHiddenAmountMask,
              style: AppTextStyles.title.copyWith(color: color),
            )
          : AppRollingMoney(
              minor: minor,
              style: AppTextStyles.title,
              color: color,
              currency: currency,
              semanticsPrefix: 'Amount',
            ),
    );
  }

  void _openForm(BuildContext context, [OnBehalfPurchaseRow? existing]) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OnBehalfFormPage(existing: existing),
      ),
    );
  }

  void _openDetail(BuildContext context, OnBehalfPurchaseRow row) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => OnBehalfDetailPage(initial: row)),
    );
  }
}

class OnBehalfDetailPage extends ConsumerWidget {
  const OnBehalfDetailPage({super.key, required this.initial});

  final OnBehalfPurchaseRow initial;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final row =
        ref
            .watch(onBehalfPurchasesProvider)
            .valueOrNull
            ?.where((x) => x.id == initial.id)
            .firstOrNull ??
        initial;
    final currency = ref.watch(currencyProvider);
    final hidden = ref.watch(balanceHiddenProvider);
    final p = context.palette;
    final returnCase = row.returnMinor > 0;
    final outstanding = row.settlementRemainingMinor;
    final actionLabel = returnCase
        ? 'Return remaining'
        : 'Record reimbursement';

    return LargeTitleScaffold(
      title: row.purpose,
      bottomPadding: AppSpacing.xxxl,
      actions: [
        CircleIconButton(
          icon: AppIcons.edit,
          tooltip: 'Edit purchase',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => OnBehalfFormPage(existing: row),
            ),
          ),
        ),
      ],
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          sliver: SliverList.list(
            children: [
              Container(
                decoration: groupedCardDecoration(p),
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.person,
                      style: AppTextStyles.title.copyWith(color: p.label),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      '${formatDate(row.occurredAt)} · ${row.statusLabel}',
                      style: AppTextStyles.rowDetail.copyWith(
                        color: p.labelSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      children: [
                        _Figure(
                          label: 'Advance',
                          value: maskedMoney(
                            row.advanceMinor,
                            currency,
                            hidden,
                          ),
                        ),
                        _Figure(
                          label: 'Purchase',
                          value: maskedMoney(
                            row.purchaseMinor,
                            currency,
                            hidden,
                          ),
                        ),
                        _Figure(
                          label: returnCase ? 'To return' : 'Due to you',
                          value: maskedMoney(outstanding, currency, hidden),
                          end: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (row.note?.trim().isNotEmpty == true) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  row.note!.trim(),
                  style: AppTextStyles.rowDetail.copyWith(color: p.label),
                ),
              ],
              if (!row.isSettled && outstanding > 0) ...[
                const SizedBox(height: AppSpacing.xl),
                MoneyButton(
                  label: actionLabel,
                  icon: returnCase ? AppIcons.arrowForward : AppIcons.money,
                  onPressed: () => _settle(context, ref, row, returnCase),
                ),
                if (returnCase) ...[
                  const SizedBox(height: AppSpacing.sm),
                  MoneyButton(
                    label: 'Keep the remainder',
                    primary: false,
                    onPressed: () => _keep(context, ref, row),
                  ),
                ],
              ],
              if (row.isSettled) ...[
                const SizedBox(height: AppSpacing.xl),
                StatusChip(
                  label: row.statusLabel,
                  icon: AppIcons.check,
                  inverted: true,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _settle(
    BuildContext context,
    WidgetRef ref,
    OnBehalfPurchaseRow row,
    bool returnCase,
  ) async {
    final currency = ref.read(currencyProvider);
    final remaining = row.settlementRemainingMinor;
    final input = await showPaymentDrawer(
      context,
      title: returnCase
          ? 'Return money to ${row.person}'
          : 'Reimbursement from ${row.person}',
      currency: currency,
      suggestedMinor: remaining,
      saveLabel: returnCase ? 'Record return' : 'Record reimbursement',
      noteHint: returnCase
          ? 'e.g. cash returned'
          : 'e.g. paid by bank transfer',
    );
    if (input == null || !context.mounted) return;
    await ref
        .read(databaseProvider)
        .settleOnBehalfPurchase(
          id: row.id,
          action: returnCase
              ? OnBehalfOutcome.returned
              : OnBehalfOutcome.reimbursed,
          amountMinor: input.amountMinor,
        );
    AppHaptics.success();
  }

  Future<void> _keep(
    BuildContext context,
    WidgetRef ref,
    OnBehalfPurchaseRow row,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keep the remainder?'),
        content: Text(
          'Mark ${formatMoney(row.settlementRemainingMinor, ref.read(currencyProvider))} as agreed to keep from ${row.person}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Keep it'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await ref
        .read(databaseProvider)
        .settleOnBehalfPurchase(id: row.id, action: OnBehalfOutcome.kept);
    AppHaptics.success();
  }
}

class OnBehalfFormPage extends ConsumerStatefulWidget {
  const OnBehalfFormPage({super.key, this.existing});

  final OnBehalfPurchaseRow? existing;

  @override
  ConsumerState<OnBehalfFormPage> createState() => _OnBehalfFormPageState();
}

class _OnBehalfFormPageState extends ConsumerState<OnBehalfFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _person;
  late final TextEditingController _purpose;
  late final TextEditingController _advance;
  late final TextEditingController _purchase;
  late final TextEditingController _note;
  late DateTime _date;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _person = TextEditingController(text: e?.person ?? '');
    _purpose = TextEditingController(text: e?.purpose ?? '');
    final currency = ref.read(currencyProvider);
    _advance = TextEditingController(
      text: e == null ? '' : minorToInputText(e.advanceMinor, currency),
    );
    _purchase = TextEditingController(
      text: e == null ? '' : minorToInputText(e.purchaseMinor, currency),
    );
    _note = TextEditingController(text: e?.note ?? '');
    _date = e?.occurredAt ?? DateTime.now();
  }

  @override
  void dispose() {
    _person.dispose();
    _purpose.dispose();
    _advance.dispose();
    _purchase.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final currency = ref.read(currencyProvider);
    await ref
        .read(databaseProvider)
        .saveOnBehalfPurchase(
          id: widget.existing?.id ?? _uuid.v4(),
          person: _person.text,
          purpose: _purpose.text,
          advanceMinor: parseMoneyMinor(_advance.text, currency)!,
          purchaseMinor: parseMoneyMinor(_purchase.text, currency)!,
          occurredAt: _date,
          note: _note.text,
        );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final currency = ref.watch(currencyProvider);
    Widget field(String title, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
            child: Text(
              title,
              style: AppTextStyles.sectionHeader.copyWith(
                color: p.labelSecondary,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          child,
        ],
      ),
    );
    return Form(
      key: _formKey,
      child: Scaffold(
        backgroundColor: p.canvas,
        bottomNavigationBar: _SaveBar(
          label: _editing ? 'Save changes' : 'Create case',
          onPressed: _save,
        ),
        body: LargeTitleScaffold(
          title: _editing
              ? 'Edit on-behalf purchase'
              : 'New on-behalf purchase',
          bottomPadding: AppSpacing.xl,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverList.list(
                children: [
                  field(
                    'Person',
                    TextFormField(
                      controller: _person,
                      autofocus: !_editing,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        hintText: 'e.g. Hammad',
                      ),
                      validator: _required,
                    ),
                  ),
                  field(
                    'What are you buying?',
                    TextFormField(
                      controller: _purpose,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'e.g. Laptop',
                      ),
                      validator: _required,
                    ),
                  ),
                  field(
                    'Advance received (${currency.code})',
                    TextFormField(
                      controller: _advance,
                      decoration: InputDecoration(
                        prefixText: '${currency.symbol}  ',
                        hintText: '0',
                      ),
                      keyboardType: moneyKeyboard(currency),
                      inputFormatters: moneyInputFormatters(currency),
                      validator: (v) => _positiveMoney(v, currency),
                    ),
                  ),
                  field(
                    'Actual purchase amount (${currency.code})',
                    TextFormField(
                      controller: _purchase,
                      decoration: InputDecoration(
                        prefixText: '${currency.symbol}  ',
                        hintText: '0',
                        helperText:
                            'The app calculates what to return, keep, or collect.',
                      ),
                      keyboardType: moneyKeyboard(currency),
                      inputFormatters: moneyInputFormatters(currency),
                      validator: (v) => _positiveMoney(v, currency),
                    ),
                  ),
                  field(
                    'Date',
                    TapTarget(
                      onTap: _pickDate,
                      label: 'Date, ${formatDate(_date)}. Change',
                      alignment: AlignmentDirectional.centerStart,
                      child: Row(
                        children: [
                          Icon(
                            AppIcons.calendar,
                            size: AppIconSize.sm,
                            color: p.labelSecondary,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Text(
                            formatDate(_date),
                            style: AppTextStyles.rowTitle.copyWith(
                              color: p.label,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  field(
                    'Note (optional)',
                    TextFormField(
                      controller: _note,
                      textCapitalization: TextCapitalization.sentences,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        hintText: 'e.g. Keep any leftover with agreement',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Required' : null;

  String? _positiveMoney(String? value, CurrencyOption currency) {
    final minor = value == null ? null : parseMoneyMinor(value, currency);
    return minor == null || minor <= 0 ? 'Enter a valid amount' : null;
  }
}

class _SaveBar extends StatelessWidget {
  const _SaveBar({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return BottomAppBar(
      color: context.palette.canvas,
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.sm,
        ),
        child: MoneyButton(label: label, onPressed: onPressed),
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, this.end = false});

  final String label;
  final String value;
  final bool end;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: end
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: context.palette.labelSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.rowTitle.copyWith(
              color: context.palette.label,
            ),
          ),
        ],
      ),
    );
  }
}
