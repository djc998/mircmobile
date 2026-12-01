import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:irc_client/app/app.dart';
import 'package:irc_client/core/irc/irc_transport.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/core/ui/composer.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/chat/data/chat_history_store.dart';
import 'package:irc_client/features/translate/message_translator.dart';
import 'package:irc_client/features/translate/outgoing.dart';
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
  Future<List<String>> languages() async => ['en', 'es', 'fr'];

  final List<String?> from = [];

  @override
  Future<TranslatedText> translate(
    String text, {
    required String to,
    String? from,
  }) {
    asked.add((text, to));
    this.from.add(from);
    return answer.future;
  }
}

Future<(_Transport, MemoryChatHistoryStore)> _room(
  WidgetTester tester,
  _Translator translator, {
  String room = '#fr',
}) async {
  final transport = _Transport();
  final history = MemoryChatHistoryStore();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        keyValueStoreProvider.overrideWithValue(
          MemoryKeyValueStore({'myLanguage': 'en'}),
        ),
        chatHistoryStoreProvider.overrideWithValue(history),
        messageTranslatorProvider.overrideWithValue(translator),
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
    ..add(':me!u@h JOIN $room')
    ..add(':s 353 me = $room :me luc')
    ..add(':s 366 me $room :End')
    ..add(':luc!l@h PRIVMSG $room :\x02salut\x02, ça va ?');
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
    // Google's asks first, once; nothing happens on Not now.
    expect(find.text('Translate with Google?'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(translator.asked, isEmpty);
    await _longPress(tester, 'ça va');
    await tester.tap(find.text('Translate with Google'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use it'));
    await tester.pumpAndSettle();
    expect(translator.asked, hasLength(1));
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

  Future<void> writeIn(WidgetTester tester, String language) async {
    await tester.tap(find.byTooltip('Add a command'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Translate what I send'));
    await tester.pumpAndSettle();
    // Not your own language.
    expect(find.widgetWithText(ListTile, 'English'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, language));
    await tester.pumpAndSettle();
  }

  Finder field() => find.descendant(
    of: find.byType(Composer),
    matching: find.byType(TextField),
  );

  testWidgets('write in your language, check it, send theirs', (tester) async {
    final translator = _Translator(TranslateEngine.apple);
    final (transport, history) = await _room(tester, translator);
    List<String> said() => [
      for (final l in transport.written)
        if (l.startsWith('PRIVMSG')) l,
    ];
    await writeIn(tester, 'French');
    expect(find.textContaining('Sending in French'), findsOneWidget);

    await tester.enterText(field(), 'hi luc, see https://x.org/A');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(translator.asked.last, ('hi luc, see https://x.org/A', 'fr'));
    expect(translator.from.last, 'en');
    // Pressing again while it works sends nothing.
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect(said(), isEmpty);

    translator.answer.complete((text: 'salut Luc, regarde', from: 'en'));
    await tester.pumpAndSettle();
    // Shown first, the nickname as it is, and the lost link pointed out.
    expect(find.text('salut luc, regarde'), findsOneWidget);
    expect(
      find.text('Not in the translation: https://x.org/A'),
      findsOneWidget,
    );
    expect(said(), isEmpty);

    // Editing drops it.
    await tester.enterText(field(), 'good evening');
    await tester.pumpAndSettle();
    expect(find.text('salut luc, regarde'), findsNothing);

    translator.answer = Completer()..complete((text: '/bonsoir', from: 'en'));
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send in French'));
    await tester.pumpAndSettle();
    // As a message even when it starts with a slash, once, field emptied.
    expect(said(), ['PRIVMSG #fr :/bonsoir']);
    expect(tester.widget<TextField>(field()).controller!.text, isEmpty);
    expect(find.text('You wrote: good evening'), findsOneWidget);
    expect([
      for (final l in history.conversations.values.expand((l) => l)) l.text,
    ], allOf(contains('/bonsoir'), isNot(contains('good evening'))));

    // Send as typed; commands aren't translated; a second Send sends.
    translator.answer = Completer();
    await tester.enterText(field(), 'hello');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    translator.answer.completeError(
      const TranslateException(TranslateProblem.failed),
    );
    await tester.pumpAndSettle();
    expect(find.text("Couldn't translate this."), findsOneWidget);
    await tester.tap(find.text('Send as typed'));
    await tester.pumpAndSettle();
    expect(said().last, 'PRIVMSG #fr :hello');
    final asked = translator.asked.length;
    await tester.enterText(field(), '/me waves');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(said().last, 'PRIVMSG #fr :\x01ACTION waves\x01');
    expect(translator.asked.length, asked);
    translator.answer = Completer()..complete((text: 'merci', from: 'en'));
    await tester.enterText(field(), 'thanks');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    // Past the burst: the rate limiter holds it for 1.5 s.
    await tester.pump(const Duration(seconds: 2));
    expect(said().last, 'PRIVMSG #fr :merci');

    // Off again.
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('As I type it'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sending in French'), findsNothing);
    await tester.enterText(field(), 'plain');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(said().last, 'PRIVMSG #fr :plain');
    await _end(tester);
  });

  testWidgets("Google's badge is beside its translations", (tester) async {
    final translator = _Translator(TranslateEngine.google);
    await _room(tester, translator);
    Finder badge() => find.bySemanticsLabel('powered by Google Translate');
    await _longPress(tester, 'ça va');
    await tester.tap(find.text('Translate with Google'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use it'));
    await tester.pumpAndSettle();
    expect(badge(), findsNothing);
    translator.answer.complete((text: 'Hi, how are you?', from: 'fr'));
    await tester.pumpAndSettle();
    expect(find.text('From French'), findsOneWidget);
    expect(badge(), findsOneWidget);
    await tester.tap(find.text('Hide translation'));
    await tester.pumpAndSettle();
    expect(badge(), findsNothing);

    // What you send: in the preview, then under the message.
    await tester.tap(find.byTooltip('Add a command'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Translate what I send with Google'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'French'));
    await tester.pumpAndSettle();
    translator.answer = Completer()..complete((text: 'bonsoir', from: 'en'));
    await tester.enterText(field(), 'good evening');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(badge(), findsOneWidget);
    await tester.tap(find.text('Send in French'));
    await tester.pumpAndSettle();
    expect(find.text('You wrote: good evening'), findsOneWidget);
    expect(badge(), findsOneWidget);
    await _end(tester);
  });

  testWidgets("Google's is offered in adult rooms; offensive words are "
      'hidden in translations', (tester) async {
    final translator = _Translator(TranslateEngine.google);
    await _room(tester, translator, room: '#sexchat');
    await _longPress(tester, 'ça va');
    await tester.tap(find.text('Translate with Google'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use it'));
    await tester.pumpAndSettle();
    translator.answer.complete((text: 'Shit, it is cold', from: 'fr'));
    await tester.pumpAndSettle();
    // The filter is on by default.
    expect(find.text('S***, it is cold'), findsOneWidget);
    await _end(tester);
  });

  test('what is translated, and names kept', () {
    bool yes(String t, [String to = '#fr']) =>
        isTranslatable(t, conversation: to);
    expect(yes('hello'), isTrue);
    expect(yes('//shrug is fun'), isTrue);
    expect(yes('/nick bob'), isFalse);
    expect(yes('https://x.org/abc'), isFalse);
    expect(yes('#linux'), isFalse);
    expect(yes('🎉 123'), isFalse);
    expect(yes('IDENTIFY secret', 'NickServ'), isFalse);
    expect(yes('sasl set-plain a b', 'BouncerServ'), isFalse);
    final kept = keepNames('alex: see #linux', 'Alex : voir #Linux', [
      'alex',
      'al',
    ]);
    expect(kept.text, 'alex : voir #linux');
    expect(kept.missing, isEmpty);
    expect(asPlainMessage('/quit\nnow'), '//quit now');
    expect(
      pickLanguages(['en-US', 'en', 'zh-TW', 'zh', 'ar-AE', 'pt', 'pt-PT']),
      unorderedEquals(['en', 'zh', 'zh-TW', 'ar-AE', 'pt', 'pt-PT']),
    );
    expect(languageName('ar-AE'), 'Arabic');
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
      ('cancelled', TranslateProblem.cancelled),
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
