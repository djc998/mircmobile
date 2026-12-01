/// The IRCage account on this device: its name (in settings) and password
/// (in the keychain), and how to connect with it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/irc/cap_negotiator.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/connection/data/saved_connection.dart';
import 'package:irc_client/features/favorites/application/room_prefs_controller.dart';
import 'package:irc_client/features/ircage/application/ircage_bouncer.dart';
import 'package:irc_client/features/ircage/data/ircage_account_service.dart';

class IrcageCredentials {
  const IrcageCredentials({required this.account, required this.password});

  final String account;
  final String password;
}

/// Keeps the IRCage account apart from the login used on other networks.
/// Tells its listeners after signing in or out.
class IrcageAccountRepository extends ChangeNotifier {
  IrcageAccountRepository(this._store, this._secrets);

  static const _accountKey = 'ircageAccount';

  final KeyValueStore _store;
  final SecretStore _secrets;

  /// Same key as other saved SASL passwords (see SavedConnectionRepository).
  static String _passwordKey(String account) =>
      'sasl:${ircageNetwork.host}:$account';

  /// The saved account name, or null when not signed in on this device.
  String? get accountName {
    final name = _store.getString(_accountKey);
    return name == null || name.isEmpty ? null : name;
  }

  Future<IrcageCredentials?> load() async {
    final account = accountName;
    if (account == null) return null;
    final password = await _secrets.read(_passwordKey(account));
    if (password == null || password.isEmpty) return null;
    return IrcageCredentials(account: account, password: password);
  }

  Future<void> save(IrcageCredentials c) async {
    await _secrets.write(_passwordKey(c.account), c.password);
    await _store.setString(_accountKey, c.account);
    notifyListeners();
  }

  /// Signs out on this device: forgets the name and password.
  Future<void> forget() async {
    final account = accountName;
    if (account != null) await _secrets.delete(_passwordKey(account));
    await _store.remove(_accountKey);
    notifyListeners();
  }
}

final ircageAccountRepositoryProvider = Provider<IrcageAccountRepository>(
  (ref) => IrcageAccountRepository(
    ref.watch(keyValueStoreProvider),
    ref.watch(secretStoreProvider),
  ),
);

/// The saved account name, or null when not signed in on this device.
/// Follows signing in and out.
final Provider<String?> ircageAccountNameProvider = Provider<String?>((ref) {
  final repository = ref.watch(ircageAccountRepositoryProvider);
  void changed() => ref.invalidateSelf();
  repository.addListener(changed);
  ref.onDispose(() => repository.removeListener(changed));
  return repository.accountName;
});

/// The connection for an IRCage account: the nickname is the account name
/// (the server requires it), with SASL and the starter rooms plus
/// [favorites].
IrcConnectionConfig ircageConfig(
  IrcageCredentials c, {
  List<String> favorites = const [],
}) {
  final rooms = <String>[];
  for (final room in [...ircageStarterRooms, ...favorites]) {
    if (!rooms.any((r) => r.toLowerCase() == room.toLowerCase())) {
      rooms.add(room);
    }
  }
  return IrcConnectionConfig(
    host: ircageNetwork.host,
    port: ircageNetwork.port,
    useTls: ircageNetwork.useTls,
    nick: c.account,
    sasl: SaslCredentials(account: c.account, password: c.password),
    autoJoin: rooms,
  );
}

/// Signs out of IRCage on this device: no more push notifications here,
/// the connection and its chats close, and the name and password are
/// forgotten. The account, its rooms and its messages stay on IRCage.
Future<void> signOutIrcage(WidgetRef ref) async {
  final controller = ref.read(chatControllerProvider.notifier);
  final id = ircageNetwork.host.toLowerCase();
  await controller.stopPush(id);
  if (ref.read(chatControllerProvider).networks.containsKey(id)) {
    await controller.removeNetwork(id);
  } else {
    await ref
        .read(savedConnectionRepositoryProvider)
        .removeNetwork(ircageNetwork.host);
  }
  // The bouncer signs in with the same account: it closes too (it keeps
  // you on its networks on the server, until you remove them there).
  if (ref.read(chatControllerProvider).networks.containsKey(ircageBouncerId)) {
    await controller.removeNetwork(ircageBouncerId);
  }
  await forgetBouncerUsed(ref.read(keyValueStoreProvider));
  await ref.read(ircageAccountRepositoryProvider).forget();
}

/// Saves [c] and connects to IRCage (or switches to it, when it's open).
/// IRCage is added to the networks "Continue" reopens next time.
Future<void> openIrcage(
  ProviderContainer container,
  IrcageCredentials c,
) async {
  await container.read(ircageAccountRepositoryProvider).save(c);
  final saved = container.read(savedConnectionRepositoryProvider);
  final last = saved.load();
  final open = [
    ...?last?.openNetworks,
    if (!(last?.openNetworks.any(isIrcage) ?? false)) ircageNetwork.host,
  ];
  await saved.save(
    SavedConnection(
      nick: last?.nick.isNotEmpty ?? false ? last!.nick : c.account,
      networkHost: last?.networkHost.isNotEmpty ?? false
          ? last!.networkHost
          : ircageNetwork.host,
      logins: last?.logins ?? const {},
      rejoinFavorites: last?.rejoinFavorites ?? true,
      username: last?.username,
      realname: last?.realname,
      networkHosts: open,
    ),
  );

  final controller = container.read(chatControllerProvider.notifier);
  final id = ircageNetwork.host.toLowerCase();
  final existing = container.read(chatControllerProvider).networks[id];
  if (existing != null && existing.status != IrcConnectionStatus.disconnected) {
    controller.selectBuffer(ChatState.bufferKey(id, statusBuffer));
    return;
  }
  final favorites = (last?.rejoinFavorites ?? true)
      ? container.read(roomPrefsProvider).favoritesFor(ircageNetwork.host)
      : const <String>[];
  unawaited(controller.connect(ircageConfig(c, favorites: favorites)));
  // The bouncer comes back with IRCage once it's been used here.
  if (bouncerUsed(container.read(keyValueStoreProvider))) {
    unawaited(
      connectBouncer(container.read(chatControllerProvider), controller, c),
    );
  }
}
