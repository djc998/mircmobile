import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/core/irc/cap_negotiator.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/irc/networks.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/core/ui/adaptive.dart';
import 'package:irc_client/features/calls/application/call_controller.dart';
import 'package:irc_client/features/calls/presentation/call_widgets.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/data/custom_networks.dart';
import 'package:irc_client/features/connection/data/saved_connection.dart';
import 'package:irc_client/features/connection/presentation/add_network_sheet.dart';
import 'package:irc_client/features/connection/presentation/custom_network_sheet.dart';
import 'package:irc_client/features/favorites/application/room_prefs_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/application/ircage_bouncer.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:irc_client/features/safety/application/safety_controller.dart';
import 'package:material_ui/material_ui.dart';

/// Networks: IRCage at the top, then your networks (each Always on, kept
/// by IRCage's bouncer, or Direct, only while the app is open), then a
/// searchable list of about 80 networks to add, with a server address for
/// anything else. Everything else is behind Advanced options. Two panes on
/// a wide window (docs/features/networks.md).
///
/// Remembers the nickname, open networks and account, and offers a one-tap
/// "Continue" card that reconnects every network that was open. Opened
/// again from the chat screen, networks that are already connected stay
/// connected.
class NetworkPickerScreen extends ConsumerStatefulWidget {
  const NetworkPickerScreen({super.key});

  @override
  ConsumerState<NetworkPickerScreen> createState() =>
      _NetworkPickerScreenState();
}

class _NetworkPickerScreenState extends ConsumerState<NetworkPickerScreen> {
  final _nick = TextEditingController();
  final _channels = TextEditingController();
  final _account = TextEditingController();
  final _password = TextEditingController();
  final _username = TextEditingController();
  final _realname = TextEditingController();
  final _search = TextEditingController();
  bool _useAccount = false;
  bool _rememberPassword = true;
  bool _rejoinFavorites = true;
  late bool _saveHistory = ref
      .read(chatControllerProvider.notifier)
      .saveHistory;
  SavedConnection? _saved;

  @override
  void initState() {
    super.initState();
    // Shows what's Always on, when the bouncer has been used here.
    if (bouncerUsed(ref.read(keyValueStoreProvider)) &&
        ref.read(ircageAccountRepositoryProvider).accountName != null) {
      unawaited(openIrcageBouncer(ref));
    }
    final repo = ref.read(savedConnectionRepositoryProvider);
    final saved = repo.load();
    if (saved == null) return;
    _keepBuiltIns(saved);
    _saved = saved;
    _nick.text = saved.nick;
    _rememberPassword = saved.rememberPassword;
    _rejoinFavorites = saved.rejoinFavorites;
    _username.text = saved.username ?? '';
    _realname.text = saved.realname ?? '';
    final account = saved.account;
    if (account != null && account.isNotEmpty) {
      _useAccount = true;
      _account.text = account;
      unawaited(
        repo.loadPassword(saved.networkHost, account).then((pw) {
          if (mounted && pw != null && _password.text.isEmpty) {
            _password.text = pw;
          }
        }),
      );
    }
  }

