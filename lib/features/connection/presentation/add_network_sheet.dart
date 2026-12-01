/// Adding a network from the list: a nickname, and how to connect, either
/// Always on (IRCage's bouncer keeps you on it while the app is closed) or
/// Direct (only while the app is open). A sheet on a phone, a dialog on a
/// wide window (docs/features/networks.md).
library;

import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/ircage/data/always_on_access.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:material_ui/material_ui.dart';

/// What the person chose: a nickname, Always on or Direct, and an optional
/// login to a registered nickname (Direct: kept on the device only; Always
/// on: as the network allows, see [alwaysOnLoginNote]).
typedef AddNetworkChoice = ({
  String nick,
  bool alwaysOn,
  ({String account, String password})? login,

  /// Register the nickname first (then Direct, whatever [alwaysOn] says).
  bool register,
});

/// Why Always on can't be picked for a network, or null when it can (or
/// when [access] isn't known: the server decides).
String? alwaysOnUnavailable(
  OutsideNetwork network, {
  required AlwaysOnAccess access,
  required int used,
  required bool alreadyOn,
}) {
  if (!network.alwaysOn) {
    return 'Not available for ${network.name}: its servers each have their '
        'own certificate.';
  }
  if (alreadyOn) return null;
  switch (access.state) {
    case AlwaysOnState.full:
      return 'All places are taken right now. Try again another day.';
    case AlwaysOnState.blocked:
      return 'Not available for your IRCage account. Contact support if '
          "that's a mistake.";
    case AlwaysOnState.open:
    case AlwaysOnState.unknown:
  }
  if (!access.anyNetwork && !(network.tls && network.ipv6)) {
    return 'Not available for ${network.name} for now.';
  }
  return switch (access.networks) {
    final max? when used >= max =>
      'You have $max network${max == 1 ? '' : 's'} always on, the most for '
          'now. Remove one to add another.',
    _ => null,
  };
}

/// Asks how to add [network]. [signedIn] is whether there's an IRCage
/// account on this device (Always on needs it; choosing it without one
/// still returns, and the caller asks the person to sign in). [used] is
/// how many networks are Always on already.
Future<AddNetworkChoice?> showAddNetworkSheet(
  BuildContext context, {
  required OutsideNetwork network,
  required String nick,
  required bool signedIn,
  required int used,
  AlwaysOnAccess access = const AlwaysOnAccess(),
}) {
  final form = _AddNetworkForm(
    network: network,
    nick: nick,
    signedIn: signedIn,
    used: used,
    access: access,
  );
  if (MediaQuery.sizeOf(context).width >= wideLayoutWidth) {
    return showDialog<AddNetworkChoice>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: form,
        ),
      ),
    );
  }
  return showModalBottomSheet<AddNetworkChoice>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => form,
  );
}

/// "0 of 1 used", and that the limit may change.
String _limitNote(AlwaysOnAccess access, int used) => switch (access.networks) {
  final max? => '$used of $max used; the limit may change.',
  null => '',
};

/// What happens to a login on an Always on network, in plain words; null
/// when the bouncer can't log in there.
String? alwaysOnLoginNote(OutsideNetwork n) => switch (n.login) {
  OutsideLogin.certificate when n.needsLogin =>
    "${n.name} only lets IRCage's server in with a registered nickname that "
        'has a confirmed email. IRCage logs in with your password once, '
        "swaps it for a certificate, and doesn't keep it.",
  OutsideLogin.certificate =>
    'IRCage links a certificate to your nickname, using your password '
        "once. The password isn't kept.",
  OutsideLogin.password || OutsideLogin.nickserv =>
    'IRCage keeps this password on its server, to log you in while your '
        "phone is off. It's deleted when you remove ${n.name}.",
  OutsideLogin.none => null,
};

/// The note under "I have a registered nickname".
String loginNote(OutsideNetwork n, {required bool alwaysOn}) => alwaysOn
    ? alwaysOnLoginNote(n) ?? ''
    : 'Logs in each time it connects. The password stays on this device.';

/// From this width, the Networks screen uses two panes and Add a dialog.
const double wideLayoutWidth = 900;

class _AddNetworkForm extends StatefulWidget {
  const _AddNetworkForm({
    required this.network,
    required this.nick,
    required this.signedIn,
    required this.used,
    required this.access,
  });

  final OutsideNetwork network;
  final String nick;
  final bool signedIn;
  final int used;
  final AlwaysOnAccess access;

  @override
  State<_AddNetworkForm> createState() => _AddNetworkFormState();
}

class _AddNetworkFormState extends State<_AddNetworkForm> {
  late final _nick = TextEditingController(text: widget.nick);
  late final String? _unavailable = alwaysOnUnavailable(
    widget.network,
    access: widget.access,
    used: widget.used,
    alreadyOn: false,
  );
  late bool _alwaysOn = _unavailable == null && widget.signedIn;
  bool _registered = false;
  final _account = TextEditingController();
  final _password = TextEditingController();
  String? _nickError;
  String? _loginError;

  /// Always on there needs the login.
  bool get _mustLogIn => _alwaysOn && widget.network.needsLogin;

  @override
  void dispose() {
    _nick.dispose();
    _account.dispose();
    _password.dispose();
    super.dispose();
  }

