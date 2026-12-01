/// Whether this person may use Always on, how many networks they may keep
/// and which, asked from the IRCage service before it's offered
/// (docs/features/stay-online.md). The limits live on the server.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:irc_client/features/ircage/application/ircage_account.dart';
import 'package:irc_client/features/ircage/data/outside_networks.dart';

enum AlwaysOnState {
  /// Has a place, or there's one.
  open,

  /// No places left.
  full,

  /// This account may not use it.
  blocked,

  /// Couldn't be asked (offline, or an older server).
  unknown,
}

class AlwaysOnAccess {
  const AlwaysOnAccess({
    this.state = AlwaysOnState.unknown,
    this.networks,
    this.anyNetwork = true,
  });

  factory AlwaysOnAccess.fromJson(Object? json) {
    if (json is! Map) return const AlwaysOnAccess();
    final state = switch (json['access']) {
      'tester' || 'member' || 'open' => AlwaysOnState.open,
      'full' => AlwaysOnState.full,
      'blocked' => AlwaysOnState.blocked,
      _ => AlwaysOnState.unknown,
    };
    if (state == AlwaysOnState.unknown) return const AlwaysOnAccess();
    return AlwaysOnAccess(
      state: state,
      networks: switch (json['networks']) {
        final int n when n >= 0 => n,
        _ => null,
      },
      anyNetwork: json['any'] != false,
    );
  }

  final AlwaysOnState state;

  /// How many networks they may keep Always on; null when unknown.
  final int? networks;

  /// On every network, or only on encrypted ones where each person has
  /// their own address (IPv6).
  final bool anyNetwork;
}

class AlwaysOnAccessService {
  AlwaysOnAccessService({http.Client? client, Uri? service})
    : _client = client ?? http.Client(),
      service = service ?? OutsideNetworksService.defaultService;

  final Uri service;
  final http.Client _client;

  /// The answer for [creds], or for a new account without them. Throws when
  /// it can't be had.
  Future<AlwaysOnAccess> fetch(IrcageCredentials? creds) async {
    final response = await _client
        .post(
          service.resolve('/v1/bouncer/access'),
          headers: {
            if (creds != null)
              'authorization':
                  'Basic ${base64Encode(utf8.encode('${creds.account}:'
                  '${creds.password}'))}',
          },
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw Exception('Always on: HTTP ${response.statusCode}');
    }
    return AlwaysOnAccess.fromJson(jsonDecode(response.body));
  }

  void dispose() => _client.close();
}

final alwaysOnAccessServiceProvider = Provider<AlwaysOnAccessService>((ref) {
  final service = AlwaysOnAccessService();
  ref.onDispose(service.dispose);
  return service;
});

/// The answer for the IRCage account on this device (or a new one); unknown
/// when the service can't be asked in time.
Future<AlwaysOnAccess> alwaysOnAccess(ProviderContainer container) async {
  try {
    final creds = await container.read(ircageAccountRepositoryProvider).load();
    return await container
        .read(alwaysOnAccessServiceProvider)
        .fetch(creds)
        .timeout(const Duration(seconds: 4));
  } on Object {
    return const AlwaysOnAccess();
  }
}
