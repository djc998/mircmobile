/// Everything you can do with your networks, shared by the You tab (Your
/// networks), the Add a network page and the welcome screen: connect, add
/// from the list (Always on or Direct), move between the two, log in to a
/// registered nickname, and remove (docs/features/networks.md).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:irc_client/core/irc/cap_negotiator.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/irc/networks.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/core/ui/adaptive.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/chat/presentation/edit_network.dart';
import 'package:irc_client/features/connection/data/custom_networks.dart';
import 'package:irc_client/features/connection/data/saved_connection.dart';
import 'package:irc_client/features/connection/presentation/add_network_sheet.dart';
import 'package:irc_client/features/connection/presentation/custom_network_sheet.dart';
import 'package:irc_client/features/connection/presentation/register_nick.dart';
import 'package:irc_client/features/favorites/application/room_prefs_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/application/ircage_bouncer.dart';
import 'package:irc_client/features/ircage/data/always_on_access.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';
import 'package:material_ui/material_ui.dart';

/// What kind of network a row in Your networks is.
enum YourNetworkKind {
  /// IRCage's own network.
  ircage,

  /// Kept by IRCage's bouncer while the app is closed.
  alwaysOn,

  /// Saved here; connected only while the app is open.
  direct,

  /// Open, but not one of the above (a network of your own bouncer).
  other,
}

/// One row of Your networks.
class YourNetwork {
  const YourNetwork({
    required this.kind,
    required this.name,
    this.session,
    this.bouncer,
    this.custom,
  });

  final YourNetworkKind kind;
  final String name;

  /// Its connection in the app, when there is one.
  final NetworkSession? session;

  /// The bouncer's network (Always on).
  final BouncerNetwork? bouncer;

  /// The saved network (Direct).
  final CustomNetwork? custom;
}

/// Your networks, in order: IRCage, Always on, Direct, then anything else
/// open. IRCage's bouncer itself isn't one (it's how Always on works).
List<YourNetwork> yourNetworks({
  required ChatState chat,
  required List<CustomNetwork> custom,
  required bool signedIn,
}) {
  final rows = <YourNetwork>[];
  final shown = <String>{};
  final ircage = chat.networks[ircageNetwork.host.toLowerCase()];
  if (signedIn || ircage != null) {
    rows.add(
      YourNetwork(
        kind: YourNetworkKind.ircage,
        name: 'IRCage',
        session: ircage,
      ),
    );
    if (ircage != null) shown.add(ircage.id);
  }
  final bouncerId = ircageBouncerId;
  shown.add(bouncerId);
  final onBouncer = bouncerNetworksOf(chat).values.toList();
  for (final b in onBouncer) {
    final session = chat.networks.values
        .where(
          (n) =>
              n.config.bouncerNetwork == b.id &&
              n.config.host.toLowerCase() == bouncerId,
        )
        .firstOrNull;
    if (session != null) shown.add(session.id);
    rows.add(
      YourNetwork(
        kind: YourNetworkKind.alwaysOn,
        name: b.name,
        session: session,
        bouncer: b,
      ),
    );
  }
  for (final c in custom) {
    if (onBouncer.any(
      (b) => b.name.toLowerCase() == c.displayName.toLowerCase(),
    )) {
      continue;
    }
    final session = chat.networks[c.host.toLowerCase()];
    if (session != null) shown.add(session.id);
    rows.add(
      YourNetwork(
        kind: YourNetworkKind.direct,
        name: c.displayName,
        session: session,
        custom: c,
      ),
    );
  }
  for (final n in chat.networks.values) {
    if (shown.contains(n.id)) continue;
    rows.add(
      YourNetwork(kind: YourNetworkKind.other, name: n.label, session: n),
    );
  }
  return rows;
}

/// A network's state in plain words.
String describeYourNetwork(YourNetwork n) {
  if (n.bouncer case final b?) return describeOutsideState(b);
  return switch (n.session?.status) {
    null =>
      n.kind == YourNetworkKind.ircage
          ? 'Not connected'
          : 'While the app is open',
    IrcConnectionStatus.connected => 'Connected',
    IrcConnectionStatus.connecting => 'Connecting…',
    IrcConnectionStatus.registering => 'Logging in…',
    IrcConnectionStatus.reconnecting => 'Reconnecting…',
    IrcConnectionStatus.disconnected => 'Disconnected',
  };
}

