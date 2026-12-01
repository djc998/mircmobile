/// Your networks, in the You tab (on the Mac, opened from the sidebar): one
/// row each for IRCage, your Always on and Direct networks, with a badge,
/// how it's doing, your nickname there, one menu, and under an open one its
/// server messages and favorite rooms not joined yet
/// (docs/features/networks.md).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/core/ui/unread_badge.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/application/network_hub.dart';
import 'package:irc_client/features/connection/data/custom_networks.dart';
import 'package:irc_client/features/favorites/application/room_prefs_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:material_ui/material_ui.dart';

class YourNetworksSection extends ConsumerWidget {
  const YourNetworksSection({
    required this.onChangeNick,
    this.onOpenChat,
    super.key,
  });

  /// Opens the change-nickname dialog for a connected network.
  final Future<void> Function(String networkId) onChangeNick;

  /// After a network's server messages are picked (phones open the chat).
  final VoidCallback? onOpenChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ref.watch(chatControllerProvider);
    final prefs = ref.watch(roomPrefsProvider);
    final signedIn = ref.watch(ircageAccountNameProvider) != null;
    final rows = yourNetworks(
      chat: chat,
      custom: ref.watch(customNetworksProvider),
      signedIn: signedIn,
    );
    // The menus offer what the list says each network can do.
    ref.watch(outsideNetworksProvider);
    final hub = NetworkHub(context, ref);
    final theme = Theme.of(context);
    final tokens = AppTokens.of(context);
    final controller = ref.read(chatControllerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Semantics(
            header: true,
            child: Text(
              'Your networks',
              style: TypeScale.meta.copyWith(
                color: tokens.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        // Always a way in: signing out takes the IRCage row away.
        if (!signedIn && !rows.any((n) => n.kind == YourNetworkKind.ircage))
          ListTile(
            leading: const Icon(Icons.login),
            title: const Text(
              'IRCage',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: const Text('Not signed in'),
            trailing: TextButton(
              onPressed: () => unawaited(context.push('/ircage?mode=signin')),
              child: const Text('Sign in', semanticsLabel: 'Sign in to IRCage'),
            ),
            onTap: () => unawaited(context.push('/ircage?mode=signin')),
          ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              'None yet. Add one below.',
              style: TypeScale.body.copyWith(color: tokens.textMuted),
            ),
          ),
        for (final n in rows) ...[
          ListTile(
            leading: _StatusDot(status: n.session?.status, bouncer: n.bouncer),
            title: Text(
              n.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            // Wraps: a long nickname or large text needs the width.
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(describeYourNetwork(n)),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_badge(n.kind) case final label?) _Badge(label: label),
                    if (n.session case final s? when s.isConnected)
                      ActionChip(
                        avatar: const Icon(Icons.edit, size: 16),
                        label: Text(s.nick),
                        tooltip: 'Change nickname on ${n.name}',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => unawaited(onChangeNick(s.id)),
                      ),
                  ],
                ),
              ],
            ),
            trailing: PopupMenuButton<VoidCallback>(
              tooltip: 'Options for ${n.name}',
              icon: const Icon(Icons.more_vert, size: 20),
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                for (final a in hub.menu(n))
                  PopupMenuItem(value: a.onSelected, child: Text(a.label)),
              ],
            ),
            onTap: () async {
              if (await hub.open(n)) onOpenChat?.call();
            },
          ),
          if (n.session case final s?) ...[
            for (final b in chat.buffersFor(s.id))
              if (b.isStatus)
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: 56, right: 16),
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('Server messages'),
                  trailing: UnreadBadge(count: b.unread, mention: b.mentioned),
                  onTap: () {
                    controller.selectBuffer(b.key);
                    onOpenChat?.call();
                  },
                ),
            for (final room in prefs.favoritesFor(s.id))
              if (!chat.buffers.containsKey(ChatState.bufferKey(s.id, room)))
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: 56, right: 16),
                  leading: Icon(Icons.star_border, color: theme.disabledColor),
                  title: Text(room, style: TextStyle(color: theme.hintColor)),
                  trailing: Text('Join', style: theme.textTheme.labelSmall),
                  enabled: s.isConnected,
                  onTap: () {
                    controller.joinRoom(room, networkId: s.id);
                  },
                ),
          ],
        ],
      ],
    );
  }

  static String? _badge(YourNetworkKind kind) => switch (kind) {
    YourNetworkKind.ircage || YourNetworkKind.alwaysOn => 'Always on',
    YourNetworkKind.direct => 'Direct',
    YourNetworkKind.other => null,
  };
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({this.status, this.bouncer});

  final IrcConnectionStatus? status;
  final BouncerNetwork? bouncer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected =
        status == IrcConnectionStatus.connected ||
        (status == null && bouncer?.state == 'connected');
    final waiting = switch (status) {
      IrcConnectionStatus.connecting ||
      IrcConnectionStatus.registering ||
      IrcConnectionStatus.reconnecting => true,
      _ => bouncer?.state == 'connecting',
    };
    return ExcludeSemantics(
      child: Icon(
        Icons.circle,
        size: 10,
        color: connected
            ? Colors.green
            : waiting
            ? Colors.orange
            : theme.colorScheme.outline,
      ),
    );
  }
}

/// "Always on" or "Direct".
class _Badge extends StatelessWidget {
  const _Badge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final on = label == 'Always on';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: on
            ? Color.alphaBlend(tokens.accentSoft, tokens.surfaceRaised)
            : tokens.surface,
        border: on ? null : Border.all(color: tokens.line),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TypeScale.body.copyWith(
          fontSize: 12,
          color: on ? tokens.onAccentSoft : tokens.textMuted,
        ),
      ),
    );
  }
}
