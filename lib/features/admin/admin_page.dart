import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../services/ai/health_broget_service.dart';
import '../../data/repositories/repositories.dart';
import '../../core/errors/app_error.dart';
import '../../core/config/form_validation.dart';
import '../../widgets/common.dart';
import '../../widgets/password_field.dart';
import '../../widgets/brand_logo.dart';

class AdminPage extends ConsumerStatefulWidget {
  const AdminPage({super.key});
  @override
  ConsumerState<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends ConsumerState<AdminPage> {
  String tab = 'Overview';
  bool busy = false, allowed = false;
  String? error, cursor;
  Map<String, dynamic> overview = {};
  List<dynamic> users = [], notifications = [], audit = [];
  final search = TextEditingController();
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = ref.read(apiProvider);
      if (!allowed) {
        await api.request('GET', '/admin/session');
        allowed = true;
      }
      if (tab == 'Overview')
        overview = await api.request('GET', '/admin/overview');
      if (tab == 'Accounts') {
        final query = search.text.trim();
        final parameters = query.isNotEmpty
            ? '?query=${Uri.encodeQueryComponent(query)}'
            : more && cursor != null
            ? '?cursor=${Uri.encodeQueryComponent(cursor!)}'
            : '';
        final result = await api.request('GET', '/admin/users$parameters');
        users = [...(more ? users : []), ...result['users']];
        cursor = result['nextCursor'];
      }
      if (tab == 'Notifications')
        notifications = (await api.request(
          'GET',
          '/admin/notifications',
        ))['entries'];
      if (tab == 'Audit') {
        final result = await api.request(
          'GET',
          '/admin/audit${more && cursor != null ? '?before=${Uri.encodeQueryComponent(cursor!)}' : ''}',
        );
        audit = [...(more ? audit : []), ...result['entries']];
        cursor = result['nextCursor'];
      }
    } catch (e) {
      if (mounted)
        error = e is AppError && e.code == 'super-admin-required'
            ? 'Super-admin access is required. Ask the project owner to assign your verified account, then sign out and back in.'
            : friendlyError(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> authorize(
    String action,
    String target, {
    String phrase = 'CONFIRM',
  }) async =>
      await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AdminConfirm(
          useGoogle: ref
              .read(authRepositoryProvider)
              .usesGoogleReauthentication,
          action: action,
          target: target,
          phrase: phrase,
          authenticate: (password) =>
              ref.read(authRepositoryProvider).reauthenticate(password),
        ),
      ) ??
      false;
  Future<void> mutate(
    String method,
    String path,
    Map<String, dynamic> body,
    String action,
    String target, {
    String phrase = 'CONFIRM',
  }) async {
    if (!await authorize(action, target, phrase: phrase) || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await ref.read(apiProvider).request(method, path, body);
      if (body['action'] == 'request-password-reset')
        await ref.read(authRepositoryProvider).reset(result['email']);
      if (mounted)
        notify(
          context,
          method == 'DELETE'
              ? 'Account locked; permanent deletion queued.'
              : 'Action completed.',
        );
    } catch (e) {
      if (mounted) error = friendlyError(e);
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (error == null) await load();
      }
    }
  }

