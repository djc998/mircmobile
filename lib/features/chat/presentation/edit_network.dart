/// Editing or removing a network you added, from the chat screen: the same
/// form as on the welcome screen (server, port, TLS, name, server password,
/// Remove).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/irc/cap_negotiator.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/data/custom_networks.dart';
import 'package:irc_client/features/connection/data/saved_connection.dart';
import 'package:irc_client/features/connection/presentation/custom_network_sheet.dart';
import 'package:material_ui/material_ui.dart';

/// Whether [networkId] is a network the user added (not a built-in one, not
/// one of a bouncer's networks), so it can be edited.
bool canEditNetwork(WidgetRef ref, String networkId) {
  final session = ref.read(chatControllerProvider).networks[networkId];
  if (session == null || session.config.bouncerNetwork != null) return false;
  return ref.read(customNetworksProvider.notifier).find(session.config.host) !=
      null;
}

/// Opens the form for [networkId]. Save keeps the change for the next
/// connect; Save and connect reconnects with it; Remove forgets the
/// network and closes it ([close] does the closing).
Future<void> editAddedNetwork(
  BuildContext context,
  WidgetRef ref,
  String networkId, {
  required Future<void> Function(String networkId) close,
}) async {
  final session = ref.read(chatControllerProvider).networks[networkId];
  if (session == null) return;
  final networks = ref.read(customNetworksProvider.notifier);
  final editing = networks.find(session.config.host);
  if (editing == null) return;
  final result = await showCustomNetworkSheet(context, editing: editing);
  if (result == null || !context.mounted) return;
  switch (result.action) {
    case CustomNetworkAction.removed:
      await close(networkId);
    case CustomNetworkAction.saved:
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Saved. ${result.network.displayName} uses it the next time it '
            'connects.',
          ),
        ),
      );
    case CustomNetworkAction.connect:
      final n = result.network;
      final password = await networks.password(n.host);
      final login = await ref
          .read(savedConnectionRepositoryProvider)
          .credentialsFor(n.host);
      if (!context.mounted) return;
      final old = session.config;
      final sameHost = n.host.toLowerCase() == old.host.toLowerCase();
      final config = IrcConnectionConfig(
        host: n.host,
        port: n.port,
        useTls: n.useTls,
        nick: session.nick,
        username: old.username,
        realname: old.realname,
        serverPassword: password == null || password.isEmpty ? null : password,
        sasl: login == null
            ? null
            : SaslCredentials(account: login.account, password: login.password),
        autoJoin: old.autoJoin,
        autoReconnect: old.autoReconnect,
        // A certificate trusted for the old server isn't for a new one.
        trustedFingerprints: sameHost ? old.trustedFingerprints : const {},
      );
      final chat = ref.read(chatControllerProvider.notifier);
      // A new server is a new network; the old one closes.
      if (!sameHost) await chat.removeNetwork(networkId);
      await chat.connect(config);
  }
}
