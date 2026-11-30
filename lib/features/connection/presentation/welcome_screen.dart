/// Welcome, on first launch only: the app's name, the IRCage card (create
/// an account or sign in) and Add a network. Once anything is set up,
/// launches reconnect what was open and go straight to the app; Your
/// networks are in the You tab (docs/features/networks.md,
/// docs/features/onboarding.md).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/application/network_hub.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';
import 'package:material_ui/material_ui.dart';

/// Route `/`.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  /// Set up already: reconnecting and on to the app, not a welcome.
  late final bool _returning = hasNetworksSetUp(ref);

  @override
  void initState() {
    super.initState();
    if (_returning) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goToApp());
    }
  }

  Future<void> _goToApp() async {
    if (!mounted) return;
    NetworkHub(context, ref).keepBuiltIns();
    if (ref.read(chatControllerProvider).networks.isEmpty) {
      await NetworkHub(context, ref).continueLast();
    }
    if (mounted) context.go('/chat');
  }

  /// Back from adding a network, there's an app to go to.
  Future<void> _addNetwork() async {
    await context.push('/add-network');
    if (mounted && hasNetworksSetUp(ref)) context.go('/chat');
  }

  @override
  Widget build(BuildContext context) {
    if (_returning) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final chat = ref.watch(chatControllerProvider);
    final hub = NetworkHub(context, ref);
    final tokens = AppTokens.of(context);
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: 'Appearance',
            icon: const Icon(Icons.palette_outlined),
            onPressed: () => context.push('/appearance'),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Hero(),
                  const SizedBox(height: 24),
                  _IrcageCard(
                    account: ref
                        .watch(ircageAccountRepositoryProvider)
                        .accountName,
                    session: chat.networks[ircageNetwork.host.toLowerCase()],
                    onContinue: () => unawaited(hub.openIrcageNetwork()),
                    onCreate: () => context.push('/ircage'),
                    onSignIn: () => context.push('/ircage?mode=signin'),
                  ),
                  const SizedBox(height: 24),
                  Semantics(
                    header: true,
                    child: Text(
                      'Or another network',
                      style: TypeScale.heading.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Libera.Chat, DALnet, EFnet and about 80 more, or any '
                    'server by its address.',
                    style: TypeScale.body.copyWith(color: tokens.textMuted),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Add a network'),
                      onPressed: () => unawaited(_addNetwork()),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The app's name, mark and line at the top of the welcome screen.
class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(tokens.radius(16)),
            ),
            child: Text(
              '#',
              style: TextStyle(
                color: tokens.onAccent,
                fontSize: 30,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: Text(
            'Welcome to IRCage',
            style: const TextStyle(
              fontSize: 30,
              height: 36 / 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ).copyWith(color: tokens.textPrimary),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Chat rooms, the way they used to be. Only better.',
          style: TypeScale.heading.copyWith(
            color: tokens.textMuted,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
  }
}

/// IRCage's own network, first on the welcome screen: create an account or
/// sign in, or continue with the saved account.
class _IrcageCard extends StatelessWidget {
  const _IrcageCard({
    required this.account,
    required this.session,
    required this.onContinue,
    required this.onCreate,
    required this.onSignIn,
  });

  /// The saved account name, or null when not signed in on this device.
  final String? account;
  final NetworkSession? session;
  final VoidCallback onContinue;
  final VoidCallback onCreate;
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final open =
        session != null && session!.status != IrcConnectionStatus.disconnected;
    return Card(
      elevation: 0,
      color: Color.alphaBlend(tokens.accentSoft, tokens.surface),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radius(Radii.card)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.cloud_done_outlined, color: tokens.onAccentSoft),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Chat on IRCage',
                      style: TypeScale.heading.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
                if (open) const Chip(label: Text('Connected')),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Our own network, with a free account. You stay in your rooms '
              'and your messages wait for you, even while the app is closed.',
              style: TypeScale.body.copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: 12),
            if (account case final name?)
              FilledButton.icon(
                icon: const Icon(Icons.login),
                label: Text(open ? 'Go to IRCage' : 'Continue as $name'),
                onPressed: onContinue,
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: onCreate,
                    child: const Text('Create account'),
                  ),
                  OutlinedButton(
                    // Readable on the tinted card (the accent isn't, quite).
                    style: OutlinedButton.styleFrom(
                      foregroundColor: tokens.onAccentSoft,
                      side: BorderSide(color: tokens.onAccentSoft),
                    ),
                    onPressed: onSignIn,
                    child: const Text('Sign in'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