/// Whether anything is set up on this device, so launches go straight to
/// the app instead of the welcome screen.
bool hasNetworksSetUp(WidgetRef ref) =>
    ref.read(customNetworksProvider).isNotEmpty ||
    ref.read(ircageAccountRepositoryProvider).accountName != null ||
    (ref
            .read(savedConnectionRepositoryProvider)
            .load()
            ?.openNetworks
            .isNotEmpty ??
        false);

/// The actions, for a [context] that can show dialogs and messages.
class NetworkHub {
  NetworkHub(this.context, this.ref)
    : _app = ProviderScope.containerOf(context, listen: false),
      _messenger = ScaffoldMessenger.maybeOf(context);

  final BuildContext context;
  final WidgetRef ref;

  // These outlive the screen: adding a network or logging in takes a while,
  // and people leave meanwhile.
  final ProviderContainer _app;
  final ScaffoldMessengerState? _messenger;

  /// Whether the service is being asked about Always on.
  static bool _asking = false;

  /// Your nickname (Settings → You), changed by the Add sheet too.
  String get nickname =>
      _app.read(savedConnectionRepositoryProvider).load()?.nick.trim() ?? '';

  void say(String text) {
    if (_messenger case final m? when m.mounted) {
      m.showSnackBar(SnackBar(content: Text(text)));
    }
  }

