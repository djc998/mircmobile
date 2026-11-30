/// Remembers who you are (nickname, username, real name), the open
/// networks, and each network's account login between launches. Passwords
/// go to the [SecretStore].
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/storage/app_storage.dart';

class SavedConnection {
  const SavedConnection({
    required this.nick,
    required this.networkHost,
    this.logins = const {},
    this.rejoinFavorites = true,
    this.username,
    this.realname,
    this.networkHosts = const [],
  });

  factory SavedConnection.fromJson(Map<String, Object?> json) {
    final host = json['networkHost'] as String? ?? '';
    final logins = <String, String>{
      for (final MapEntry(:key, :value)
          in (json['logins'] as Map? ?? const {}).entries)
        if (value is String && value.isNotEmpty) '$key'.toLowerCase(): value,
    };
    // Older saves had one account, for the network last connected to.
    final legacy = json['account'];
    if (logins.isEmpty && legacy is String && legacy.isNotEmpty && host != '') {
      logins[host.toLowerCase()] = legacy;
    }
    return SavedConnection(
      nick: json['nick'] as String? ?? '',
      networkHost: host,
      logins: logins,
      rejoinFavorites: json['rejoinFavorites'] as bool? ?? true,
      username: json['username'] as String?,
      realname: json['realname'] as String?,
      networkHosts: [
        for (final h in json['networkHosts'] as List? ?? const []) '$h',
      ],
    );
  }

  final String nick;

  /// Host of the network last connected to, e.g. `irc.libera.chat`.
  final String networkHost;

  /// The account to log in with on each network (lowercase host to
  /// account name); its password is in the [SecretStore].
  final Map<String, String> logins;

  /// Join this network's favorite rooms automatically on connect.
  final bool rejoinFavorites;

  /// Optional IRC username and real name; defaults are used when empty.
  final String? username;
  final String? realname;

  /// Every network that was open, so "Continue" can reconnect them all.
  /// Older saves only have [networkHost].
  final List<String> networkHosts;

  /// [networkHosts], or just [networkHost] for older saves.
  List<String> get openNetworks => networkHosts.isNotEmpty
      ? networkHosts
      : [if (networkHost.isNotEmpty) networkHost];

  SavedConnection copyWith({
    String? nick,
    String? networkHost,
    Map<String, String>? logins,
    bool? rejoinFavorites,
    String? username,
    String? realname,
    List<String>? networkHosts,
  }) => SavedConnection(
    nick: nick ?? this.nick,
    networkHost: networkHost ?? this.networkHost,
    logins: logins ?? this.logins,
    rejoinFavorites: rejoinFavorites ?? this.rejoinFavorites,
    username: username ?? this.username,
    realname: realname ?? this.realname,
    networkHosts: networkHosts ?? this.networkHosts,
  );

  Map<String, Object?> toJson() => {
    'nick': nick,
    'networkHost': networkHost,
    'logins': logins,
    'rejoinFavorites': rejoinFavorites,
    'username': username,
    'realname': realname,
    'networkHosts': networkHosts,
  };
}

/// Reads and writes [SavedConnection]; passwords go to the [SecretStore].
class SavedConnectionRepository {
  SavedConnectionRepository(this._store, this._secrets);

  static const _key = 'savedConnection';

  final KeyValueStore _store;
  final SecretStore _secrets;

  static String _passwordKey(String host, String account) =>
      'sasl:${host.toLowerCase()}:$account';

  SavedConnection? load() {
    final raw = _store.getString(_key);
    if (raw == null) return null;
    try {
      return SavedConnection.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      return null; // Corrupt or old format: start fresh.
    }
  }

  /// Saves a new nickname, keeping the other settings.
  Future<void> rememberNick(String nick) async {
    final saved = load();
    final json = saved?.toJson() ?? {'networkHost': ''};
    await _store.setString(_key, jsonEncode({...json, 'nick': nick}));
  }

  /// Forgets [host] as an open network, after the user closed it.
  Future<void> removeNetwork(String host) async {
    final saved = load();
    if (saved == null) return;
    final key = host.toLowerCase();
    final left = [
      for (final h in saved.openNetworks)
        if (h.toLowerCase() != key) h,
    ];
    await _store.setString(
      _key,
      jsonEncode(
        saved
            .copyWith(
              // Without this, the last one closed would count as open.
              networkHost: saved.networkHost.toLowerCase() == key
                  ? left.firstOrNull ?? ''
                  : null,
              networkHosts: left,
            )
            .toJson(),
      ),
    );
  }

  /// The account to log in with on [host], or null.
  String? loginFor(String host) => load()?.logins[host.toLowerCase()];

  /// Sets (or with an empty [account], clears) the login for [host]. A null
  /// [password] keeps the saved one.
  Future<void> setLogin(String host, String account, {String? password}) async {
    final key = host.toLowerCase();
    final saved = load() ?? const SavedConnection(nick: '', networkHost: '');
    final old = saved.logins[key];
    final logins = {...saved.logins}..remove(key);
    final name = account.trim();
    if (name.isNotEmpty) logins[key] = name;
    await _store.setString(
      _key,
      jsonEncode(saved.copyWith(logins: logins).toJson()),
    );
    if (old != null && old != name) {
      final kept = await _secrets.read(_passwordKey(host, old));
      await _secrets.delete(_passwordKey(host, old));
      password ??= kept;
    }
    if (name.isEmpty) return;
    if (password != null && password.isNotEmpty) {
      await _secrets.write(_passwordKey(host, name), password);
    }
  }

  /// Saves [password] for [account] on [host] (after registering a
  /// nickname), and makes it [host]'s login when it has none.
  Future<void> rememberAccount(
    String host,
    String account,
    String password,
  ) async {
    await _secrets.write(_passwordKey(host, account), password);
    if (loginFor(host) == null) await setLogin(host, account);
  }

  Future<String?> loadPassword(String host, String account) =>
      _secrets.read(_passwordKey(host, account));

  /// [host]'s login with its password, or null when there's none.
  Future<({String account, String password})?> credentialsFor(
    String host,
  ) async {
    final account = loginFor(host);
    if (account == null) return null;
    final password = await loadPassword(host, account) ?? '';
    if (password.isEmpty) return null;
    return (account: account, password: password);
  }

  /// Saves [connection] (logins included).
  Future<void> save(SavedConnection connection) =>
      _store.setString(_key, jsonEncode(connection.toJson()));

  /// Saves who you are: Settings → You.
  Future<void> saveIdentity({
    String? nick,
    String? username,
    String? realname,
    bool? rejoinFavorites,
  }) async {
    final saved = load() ?? const SavedConnection(nick: '', networkHost: '');
    await save(
      SavedConnection(
        nick: nick ?? saved.nick,
        networkHost: saved.networkHost,
        logins: saved.logins,
        rejoinFavorites: rejoinFavorites ?? saved.rejoinFavorites,
        username: username ?? saved.username,
        realname: realname ?? saved.realname,
        networkHosts: saved.networkHosts,
      ),
    );
  }
}

final savedConnectionRepositoryProvider = Provider<SavedConnectionRepository>(
  (ref) => SavedConnectionRepository(
    ref.watch(keyValueStoreProvider),
    ref.watch(secretStoreProvider),
  ),
);
