import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons.dart';
import '../../../core/theme.dart';
import '../../shared/app_list_row.dart';
import '../../shared/category_glyph.dart';
import '../../shared/grouped_section.dart';
import '../../shared/large_title_scaffold.dart';
import '../data/google_contacts.dart';

class GoogleContactsPage extends ConsumerWidget {
  const GoogleContactsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contacts = ref.watch(googleContactsProvider);
    return LargeTitleScaffold(
      title: 'Google Contacts',
      bottomPadding: AppSpacing.xxxl,
      slivers: [
        SliverToBoxAdapter(
          child: contacts == null
              ? const Text('Sign in to connect Google Contacts.')
              : ListenableBuilder(
                  listenable: contacts,
                  builder: (context, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (contacts.loading || contacts.busy)
                        const LinearProgressIndicator(),
                      GroupedSection(
                        header: 'Contact accounts',
                        footer:
                            'Choose the account in Google and allow read-only '
                            'access. Only the names you select are added to '
                            'your groups.',
                        children: [
                          for (final email in contacts.emails)
                            _ContactAccount(contacts: contacts, email: email),
                          AppListRow(
                            leading: const CategoryGlyph(icon: AppIcons.add),
                            title: 'Add another Google account',
                            onTap: contacts.loading || contacts.busy
                                ? null
                                : () => contacts.connect(),
                          ),
                        ],
                      ),
                      if (contacts.error case final error?)
                        Padding(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: Text(
                            error,
                            style: TextStyle(color: context.palette.negative),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _ContactAccount extends StatelessWidget {
  const _ContactAccount({required this.contacts, required this.email});

  final GoogleContacts contacts;
  final String email;

  @override
  Widget build(BuildContext context) {
    final primary = email == contacts.primaryEmail;
    final count = contacts.contactsFor(email)?.length;
    final status = count == null
        ? 'Tap to load contacts'
        : '$count ${count == 1 ? 'contact' : 'contacts'} · Tap to refresh';
    return Row(
      children: [
        Expanded(
          child: AppListRow(
            leading: const CategoryGlyph(icon: AppIcons.person),
            title: email,
            detail: primary ? 'Sign-in account · $status' : status,
            onTap: contacts.loading || contacts.busy
                ? null
                : () => contacts.connect(email: email),
          ),
        ),
        if (!primary)
          IconButton(
            tooltip: 'Remove $email from Xpense',
            icon: const Icon(AppIcons.close),
            onPressed: contacts.busy ? null : () => contacts.remove(email),
          ),
      ],
    );
  }
}