  Future<Map<String, String>?> fieldsDialog(
    String title,
    List<String> labels,
  ) async {
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _AdminFields(title: title, labels: labels),
    );
    return values;
  }

  Future<void> createUser() async {
    final fields = await fieldsDialog('Create an account', ['Name', 'Email']);
    if (fields == null || !await authorize('Create account', fields['Email']!))
      return;
    setState(() => busy = true);
    try {
      await ref.read(apiProvider).request('POST', '/admin/users', {
        'name': fields['Name'],
        'email': fields['Email'],
      });
      await ref.read(authRepositoryProvider).reset(fields['Email']!);
      if (mounted)
        notify(context, 'Account created. Password setup email requested.');
    } catch (e) {
      if (mounted) error = friendlyError(e);
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (error == null) load();
      }
    }
  }

  Future<void> sendMessage({String? uid}) async {
    final fields = await fieldsDialog('Send a private inbox message', [
      if (uid == null) 'Account UID',
      'Title',
      'Message',
    ]);
    if (fields == null) return;
    final target = uid ?? fields['Account UID']!;
    await mutate(
      'POST',
      '/admin/notifications',
      {'userId': target, 'title': fields['Title'], 'body': fields['Message']},
      'Send inbox message',
      target,
    );
  }

  Future<void> detail(Map<String, dynamic> user) async {
    setState(() => busy = true);
    Map<String, dynamic>? data;
    try {
      data = await ref
          .read(apiProvider)
          .request('GET', '/admin/users/${Uri.encodeComponent(user['uid'])}');
    } catch (e) {
      if (mounted) error = friendlyError(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (data == null || !mounted) return;
    final value = data;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            title: Text(user['email'] ?? 'Account details'),
            leading: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(ctx),
            ),
          ),
          body: PageBody(
            title: value['profile']?['name'] ?? user['name'] ?? 'Account',
            subtitle:
                'Account records · access is recorded in the administration audit trail.',
            children: [
              SelectableText('UID: ${user['uid']}'),
              for (final key in [
                'email',
                'emailVerified',
                'disabled',
                'createdAt',
                'lastSignInAt',
              ])
                Text('$key: ${value['user'][key]}'),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      final fields = await fieldsDialog('Edit profile name', [
                        'Name',
                      ]);
                      if (fields == null) return;
                      await mutate(
                        'PUT',
                        '/admin/users/${Uri.encodeComponent(user['uid'])}/profile',
                        {'name': fields['Name']},
                        'Update profile',
                        user['email'],
                      );
                    },
                    child: const Text('Edit profile name'),
                  ),
                  OutlinedButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      sendMessage(uid: user['uid']);
                    },
                    child: const Text('Send message'),
                  ),
                ],
              ),
              section('Health profile', value['profile']?['health']),
              section('Preferences', value['preferences']),
              section('Recent meals (20)', value['meals']),
              section('Recent water entries (20)', value['water']),
              section('Recent notifications (20)', value['notifications']),
              section('Recent account activity (20)', value['events']),
            ],
          ),
        ),
      ),
    );
  }

  Widget section(String title, dynamic value) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (value == null || value is List && value.isEmpty)
          const Text('No records.')
        else if (value is List)
          ...value.map(
            (row) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: _Record(value: Map<String, dynamic>.from(row)),
            ),
          )
        else
          _Record(value: Map<String, dynamic>.from(value)),
      ],
    ),
  );
  String when(dynamic value) => value == null
      ? '—'
      : DateFormat(
          'd MMM yyyy, h:mm a',
        ).format(DateTime.parse('$value').toLocal());
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const BrandLogo(width: 170),
      actions: [
        TextButton(
          onPressed: () => context.go('/app'),
          child: const Text('Open app'),
        ),
        TextButton(
          onPressed: () => ref.read(authRepositoryProvider).signOut(),
          child: const Text('Sign out'),
        ),
      ],
    ),
    body: PageBody(
      title: 'Super-admin portal',
      subtitle:
          'Manage Health Broget accounts, notification operations and access history.',
      action: IconButton(
        tooltip: 'Refresh administration',
        onPressed: busy ? null : () => load(),
        icon: const Icon(Icons.refresh),
      ),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in [
              'Overview',
              'Accounts',
              'Notifications',
              'Audit',
            ])
              ChoiceChip(
                label: Text(item),
                selected: tab == item,
                onSelected: busy
                    ? null
                    : (_) {
                        setState(() {
                          tab = item;
                          cursor = null;
                        });
                        load();
                      },
              ),
          ],
        ),
        if (busy) const LoadingPanel(),
        if (error != null) Panel(child: Text(error!)),
        if (allowed && tab == 'Overview') ...[
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final entry in overview.entries.where(
                (e) => e.key != 'remindersPaused',
              ))
                SizedBox(
                  width: 220,
                  child: Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_label(entry.key)),
                        Text(
                          '${entry.value}',
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          Panel(
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Pause scheduled reminder generation and delivery',
              ),
              subtitle: const Text(
                'Existing inbox records remain available. This affects every account.',
              ),
              value: overview['remindersPaused'] == true,
              onChanged: busy
                  ? null
                  : (value) => mutate(
                      'PUT',
                      '/admin/reminder-settings',
                      {'paused': value},
                      value ? 'Pause all reminders' : 'Resume all reminders',
                      'All accounts',
                    ),
            ),
          ),
        ],
        if (allowed && tab == 'Accounts') ...[
          TextField(
            controller: search,
            decoration: InputDecoration(
              labelText: 'Find by exact email or UID',
              suffixIcon: IconButton(
                icon: const Icon(Icons.search),
                onPressed: busy ? null : () => load(),
              ),
            ),
            onSubmitted: (_) => load(),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: busy ? null : createUser,
              icon: const Icon(Icons.person_add_outlined),
              label: const Text('Create account'),
            ),
          ),
          for (final raw in users)
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      raw['email'].toString().isEmpty
                          ? raw['uid']
                          : raw['email'],
                    ),
                    subtitle: Text(
                      '${raw['profileName']} · ${raw['superAdmin'] == true
                          ? 'Super-admin'
                          : raw['deleting'] == true
                          ? 'Deleting'
                          : raw['disabled'] == true
                          ? 'Disabled'
                          : 'Active'}',
                    ),
                    onTap: busy
                        ? null
                        : () => detail(Map<String, dynamic>.from(raw)),
                  ),
                  SelectableText('UID: ${raw['uid']}'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => detail(Map<String, dynamic>.from(raw)),
                        child: const Text('View records'),
                      ),
                      for (final action in [
                        'request-password-reset',
                        'revoke-sessions',
                        raw['disabled'] == true ? 'enable' : 'disable',
                      ])
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => mutate(
                                  'POST',
                                  '/admin/users/${Uri.encodeComponent(raw['uid'])}/action',
                                  {'action': action},
                                  _label(action),
                                  raw['email'],
                                ),
                          child: Text(_label(action)),
                        ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => mutate(
                                'PUT',
                                '/admin/users/${Uri.encodeComponent(raw['uid'])}/role',
                                {
                                  'superAdmin': raw['superAdmin'] != true,
                                  'confirmation': raw['uid'],
                                },
                                raw['superAdmin'] == true
                                    ? 'Revoke super-admin'
                                    : 'Grant super-admin',
                                raw['email'],
                                phrase: 'CONFIRM',
                              ),
                        child: Text(
                          raw['superAdmin'] == true
                              ? 'Revoke admin role'
                              : 'Grant admin role',
                        ),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => mutate(
                                'DELETE',
                                '/admin/users/${Uri.encodeComponent(raw['uid'])}',
                                {'confirmation': raw['uid']},
                                'Permanently delete account',
                                raw['email'],
                                phrase: 'DELETE',
                              ),
                        child: Text(
                          'Delete account',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (cursor != null)
            OutlinedButton(
              onPressed: busy ? null : () => load(more: true),
              child: const Text('More accounts'),
            ),
        ],
        if (allowed && tab == 'Notifications') ...[
          FilledButton.icon(
            onPressed: busy ? null : () => sendMessage(),
            icon: const Icon(Icons.send_outlined),
            label: const Text('Send account message'),
          ),
          const Text(
            'FCM accepted means accepted for delivery, not proof that a device displayed the popup. Only opted-in accounts receive push alerts.',
          ),
          for (final row in notifications)
            Panel(
              child: ListTile(
                title: Text(row['title']),
                subtitle: Text(
                  '${row['userId']}\n${row['body']}\nPush: ${row['pushStatus']} · ${when(row['createdAt'])}',
                ),
                isThreeLine: true,
              ),
            ),
        ],
        if (allowed && tab == 'Audit') ...[
          const Text(
            'Administrative reads and changes are recorded. Notification tokens and passwords are never displayed here.',
          ),
          for (final row in audit)
            Panel(
              child: ListTile(
                title: Text('${row['action']} · ${row['status']}'),
                subtitle: Text(
                  'Actor: ${row['actorId']}\nAccount: ${row['targetId']}\n${when(row['createdAt'])}',
                ),
                isThreeLine: true,
              ),
            ),
          if (cursor != null)
            OutlinedButton(
              onPressed: busy ? null : () => load(more: true),
              child: const Text('Older audit records'),
            ),
        ],
      ],
    ),
  );
}

