part of 'record_form_page.dart';

class _QuickShareInput {
  String name = '';
  String amount = '';
}

typedef _DraftRepayment = ({
  String id,
  String? groupId,
  String name,
  String detail,
  int outstandingMinor,
});

extension _DraftReview on RecordFormModel {
  List<DraftShare> get draftShares => [
    for (final share in quickShares)
      (
        name: share.name.trim(),
        amountMinor: parseMoneyMinor(share.amount, currency) ?? 0,
      ),
  ];

  int get owedMinor =>
      draftShares.fold(0, (sum, share) => sum + share.amountMinor);

  bool get canSaveQuickSplit {
    final shares = draftShares;
    final names = shares.map((share) => personKey(share.name)).toSet();
    return canSave &&
        owedMinor <= amountMinor &&
        shares.every(
          (share) => share.name.isNotEmpty && share.amountMinor > 0,
        ) &&
        names.length == shares.length;
  }

  Future<void> _saveDraftAction(BuildContext context, RecordFormNav nav) async {
    final id = emailDraftId!;
    final target = repayment;
    final isRepayment = type == RecordType.income;
    if (isRepayment
        ? !canSave || target == null || amountMinor > target.outstandingMinor
        : !canSaveQuickSplit)
      return;
    final db = container.read(databaseProvider);
    final island = container.read(islandProvider.notifier);
    final desc = note.trim().isEmpty ? null : note.trim();
    saving = true;
    _changed();
    try {
      if (!isRepayment) {
        await db.saveQuickDraftSplit(
          draftId: id,
          totalMinor: amountMinor,
          shares: draftShares,
          occurredAt: occurredAt,
          description: desc,
          categoryId: categoryId,
        );
      } else if (target!.groupId != null) {
        await db.saveDraftGroupRepayment(
          draftId: id,
          groupId: target.groupId!,
          fromMemberId: target.id,
          currencyCode: currency.code,
          amountMinor: amountMinor,
          occurredAt: occurredAt,
        );
      } else {
        await db.saveDraftLoanRepayment(
          draftId: id,
          loanId: target.id,
          amountMinor: amountMinor,
          occurredAt: occurredAt,
          note: desc,
        );
      }
      if (!context.mounted) return;
      AppHaptics.success();
      nav.close();
      island.showSaved(isRepayment ? 'Repayment saved' : 'Split saved');
    } on StateError {
      if (context.mounted)
        _showDraftSaveError(
          'This balance has changed. Choose the repayment again.',
        );
    } catch (_) {
      if (context.mounted) _showDraftSaveError();
    } finally {
      saving = false;
      _changed();
    }
  }
}

class _QuickDraftSplitStep extends ConsumerWidget {
  const _QuickDraftSplitStep({required this.form, required this.nav});
  final RecordFormModel form;
  final RecordFormNav nav;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(featureAvailabilityProvider);
    final signedIn = ref.watch(isSignedInProvider);
    final groups = ref.watch(groupsProvider).valueOrNull ?? const <GroupRow>[];
    ref.watch(writableGroupIdsProvider);
    final groupAllowed = form.splitAllowed(
      signedIn: signedIn && flags.split,
      groups: groups,
    );
    final p = context.palette;

    return ListenableBuilder(
      listenable: form,
      builder: (context, _) {
        final owed = form.owedMinor;
        final tooMuch = owed > form.amountMinor;
        final currency = form.currency;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (groupAllowed) ...[
              _SecondaryButton(
                label: 'Split with a group',
                icon: AppIcons.groups,
                onPressed: form.saving ? null : nav.toSplit,
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            Text(
              'Quick split',
              style: AppTextStyles.rowTitle.copyWith(color: p.label),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Enter what each person owes you. The rest is your share.',
              style: AppTextStyles.rowDetail.copyWith(color: p.labelSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            for (final share in form.quickShares)
              Padding(
                key: ObjectKey(share),
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        initialValue: share.name,
                        enabled: !form.saving,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(labelText: 'Name'),
                        onChanged: (value) {
                          share.name = value;
                          form._changed();
                        },
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        initialValue: share.amount,
                        enabled: !form.saving,
                        keyboardType: moneyKeyboard(currency),
                        inputFormatters: moneyInputFormatters(currency),
                        decoration: const InputDecoration(
                          labelText: 'They owe',
                        ),
                        onChanged: (value) {
                          share.amount = value;
                          form._changed();
                        },
                      ),
                    ),
                    if (form.quickShares.length > 1)
                      IconButton(
                        tooltip: 'Remove person',
                        icon: const Icon(AppIcons.close),
                        onPressed: form.saving
                            ? null
                            : () {
                                form.quickShares.remove(share);
                                form._changed();
                              },
                      ),
                  ],
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: form.saving
                    ? null
                    : () {
                        form.quickShares.add(_QuickShareInput());
                        form._changed();
                      },
                icon: const Icon(AppIcons.add),
                label: const Text('Add person'),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Paid ${formatMoney(form.amountMinor, currency)}',
              style: AppTextStyles.rowTitle.copyWith(color: p.label),
            ),
            if (tooMuch)
              Text(
                'Shares exceed the amount paid.',
                style: AppTextStyles.rowDetail.copyWith(color: p.negative),
              )
            else ...[
              Text(
                'Your share ${formatMoney(form.amountMinor - owed, currency)}',
                style: AppTextStyles.rowDetail.copyWith(
                  color: p.labelSecondary,
                ),
              ),
              Text(
                'Owed to you ${formatMoney(owed, currency)}',
                style: AppTextStyles.rowDetail.copyWith(
                  color: p.labelSecondary,
                ),
              ),
              if (form.quickShares.every(
                    (share) => share.name.trim().isNotEmpty,
                  ) &&
                  form.quickShares
                          .map((share) => personKey(share.name))
                          .toSet()
                          .length !=
                      form.quickShares.length)
                Text(
                  'Enter each person once.',
                  style: AppTextStyles.rowDetail.copyWith(color: p.negative),
                ),
            ],
          ],
        );
      },
    );
  }
}

