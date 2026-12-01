/// Register a nickname on a network, step by step: a password and email,
/// then the code the network emails. NickServ's replies show as they come
/// (docs/features/networks.md).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/irc/hide_secrets.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/irc/nick_registration.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:material_ui/material_ui.dart';

/// A nickname registered here, with its password.
typedef RegisteredNick = ({String account, String password, bool confirmed});

/// Registers the nickname on [networkId], or logs in to it. Null when it
/// wasn't registered here.
Future<RegisteredNick?> showRegisterNick(
  BuildContext context,
  WidgetRef ref, {
  required String networkId,
  String? name,
}) async {
  final net = ref.read(chatControllerProvider).networks[networkId];
  if (net == null || !net.services.canRegisterNick) return null;
  return await showDialog<RegisteredNick>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _RegisterNick(session: net, name: name ?? net.label),
  );
}

enum _Step { form, code, logIn }

class _RegisterNick extends StatefulWidget {
  const _RegisterNick({required this.session, required this.name});

  final NetworkSession session;

  /// The network's name.
  final String name;

  @override
  State<_RegisterNick> createState() => _RegisterNickState();
}

class _RegisterNickState extends State<_RegisterNick> {
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _code = TextEditingController();
  final List<String> _replies = [];
  late final StreamSubscription<IrcEvent> _listening;
  late final String _nick = widget.session.client.nick;
  _Step _step = _Step.form;
  bool _asked = false;
  bool _waiting = false;
  bool _confirmed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _listening = widget.session.client.events.listen(_heard);
  }

  @override
  void dispose() {
    unawaited(_listening.cancel());
    _password.dispose();
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  String get _service => widget.session.services.nickServ;

  void _heard(IrcEvent e) {
    if (e is! MessageEvent || e.isOwn || e.history || !_asked) return;
    if (e.sender.toLowerCase() != 'nickserv') return;
    final text = stripFormatting(e.text).trim();
    if (text.isEmpty) return;
    setState(() {
      _waiting = false;
      // Never the password, even when NickServ repeats it.
      _replies.add(hideToldSecrets(text));
      if (_step == _Step.form) {
        switch (readRegisterReply(text)) {
          case RegisterReply.registered:
            _step = _Step.code;
          case RegisterReply.taken:
            _error =
                'Registered already. Log in if it is yours, or change '
                'your nickname first.';
          case RegisterReply.other:
        }
      } else if (_step == _Step.code && saysVerified(text)) {
        _confirmed = true;
      }
    });
  }

  void _send(String text) {
    widget.session.client.sendRaw('PRIVMSG $_service :$text');
    setState(() {
      _asked = true;
      _waiting = true;
      _error = null;
    });
  }

  bool _passwordOk() {
    if (_password.text.length < 6 || RegExp(r'\s').hasMatch(_password.text)) {
      setState(() => _error = 'Use at least 6 characters and no spaces.');
      return false;
    }
    return true;
  }

  void _register() {
    if (!_passwordOk()) return;
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = 'Type a valid email address.');
      return;
    }
    _replies.clear();
    _send(widget.session.services.registerNick(_password.text, email).text);
  }

  void _verify() {
    final command = verifyCommand(_code.text, nick: _nick, replies: _replies);
    if (command == null) {
      setState(() => _error = 'Paste the command or the code from the email.');
      return;
    }
    _send(command);
  }

  void _logIn() {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter the password.');
      return;
    }
    _replies.clear();
    _send(widget.session.services.identify(_password.text).text);
  }

  void _finish() => Navigator.pop(context, (
    account: _nick,
    password: _password.text,
    confirmed: _confirmed,
  ));

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final muted = TypeScale.body.copyWith(color: tokens.textMuted);
    final name = widget.name;
    return AlertDialog(
      title: Text(switch (_step) {
        _Step.logIn => 'Log in as $_nick',
        _Step.code when _confirmed => '$_nick is registered',
        _ => 'Register $_nick on $name',
      }),
      scrollable: true,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...switch (_step) {
              _Step.form => _form(name),
              _Step.code => _codeFields(name),
              _Step.logIn => [_passwordField('Password')],
            },
            if (_error case final e?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    e,
                    style: TypeScale.body.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            if (_waiting)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('Waiting for NickServ…', style: muted),
              ),
            if (_replies.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    'NickServ:\n${_replies.join('\n')}',
                    style: muted,
                  ),
                ),
              ),
            if (_step == _Step.form)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () => setState(() {
                    _step = _Step.logIn;
                    _error = null;
                  }),
                  child: const Text('I already registered this nickname'),
                ),
              ),
            // A reply that isn't recognized, or one that went missing.
            if (_step == _Step.form && _asked)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () => setState(() {
                    _step = _Step.code;
                    _error = null;
                  }),
                  child: const Text('I got a code by email'),
                ),
              ),
          ],
        ),
      ),
      actions: switch (_step) {
        _Step.form => [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(onPressed: _register, child: const Text('Register')),
        ],
        _Step.logIn => [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_asked ? 'Close' : 'Cancel'),
          ),
          FilledButton(onPressed: _logIn, child: const Text('Log in')),
        ],
        _Step.code when _confirmed => [
          FilledButton(onPressed: _finish, child: const Text('Done')),
        ],
        _Step.code => [
          TextButton(onPressed: _finish, child: const Text('No code needed')),
          FilledButton(onPressed: _verify, child: const Text('Confirm')),
        ],
      },
    );
  }

  Widget _passwordField(String label) => TextField(
    controller: _password,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(labelText: label),
  );

  List<Widget> _form(String name) => [
    Text(
      "This reserves $_nick for you on $name. It's separate from your IRCage "
      'account. The app remembers the password on this device.',
    ),
    const SizedBox(height: 12),
    _passwordField('New password for $name'),
    TextField(
      controller: _email,
      keyboardType: TextInputType.emailAddress,
      autocorrect: false,
      decoration: const InputDecoration(
        labelText: 'Email',
        helperText: 'The network sends a code to it',
      ),
    ),
  ];

  List<Widget> _codeFields(String name) => [
    if (_confirmed)
      Text('$name confirmed your email.')
    else ...[
      Text(
        'Check ${_email.text.trim()} for an email from $name (and the spam '
        'folder). Paste the command in it, or its code, here.',
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _code,
        autocorrect: false,
        enableSuggestions: false,
        onSubmitted: (_) => _verify(),
        decoration: const InputDecoration(
          labelText: 'Command or code from the email',
        ),
      ),
    ],
  ];
}
