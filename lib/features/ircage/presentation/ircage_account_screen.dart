import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';
import 'package:material_ui/material_ui.dart';

enum _Step { signUp, code, signIn }

/// Chat on IRCage: create an account (name, email, password, then the code
/// from the email) or sign in, then connect. No server settings anywhere.
class IrcageAccountScreen extends ConsumerStatefulWidget {
  const IrcageAccountScreen({super.key, this.signIn = false});

  /// Start on Sign in instead of Create account.
  final bool signIn;

  @override
  ConsumerState<IrcageAccountScreen> createState() =>
      _IrcageAccountScreenState();
}

class _IrcageAccountScreenState extends ConsumerState<IrcageAccountScreen> {
  late _Step _step = widget.signIn ? _Step.signIn : _Step.signUp;
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _showPassword = false;
  bool _busy = false;
  String? _error;

  /// Shown above the code field, when sign-in found an unconfirmed account.
  String? _codeNote;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  IrcageAccountService get _service => ref.read(ircageAccountServiceProvider);

  String get _account => _name.text.trim();

  IrcageCredentials get _credentials =>
      IrcageCredentials(account: _account, password: _password.text);

  static const _unreachable =
      "Couldn't reach IRCage. Check your internet connection and try again.";

  /// What's wrong with the form, or null.
  String? _checkForm({required bool signUp}) {
    if (!isValidNick(_account) || _account.length > 32) {
      return 'Names use letters, numbers and _-[]{}|^, start with a letter, '
          'and have at most 32 characters.';
    }
    if (signUp &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim())) {
      return 'Enter your email address. The code to confirm your account '
          'goes there.';
    }
    if (_password.text.length < 8) {
      return signUp
          ? 'Choose a password with at least 8 characters.'
          : 'Enter your password.';
    }
    return null;
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signUp() async {
    final problem = _checkForm(signUp: true);
    if (problem != null) return setState(() => _error = problem);
    await _run(() async {
      final outcome = await _service.signUp(
        account: _account,
        email: _email.text.trim(),
        password: _password.text,
      );
      if (!mounted) return;
      switch (outcome.result) {
        case SignUpResult.needsCode:
          setState(() {
            _codeNote = null;
            _step = _Step.code;
          });
        case SignUpResult.done:
          await _finish();
        case SignUpResult.accountTaken:
          setState(
            () => _error =
                'Someone already has the name $_account. Try another one, '
                'or sign in if it is yours.',
          );
        case SignUpResult.badName:
          setState(() => _error = "That name can't be used. Try another one.");
        case SignUpResult.badEmail:
          setState(
            () => _error =
                "That email address can't be used. Check it, or try "
                'another one.',
          );
        case SignUpResult.badPassword:
          setState(() => _error = "That password can't be used. Try another.");
        case SignUpResult.failed:
          setState(() => _error = outcome.message ?? _unreachable);
      }
    });
  }

  Future<void> _verify() async {
    final code = IrcageAccountService.codeFrom(_code.text);
    if (code.isEmpty) {
      return setState(() => _error = 'Paste the code from the email.');
    }
    await _run(() async {
      final result = await _service.verify(account: _account, code: code);
      if (!mounted) return;
      switch (result) {
        case VerifyResult.done:
          await _finish();
        case VerifyResult.wrongCode:
          setState(
            () => _error =
                "That code didn't work. Copy it again from the email (the "
                'newest one, if there are several).',
          );
        case VerifyResult.failed:
          setState(() => _error = _unreachable);
      }
    });
  }

  Future<void> _signIn() async {
    final problem = _checkForm(signUp: false);
    if (problem != null) return setState(() => _error = problem);
    await _run(() async {
      final result = await _service.checkSignIn(
        account: _account,
        password: _password.text,
      );
      if (!mounted) return;
      switch (result) {
        case SignInResult.ok:
          await _finish();
        case SignInResult.wrongPassword:
          setState(
            () => _error = "That name and password don't match. Try again.",
          );
        case SignInResult.needsCode:
          setState(() {
            _codeNote =
                'Your account still needs the code we emailed when you '
                'signed up.';
            _step = _Step.code;
          });
        case SignInResult.failed:
          setState(() => _error = _unreachable);
      }
    });
  }

