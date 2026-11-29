import 'package:flutter/material.dart';

import '../../focus/focusable_button.dart';
import '../../focus/focusable_text_field.dart';
import '../../i18n/strings.g.dart';
import '../../providers/holyarrs_account_provider.dart';
import '../../services/holyarrs/holyarrs_messages.dart';

/// Demande identifiant et mot de passe Jellyfin pour (r)ouvrir la session
/// HolyArrs. Rend `true` quand la session est ouverte.
Future<bool?> showHolyArrsSignInDialog(BuildContext context, HolyArrsAccountProvider account) => showDialog<bool>(
  context: context,
  builder: (_) => _HolyArrsSignInDialog(account: account),
);

class _HolyArrsSignInDialog extends StatefulWidget {
  const _HolyArrsSignInDialog({required this.account});

  final HolyArrsAccountProvider account;

  @override
  State<_HolyArrsSignInDialog> createState() => _HolyArrsSignInDialogState();
}

class _HolyArrsSignInDialogState extends State<_HolyArrsSignInDialog> {
  late final TextEditingController _user = TextEditingController(text: widget.account.lastUserName ?? '');
  final TextEditingController _password = TextEditingController();
  final FocusNode _userFocus = FocusNode(debugLabel: 'HolyArrsSignIn:User');
  final FocusNode _passwordFocus = FocusNode(debugLabel: 'HolyArrsSignIn:Password');
  final FocusNode _submitFocus = FocusNode(debugLabel: 'HolyArrsSignIn:Submit');
  final FocusNode _cancelFocus = FocusNode(debugLabel: 'HolyArrsSignIn:Cancel');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _user.dispose();
    _password.dispose();
    _userFocus.dispose();
    _passwordFocus.dispose();
    _submitFocus.dispose();
    _cancelFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await widget.account.signIn(_user.text.trim(), _password.text);
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _error = t.holyarrs.notConfigured);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = holyArrsErrorMessage(e);
        _busy = false;
      });
      // Le champ se réactive à la prochaine image : la télécommande retrouve
      // alors le mot de passe à corriger.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _passwordFocus.requestFocus();
      });
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasUser = _user.text.isNotEmpty;
    return AlertDialog(
      title: Text(t.holyarrs.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FocusableTextFormField(
            controller: _user,
            focusNode: _userFocus,
            autofocus: !hasUser,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: t.holyarrs.userName),
            onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
            onNavigateDown: _passwordFocus.requestFocus,
          ),
          const SizedBox(height: 12),
          FocusableTextFormField(
            controller: _password,
            focusNode: _passwordFocus,
            autofocus: hasUser,
            enabled: !_busy,
            obscureText: true,
            textInputAction: TextInputAction.go,
            decoration: InputDecoration(labelText: t.holyarrs.password),
            onFieldSubmitted: (_) => _busy ? null : _submit(),
            onNavigateUp: _userFocus.requestFocus,
            onNavigateDown: _submitFocus.requestFocus,
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
      actions: [
        FocusableButton(
          focusNode: _cancelFocus,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          onNavigateUp: _passwordFocus.requestFocus,
          onNavigateRight: _submitFocus.requestFocus,
          child: TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: Text(t.common.cancel),
          ),
        ),
        FocusableButton(
          focusNode: _submitFocus,
          useBackgroundFocus: true,
          onPressed: _busy ? null : _submit,
          onNavigateUp: _passwordFocus.requestFocus,
          onNavigateLeft: _cancelFocus.requestFocus,
          child: FilledButton(onPressed: _busy ? null : _submit, child: Text(t.holyarrs.signIn)),
        ),
      ],
    );
  }
}
