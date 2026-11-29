import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:irc_client/core/irc/irc_client.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/favorites/application/room_prefs_controller.dart';
import 'package:irc_client/features/notifications/application/notification_settings.dart';
import 'package:irc_client/features/notifications/data/push_service.dart';

class _FakePush implements PushService {
  String? currentToken = 'device-token-0123456789abcdef';
  final tokens = StreamController<String>.broadcast();
  void Function(String key)? onTap;

  @override
  String get platform => 'ios';
  @override
  Future<String?> token() async => currentToken;
  @override
  Stream<String> get tokenChanges => tokens.stream;
  @override
  void setOnTap(void Function(String key)? callback) => onTap = callback;
}

class _Transport implements IrcTransport {
  final StreamController<String> incoming = StreamController<String>();
  final List<String> written = [];

  @override
  Future<void> connect() async {}
  @override
  Stream<String> get lines => incoming.stream;
  @override
  void writeLine(String line) => written.add(line);
  @override
  Future<void> close() async {}
}

const _endpoint = 'https://push.ircage.com/v1/push/AAAAAAAAAAAAAAAAAAAAAA';
const _keys = 'p256dh=BPUB;auth=AUTH';

/// A pretend relay: answers registrations and records them.
MockClient _relay(List<Map<String, Object?>> seen, {int status = 200}) =>
    MockClient((request) async {
      seen.add({
        'url': '${request.method} ${request.url}',
        ...jsonDecode(request.body) as Map<String, Object?>,
      });
      return http.Response(
        jsonEncode({'endpoint': _endpoint, 'keys': _keys}),
        status,
      );
    });

