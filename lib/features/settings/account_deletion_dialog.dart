import 'package:flutter/material.dart';
import '../../core/errors/app_error.dart';
import '../../widgets/common.dart';
import '../../widgets/password_field.dart';
import '../../widgets/required_label.dart';

class AccountDeletionDialog extends StatefulWidget {
  const AccountDeletionDialog({
    super.key,
    required this.onDelete,
    this.useGoogle = false,
  });
  final Future<void> Function(String password) onDelete;
  final bool useGoogle;
  @override
  State<AccountDeletionDialog> createState() => _AccountDeletionDialogState();
}

class _AccountDeletionDialogState extends State<AccountDeletionDialog> {
  final form = GlobalKey<FormState>();
  final password = TextEditingController(),
      confirmation = TextEditingController();
  final passwordFocus = FocusNode();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    password.dispose();
    confirmation.dispose();
    passwordFocus.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    if (!validateAndReveal(form)) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.onDelete(password.text);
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
      title: const Text('Delete your account permanently?'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Your account will be locked immediately. Your profile, meals, photos and chat will be permanently removed. ${widget.useGoogle ? 'Confirm your identity with Google' : 'Enter your current password'} and type DELETE to confirm.',
                ),
                const SizedBox(height: 16),
                if (!widget.useGoogle)
                  PasswordField(
                    controller: password,
                    focusNode: passwordFocus,
                    label: 'Current password',
                    validator: (v) => v == null || v.isEmpty
                        ? 'Enter your current password'
                        : null,
                  ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: confirmation,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    label: RequiredLabel('Type DELETE'),
                  ),
                  validator: (v) => v?.trim() == 'DELETE'
                      ? null
                      : 'Type DELETE to confirm account deletion',
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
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
          child: Text(
            busy
                ? 'Requesting deletion…'
                : widget.useGoogle
                ? 'Confirm with Google and delete'
                : 'Delete account',
          ),
        ),
      ],
    ),
  );
}
