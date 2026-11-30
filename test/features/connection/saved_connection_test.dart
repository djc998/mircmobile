import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/connection/data/saved_connection.dart';

void main() {
  test('remembers every open network and forgets closed ones', () async {
    final repo = SavedConnectionRepository(
      MemoryKeyValueStore(),
      MemorySecretStore(),
    );
    await repo.save(
      const SavedConnection(
        nick: 'me',
        networkHost: 'irc.libera.chat',
        networkHosts: ['irc.libera.chat', 'irc.oftc.net'],
      ),
    );
    expect(repo.load()!.openNetworks, ['irc.libera.chat', 'irc.oftc.net']);

    await repo.removeNetwork('IRC.OFTC.NET');
    expect(repo.load()!.openNetworks, ['irc.libera.chat']);
  });

  test('older saves fall back to the last network', () {
    const old = SavedConnection(nick: 'me', networkHost: 'irc.efnet.org');
    expect(old.openNetworks, ['irc.efnet.org']);
  });

  test('each network keeps its own login; the password stays secret', () async {
    final store = MemoryKeyValueStore();
    final secrets = MemorySecretStore();
    final repo = SavedConnectionRepository(store, secrets);
    await repo.setLogin('irc.libera.chat', 'acct', password: 'pw');
    await repo.setLogin('irc.dal.net', 'dj', password: 'dalpw');
    expect(repo.loginFor('IRC.LIBERA.CHAT'), 'acct');
    expect(await repo.credentialsFor('irc.dal.net'), (
      account: 'dj',
      password: 'dalpw',
    ));
    expect(store.values.values.join(), isNot(contains('pw')));

    // A null password keeps the saved one; a new account carries it over.
    await repo.setLogin('irc.libera.chat', 'acct');
    expect(await repo.loadPassword('irc.libera.chat', 'acct'), 'pw');
    await repo.setLogin('irc.libera.chat', 'other');
    expect(await repo.loadPassword('irc.libera.chat', 'other'), 'pw');
    expect(await repo.loadPassword('irc.libera.chat', 'acct'), isNull);

    // An empty account clears it.
    await repo.setLogin('irc.libera.chat', '');
    expect(repo.loginFor('irc.libera.chat'), isNull);
    expect(await repo.credentialsFor('irc.libera.chat'), isNull);
    expect(await repo.loadPassword('irc.libera.chat', 'other'), isNull);

    // Settings → You leaves logins alone.
    await repo.saveIdentity(nick: 'me', username: 'u', rejoinFavorites: false);
    final me = repo.load()!;
    expect((me.nick, me.username, me.rejoinFavorites), ('me', 'u', false));
    expect(repo.loginFor('irc.dal.net'), 'dj');
  });

  test("the one login of older saves becomes its network's", () async {
    final secrets = MemorySecretStore();
    await secrets.write('sasl:irc.libera.chat:acct', 'pw');
    final repo = SavedConnectionRepository(
      MemoryKeyValueStore({
        'savedConnection':
            '{"nick":"me","networkHost":"irc.libera.chat","account":"acct",'
            '"rememberPassword":true}',
      }),
      secrets,
    );
    expect(repo.loginFor('irc.libera.chat'), 'acct');
    expect(await repo.credentialsFor('irc.libera.chat'), (
      account: 'acct',
      password: 'pw',
    ));
    expect(repo.loginFor('irc.oftc.net'), isNull);
  });

  test(
    'registering a nickname makes it the login when there is none',
    () async {
      final repo = SavedConnectionRepository(
        MemoryKeyValueStore(),
        MemorySecretStore(),
      );
      await repo.rememberAccount('irc.libera.chat', 'me', 'pw');
      expect(repo.loginFor('irc.libera.chat'), 'me');
      await repo.rememberAccount('irc.libera.chat', 'other', 'pw2');
      expect(repo.loginFor('irc.libera.chat'), 'me');
    },
  );
}