  Future<void> _finish() async {
    TextInput.finishAutofillContext();
    await openIrcage(ref, _credentials);
    if (mounted) context.go('/chat');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final muted = TypeScale.body.copyWith(color: tokens.textMuted);
    return Scaffold(
      appBar: AppBar(
        title: Text(switch (_step) {
          _Step.signUp => 'Create your IRCage account',
          _Step.code => 'Check your email',
          _Step.signIn => 'Sign in to IRCage',
        }),
      ),
      body: SafeArea(
        // Top of the screen, centred across on wide ones.
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_step != _Step.code) ...[
                      Text(
                        'A free account on our own network. You stay in '
                        'your rooms and your messages wait for you, even '
                        'while the app is closed.',
                        style: muted,
                      ),
                      const SizedBox(height: 16),
                      SegmentedButton<_Step>(
                        segments: const [
                          ButtonSegment(
                            value: _Step.signUp,
                            label: Text('Create account'),
                          ),
                          ButtonSegment(
                            value: _Step.signIn,
                            label: Text('Sign in'),
                          ),
                        ],
                        selected: {_step},
                        onSelectionChanged: _busy
                            ? null
                            : (s) => setState(() {
                                _step = s.first;
                                _error = null;
                              }),
                      ),
                      const SizedBox(height: 20),
                    ],
                    ...switch (_step) {
                      _Step.signUp => _signUpFields(muted),
                      _Step.code => _codeFields(muted),
                      _Step.signIn => _signInFields(),
                    },
                    if (_error case final error?) ...[
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          style: TypeScale.body.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : switch (_step) {
                              _Step.signUp => _signUp,
                              _Step.code => _verify,
                              _Step.signIn => _signIn,
                            },
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(switch (_step) {
                              _Step.signUp => 'Create account',
                              _Step.code => 'Confirm',
                              _Step.signIn => 'Sign in',
                            }),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _nameField({required bool newAccount}) => TextField(
    controller: _name,
    autocorrect: false,
    enabled: !_busy,
    textInputAction: TextInputAction.next,
    autofillHints: [
      if (newAccount) AutofillHints.newUsername else AutofillHints.username,
    ],
    decoration: InputDecoration(
      labelText: newAccount ? 'Choose a name' : 'Name',
      helperText: newAccount
          ? 'Your nickname and your login. Letters, numbers and _-[]{}|^'
          : null,
      helperMaxLines: 2,
      prefixIcon: const Icon(Icons.person),
      border: const OutlineInputBorder(),
    ),
  );

  Widget _passwordField({required bool newAccount}) => TextField(
    controller: _password,
    enabled: !_busy,
    obscureText: !_showPassword,
    autocorrect: false,
    enableSuggestions: false,
    autofillHints: [
      if (newAccount) AutofillHints.newPassword else AutofillHints.password,
    ],
    onSubmitted: (_) => newAccount ? _signUp() : _signIn(),
    decoration: InputDecoration(
      labelText: newAccount ? 'Choose a password' : 'Password',
      helperText: newAccount ? 'At least 8 characters' : null,
      prefixIcon: const Icon(Icons.lock_outline),
      suffixIcon: IconButton(
        tooltip: _showPassword ? 'Hide password' : 'Show password',
        icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
        onPressed: () => setState(() => _showPassword = !_showPassword),
      ),
      border: const OutlineInputBorder(),
    ),
  );

  List<Widget> _signUpFields(TextStyle muted) => [
    _nameField(newAccount: true),
    const SizedBox(height: 12),
    TextField(
      controller: _email,
      enabled: !_busy,
      autocorrect: false,
      keyboardType: TextInputType.emailAddress,
      textInputAction: TextInputAction.next,
      autofillHints: const [AutofillHints.email],
      decoration: const InputDecoration(
        labelText: 'Email',
        helperText:
            "For the code that confirms your account. It's never shown "
            'to anyone.',
        helperMaxLines: 2,
        prefixIcon: Icon(Icons.mail_outline),
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 12),
    _passwordField(newAccount: true),
    const SizedBox(height: 12),
    Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('By creating an account you agree to the ', style: muted),
        InkWell(
          onTap: () => context.push('/terms?read=1'),
          child: Text(
            'terms of use',
            style: muted.copyWith(decoration: TextDecoration.underline),
          ),
        ),
        Text('.', style: muted),
      ],
    ),
  ];

  List<Widget> _codeFields(TextStyle muted) => [
    Text(
      _codeNote ??
          'We sent a code to ${_email.text.trim()}. It can take a minute. '
              'Check your spam folder too.',
      style: TypeScale.body,
    ),
    if (_codeNote != null) ...[
      const SizedBox(height: 8),
      Text('Check your spam folder too.', style: muted),
    ],
    const SizedBox(height: 16),
    TextField(
      controller: _code,
      enabled: !_busy,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: const [AutofillHints.oneTimeCode],
      onSubmitted: (_) => _verify(),
      decoration: const InputDecoration(
        labelText: 'Code',
        helperText: 'Paste the code, or the whole line with it from the email',
        helperMaxLines: 2,
        prefixIcon: Icon(Icons.pin_outlined),
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 8),
    Text(
      'Codes work for 32 hours. You can close the app and come back: sign '
      'in with your name and password and this step comes back.',
      style: muted,
    ),
  ];

  List<Widget> _signInFields() => [
    _nameField(newAccount: false),
    const SizedBox(height: 12),
    _passwordField(newAccount: false),
    const SizedBox(height: 8),
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Forgot your password?'),
            content: const Text(
              'Email support@ircage.com from the address you signed up '
              'with, and we will reset it. Resetting it yourself by email '
              'is coming soon.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        ),
        child: const Text('Forgot password?'),
      ),
    ),
  ];
}