  /// Built-in networks used before Your networks existed are kept there.
  void keepBuiltIns() {
    final saved = _app.read(savedConnectionRepositoryProvider).load();
    if (saved == null) return;
    final custom = _app.read(customNetworksProvider.notifier);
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

  /// Reconnects what was open last time, staying on the current page. What
  /// was closed stays closed; the bouncer comes back when it was used.
  Future<void> continueLast() async {
    final account = await _app.read(ircageAccountRepositoryProvider).load();
    if (!context.mounted) return;
    final saved = _app.read(savedConnectionRepositoryProvider).load();
    final networks = <IrcNetwork>[
      for (final host in saved?.openNetworks ?? const <String>[])
        if (account != null || !isIrcage(host)) ?_networkFor(host),
    ];
    if (alwaysOnInUse(ref)) unawaited(openIrcageBouncer(_app));
    if (networks.isEmpty) return;
    await connect(networks, goToChat: false, quiet: true);
  }

  IrcNetwork? _networkFor(String host) {
    for (final n in [
      ircageNetwork,
      ...builtInNetworks,
      for (final c in _app.read(customNetworksProvider)) c.network,
    ]) {
      if (n.host.toLowerCase() == host.toLowerCase()) return n;
    }
    return null;
  }

  /// The listed network for [name] or [host], if it's in the list.
  OutsideNetwork? listed(String name, String? host) {
    final list = _app.read(outsideNetworksProvider).value ?? const [];
    for (final n in list) {
      final hosts = {n.host.toLowerCase(), n.direct.host.toLowerCase()};
      if (n.name.toLowerCase() == name.toLowerCase() ||
          (host != null && hosts.contains(host.toLowerCase()))) {
        return n;
      }
    }
    return null;
  }

  /// Whether the listed network [n] is in Your networks.
  bool isAdded(OutsideNetwork n) =>
      findOnBouncer(_app.read(chatControllerProvider), n) != null ||
      _app
          .read(customNetworksProvider)
          .any(
            (c) =>
                c.host.toLowerCase() == n.direct.host.toLowerCase() ||
                c.host.toLowerCase() == n.host.toLowerCase(),
          );

  /// Adds [network] from the list, Always on or Direct, as the person
  /// picks. Returns whether something was added.
  Future<bool> addFromList(OutsideNetwork network) async {
    if (_asking) return false; // tapped again meanwhile
    _asking = true;
    final AlwaysOnAccess access;
    try {
      access = await alwaysOnAccess(_app);
    } finally {
      _asking = false;
    }
    if (!context.mounted) return false;
    final account = _app.read(ircageAccountRepositoryProvider).accountName;
    final typed = nickname;
    final choice = await showAddNetworkSheet(
      context,
      network: network,
      nick: typed.isNotEmpty ? typed : account ?? '',
      signedIn: account != null,
      used: bouncerNetworksOf(_app.read(chatControllerProvider)).length,
      access: access,
    );
    if (choice == null || !context.mounted) return false;
    final repo = _app.read(savedConnectionRepositoryProvider);
    await repo.saveIdentity(nick: choice.nick);
    if (!context.mounted) return false;
    if (!choice.alwaysOn) {
      if (choice.login case final login?) {
        await repo.setLogin(
          network.direct.host,
          login.account,
          password: login.password,
        );
      }
      await addDirect(network);
      if (choice.register) unawaited(_registerOnceConnected(network));
      return true;
    }
    if (account == null) {
      say('Sign in to IRCage, then add ${network.name} again.');
      unawaited(context.push('/ircage?mode=signin'));
      return false;
    }
    return await addAlwaysOn(network, choice.nick, login: choice.login);
  }

  /// Adds [network] to the bouncer, and sets up its [login]. Returns whether
  /// it was sent.
  Future<bool> addAlwaysOn(
    OutsideNetwork network,
    String nick, {
    ({String account, String password})? login,
  }) async {
    final result = await addOutsideNetwork(_app, network, nick: nick);
    final loggedIn = result == AddResult.sent && login != null
        ? logIn(network, nick, login)
        : null;
    // Refused, most likely: places ran out since it was offered.
    final why = result == AddResult.notReachable
        ? await alwaysOnAccess(_app)
        : const AlwaysOnAccess();
    say(switch (result) {
      AddResult.notReachable when why.state == AlwaysOnState.full =>
        'Always on is full: all places are taken right now. '
            'Try again another day.',
      AddResult.notReachable when why.state == AlwaysOnState.blocked =>
        "Always on isn't available for your IRCage account.",
      AddResult.sent when network.needsLogin =>
        'Adding ${network.name} and logging in. Keep the app open for a '
            'minute.',
      AddResult.sent =>
        'Adding ${network.name}. It shows in Your networks (You) once '
            'connected, and stays online when the app is closed.',
      AddResult.notSignedIn => 'Sign in to IRCage first.',
      AddResult.notReachable =>
        "Couldn't reach IRCage's Always on service. Try again in a minute.",
    });
    // Without its login it isn't on there.
    if (network.needsLogin && loggedIn != null) return await loggedIn;
    return result == AddResult.sent;
  }

  /// Sets up the login on an Always on network, telling how it went.
  /// Returns whether it's done.
  Future<bool> logIn(
    OutsideNetwork network,
    String nick,
    ({String account, String password}) login,
  ) async {
    final result = await logInAlwaysOn(
      _app,
      network,
      account: login.account,
      password: login.password,
      nick: nick,
    );
    say(switch (result) {
      AlwaysOnLogin.done when network.needsLogin =>
        'Logged in to ${login.account} on ${network.name} with a '
            "certificate. Your password isn't kept.",
      AlwaysOnLogin.refused =>
        "${network.name} didn't let IRCage in as ${login.account}. Check the "
            'password, and that the nickname has a confirmed email.',
      AlwaysOnLogin.notLinked =>
        "Couldn't link a certificate to ${login.account} on ${network.name}, "
            "so it's off for now. Your password isn't kept.",
      AlwaysOnLogin.done when network.login == OutsideLogin.certificate =>
        'Logged in to ${login.account} on ${network.name} and asked NickServ '
            "to add IRCage's certificate. Its reply is in the NickServ chat "
            'there.',
      AlwaysOnLogin.done =>
        'IRCage logs you in to ${login.account} on ${network.name} from now '
            'on.',
      AlwaysOnLogin.notReachable || AlwaysOnLogin.notConnected =>
        "Couldn't set up the login on ${network.name} yet. Try again from "
            "its menu once it's connected.",
    });
    return result == AlwaysOnLogin.done;
  }

  /// Logs in to a registered nickname on an Always on network already
  /// added.
  Future<void> askLogIn(BouncerNetwork b, OutsideNetwork listed) async {
    final nick = b.attributes['nickname'] ?? nickname;
    final login = await showAlwaysOnLoginDialog(
      context,
      network: listed,
      nick: nick,
    );
    if (login == null || !context.mounted) return;
    say('Setting up the login on ${listed.name}…');
    await logIn(listed, nick, login);
  }

  /// Registers the nickname on [networkId] (or logs in to it), remembers it,
  /// and offers to keep the network Always on. Returns whether it was
  /// registered.
  Future<bool> registerNick(String networkId, {String? name}) async {
    final done = await showRegisterNick(
      context,
      ref,
      networkId: networkId,
      name: name,
    );
    if (done == null || !context.mounted) return false;
    final session = _app.read(chatControllerProvider).networks[networkId];
    if (session == null) return true;
    final onBouncer = session.config.bouncerNetwork != null;
    if (!onBouncer) {
      await _app
          .read(savedConnectionRepositoryProvider)
          .rememberAccount(session.config.host, done.account, done.password);
      if (!context.mounted) return true;
    }
    final login = (account: done.account, password: done.password);
    final host = session.config.host.toLowerCase();
    final l = listed(session.name, onBouncer ? null : host);
    if (!done.confirmed || l == null || l.login == OutsideLogin.none) {
      return true;
    }
    if (onBouncer) {
      final b = findOnBouncer(_app.read(chatControllerProvider), l);
      if (b == null) return true;
      final ok = await confirmAction(
        context,
        title: 'Log in on ${l.name} automatically?',
        message: alwaysOnLoginNote(l) ?? '',
        confirmLabel: 'Log in',
      );
      if (ok) unawaited(logIn(l, done.account, login));
      return true;
    }
    final c = _app
        .read(customNetworksProvider)
        .where((c) => c.host.toLowerCase() == host)
        .firstOrNull;
    if (c == null ||
        !l.alwaysOn ||
        _app.read(ircageAccountRepositoryProvider).accountName == null) {
      return true;
    }
    final access = await alwaysOnAccess(_app);
    if (!context.mounted ||
        alwaysOnUnavailable(
              l,
              access: access,
              used: bouncerNetworksOf(_app.read(chatControllerProvider)).length,
              alreadyOn: false,
            ) !=
            null) {
      return true;
    }
    final ok = await confirmAction(
      context,
      title: 'Stay online on ${l.name}?',
      message:
          'IRCage keeps your rooms and messages there while the app is '
          'closed. ${alwaysOnLoginNote(l) ?? ''}',
      confirmLabel: 'Stay online',
    );
    if (ok && context.mounted) await makeAlwaysOn(c, l, login: login);
    return true;
  }

  /// After adding [network] to register on it: once it's connected.
  Future<void> _registerOnceConnected(OutsideNetwork network) async {
    final id = network.direct.host.toLowerCase();
    for (var i = 0; i < 150; i++) {
      final session = _app.read(chatControllerProvider).networks[id];
      if (session?.status == IrcConnectionStatus.connected) {
        if (context.mounted) await registerNick(id, name: network.name);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    say(
      "${network.name} hasn't connected yet. Once it has, choose Register a "
      'nickname in its menu.',
    );
  }

  Future<void> addDirect(OutsideNetwork network) async {
    final direct = network.direct;
    await _app
        .read(customNetworksProvider.notifier)
        .save(
          CustomNetwork(
            host: direct.host,
            name: direct.name,
            port: direct.port,
            useTls: direct.useTls,
          ),
        );
    await connect([direct]);
  }

  /// Moves a Direct network to the bouncer.
  Future<void> makeAlwaysOn(
    CustomNetwork c,
    OutsideNetwork listed, {
    ({String account, String password})? login,
  }) async {
    if (_app.read(ircageAccountRepositoryProvider).accountName == null) {
      say('Sign in to IRCage, then try again.');
      unawaited(context.push('/ircage?mode=signin'));
      return;
    }
    final access = await alwaysOnAccess(_app);
    if (!context.mounted) return;
    final why = alwaysOnUnavailable(
      listed,
      access: access,
      used: bouncerNetworksOf(_app.read(chatControllerProvider)).length,
      alreadyOn: false,
    );
    if (why != null) return say(why);
    final session = _app
        .read(chatControllerProvider)
        .networks[c.host.toLowerCase()];
    final nick = session?.client.nick ?? nickname;
    if (!isValidNick(nick)) {
      return say('Set your nickname first, in Settings → You.');
    }
    var known = login;
    if (listed.needsLogin && known == null) {
      known = await showAlwaysOnLoginDialog(
        context,
        network: listed,
        nick: nick,
      );
      if (known == null || !context.mounted) return;
    }
    // Only leaves Direct once the bouncer has it.
    if (!await addAlwaysOn(listed, nick, login: known)) return;
    await _forget(c, session);
  }

  /// Moves an Always on network off the bouncer, to Direct.
  Future<void> makeDirect(BouncerNetwork b) async {
    final target = listed(b.name, b.host);
    final ok = await confirmAction(
      context,
      title: 'Only while the app is open?',
      message:
          'IRCage stops keeping you on ${b.name}. The app connects to it '
          "itself while it's open, and messages sent while it's closed are "
          'missed.',
      confirmLabel: 'Switch',
    );
    if (!ok || !context.mounted) return;
    if (!await removeOutsideNetwork(_app, b)) {
      return say("Couldn't reach IRCage's Always on service. Try again.");
    }
    if (target != null) await addDirect(target);
  }

  /// Removes [n] from Your networks, after asking.
  Future<void> remove(YourNetwork n) async {
    final ok = await confirmAction(
      context,
      title: 'Remove ${n.name}?',
      message: n.kind == YourNetworkKind.alwaysOn
          ? 'IRCage disconnects from ${n.name} and forgets its rooms there. '
                'Your saved messages on this device stay.'
          : 'It leaves Your networks and disconnects. Your saved messages on '
                'this device stay.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    if (n.bouncer case final b?) {
      if (!await removeOutsideNetwork(_app, b)) {
        say("Couldn't reach IRCage's Always on service. Try again.");
      }
      return;
    }
    if (n.custom case final c?) {
      await _forget(c, n.session);
      await _app.read(savedConnectionRepositoryProvider).setLogin(c.host, '');
    } else if (n.session case final s?) {
      await _app.read(chatControllerProvider.notifier).removeNetwork(s.id);
    }
    _welcomeIfNothingLeft();
  }

  /// Closes [c] and takes it out of Your networks, so it isn't reopened.
  Future<void> _forget(CustomNetwork c, NetworkSession? session) async {
    if (session != null) {
      await _app
          .read(chatControllerProvider.notifier)
          .removeNetwork(session.id);
    }
    await _app.read(savedConnectionRepositoryProvider).removeNetwork(c.host);
    await _app.read(customNetworksProvider.notifier).remove(c.host);
  }

  /// With no networks left, the welcome screen again.
  void _welcomeIfNothingLeft() {
    if (!context.mounted) return;
    if (_app.read(chatControllerProvider).networks.isEmpty &&
        !hasNetworksSetUp(ref)) {
      context.go('/');
    }
  }

  /// Opens the server form to add a server by address, or edit [editing].
  Future<void> addOrEdit([CustomNetwork? editing]) async {
    final session = editing == null
        ? null
        : _app.read(chatControllerProvider).networks[editing.host
              .toLowerCase()];
    if (session != null) {
      // Open: changes apply to its connection too.
      return await editAddedNetwork(
        context,
        ref,
        session.id,
        close: (id) async {
          await _app.read(chatControllerProvider.notifier).removeNetwork(id);
          _welcomeIfNothingLeft();
        },
      );
    }
    final result = await showCustomNetworkSheet(context, editing: editing);
    if (result == null) return;
    if (editing != null &&
        (result.action == CustomNetworkAction.removed ||
            result.network.host.toLowerCase() != editing.host.toLowerCase())) {
      await _app
          .read(savedConnectionRepositoryProvider)
          .removeNetwork(editing.host);
    }
    if (!context.mounted) return;
    if (result.action == CustomNetworkAction.connect) {
      await connect([result.network.network]);
    } else if (result.action == CustomNetworkAction.removed) {
      _welcomeIfNothingLeft();
    }
  }

  bool _checkNick() {
    if (isValidNick(nickname)) return true;
    say('Set your nickname first, in Settings → You.');
    unawaited(context.push('/settings'));
    return false;
  }

  /// Connects to [requested], keeping any that are already open, as you
  /// (Settings → You), each with its own account login; then the chat.
  Future<void> connect(
    List<IrcNetwork> requested, {
    bool goToChat = true,
    bool quiet = false,
  }) async {
    // IRCage connects with its own account (nickname = account name).
    final withIrcage = requested.any((n) => isIrcage(n.host));
    final networks = [
      for (final n in requested)
        if (!isIrcage(n.host)) n,
    ];
    if (withIrcage) {
      final signedIn = await openIrcageNetwork(
        goToChat: goToChat && networks.isEmpty,
      );
      if (!signedIn || networks.isEmpty) return;
    }
    if (networks.isEmpty) return;
    if (quiet ? !isValidNick(nickname) : !_checkNick()) return;
    final repo = _app.read(savedConnectionRepositoryProvider);
    final me = repo.load()!;
    final chat = _app.read(chatControllerProvider);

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
        me.copyWith(networkHost: networks.first.host, networkHosts: open),
      ),
    );

    final controller = _app.read(chatControllerProvider.notifier);
    for (final network in networks) {
      final id = network.host.toLowerCase();
      final existing = chat.networks[id];
      if (existing != null &&
          existing.status != IrcConnectionStatus.disconnected) {
        // Already open: just switch to it.
        controller.selectBuffer(ChatState.bufferKey(id, statusBuffer));
        continue;
      }
      final favorites = me.rejoinFavorites
          ? _app.read(roomPrefsProvider).favoritesFor(network.host)
          : const <String>[];
      final login = await repo.credentialsFor(network.host);
      final serverPassword = await _app
          .read(customNetworksProvider.notifier)
          .password(network.host);
      final config = IrcConnectionConfig(
        host: network.host,
        port: network.port,
        useTls: network.useTls,
        nick: me.nick,
        autoJoin: favorites,
        username: me.username ?? '',
        realname: me.realname ?? '',
        serverPassword: serverPassword,
        sasl: login == null
            ? null
            : SaslCredentials(account: login.account, password: login.password),
      );
      unawaited(controller.connect(config));
    }
    if (goToChat && context.mounted) context.go('/chat');
  }

  /// Connects the saved IRCage account, or opens sign-in when there is
  /// none. Returns whether it connected.
  Future<bool> openIrcageNetwork({bool goToChat = true}) async {
    final saved = await _app.read(ircageAccountRepositoryProvider).load();
    if (!context.mounted) return false;
    if (saved == null) {
      unawaited(context.push('/ircage?mode=signin'));
      return false;
    }
    await openIrcage(_app, saved);
    if (goToChat && context.mounted) context.go('/chat');
    return true;
  }

  /// Tapping a row: connects it when it isn't, else opens its server
  /// messages. Returns whether a chat was opened.
  Future<bool> open(YourNetwork n) async {
    final session = n.session;
    if (session != null && session.status != IrcConnectionStatus.disconnected) {
      _app
          .read(chatControllerProvider.notifier)
          .selectBuffer(ChatState.bufferKey(session.id, statusBuffer));
      return true;
    }
    switch (n.kind) {
      case YourNetworkKind.ircage:
        await openIrcageNetwork(goToChat: false);
      case YourNetworkKind.alwaysOn:
        say('${n.name} opens once IRCage has connected to it.');
        return false;
      case YourNetworkKind.direct:
        await connect([n.custom!.network], goToChat: false);
      case YourNetworkKind.other:
        if (session != null) {
          await _app
              .read(chatControllerProvider.notifier)
              .reconnect(session.id);
        }
    }
    return false;
  }

  /// The menu for [n]: reconnect or disconnect, edit, log in, switch
  /// between Always on and Direct, remove.
  List<({String label, VoidCallback onSelected})> menu(YourNetwork n) {
    final controller = _app.read(chatControllerProvider.notifier);
    final session = n.session;
    final l = listed(n.name, n.bouncer?.host ?? n.custom?.host);
    return [
      if (session == null && n.bouncer == null)
        (label: 'Connect to ${n.name}', onSelected: () => unawaited(open(n))),
      if (session != null)
        if (session.status == IrcConnectionStatus.disconnected)
          (
            label: 'Reconnect to ${n.name}',
            onSelected: () => unawaited(controller.reconnect(session.id)),
          )
        else
          (
            label: 'Disconnect from ${n.name}',
            onSelected: () => unawaited(controller.disconnect(session.id)),
          ),
      if (session != null &&
          session.isConnected &&
          !session.loggedIn &&
          n.kind != YourNetworkKind.ircage &&
          session.services.canRegisterNick)
        (
          label: 'Register a nickname',
          onSelected: () => unawaited(registerNick(session.id, name: n.name)),
        ),
      if (n.custom case final c?)
        (label: 'Edit ${n.name}', onSelected: () => unawaited(addOrEdit(c))),
      if (n.bouncer case final b?) ...[
        if (l != null && l.login != OutsideLogin.none)
          (
            label: 'Log in to a registered nickname',
            onSelected: () => unawaited(askLogIn(b, l)),
          ),
        if (l != null)
          (
            label: 'Only while the app is open',
            onSelected: () => unawaited(makeDirect(b)),
          ),
      ],
      if (n.custom case final c? when l != null && l.alwaysOn)
        (
          label: 'Stay online with IRCage',
          onSelected: () => unawaited(makeAlwaysOn(c, l)),
        ),
      if (n.kind != YourNetworkKind.ircage)
        (label: 'Remove ${n.name}', onSelected: () => unawaited(remove(n))),
    ];
  }
}

/// Whether the bouncer was used on this device (so Always on networks are
/// worth showing).
bool alwaysOnInUse(WidgetRef ref) =>
    bouncerUsed(ref.read(keyValueStoreProvider)) &&
    ref.read(ircageAccountRepositoryProvider).accountName != null;
