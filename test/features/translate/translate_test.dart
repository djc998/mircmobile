import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/chat/data/chat_history_store.dart';
import 'package:irc_client/features/translate/message_translator.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/networks_screen.dart';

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

class _Translator implements MessageTranslator {
  _Translator(this._engine);

  final TranslateEngine? _engine;
  final List<(String, String)> asked = [];
  Completer<TranslatedText> answer = Completer();

  @override
  Future<TranslateEngine?> engine() async => _engine;

  @override
  Future<TranslatedText> translate(String text, {required String to}) {
    asked.add((text, to));
    return answer.future;
  }
}

Future<(_Transport, MemoryChatHistoryStore)> _room(
  WidgetTester tester,
  _Translator translator,
) async {
  final transport = _Transport();
  final history = MemoryChatHistoryStore();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
        chatHistoryStoreProvider.overrideWithValue(history),
        messageTranslatorProvider.overrideWithValue(translator),
        translateTargetProvider.overrideWithValue('en'),
        transportFactoryProvider.overrideWithValue(
          (h, p, {required useTls, trustedFingerprints = const {}}) =>
              transport,
        ),
      ],
      child: const IrcApp(),
    ),
  );
  await tester.pumpAndSettle();
  await enterNick(tester, 'me');
  await addNetwork(tester, 'Libera.Chat');
  transport.incoming
    ..add(':s 001 me :Welcome')
    ..add(':me!u@h JOIN #fr')
    ..add(':s 353 me = #fr :me luc')
    ..add(':s 366 me #fr :End')
    ..add(':luc!l@h PRIVMSG #fr :\x02salut\x02, ça va ?');
  await tester.pumpAndSettle();
  return (transport, history);
}

Future<void> _longPress(WidgetTester tester, String text) async {
  await tester.longPress(find.textContaining(text, findRichText: true).last);
  await tester.pumpAndSettle();
}

Future<void> _end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('translate a message, hide it; nothing is sent or saved', (
    tester,
  ) async {
    final translator = _Translator(TranslateEngine.apple);
    final (transport, history) = await _room(tester, translator);
    final sent = transport.written.length;

    await _longPress(tester, 'ça va');
    await tester.tap(find.text('Translate'));
    await tester.pumpAndSettle();
    // Without the bold codes.
    expect(translator.asked, [('salut, ça va ?', 'en')]);
    expect(find.textContaining('Translating…'), findsOneWidget);

    translator.answer.complete((text: 'Hi, how are you?', from: 'fr'));
    await tester.pumpAndSettle();
    expect(find.text('Hi, how are you?'), findsOneWidget);
    expect(find.text('From French, by Apple'), findsOneWidget);
    expect(find.textContaining('ça va', findRichText: true), findsWidgets);

    expect(transport.written.length, sent);
    expect([
      for (final l in history.conversations.values.expand((l) => l)) l.text,
    ], isNot(contains('Hi, how are you?')));

    await tester.tap(find.text('Hide translation'));
    await tester.pumpAndSettle();
    expect(find.text('Hi, how are you?'), findsNothing);
    await _end(tester);
  });

  testWidgets("a message that can't be translated says why", (tester) async {
    final translator = _Translator(TranslateEngine.google);
    await _room(tester, translator);
    await _longPress(tester, 'ça va');
    await tester.tap(find.text('Translate with Google'));
    await tester.pumpAndSettle();
    translator.answer.completeError(
      const TranslateException(TranslateProblem.sameLanguage),
    );
    await tester.pumpAndSettle();
    expect(find.text('This is already in English.'), findsOneWidget);
    await _end(tester);
  });

  testWidgets('no Translate where nothing can translate', (tester) async {
    await _room(tester, _Translator(null));
    await _longPress(tester, 'ça va');
    expect(find.text('Copy message'), findsOneWidget);
    expect(find.textContaining('Translate'), findsNothing);
    await _end(tester);
  });

  test('answers from the device', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('irc_client/translate');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Future<Object?> Function(MethodCall)? reply;
    messenger.setMockMethodCallHandler(channel, (c) => reply!(c));
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const t = DeviceMessageTranslator();

    reply = (_) async => 'apple';
    expect(await t.engine(), TranslateEngine.apple);
    reply = (_) async => null;
    expect(await t.engine(), isNull);
    reply = (_) async => {'text': 'Hi', 'from': 'fr'};
    expect(await t.translate('salut', to: 'en'), (text: 'Hi', from: 'fr'));
    for (final (code, problem) in [
      ('same-language', TranslateProblem.sameLanguage),
      ('unknown-language', TranslateProblem.unknownLanguage),
      ('unsupported', TranslateProblem.unsupported),
      ('failed', TranslateProblem.failed),
    ]) {
      reply = (_) async => throw PlatformException(code: code);
      await expectLater(
        t.translate('x', to: 'en'),
        throwsA(
          isA<TranslateException>().having((e) => e.problem, '', problem),
        ),
      );
    }
  });
}
