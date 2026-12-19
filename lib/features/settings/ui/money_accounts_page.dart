import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/currency.dart';
import '../../../core/haptics.dart';
import '../../../core/icons.dart';
import '../../../core/money_input.dart';
import '../../../core/motion.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/sliding_segment.dart';
import '../../../data/database.dart';
import '../../../data/providers.dart';
import '../../../data/settings_repo.dart';
import '../../shared/app_dialogs.dart';
import '../../shared/app_list_row.dart';
import '../../shared/category_glyph.dart';
import '../../shared/empty_state.dart';
import '../../shared/family_drawer.dart';
import '../../shared/grouped_section.dart';
import '../../shared/island/island.dart';
import '../../shared/large_title_scaffold.dart';
import '../../shared/money.dart';

const _kinds = [
  SegmentOption('bank', 'Bank'),
  SegmentOption('cash', 'Cash'),
  SegmentOption('wallet', 'Wallet'),
];

IconData _iconFor(String kind) => switch (kind) {
      'cash' => AppIcons.money,
      'wallet' => AppIcons.wallet,
      _ => AppIcons.moneyTab,
    };

/// Where the user's money is (banks, cash, wallets) and how much each held
/// when they started. The total is the starting point of the balance on
/// Home; records then move it as usual.
class MoneyAccountsPage extends ConsumerWidget {
  const MoneyAccountsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(moneyAccountsProvider).valueOrNull ?? const [];
    final total = accounts.fold(0, (s, a) => s + a.openingBalanceMinor);
    return LargeTitleScaffold(
      title: 'Your accounts',
      backLabel: 'Settings',
      bottomPadding: AppSpacing.xxxl,
      actions: [
        CircleIconButton(
          icon: AppIcons.add,
          tooltip: 'Add account',
          onPressed: () => openMoneyAccountForm(context),
        ),
      ],
      slivers: [
        if (accounts.isEmpty)
          SliverToBoxAdapter(
            child: FadeIn(
              child: EmptyState(
                icon: AppIcons.wallet,
                title: 'Start with what you have',
                message: 'Add each bank account, your cash and wallets with '
                    'the amount in them today. That becomes your starting '
                    'balance.',
                actionLabel: 'Add account',
                onAction: () => openMoneyAccountForm(context),
              ),
            ),
          )
        else ...[
          SliverGroupedSection(
            itemCount: accounts.length + 1,
            itemBuilder: (_, i) {
              if (i == accounts.length) {
                return AppListRow(
                  title: 'Total starting balance',
                  detail: 'Your entries move it from here',
                  trailing: AppMoneyText(minor: total),
                );
              }
              final a = accounts[i];
              return AppListRow(
                key: ValueKey(a.id),
                leading: CategoryGlyph(icon: _iconFor(a.kind)),
                title: a.name,
                detail: _kinds.firstWhere((k) => k.value == a.kind,
                    orElse: () => _kinds.first).label,
                trailing: AppMoneyText(minor: a.openingBalanceMinor),
                onTap: () => openMoneyAccountForm(context, existing: a),
              );
            },
          ),
        ],
      ],
    );
  }
}

/// Add or edit one account: name, kind and the amount in it today.
Future<void> openMoneyAccountForm(
  BuildContext context, {
  MoneyAccountRow? existing,
}) {
  return showFamilyDrawer<void>(
    context,
    semanticsLabel: existing == null ? 'Add account' : 'Edit account',
    steps: [
      FamilyDrawerStep<void>(
        title: existing == null ? 'Add account' : existing.name,
        builder: (_, drawer) =>
            _AccountForm(existing: existing, drawer: drawer),
      ),
    ],
  );
}

class _AccountForm extends ConsumerStatefulWidget {
  const _AccountForm({required this.existing, required this.drawer});
  final MoneyAccountRow? existing;
  final FamilyDrawerController<void> drawer;

  @override
  ConsumerState<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<_AccountForm> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _amount = TextEditingController(
    text: widget.existing == null
        ? ''
        : minorToInputText(
            widget.existing!.openingBalanceMinor, ref.read(currencyProvider)),
  );
  late String _kind = widget.existing?.kind ?? 'bank';
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final currency = ref.read(currencyProvider);
    final name = _name.text.trim();
    final text = _amount.text.trim();
    final minor = text.isEmpty ? 0 : parseMoneyMinor(text, currency);
    if (name.isEmpty) return setState(() => _error = 'Give it a name');
    if (minor == null) return setState(() => _error = 'Enter a valid amount');
    await ref.read(databaseProvider).saveMoneyAccount(
          id: widget.existing?.id,
          name: name,
          kind: _kind,
          openingBalanceMinor: minor,
        );
    AppHaptics.success();
    widget.drawer.close();
    ref.read(islandProvider.notifier).showSaved('Saved', subtitle: name);
  }

  Future<void> _delete() async {
    final a = widget.existing!;
    final ok = await confirmDestructive(context,
        title: 'Remove "${a.name}"?',
        message: 'Its starting amount comes off your balance. Your entries '
            'stay as they are.');
    if (!ok || !mounted) return;
    await ref.read(databaseProvider).deleteMoneyAccount(a.id);
    widget.drawer.close();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final currency = ref.watch(currencyProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SlidingSegment<String>(
          options: _kinds,
          selected: _kind,
          onChanged: (k) => setState(() => _kind = k),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _name,
          autofocus: widget.existing == null,
          textCapitalization: TextCapitalization.words,
          maxLength: 40,
          decoration: InputDecoration(
            labelText: 'Name',
            hintText: switch (_kind) {
              'cash' => 'Cash in hand',
              'wallet' => 'e.g. JazzCash, Easypaisa',
              _ => 'e.g. Meezan, HBL',
            },
            counterText: '',
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _amount,
          keyboardType: moneyKeyboard(currency),
          inputFormatters: moneyInputFormatters(currency),
          decoration: InputDecoration(
            labelText: 'Amount in it today',
            prefixText: '${currency.symbol} ',
          ),
          onSubmitted: (_) => _save(),
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(_error!,
              style: AppTextStyles.rowDetail.copyWith(color: p.negative)),
        ],
        const SizedBox(height: AppSpacing.lg),
        FilledButton(onPressed: _save, child: const Text('Save')),
        if (widget.existing != null)
          TextButton(
            onPressed: _delete,
            child: Text('Remove account',
                style: AppTextStyles.button.copyWith(color: p.negative)),
          ),
      ],
    );
  }
}