  @override
  void dispose() {
    _nick.dispose();
    _channels.dispose();
    _account.dispose();
    _password.dispose();
    _username.dispose();
    _realname.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Built-in networks used before this screen listed only your own ones
  /// stay in Your networks.
  void _keepBuiltIns(SavedConnection saved) {
    final custom = ref.read(customNetworksProvider.notifier);
    for (final host in saved.openNetworks) {
      for (final n in builtInNetworks) {
        if (n.host.toLowerCase() != host.toLowerCase()) continue;
        if (custom.find(n.host) != null) continue;
        unawaited(
          custom.save(
            CustomNetwork(
              host: n.host,
              name: n.name,
              port: n.port,
              useTls: n.useTls,
            ),
          ),
        );
      }
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// The listed network [n] in Your networks: on the bouncer, or saved.
  bool _isAdded(OutsideNetwork n, ChatState chat, List<CustomNetwork> custom) =>
      findOnBouncer(chat, n) != null ||
      custom.any(
        (c) =>
            c.host.toLowerCase() == n.direct.host.toLowerCase() ||
            c.host.toLowerCase() == n.host.toLowerCase(),
      );

  /// Adds [network] from the list, Always on or Direct, as the person
  /// picks.
  Future<void> _addFromList(OutsideNetwork network) async {
    final account = ref.read(ircageAccountRepositoryProvider).accountName;
    final typed = _nick.text.trim();
    final choice = await showAddNetworkSheet(
      context,
      network: network,
      nick: typed.isNotEmpty ? typed : account ?? '',
      signedIn: account != null,
      used: bouncerNetworksOf(ref.read(chatControllerProvider)).length,
    );
    if (choice == null || !mounted) return;
    _nick.text = choice.nick;
    if (!choice.alwaysOn) {
      await _addDirect(network);
      return;
    }
    if (account == null) {
      _say('Sign in to IRCage, then add ${network.name} again.');
      unawaited(context.push('/ircage?mode=signin'));
      return;
    }
    await _addAlwaysOn(network, choice.nick);
  }

  Future<void> _addAlwaysOn(OutsideNetwork network, String nick) async {
    final result = await addOutsideNetwork(ref, network, nick: nick);
    if (!mounted) return;
    _say(switch (result) {
      AddResult.sent =>
        'Adding ${network.name}. It shows in Your networks once connected, '
            'and stays online when the app is closed.',
      AddResult.notSignedIn => 'Sign in to IRCage first.',
      AddResult.notReachable =>
        "Couldn't reach IRCage's Always on service. It's in a trial for a "
            'few testers; if you are one, try again in a minute.',
    });
  }

  Future<void> _addDirect(OutsideNetwork network) async {
    final direct = network.direct;
    await ref
        .read(customNetworksProvider.notifier)
        .save(
          CustomNetwork(
            host: direct.host,
            name: direct.name,
            port: direct.port,
            useTls: direct.useTls,
          ),
        );
    await _connect([direct]);
  }

  /// The listed network for [name] or [host], if it's in the list.
  OutsideNetwork? _listed(String name, String? host) {
    final list = ref.read(outsideNetworksProvider).value ?? const [];
    for (final n in list) {
      final hosts = {n.host.toLowerCase(), n.direct.host.toLowerCase()};
      if (n.name.toLowerCase() == name.toLowerCase() ||
          (host != null && hosts.contains(host.toLowerCase()))) {
        return n;
      }
    }
    return null;
  }

  /// Moves a Direct network to the bouncer.
  Future<void> _makeAlwaysOn(CustomNetwork c, OutsideNetwork listed) async {
    if (ref.read(ircageAccountRepositoryProvider).accountName == null) {
      _say('Sign in to IRCage, then try again.');
      unawaited(context.push('/ircage?mode=signin'));
      return;
    }
    final why = alwaysOnUnavailable(
      listed,
      used: bouncerNetworksOf(ref.read(chatControllerProvider)).length,
      alreadyOn: false,
    );
    if (why != null) return _say(why);
    final session = ref
        .read(chatControllerProvider)
        .networks[c.host.toLowerCase()];
    final nick = session?.client.nick ?? _nick.text.trim();
    if (!isValidNick(nick)) {
      return _say('Add a nickname first: tap ${c.displayName} to connect.');
    }
    final controller = ref.read(chatControllerProvider.notifier);
    if (session != null) await controller.removeNetwork(session.id);
    await ref.read(customNetworksProvider.notifier).remove(c.host);
    await _addAlwaysOn(listed, nick);
  }

  /// Moves an Always on network off the bouncer, to Direct.
  Future<void> _makeDirect(BouncerNetwork b) async {
    final listed = _listed(b.name, b.host);
    final ok = await confirmAction(
      context,
      title: 'Only while the app is open?',
      message:
          'IRCage stops keeping you on ${b.name}. The app connects to it '
          "itself while it's open, and messages sent while it's closed are "
          'missed.',
      confirmLabel: 'Switch',
    );
    if (!ok || !mounted) return;
    if (!await removeOutsideNetwork(ref, b)) {
      return _say("Couldn't reach IRCage's Always on service. Try again.");
    }
    if (listed != null) await _addDirect(listed);
  }

  Future<void> _removeAlwaysOn(BouncerNetwork b) async {
    final ok = await confirmAction(
      context,
      title: 'Remove ${b.name}?',
      message:
          'IRCage disconnects from ${b.name} and forgets its rooms there. '
          'Your saved messages on this device stay.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    if (!await removeOutsideNetwork(ref, b)) {
      _say("Couldn't reach IRCage's Always on service. Try again.");
    }
  }

  Future<void> _removeDirect(CustomNetwork c) async {
    final ok = await confirmAction(
      context,
      title: 'Remove ${c.displayName}?',
      message:
          'It leaves Your networks and disconnects. Your saved messages on '
          'this device stay.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final id = c.host.toLowerCase();
    if (ref.read(chatControllerProvider).networks.containsKey(id)) {
      await ref.read(chatControllerProvider.notifier).removeNetwork(id);
    }
    await ref.read(customNetworksProvider.notifier).remove(c.host);
  }

  /// Opens an Always on network's chat.
  void _openAlwaysOn(BouncerNetwork b) {
    final chat = ref.read(chatControllerProvider);
    for (final n in chat.networks.values) {
      if (n.config.bouncerNetwork == b.id) {
        ref
            .read(chatControllerProvider.notifier)
            .selectBuffer(ChatState.bufferKey(n.id, statusBuffer));
        context.go('/chat');
        return;
      }
    }
    _say('${b.name} opens once IRCage has connected to it.');
  }

  /// Every network in the list: the built-in ones, then the user's own.
  List<IrcNetwork> get _allNetworks => [
    ircageNetwork,
    ...builtInNetworks,
    for (final n in ref.read(customNetworksProvider)) n.network,
  ];

  IrcNetwork? _networkFor(String host) {
    for (final n in _allNetworks) {
      if (n.host.toLowerCase() == host.toLowerCase()) return n;
    }
    return null;
  }

  Future<void> _addOrEdit([CustomNetwork? editing]) async {
    final result = await showCustomNetworkSheet(context, editing: editing);
    if (!mounted || result == null) return;
    if (result.action == CustomNetworkAction.connect) {
      await _connect([result.network.network]);
    }
  }

  /// Networks that were open last time and aren't open now.
  List<IrcNetwork> _lastNetworks(ChatState chat) => [
    for (final host in _saved?.openNetworks ?? const <String>[])
      if (_networkFor(host) case final n?)
        if (!chat.networks.containsKey(n.host.toLowerCase())) n,
  ];

  Future<void> _confirmDeleteHistory() async {
    final ok = await confirmAction(
      context,
      title: 'Delete saved history?',
      message:
          'This deletes the saved messages of every room and private chat '
          'on this device. It cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    await ref.read(chatControllerProvider.notifier).clearAllHistory();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Saved history deleted.')));
    }
  }

  bool _checkNick() {
    if (isValidNick(_nick.text.trim())) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Set your nickname in Advanced options: letters, numbers and '
          '_-[]{}|^ only, starting with a letter.',
        ),
      ),
    );
    return false;
  }

  /// Connects to the requested networks, keeping any that are already open.
  ///
  /// Rooms typed in the form only apply when connecting to one network.
  /// The account login is used for the one network picked, or for any
  /// network that has a saved password for that account.
  Future<void> _connect(List<IrcNetwork> requested) async {
    // IRCage connects with its own account (nickname = account name).
    final withIrcage = requested.any((n) => isIrcage(n.host));
    final networks = [
      for (final n in requested)
        if (!isIrcage(n.host)) n,
    ];
    if (withIrcage) {
      final signedIn = await _openIrcage(goToChat: networks.isEmpty);
      if (!signedIn || networks.isEmpty) return;
    }
    if (networks.isEmpty || !_checkNick()) return;
    final nick = _nick.text.trim();
    final single = networks.length == 1;
    final typed = single
        ? _channels.text
              .split(RegExp(r'[\s,]+'))
              .where((c) => c.isNotEmpty)
              .map((c) => c.startsWith('#') ? c : '#$c')
              .toList()
        : const <String>[];
    final repo = ref.read(savedConnectionRepositoryProvider);
    final chat = ref.read(chatControllerProvider);
    final account = _useAccount ? _account.text.trim() : '';

    // Every network open after this, so the next launch can reopen them.
    // A bouncer's networks come back with the bouncer, so it's listed once.
    final open = <String>{
      for (final n in chat.networks.values)
        if (n.config.bouncerNetwork == null) n.config.host,
      for (final n in networks)
        if (!chat.networks.containsKey(n.host.toLowerCase())) n.host,
    }.toList();
    unawaited(
      repo.save(
        SavedConnection(
          nick: nick,
          networkHost: networks.first.host,
          account: account.isEmpty ? null : account,
          rememberPassword: _rememberPassword,
          rejoinFavorites: _rejoinFavorites,
          username: _username.text.trim().isEmpty ? null : _username.text,
          realname: _realname.text.trim().isEmpty ? null : _realname.text,
          networkHosts: open,
        ),
        password: single ? _password.text : null,
      ),
    );

    final controller = ref.read(chatControllerProvider.notifier);
    for (final network in networks) {
      final id = network.host.toLowerCase();
      final existing = chat.networks[id];
      if (existing != null &&
          existing.status != IrcConnectionStatus.disconnected) {
        // Already open: just switch to it.
        controller.selectBuffer(ChatState.bufferKey(id, statusBuffer));
        continue;
      }
      final favorites = _rejoinFavorites
          ? ref.read(roomPrefsProvider).favoritesFor(network.host)
          : const <String>[];
      final autoJoin = <String>[];
      for (final room in [...favorites, ...typed]) {
        if (!autoJoin.any((r) => r.toLowerCase() == room.toLowerCase())) {
          autoJoin.add(room);
        }
      }
      var password = '';
      if (account.isNotEmpty) {
        password = single && _password.text.isNotEmpty
            ? _password.text
            : await repo.loadPassword(network.host, account) ?? '';
      }
      final useSasl = account.isNotEmpty && (single || password.isNotEmpty);
      final serverPassword = await ref
          .read(customNetworksProvider.notifier)
          .password(network.host);
      final config = IrcConnectionConfig(
        host: network.host,
        port: network.port,
        useTls: network.useTls,
        nick: nick,
        autoJoin: autoJoin,
        username: _username.text,
        realname: _realname.text,
        serverPassword: serverPassword,
        sasl: useSasl
            ? SaslCredentials(account: account, password: password)
            : null,
      );
      unawaited(controller.connect(config));
    }
    if (mounted) context.go('/chat');
  }

  /// Connects the saved IRCage account, or opens sign-in when there is
  /// none. Returns whether it connected.
  Future<bool> _openIrcage({bool goToChat = true}) async {
    final saved = await ref.read(ircageAccountRepositoryProvider).load();
    if (!mounted) return false;
    if (saved == null) {
      unawaited(context.push('/ircage?mode=signin'));
      return false;
    }
    await openIrcage(ref, saved);
    if (mounted && goToChat) context.go('/chat');
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final prefs = ref.watch(roomPrefsProvider);
    final chat = ref.watch(chatControllerProvider);
    final adding = chat.networks.isNotEmpty;
    final last = _lastNetworks(chat);
    final lastFavorites = [for (final n in last) ...prefs.favoritesFor(n.host)];
    final custom = ref.watch(customNetworksProvider);
    final onBouncer = bouncerNetworksOf(chat).values.toList();
    final account = ref.watch(ircageAccountRepositoryProvider).accountName;
    final hideAdult = ref.watch(safetyProvider.select((s) => s.hideAdultRooms));
    final listed = ref.watch(outsideNetworksProvider);
    final muted = TypeScale.body.copyWith(color: tokens.textMuted);
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutWidth;

    final query = _search.text.trim().toLowerCase();
    final all = listed.value ?? const <OutsideNetwork>[];
    final shown = [
      for (final n in all)
        if (!(hideAdult && n.adult))
          if (query.isEmpty ||
              n.name.toLowerCase().contains(query) ||
              n.description.toLowerCase().contains(query))
            n,
    ];
    final hiddenAdult = hideAdult ? all.where((n) => n.adult).length : 0;

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: TypeScale.heading.copyWith(color: tokens.textPrimary),
        ),
      ),
    );

    final yours = <Widget>[
      for (final b in onBouncer)
        _YourNetworkRow(
          name: b.name,
          alwaysOn: true,
          status: describeOutsideState(b),
          onTap: () => _openAlwaysOn(b),
          actions: [
            if (_listed(b.name, b.host) != null)
              (
                label: 'Only while the app is open',
                onSelected: () => unawaited(_makeDirect(b)),
              ),
            (
              label: 'Remove ${b.name}',
              onSelected: () => unawaited(_removeAlwaysOn(b)),
            ),
          ],
        ),
      for (final c in custom)
        if (!onBouncer.any(
          (b) => b.name.toLowerCase() == c.displayName.toLowerCase(),
        ))
          _YourNetworkRow(
            name: c.displayName,
            alwaysOn: false,
            status: switch (chat.networks[c.host.toLowerCase()]) {
              null => 'While the app is open',
              final n when n.status == IrcConnectionStatus.disconnected =>
                'Disconnected',
              _ => 'Connected',
            },
            onTap: () => _connect([c.network]),
            actions: [
              (label: 'Edit ${c.displayName}', onSelected: () => _addOrEdit(c)),
              if (_listed(c.displayName, c.host) case final l? when l.alwaysOn)
                (
                  label: 'Stay online with IRCage',
                  onSelected: () => unawaited(_makeAlwaysOn(c, l)),
                ),
              (
                label: 'Remove ${c.displayName}',
                onSelected: () => unawaited(_removeDirect(c)),
              ),
            ],
          ),
    ];

    final addByAddress = Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        icon: const Icon(Icons.add),
        label: const Text('Add by server address'),
        onPressed: _addOrEdit,
      ),
    );

    final left = <Widget>[
      if (!adding) ...[const _Hero(), const SizedBox(height: 24)],
      _IrcageCard(
        account: account,
        session: chat.networks[ircageNetwork.host.toLowerCase()],
        onContinue: _openIrcage,
        onCreate: () => context.push('/ircage'),
        onSignIn: () => context.push('/ircage?mode=signin'),
      ),
      if (last.isNotEmpty && (_saved?.nick.isNotEmpty ?? false)) ...[
        const SizedBox(height: 16),
        Card(
          color: Color.alphaBlend(tokens.accentSoft, tokens.surface),
          elevation: 0,
          child: ListTile(
            leading: Icon(Icons.bolt, color: tokens.onAccentSoft),
            title: Text('Continue on ${last.map((n) => n.name).join(' and ')}'),
            subtitle: Text(
              lastFavorites.isEmpty || !_rejoinFavorites
                  ? 'as ${_saved!.nick}'
                  : 'as ${_saved!.nick} · rejoins '
                        '${lastFavorites.take(3).join(', ')}'
                        '${lastFavorites.length > 3 ? '…' : ''}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _connect(last),
          ),
        ),
      ],
      if (yours.isNotEmpty) ...[
        heading('Your networks'),
        for (final row in yours)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: row),
      ],
      if (wide) ...[addByAddress, const SizedBox(height: 8)],
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        initiallyExpanded: _useAccount,
        title: const Text('Advanced options'),
        subtitle: const Text(
          'Nickname, rooms to join, account login, chat history and calls',
        ),
        childrenPadding: const EdgeInsets.only(bottom: 12),
        children: _advanced(),
      ),
    ];

    Widget row(OutsideNetwork n) => _ListedNetworkRow(
      network: n,
      added: _isAdded(n, chat, custom),
      onAdd: () => unawaited(_addFromList(n)),
    );

    final directory = <Widget>[
      heading('Add a network'),
      TextField(
        controller: _search,
        autocorrect: false,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: all.isEmpty
              ? 'Search networks'
              : 'Search ${all.length} networks',
          prefixIcon: const Icon(Icons.search),
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
      const SizedBox(height: 12),
      if (listed.isLoading && all.isEmpty)
        const Center(child: CircularProgressIndicator())
      else if (shown.isEmpty)
        Text('No network matches "${_search.text.trim()}".', style: muted)
      else if (wide)
        LayoutBuilder(
          builder: (context, c) {
            final columns = (c.maxWidth / 260).floor().clamp(1, 4);
            final width = (c.maxWidth - 8 * (columns - 1)) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final n in shown) SizedBox(width: width, child: row(n)),
              ],
            );
          },
        )
      else
        for (final n in shown)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: row(n)),
      if (hiddenAdult > 0) ...[
        const SizedBox(height: 8),
        Text(
          hiddenAdult == 1
              ? '1 adult network is hidden. Hide adult rooms is on in '
                    'Settings → Safety.'
              : '$hiddenAdult adult networks are hidden. Hide adult rooms is '
                    'on in Settings → Safety.',
          style: muted,
        ),
      ],
    ];

    return Scaffold(
      appBar: AppBar(
        leading: adding
            ? IconButton(
                tooltip: 'Back to chat',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.go('/chat'),
              )
            : null,
        title: adding ? const Text('Networks') : null,
        actions: [
          IconButton(
            tooltip: 'Appearance',
            icon: const Icon(Icons.palette_outlined),
            onPressed: () => context.push('/appearance'),
          ),
        ],
      ),
      body: SafeArea(
        child: wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 420,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: left,
                      ),
                    ),
                  ),
                  VerticalDivider(width: 1, color: tokens.line),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: directory,
                      ),
                    ),
                  ),
                ],
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  // Built all at once so nothing below the fold is missing
                  // for screen readers or tests.
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ...left.take(left.length - 1),
                        ...directory,
                        const SizedBox(height: 4),
                        addByAddress,
                        const SizedBox(height: 8),
                        left.last,
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  /// Everything behind Advanced options.
  List<Widget> _advanced() => [
    const SizedBox(height: 4),
    TextField(
      controller: _nick,
      autocorrect: false,
      decoration: const InputDecoration(
        labelText: 'Nickname',
        helperText:
            'For networks you connect to directly. Letters, numbers and '
            '_-[]{}|^, starting with a letter',
        helperMaxLines: 2,
        prefixIcon: Icon(Icons.person),
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _channels,
      autocorrect: false,
      decoration: const InputDecoration(
        labelText: 'Rooms to join (optional)',
        hintText: '#linux, #chat',
        prefixIcon: Icon(Icons.tag),
        border: OutlineInputBorder(),
      ),
    ),
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: const Text('Rejoin my favorite rooms'),
      subtitle: const Text('Star rooms in a chat or in Discover'),
      value: _rejoinFavorites,
      onChanged: (v) => setState(() => _rejoinFavorites = v),
    ),
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: const Text('Log in with a registered account'),
      value: _useAccount,
      onChanged: (v) => setState(() => _useAccount = v),
    ),
    if (_useAccount) ...[
      TextField(
        controller: _account,
        autocorrect: false,
        decoration: const InputDecoration(
          labelText: 'Account name',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _password,
        obscureText: true,
        decoration: const InputDecoration(
          labelText: 'Password',
          border: OutlineInputBorder(),
        ),
      ),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: const Text('Remember password'),
        subtitle: const Text('Kept in the device keychain'),
        value: _rememberPassword,
        onChanged: (v) => setState(() => _rememberPassword = v),
      ),
    ],
    const SizedBox(height: 8),
    TextField(
      controller: _username,
      autocorrect: false,
      decoration: const InputDecoration(
        labelText: 'Username (optional)',
        hintText: IrcClient.defaultUsername,
        border: OutlineInputBorder(),
      ),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _realname,
      decoration: const InputDecoration(
        labelText: 'Real name (optional, shown to others)',
        hintText: IrcClient.defaultRealname,
        border: OutlineInputBorder(),
      ),
    ),
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: const Text('Save chat history on this device'),
      subtitle: const Text(
        'Rooms and private chats keep their messages after you '
        'disconnect or close the app',
      ),
      value: _saveHistory,
      onChanged: (v) {
        setState(() => _saveHistory = v);
        unawaited(
          ref.read(chatControllerProvider.notifier).setSaveHistory(enabled: v),
        );
      },
    ),
    const ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('Camera and microphone'),
      subtitle: Text('Allow them for voice and video calls'),
    ),
    const DeviceAccessHelp(),
    Consumer(
      builder: (context, ref, _) => SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: const Text('Hide my IP address on calls'),
        subtitle: const Text(
          'Calls go through a relay, so the other person never '
          'sees your IP address',
        ),
        value: ref.watch(callControllerProvider).relayOnly,
        onChanged: (v) => unawaited(
          ref.read(callControllerProvider.notifier).setRelayOnly(enabled: v),
        ),
      ),
    ),
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        icon: const Icon(Icons.delete_outline),
        label: const Text('Delete saved history'),
        onPressed: _confirmDeleteHistory,
      ),
    ),
  ];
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

