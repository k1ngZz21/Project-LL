import 'package:flutter/material.dart';

import '../learnlite/learnlite_api.dart' show plainErrorText;

/// Asks the signed-in administrator for their password again before the
/// admin dashboard opens. The server starts an admin session only for a
/// sign-in made in the last few minutes, so an old or stolen sign-in on
/// this device cannot open it on its own.
///
/// [confirm] checks the password (Firebase re-authentication) and opens the
/// dashboard; its failure message is shown in the dialog. Returns true once
/// [confirm] succeeded, false when the administrator cancelled.
Future<bool> showConfirmPasswordDialog(
  BuildContext context, {
  required String? email,
  required Future<void> Function(String password) confirm,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ConfirmPasswordDialog(email: email, confirm: confirm),
  );
  return confirmed ?? false;
}

class ConfirmPasswordDialog extends StatefulWidget {
  const ConfirmPasswordDialog({
    required this.email,
    required this.confirm,
    super.key,
  });

  final String? email;
  final Future<void> Function(String password) confirm;

  @override
  State<ConfirmPasswordDialog> createState() => _ConfirmPasswordDialogState();
}

class _ConfirmPasswordDialogState extends State<ConfirmPasswordDialog> {
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _error = 'Enter your password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.confirm(password);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      _password.clear();
      setState(() {
        _busy = false;
        _error = plainErrorText(
          error,
          fallback: 'Your password could not be checked. Try again.',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.email;
    return AlertDialog(
      key: const ValueKey('confirm-admin-password'),
      title: const Text('Confirm your password'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              email == null || email.isEmpty
                  ? 'For your security, enter your password to open the admin dashboard.'
                  : 'For your security, enter the password for $email to open the admin dashboard.',
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('confirm-admin-password-field'),
              controller: _password,
              obscureText: _obscure,
              autofocus: true,
              enabled: !_busy,
              autofillHints: const [AutofillHints.password],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Password',
                errorText: _error,
                suffixIcon: IconButton(
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                  icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('confirm-admin-password-submit'),
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Continue'),
        ),
      ],
    );
  }
}
