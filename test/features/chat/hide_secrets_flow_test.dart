import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/chat/data/chat_history_store.dart';

/// A server that echoes messages back, as real ones do (echo-message).
class _EchoServer implements IrcTransport {
  _EchoServer({required this.caps});

  final String caps;
  final StreamController<String> incoming = StreamController<String>();
  final List<String> written = [];

  @override
  Future<void> connect() async {}

  @override
  Stream<String> get lines => incoming.stream;

  @override
  void writeLine(String line) {
    written.add(line);
    if (line.startsWith('CAP LS')) incoming.add(':s CAP * LS :$caps');
    if (line.startsWith('CAP REQ')) incoming.add(':s CAP * ACK :$caps');
    if (line == 'CAP END') incoming.add(':s 001 dj :Welcome');
    if (caps.contains('echo-message') && line.startsWith('PRIVMSG ')) {
      incoming.add(':dj!u@h $line');
    }
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final caps in ['echo-message batch draft/chathistory', 'server-time']) {
    test('a login is neither shown nor saved ($caps)', () async {
      final server = _EchoServer(caps: caps);
      final history = MemoryChatHistoryStore();
      final c = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
          chatHistoryStoreProvider.overrideWithValue(history),
          transportFactoryProvider.overrideWithValue(
            (h, p, {required useTls, trustedFingerprints = const {}}) => server,
          ),
        ],
      );
      addTearDown(c.dispose);
      final chat = c.read(chatControllerProvider.notifier);
      unawaited(
        chat.connect(const IrcConnectionConfig(host: 'irc.x.org', nick: 'dj')),
      );
      Future<void> settle() =>
          Future<void>.delayed(const Duration(milliseconds: 50));
      await settle();
      c
          .read(chatControllerProvider)
          .networks['irc.x.org']!
          .client
          .sendRaw('PRIVMSG NickServ :IDENTIFY secret');
      chat.submit('/query NickServ');
      await settle();
      // Typed by hand, in the NickServ chat and as a command.
      chat
        ..submit('IDENTIFY dj secret')
        ..submit('/msg BouncerServ sasl set-plain -network "R" "dj" "secret"');
      await settle();
      if (caps.contains('chathistory')) {
        // The server's own history brings it back.
        server.incoming
          ..add(':s BATCH +h chathistory NickServ')
          ..add('@batch=h;msgid=1 :dj!u@h PRIVMSG NickServ :IDENTIFY secret')
          ..add(':s BATCH -h');
      }
      await settle();

      // Sent as typed, shown and saved without the password.
      expect(server.written, contains('PRIVMSG NickServ :IDENTIFY secret'));
      final shown = [
        for (final b in c.read(chatControllerProvider).buffers.values)
          for (final l in b.lines) l.text,
      ];
      final saved = [
        for (final lines in history.conversations.values)
          for (final l in lines) l.text,
      ];
      expect(shown, contains('IDENTIFY ••••'));
      expect(saved, contains('IDENTIFY ••••'));
      expect(shown.join('\n'), isNot(contains('secret')));
      expect(saved.join('\n'), isNot(contains('secret')));
    });
  }

  test('passwords saved by older versions are cleaned up', () async {
    final dir = await Directory.systemTemp.createTemp('history');
    addTearDown(() => dir.delete(recursive: true));
    final store = FileChatHistoryStore(dir);
    StoredLine line(String text, {String kind = 'own'}) =>
        StoredLine(time: DateTime.utc(2026), kind: kind, text: text);
    store
      ..append('irc.x.org', 'NickServ', line('IDENTIFY secret'))
      ..append('irc.x.org', 'NickServ', line('You are in', kind: 'notice'))
      ..append('dal', 'NickServ@services.dal.net', line('IDENTIFY secret'))
      ..append('irc.x.org', '#room', line('IDENTIFY is a command'));
    await store.load('irc.x.org', '#room');
    await store.load('irc.x.org', 'NickServ');
    await store.load('dal', 'NickServ@services.dal.net');

    expect(await store.hideSavedSecrets(), isTrue);
    List<String> texts(List<StoredLine> l) => [for (final x in l) x.text];
    expect(texts(await store.load('irc.x.org', 'NickServ')), [
      'IDENTIFY ••••',
      'You are in',
    ]);
    expect(texts(await store.load('dal', 'NickServ@services.dal.net')), [
      'IDENTIFY ••••',
    ]);
    expect(texts(await store.load('irc.x.org', '#room')), [
      'IDENTIFY is a command',
    ]);
    for (final f in dir.listSync(recursive: true).whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains('secret')));
    }
    expect(
      await FileChatHistoryStore(Directory('${dir.path}/none'))
          .hideSavedSecrets(),
      isTrue,
    );
  });
}