  void _add() {
    final nick = _nick.text.trim();
    if (!isValidNick(nick)) {
      setState(
        () => _nickError =
            'Letters, numbers and _-[]{}|^ only, starting with a letter',
      );
      return;
    }
    ({String account, String password})? login;
    if ((_registered || _mustLogIn) &&
        (!_alwaysOn || alwaysOnLoginNote(widget.network) != null)) {
      final account = _account.text.trim().isEmpty
          ? nick
          : _account.text.trim();
      if (_password.text.isEmpty) {
        setState(() => _loginError = 'Enter the password for $account');
        return;
      }
      login = (account: account, password: _password.text);
    }
    Navigator.of(context)
        .pop((nick: nick, alwaysOn: _alwaysOn, login: login, register: false));
  }

  void _registerFirst() {
    final nick = _nick.text.trim();
    if (!isValidNick(nick)) return _add(); // says what's wrong
    Navigator.of(context)
        .pop((nick: nick, alwaysOn: false, login: null, register: true));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final n = widget.network;
    final muted = TypeScale.body.copyWith(color: tokens.textMuted);
    final joined = [
      if (describeUsers(n.users) case final u when u.isNotEmpty) u,
      if (n.tls) 'encrypted' else 'not encrypted',
    ].join(' · ');
    final facts = joined[0].toUpperCase() + joined.substring(1);
    final alwaysOnSubtitle =
        _unavailable ??
        (widget.signedIn
            ? 'Keeps your rooms and messages while the app is closed. '
                  '${_limitNote(widget.access, widget.used)}'
            : 'Keeps your rooms and messages while the app is closed. '
                  'Needs a free IRCage account; you sign in next.');
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: RadioGroup<bool>(
        groupValue: _alwaysOn,
        onChanged: (v) => setState(() => _alwaysOn = v ?? false),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              child: Text(
                'Add ${n.name}',
                style: TypeScale.heading.copyWith(color: tokens.textPrimary),
              ),
            ),
            const SizedBox(height: 2),
            Text(facts, style: muted),
            if (n.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(n.description, style: muted),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _nick,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _add(),
              decoration: InputDecoration(
                labelText: 'Nickname',
                errorText: _nickError,
                prefixIcon: const Icon(Icons.person),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            RadioListTile<bool>.adaptive(
              contentPadding: EdgeInsets.zero,
              value: true,
              enabled: _unavailable == null,
              title: const Text('Stay online with IRCage'),
              subtitle: Text(alwaysOnSubtitle),
            ),
            const RadioListTile<bool>.adaptive(
              contentPadding: EdgeInsets.zero,
              value: false,
              title: Text('Only while the app is open'),
              subtitle: Text('Connects straight from this device.'),
            ),
            if (!_alwaysOn || alwaysOnLoginNote(n) != null) ...[
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('I have a registered nickname'),
                subtitle: Text(loginNote(n, alwaysOn: _alwaysOn)),
                value: _registered || _mustLogIn,
                onChanged: _mustLogIn
                    ? null
                    : (v) => setState(() => _registered = v),
              ),
              if (_mustLogIn)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: _registerFirst,
                    child: const Text("I don't have one: register it"),
                  ),
                ),
              if (_registered || _mustLogIn) ...[
                TextField(
                  controller: _account,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Account (optional)',
                    helperText: 'When it differs from your nickname',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) {
                    if (_loginError != null) {
                      setState(() => _loginError = null);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: 'Password',
                    errorText: _loginError,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ] else if (n.tls)
              Text(
                "IRCage can't log in to a registered nickname on "
                '${n.name}; log in once it has connected.',
                style: muted,
              ),
            if (!n.tls) ...[
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.lock_open, size: 18, color: tokens.mention),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${n.name} has no encrypted connections: your '
                      'messages, and a NickServ password if you identify, '
                      'can be read on the way.',
                      style: TypeScale.body.copyWith(color: tokens.mention),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(onPressed: _add, child: Text('Add ${n.name}')),
          ],
        ),
      ),
    );
  }
}

/// Asks for the login to a registered nickname on an Always on network
/// already added: account (when it differs from [nick]) and password.
Future<({String account, String password})?> showAlwaysOnLoginDialog(
  BuildContext context, {
  required OutsideNetwork network,
  required String nick,
}) => showDialog(
  context: context,
  builder: (_) => _LoginDialog(network: network, nick: nick),
);

class _LoginDialog extends StatefulWidget {
  const _LoginDialog({required this.network, required this.nick});

  final OutsideNetwork network;
  final String nick;

  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<_LoginDialog> {
  final _account = TextEditingController();
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _account.dispose();
    _password.dispose();
    super.dispose();
  }

  void _done() {
    final account = _account.text.trim().isEmpty
        ? widget.nick
        : _account.text.trim();
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter the password for $account');
      return;
    }
    Navigator.pop(context, (account: account, password: _password.text));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Log in on ${widget.network.name}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(alwaysOnLoginNote(widget.network) ?? ''),
        const SizedBox(height: 12),
        TextField(
          controller: _account,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'Account (optional)',
            hintText: widget.nick,
            helperText: 'When it differs from your nickname',
          ),
        ),
        TextField(
          controller: _password,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _done(),
          decoration: InputDecoration(labelText: 'Password', errorText: _error),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(onPressed: _done, child: const Text('Log in')),
    ],
  );
}