void main() {
  group('pushTapKey', () {
    test('names the conversation the relay sent', () {
      expect(
        pushTapKey({'network': 'irc.ircage.com', 'conversation': 'Sam'}),
        'irc.ircage.com/sam',
      );
      expect(
        pushTapKey({'network': 'irc.ircage.com', 'conversation': '#IRCage'}),
        'irc.ircage.com/#ircage',
      );
      expect(pushTapKey({'network': 'irc.ircage.com'}), isNull);
      expect(pushTapKey({}), isNull);
    });
  });

  group('PushRegistrar', () {
    test('registers the token once and reuses the answer', () async {
      final seen = <Map<String, Object?>>[];
      final push = _FakePush();
      final registrar = PushRegistrar(push: push, client: _relay(seen));
      final sub = await registrar.subscription();
      expect(sub?.endpoint, _endpoint);
      expect(sub?.keys, _keys);
      await registrar.subscription();
      expect(seen, [
        {
          'url': 'POST https://push.ircage.com/v1/register',
          'token': 'device-token-0123456789abcdef',
          'platform': 'ios',
        },
      ]);

      // A new token: registered again, and listeners are told.
      final changed = registrar.changes.first;
      push.tokens.add('new-token-0123456789abcdef');
      await changed;
      push.currentToken = 'new-token-0123456789abcdef';
      await registrar.subscription();
      expect(seen, hasLength(2));
      expect(seen.last['token'], 'new-token-0123456789abcdef');
    });

    test(
      'preferences are sent when they change, with the UTC offset',
      () async {
        final seen = <Map<String, Object?>>[];
        final registrar = PushRegistrar(
          push: _FakePush(),
          client: _relay(seen),
        );
        Future<void> send(List<String> muted, {Duration? offset}) =>
            registrar.setPreferences(
              muted: muted,
              quiet: (start: 1320, end: 420),
              utcOffset: offset ?? const Duration(hours: -5),
            );
        await send(['#Dogs', 'sam']);
        expect(seen.last, {
          'url': 'POST https://push.ircage.com/v1/preferences',
          'token': 'device-token-0123456789abcdef',
          'muted': ['#dogs', 'sam'],
          'quiet': {'start': 1320, 'end': 420, 'utcOffset': -300},
        });
        final count = seen.length;
        await send(['sam', '#dogs']);
        expect(seen, hasLength(count), reason: 'nothing changed');
        // Daylight saving time: sent again.
        await send(['sam', '#dogs'], offset: const Duration(hours: -4));
        expect(seen, hasLength(count + 1));
        expect((seen.last['quiet']! as Map)['utcOffset'], -240);
      },
    );

    test('no token, no request', () async {
      final seen = <Map<String, Object?>>[];
      final registrar = PushRegistrar(
        push: _FakePush()..currentToken = null,
        client: _relay(seen),
      );
      expect(await registrar.subscription(), isNull);
      expect(seen, isEmpty);
    });

    test('a failed registration is tried again next time', () async {
      final seen = <Map<String, Object?>>[];
      final registrar = PushRegistrar(
        push: _FakePush(),
        client: _relay(seen, status: 429),
      );
      expect(await registrar.subscription(), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(await registrar.subscription(), isNull);
      expect(seen, hasLength(2));
    });
  });

  group('WEBPUSH on connect', () {
    late _Transport transport;
    late ProviderContainer container;
    late List<Map<String, Object?>> seen;

    setUp(() {
      transport = _Transport();
      seen = [];
      final push = _FakePush();
      container = ProviderContainer(
        overrides: [
          transportFactoryProvider.overrideWithValue(
            (host, port, {required useTls, trustedFingerprints = const {}}) =>
                transport,
          ),
          pushServiceProvider.overrideWithValue(push),
          pushRegistrarProvider.overrideWith(
            (ref) => PushRegistrar(push: push, client: _relay(seen)),
          ),
        ],
      );
    });

    Future<void> connect(
      WidgetTester tester, {
      String host = 'irc.ircage.com',
      String caps = 'draft/webpush soju.im/webpush',
    }) async {
      unawaited(
        container
            .read(chatControllerProvider.notifier)
            .connect(IrcConnectionConfig(host: host, nick: 'ann')),
      );
      await tester.pump();
      transport.incoming
        ..add(':s CAP * LS :$caps')
        ..add(':s CAP * ACK :$caps')
        ..add(':s 001 ann :Welcome');
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    /// A test with a connection, closed at the end (its timers too).
    void connected(String name, Future<void> Function(WidgetTester) body) =>
        testWidgets(name, (tester) async {
          await body(tester);
          container.dispose();
          await tester.pump(const Duration(minutes: 5));
        });

    List<String> webpush() =>
        transport.written.where((l) => l.startsWith('WEBPUSH')).toList();

    connected('IRCage is told where to push', (tester) async {
      await connect(tester);
      expect(
        transport.written.firstWhere((l) => l.startsWith('CAP REQ')),
        contains('draft/webpush'),
      );
      expect(webpush(), ['WEBPUSH REGISTER $_endpoint $_keys']);
      expect(seen.map((r) => r['url']), [
        'POST https://push.ircage.com/v1/register',
        'POST https://push.ircage.com/v1/preferences',
      ]);
      expect(seen.last['muted'], isEmpty);
      expect(seen.last['quiet'], isNull);
    });

    connected('muting on IRCage tells the relay', (tester) async {
      await connect(tester);
      container
          .read(roomPrefsProvider.notifier)
          .toggleMute('irc.ircage.com', '#Dogs');
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(seen.last['url'], 'POST https://push.ircage.com/v1/preferences');
      expect(seen.last['muted'], ['#dogs']);

      container
          .read(notificationSettingsProvider.notifier)
          .setQuietHours(enabled: true);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(seen.last['quiet'], containsPair('start', 1320));
      // Muting elsewhere changes nothing here.
      final count = seen.length;
      container
          .read(roomPrefsProvider.notifier)
          .toggleMute('irc.libera.chat', '#flutter');
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(seen, hasLength(count));
    });

    connected('message notifications off: unregistered', (tester) async {
      await connect(tester);
      unawaited(
        container
            .read(notificationSettingsProvider.notifier)
            .setMessages(enabled: false),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(webpush().last, 'WEBPUSH UNREGISTER $_endpoint');
    });

    connected('other networks are not', (tester) async {
      await connect(tester, host: 'irc.libera.chat');
      expect(webpush(), isEmpty);
      expect(seen, isEmpty);
    });

    connected('nor is a server without Web Push', (tester) async {
      await connect(tester, caps: 'server-time');
      expect(webpush(), isEmpty);
    });

    connected('signing out stops pushes to this device', (tester) async {
      await connect(tester);
      unawaited(
        container
            .read(chatControllerProvider.notifier)
            .stopPush('irc.ircage.com'),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(webpush().last, 'WEBPUSH UNREGISTER $_endpoint');
      expect(seen.last, {
        'url': 'POST https://push.ircage.com/v1/unregister',
        'token': 'device-token-0123456789abcdef',
      });
    });

    connected('a tapped notification opens the private chat', (tester) async {
      await connect(tester);
      final controller = container.read(chatControllerProvider.notifier);
      expect(controller.openConversation('irc.ircage.com', 'sam'), isTrue);
      expect(
        container.read(chatControllerProvider).activeKey,
        'irc.ircage.com/sam',
      );
      // A room isn't opened before it's joined.
      expect(controller.openConversation('irc.ircage.com', '#later'), isFalse);
      expect(controller.openConversation('irc.example.org', 'sam'), isFalse);
    });
  });
}
