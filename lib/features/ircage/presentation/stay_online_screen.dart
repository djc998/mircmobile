/// Stay online on other networks: pick DALnet, EFnet or Undernet and
/// IRCage's bouncer keeps you on it while the app is closed. One tap; the
/// app signs in to the bouncer with the IRCage account and sends the
/// bouncer's commands itself (docs/features/stay-online.md).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/core/ui/adaptive.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/data/saved_connection.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/application/ircage_bouncer.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:material_ui/material_ui.dart';

/// At most this many networks per person (soju's max-user-networks).
const int maxOutsideNetworks = 3;

class StayOnlineScreen extends ConsumerStatefulWidget {
  const StayOnlineScreen({super.key});

  @override
  ConsumerState<StayOnlineScreen> createState() => _StayOnlineScreenState();
}

class _StayOnlineScreenState extends ConsumerState<StayOnlineScreen> {
  late final _nick = TextEditingController(
    text:
        ref.read(savedConnectionRepositoryProvider).load()?.nick ??
        ref.read(ircageAccountRepositoryProvider).accountName ??
        '',
  );
  String? _nickError;
  final Set<String> _adding = {};

  @override
  void initState() {
    super.initState();
    // Shows what's already on the bouncer.
    if (ref.read(ircageAccountRepositoryProvider).accountName != null) {
      unawaited(openIrcageBouncer(ref));
    }
  }

  @override
  void dispose() {
    _nick.dispose();
    super.dispose();
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _add(OutsideNetwork network) async {
    final nick = _nick.text.trim();
    if (!isValidNick(nick)) {
      setState(
        () => _nickError =
            'Letters, numbers and _-[]{}|^ only, starting with a letter',
      );
      return;
    }
    setState(() => _nickError = null);
    if (!network.tls) {
      final ok = await confirmAction(
        context,
        title: '${network.name} is not encrypted',
        message:
            '${network.name} has no encrypted connections. Your app talks to '
            'IRCage securely, but between IRCage and ${network.name} your '
            'messages, and a NickServ password if you identify, can be read '
            'on the way. Add it anyway?',
        confirmLabel: 'Add anyway',
      );
      if (!ok || !mounted) return;
    }
    setState(() => _adding.add(network.id));
    final result = await addOutsideNetwork(ref, network, nick: nick);
    if (!mounted) return;
    setState(() => _adding.remove(network.id));
    switch (result) {
      case AddResult.sent:
        _say(
          'Adding ${network.name}. It opens in your list once connected, '
          'and stays online when the app is closed.',
        );
      case AddResult.notSignedIn:
        _say('Sign in to IRCage first.');
      case AddResult.notReachable:
        _say(
          "Couldn't reach IRCage's stay-online service. It's in a trial "
          'for a few testers; if you are one, try again in a minute.',
        );
    }
  }

  Future<void> _remove(String name) async {
    final network = bouncerNetworksOf(ref.read(chatControllerProvider)).values
        .where((n) => n.name == name)
        .firstOrNull;
    if (network == null) return;
    final ok = await confirmAction(
      context,
      title: 'Stop staying online on $name?',
      message:
          'IRCage disconnects from $name and forgets its rooms there. Your '
          'saved messages on this device stay.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    if (!await removeOutsideNetwork(ref, network)) {
      _say("Couldn't reach IRCage's stay-online service. Try again.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final account = ref.watch(ircageAccountRepositoryProvider).accountName;
    final chat = ref.watch(chatControllerProvider);
    final onBouncer = bouncerNetworksOf(chat);
    final full = onBouncer.length >= maxOutsideNetworks;
    final list = ref.watch(outsideNetworksProvider);
    final muted = TypeScale.body.copyWith(color: tokens.textMuted);

    return Scaffold(
      appBar: AppBar(title: const Text('Stay online')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Text(
                  'IRCage keeps you connected to these networks while the '
                  'app is closed, so you stay in your rooms and nothing '
                  'said while you were away is lost. Up to '
                  '$maxOutsideNetworks networks.',
                  style: muted,
                ),
                const SizedBox(height: 16),
                if (account == null) ...[
                  Text(
                    'Sign in to IRCage to use it.',
                    style: TypeScale.body.copyWith(color: tokens.textPrimary),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton(
                      onPressed: () => context.push('/ircage?mode=signin'),
                      child: const Text('Sign in to IRCage'),
                    ),
                  ),
                ] else ...[
                  TextField(
                    controller: _nick,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'Your nickname on these networks',
                      errorText: _nickError,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 20),
                  ...switch (list) {
                    AsyncData(:final value) => [
                      for (final network in value)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _NetworkTile(
                            network: network,
                            onBouncer: findOnBouncer(chat, network),
                            adding: _adding.contains(network.id),
                            full: full,
                            onAdd: () => unawaited(_add(network)),
                            onRemove: (name) => unawaited(_remove(name)),
                          ),
                        ),
                    ],
                    AsyncError() => [
                      Text(
                        "Couldn't load the list of networks. Check your "
                        'connection.',
                        style: muted,
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: () =>
                              ref.invalidate(outsideNetworksProvider),
                          child: const Text('Try again'),
                        ),
                      ),
                    ],
                    _ => [const Center(child: CircularProgressIndicator())],
                  },
                  if (full)
                    Text(
                      'You have $maxOutsideNetworks networks, the most for '
                      'now. Remove one to add another.',
                      style: muted,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NetworkTile extends StatelessWidget {
  const _NetworkTile({
    required this.network,
    required this.onBouncer,
    required this.adding,
    required this.full,
    required this.onAdd,
    required this.onRemove,
  });

  final OutsideNetwork network;

  /// The network on the bouncer, when it's been added.
  final BouncerNetwork? onBouncer;
  final bool adding;
  final bool full;
  final VoidCallback onAdd;
  final void Function(String name) onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final added = onBouncer;
    return Material(
      color: tokens.surfaceRaised,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.line),
        borderRadius: BorderRadius.circular(tokens.radius(Radii.card)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    network.name,
                    style: TypeScale.heading.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                if (added != null)
                  TextButton(
                    onPressed: () => onRemove(added.name),
                    child: Text('Remove ${network.name}'),
                  )
                else if (adding)
                  const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  FilledButton(
                    onPressed: full ? null : onAdd,
                    child: Text('Add ${network.name}'),
                  ),
              ],
            ),
            if (network.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                network.description,
                style: TypeScale.body.copyWith(color: tokens.textMuted),
              ),
            ],
            if (!network.tls) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.lock_open, size: 16, color: tokens.mention),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Not encrypted beyond IRCage',
                      style: TypeScale.body.copyWith(color: tokens.mention),
                    ),
                  ),
                ],
              ),
            ],
            if (added != null) ...[
              const SizedBox(height: 8),
              Text(
                describeOutsideState(added),
                style: TypeScale.body.copyWith(color: tokens.textPrimary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
