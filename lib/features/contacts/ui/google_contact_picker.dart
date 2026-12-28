import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/icons.dart';
import '../../../core/routes.dart';
import '../../../core/theme.dart';
import '../../../data/screen_common.dart' show personKey;
import '../data/google_contacts.dart';
import 'google_contacts_page.dart';

Future<List<String>?> pickGoogleContactNames(
  BuildContext context, {
  required Iterable<String> existingNames,
}) => AppRoute.push<List<String>>(
  context,
  _GoogleContactPicker(existingNames: existingNames.map(personKey).toSet()),
  modal: true,
);

class _GoogleContactPicker extends ConsumerStatefulWidget {
  const _GoogleContactPicker({required this.existingNames});
  final Set<String> existingNames;

  @override
  ConsumerState<_GoogleContactPicker> createState() =>
      _GoogleContactPickerState();
}

class _GoogleContactPickerState extends ConsumerState<_GoogleContactPicker> {
  final _selected = <String, String>{};
  String _query = '';
  String _account = '';

  String _groupName(GoogleContact contact) =>
      String.fromCharCodes(contact.name.runes.take(60)).trimRight();

  @override
  Widget build(BuildContext context) {
    final contacts = ref.watch(googleContactsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Choose Google contacts')),
      body: contacts == null
          ? const Center(child: Text('Sign in to use Google Contacts.'))
          : ListenableBuilder(
              listenable: contacts,
              builder: (context, _) => _buildContacts(context, contacts),
            ),
    );
  }

  Widget _buildContacts(BuildContext context, GoogleContacts contacts) {
    final emails = contacts.emails.toList();
    final account = emails.contains(_account) ? _account : '';
    final available = [
      for (final email in emails) ...?contacts.contactsFor(email),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final matching = available
        .where(
          (entry) =>
              (account.isEmpty || entry.accountEmail == account) &&
              entry.name.toLowerCase().contains(_query),
        )
        .toList();
    final missing = emails.where((e) => contacts.contactsFor(e) == null);
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(AppIcons.search),
                    labelText: 'Search names',
                  ),
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                ),
                if (emails.length > 1)
                  DropdownButton<String>(
                    isExpanded: true,
                    value: account,
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All Google accounts'),
                      ),
                      for (final email in emails)
                        DropdownMenuItem(
                          value: email,
                          child: Text(email, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _account = value ?? ''),
                  ),
                if (contacts.loading || contacts.busy)
                  const LinearProgressIndicator(),
                if (contacts.error case final error?)
                  Text(
                    error,
                    style: TextStyle(color: context.palette.negative),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: matching.length + 1,
              itemBuilder: (context, index) {
                if (index == matching.length) {
                  return Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (matching.isEmpty &&
                            !contacts.loading &&
                            !contacts.busy)
                          Text(
                            available.isEmpty
                                ? 'Load contacts to choose people for this group.'
                                : 'No matching contacts.',
                          ),
                        for (final email in missing)
                          TextButton(
                            onPressed: contacts.loading || contacts.busy
                                ? null
                                : () => contacts.connect(email: email),
                            child: Text('Load contacts from $email'),
                          ),
                        TextButton(
                          onPressed: () => AppRoute.push<void>(
                            context,
                            const GoogleContactsPage(),
                          ),
                          child: const Text('Manage contact accounts'),
                        ),
                      ],
                    ),
                  );
                }
                final entry = matching[index];
                final name = _groupName(entry);
                final key = personKey(name);
                final alreadyAdded = widget.existingNames.contains(key);
                return CheckboxListTile(
                  title: Text(entry.name),
                  subtitle: Text(
                    alreadyAdded ? 'Already in group' : entry.accountEmail,
                  ),
                  value: alreadyAdded || _selected.containsKey(key),
                  onChanged: alreadyAdded
                      ? null
                      : (checked) => setState(() {
                          if (checked == true) {
                            _selected[key] = name;
                          } else {
                            _selected.remove(key);
                          }
                        }),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: FilledButton(
              onPressed: _selected.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(_selected.values.toList()),
              child: Text(
                _selected.isEmpty ? 'Add people' : 'Add ${_selected.length}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