class _DraftRepaymentStep extends ConsumerWidget {
  const _DraftRepaymentStep({required this.form});
  final RecordFormModel form;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ledger = ref.watch(peopleLedgerProvider).valueOrNull;
    final writable =
        ref.watch(writableGroupIdsProvider).valueOrNull ?? const {};
    final p = context.palette;
    final currency = form.currency;
    if (ledger == null) return const Center(child: CircularProgressIndicator());

    final options = <_DraftRepayment>[
      for (final entry in ledger.loans)
        if (entry.isOpen && entry.loan.type == RecordType.loanGiven)
          (
            id: entry.loan.id,
            groupId: null,
            name: loanPersonName(entry.loan),
            detail: entry.loan.description ?? 'Money lent',
            outstandingMinor: entry.outstandingMinor,
          ),
      for (final group in ledger.groups)
        if (group.inCurrency(currency.code) &&
            writable.contains(group.group.id))
          for (final member in group.members)
            if (group.netWithMe(member.id) > 0)
              (
                id: member.id,
                groupId: group.group.id,
                name: member.displayName,
                detail: group.group.name,
                outstandingMinor: group.netWithMe(member.id),
              ),
    ];

    return ListenableBuilder(
      listenable: form,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Match ${formatMoney(form.amountMinor, currency)} to an outstanding balance.',
            style: AppTextStyles.rowDetail.copyWith(color: p.labelSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (options.isEmpty)
            const Text(
              'No outstanding repayments. Go back to save this as income.',
            )
          else if (!options.any(
            (option) => option.outstandingMinor >= form.amountMinor,
          ))
            const Text(
              'This payment is larger than the outstanding balances. Go back to check the amount.',
            ),
          for (final option in options)
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled:
                  option.outstandingMinor >= form.amountMinor && !form.saving,
              title: Text(option.name),
              subtitle: Text(
                '${option.detail} · ${formatMoney(option.outstandingMinor, currency)} owed',
              ),
              trailing:
                  form.repayment?.id == option.id &&
                      form.repayment?.groupId == option.groupId
                  ? const Icon(AppIcons.check)
                  : null,
              onTap: () {
                form.repayment = option;
                form._changed();
              },
            ),
        ],
      ),
    );
  }
}

class _DraftActions extends StatelessWidget {
  const _DraftActions({required this.form, required this.nav});
  final RecordFormModel form;
  final RecordFormNav nav;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: form,
    builder: (context, _) {
      final receiving = form.type == RecordType.income;
      final valid = receiving
          ? form.canSave &&
                form.amountMinor <= (form.repayment?.outstandingMinor ?? 0)
          : form.canSaveQuickSplit;
      return Row(
        children: [
          Expanded(
            child: _SecondaryButton(
              label: 'Back',
              icon: AppIcons.back,
              onPressed: form.saving ? null : nav.back,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: _PrimaryButton(
              label: receiving ? 'Save repayment' : 'Save split',
              onPressed: valid
                  ? () => form._saveDraftAction(context, nav)
                  : null,
            ),
          ),
        ],
      );
    },
  );
}

class _DraftCategoryPicker extends ConsumerStatefulWidget {
  const _DraftCategoryPicker({required this.form});
  final RecordFormModel form;

  @override
  ConsumerState<_DraftCategoryPicker> createState() =>
      _DraftCategoryPickerState();
}

class _DraftCategoryPickerState extends ConsumerState<_DraftCategoryPicker> {
  bool _expanded = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final form = widget.form;
    final cats =
        ref.watch(categoriesProvider).valueOrNull ?? const <CategoryRow>[];
    final ordered = [
      ...cats.where((c) => c.id == form.categoryId),
      ...cats.where((c) => c.id != form.categoryId),
    ];
    final shown = _expanded
        ? ordered.where((c) => c.name.toLowerCase().contains(_query)).toList()
        : ordered.take(4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Category',
                style: AppTextStyles.rowTitle.copyWith(
                  color: context.palette.label,
                ),
              ),
            ),
            if (cats.length > 4)
              TextButton(
                onPressed: () => setState(() {
                  _expanded = !_expanded;
                  _query = '';
                }),
                child: Text(_expanded ? 'Show fewer' : 'All categories'),
              ),
            IconButton(
              tooltip: 'Add category',
              icon: const Icon(AppIcons.add),
              onPressed: () => _addRecordCategory(context, ref, form),
            ),
          ],
        ),
        if (_expanded) ...[
          TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(AppIcons.search),
              labelText: 'Search categories',
            ),
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (_expanded && shown.isEmpty) const Text('No matching categories'),
        LayoutBuilder(
          builder: (context, constraints) => Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final cat in shown)
                SizedBox(
                  width: (constraints.maxWidth - AppSpacing.sm) / 2,
                  child: _CategoryChip(
                    name: cat.name,
                    selected: form.categoryId == cat.id,
                    onTap: () {
                      form.setCategory(
                        form.categoryId == cat.id ? null : cat.id,
                      );
                      if (_expanded)
                        setState(() {
                          _expanded = false;
                          _query = '';
                        });
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