String _label(String key) => key
    .replaceAllMapped(RegExp(r'([A-Z])'), (m) => ' ${m[1]}')
    .replaceAll('-', ' ')
    .replaceFirstMapped(RegExp(r'^.'), (m) => m[0]!.toUpperCase());

class _Record extends StatelessWidget {
  const _Record({required this.value});
  final Map<String, dynamic> value;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final entry in value.entries.where(
        (e) => !['userId', 'revision'].contains(e.key),
      ))
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: entry.value is Map
              ? ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(_label(entry.key)),
                  children: [
                    _Record(value: Map<String, dynamic>.from(entry.value)),
                  ],
                )
              : entry.value is List
              ? ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    '${_label(entry.key)} (${(entry.value as List).length})',
                  ),
                  children: [
                    for (final item in entry.value as List)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: item is Map
                            ? _Record(value: Map<String, dynamic>.from(item))
                            : SelectableText('$item'),
                      ),
                  ],
                )
              : SelectableText('${_label(entry.key)}: ${entry.value ?? '—'}'),
        ),
    ],
  );
}

class _AdminConfirm extends StatefulWidget {
  const _AdminConfirm({
    required this.action,
    required this.target,
    required this.phrase,
    required this.authenticate,
    this.useGoogle = false,
  });
  final String action, target, phrase;
  final Future<void> Function(String) authenticate;
  final bool useGoogle;
  @override
  State<_AdminConfirm> createState() => _AdminConfirmState();
}