/// One of your networks: its name, Always on or Direct, how it's doing,
/// and a menu (edit, switch, remove).
class _YourNetworkRow extends StatelessWidget {
  const _YourNetworkRow({
    required this.name,
    required this.alwaysOn,
    required this.status,
    required this.onTap,
    required this.actions,
  });

  final String name;
  final bool alwaysOn;
  final String status;
  final VoidCallback onTap;
  final List<({String label, VoidCallback onSelected})> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return Material(
      color: tokens.surfaceRaised,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.line),
        borderRadius: BorderRadius.circular(tokens.radius(Radii.card)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 14, right: 4),
        title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(status),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Badge(alwaysOn: alwaysOn),
            PopupMenuButton<VoidCallback>(
              tooltip: 'Options for $name',
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                for (final a in actions)
                  PopupMenuItem(value: a.onSelected, child: Text(a.label)),
              ],
            ),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}

/// "Always on" or "Direct".
class _Badge extends StatelessWidget {
  const _Badge({required this.alwaysOn});

  final bool alwaysOn;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: alwaysOn
            ? Color.alphaBlend(tokens.accentSoft, tokens.surfaceRaised)
            : tokens.surface,
        border: alwaysOn ? null : Border.all(color: tokens.line),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        alwaysOn ? 'Always on' : 'Direct',
        style: TypeScale.body.copyWith(
          fontSize: 12,
          color: alwaysOn ? tokens.onAccentSoft : tokens.textMuted,
        ),
      ),
    );
  }
}

