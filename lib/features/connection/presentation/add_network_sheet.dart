/// Adding a network from the list: a nickname, and how to connect, either
/// Always on (IRCage's bouncer keeps you on it while the app is closed) or
/// Direct (only while the app is open). A sheet on a phone, a dialog on a
/// wide window (docs/features/networks.md).
library;

import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:material_ui/material_ui.dart';

/// At most this many networks Always on per person (soju's
/// max-user-networks).
const int maxAlwaysOn = 3;

/// What the person chose.
typedef AddNetworkChoice = ({String nick, bool alwaysOn});

/// Why Always on can't be picked for a network, or null when it can.
String? alwaysOnUnavailable(
  OutsideNetwork network, {
  required int used,
  required bool alreadyOn,
}) {
  if (!network.alwaysOn) {
    return 'Not available for ${network.name}: its servers each have their '
        'own certificate.';
  }
  if (alreadyOn) return null;
  if (used >= maxAlwaysOn) {
    return 'You have $maxAlwaysOn networks always on, the most for now. '
        'Remove one to add another.';
  }
  return null;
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
}) {
  final form = _AddNetworkForm(
    network: network,
    nick: nick,
    signedIn: signedIn,
    used: used,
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

/// From this width, the Networks screen uses two panes and Add a dialog.
const double wideLayoutWidth = 900;

class _AddNetworkForm extends StatefulWidget {
  const _AddNetworkForm({
    required this.network,
    required this.nick,
    required this.signedIn,
    required this.used,
  });

  final OutsideNetwork network;
  final String nick;
  final bool signedIn;
  final int used;

  @override
  State<_AddNetworkForm> createState() => _AddNetworkFormState();
}

class _AddNetworkFormState extends State<_AddNetworkForm> {
  late final _nick = TextEditingController(text: widget.nick);
  late final String? _unavailable = alwaysOnUnavailable(
    widget.network,
    used: widget.used,
    alreadyOn: false,
  );
  late bool _alwaysOn = _unavailable == null && widget.signedIn;
  String? _nickError;

  @override
  void dispose() {
    _nick.dispose();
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
    Navigator.of(context).pop((nick: nick, alwaysOn: _alwaysOn));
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
                  '${widget.used} of $maxAlwaysOn used.'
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