class _AdminConfirmState extends State<_AdminConfirm> {
  final form = GlobalKey<FormState>(),
      password = TextEditingController(),
      confirmation = TextEditingController();
  final focus = FocusNode();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    password.dispose();
    confirmation.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      await widget.authenticate(password.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = friendlyError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: Text(widget.action),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SelectableText('Account: ${widget.target}'),
                const SizedBox(height: 12),
                if (widget.useGoogle)
                  const Text(
                    'Confirm your identity with the same Google account before continuing.',
                  ),
                if (!widget.useGoogle)
                  PasswordField(
                    controller: password,
                    focusNode: focus,
                    label: 'Your administrator password',
                    validator: (v) =>
                        v == null || v.isEmpty ? 'Enter your password' : null,
                  ),
                TextFormField(
                  controller: confirmation,
                  decoration: InputDecoration(
                    labelText: 'Type ${widget.phrase}',
                  ),
                  validator: (v) => v?.trim() == widget.phrase
                      ? null
                      : 'Type ${widget.phrase} to continue',
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: busy ? null : submit,
          child: Text(busy ? 'Authenticating…' : 'Confirm'),
        ),
      ],
    ),
  );
}

class _AdminFields extends StatefulWidget {
  const _AdminFields({required this.title, required this.labels});
  final String title;
  final List<String> labels;
  @override
  State<_AdminFields> createState() => _AdminFieldsState();
}

class _AdminFieldsState extends State<_AdminFields> {
  final form = GlobalKey<FormState>();
  late final fields = {
    for (final label in widget.labels) label: TextEditingController(),
  };
  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 450,
      child: SingleChildScrollView(
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in fields.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: TextFormField(
                    controller: entry.value,
                    maxLength: entry.key == 'Message'
                        ? 600
                        : entry.key == 'Title'
                        ? 100
                        : entry.key == 'Name'
                        ? 80
                        : entry.key == 'User ID'
                        ? 128
                        : 254,
                    maxLines: entry.key == 'Message' ? 4 : 1,
                    decoration: InputDecoration(labelText: entry.key),
                    validator: entry.key == 'Name'
                        ? validateName
                        : entry.key == 'Email'
                        ? validEmail
                        : requiredText,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate())
            Navigator.pop(
              context,
              fields.map((key, value) => MapEntry(key, value.text.trim())),
            );
        },
        child: const Text('Continue'),
      ),
    ],
  );
}