/// A network in the list to add: name, people, what it's about, whether
/// it's encrypted, and Add (or Added).
class _ListedNetworkRow extends StatelessWidget {
  const _ListedNetworkRow({
    required this.network,
    required this.added,
    required this.onAdd,
  });

  final OutsideNetwork network;
  final bool added;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final tokens = AppTokens.of(context);
    final n = network;
    final people = describeUsers(n.users);
    return Material(
      color: tokens.surfaceRaised,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: tokens.line),
        borderRadius: BorderRadius.circular(tokens.radius(Radii.card)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: added ? null : onAdd,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      [
                        if (people.isNotEmpty) people,
                        if (n.description.isNotEmpty) n.description,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TypeScale.body.copyWith(color: tokens.textMuted),
                    ),
                    if (!n.tls)
                      Text.rich(
                        TextSpan(
                          children: [
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: Icon(
                                  Icons.lock_open,
                                  size: 14,
                                  color: tokens.mention,
                                ),
                              ),
                            ),
                            const TextSpan(text: 'Not encrypted'),
                          ],
                        ),
                        style: TypeScale.body.copyWith(color: tokens.mention),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (added)
                Text(
                  'Added',
                  style: TypeScale.body.copyWith(color: tokens.textMuted),
                )
              else
                OutlinedButton(
                  onPressed: onAdd,
                  child: Text('Add', semanticsLabel: 'Add ${n.name}'),
                ),
            ],
          ),
        ),
      ),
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
