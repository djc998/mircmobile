/// Translating messages (docs/features/translate.md): Apple's
/// translator on iPhone, iPad (iOS 18) and Mac (macOS 15), Google's ML Kit
/// on Android. Nothing on Windows and Linux, so nothing offers it there.
library;

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/irc/irc_events.dart';
import 'package:irc_client/core/safety/content_filter.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';

/// Google's own words, which its rules ask apps to show.
const String googleTranslateDisclaimer =
    'THIS SERVICE MAY CONTAIN TRANSLATIONS POWERED BY GOOGLE. GOOGLE '
    'DISCLAIMS ALL WARRANTIES RELATED TO THE TRANSLATIONS, EXPRESS OR '
    'IMPLIED, INCLUDING ANY WARRANTIES OF ACCURACY, RELIABILITY, AND ANY '
    'IMPLIED WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE '
    'AND NONINFRINGEMENT.';

enum TranslateEngine {
  apple('Translate', 'Translate what I send', 'by Apple'),

  /// Google asks for this wording on the button and beside each result.
  google(
    'Translate with Google',
    'Translate what I send with Google',
    'powered by Google Translate',
  );

  TranslateEngine(this.action, this.sendAction, this.credit);

  final String action;
  final String sendAction;
  final String credit;
}

/// Why a message couldn't be translated.
enum TranslateProblem {
  sameLanguage,
  unknownLanguage,
  unsupported,
  cancelled,
  failed,
}

class TranslateException implements Exception {
  const TranslateException(this.problem);

  final TranslateProblem problem;

  @override
  String toString() => 'TranslateException: ${problem.name}';
}

typedef TranslatedText = ({String text, String from});

abstract interface class MessageTranslator {
  /// What translates here, or null when nothing can.
  Future<TranslateEngine?> engine();

  /// The languages it knows, such as `fr` and `zh-TW`.
  Future<List<String>> languages();

  /// [text] in the language [to] (such as `en`). [from] is the language it
  /// was probably written in. Throws [TranslateException].
  Future<TranslatedText> translate(
    String text, {
    required String to,
    String? from,
  });
}

class DeviceMessageTranslator implements MessageTranslator {
  const DeviceMessageTranslator();

  static const _channel = MethodChannel('irc_client/translate');

  @override
  Future<TranslateEngine?> engine() async {
    try {
      final name = await _channel.invokeMethod<String>('engine');
      return TranslateEngine.values.where((e) => e.name == name).firstOrNull;
    } on Object {
      return null; // Windows, Linux, tests.
    }
  }

  @override
  Future<List<String>> languages() async {
    try {
      return pickLanguages(
        await _channel.invokeListMethod<String>('languages') ?? const [],
      );
    } on Object {
      return const [];
    }
  }

  @override
  Future<TranslatedText> translate(
    String text, {
    required String to,
    String? from,
  }) async {
    try {
      final r = await _channel
          .invokeMapMethod<String, String>('translate', {
            'text': text,
            'to': to,
            'from': ?from,
          })
          // The first time waits for a language download.
          .timeout(const Duration(minutes: 5));
      return (text: r!['text']!, from: r['from'] ?? '');
    } on PlatformException catch (e) {
      throw TranslateException(switch (e.code) {
        'same-language' => TranslateProblem.sameLanguage,
        'unknown-language' => TranslateProblem.unknownLanguage,
        'unsupported' => TranslateProblem.unsupported,
        'cancelled' => TranslateProblem.cancelled,
        _ => TranslateProblem.failed,
      });
    } on Object {
      throw const TranslateException(TranslateProblem.failed);
    }
  }
}

/// One entry per language from the system's list (`en`, `en-GB`, `en-US`…),
/// keeping the two that are really written differently.
List<String> pickLanguages(List<String> ids) {
  final picked = <String, String>{};
  for (final id in [...ids]..sort((a, b) => a.length - b.length)) {
    if (id == 'zh-TW' || id == 'pt-PT') {
      picked[id] = id;
    } else {
      picked.putIfAbsent(id.split('-').first, () => id);
    }
  }
  return picked.values.toList()
    ..sort((a, b) => languageName(a).compareTo(languageName(b)));
}

const _names = {
  'af': 'Afrikaans', 'be': 'Belarusian', 'bg': 'Bulgarian', //
  'bn': 'Bengali', 'ca': 'Catalan', 'cy': 'Welsh', 'eo': 'Esperanto',
  'et': 'Estonian', 'fa': 'Persian', 'ga': 'Irish', 'gl': 'Galician',
  'gu': 'Gujarati', 'hr': 'Croatian', 'ht': 'Haitian Creole',
  'is': 'Icelandic', 'ka': 'Georgian', 'kn': 'Kannada', 'lt': 'Lithuanian',
  'lv': 'Latvian', 'mk': 'Macedonian', 'mr': 'Marathi', 'ms': 'Malay',
  'mt': 'Maltese', 'sk': 'Slovak', 'sl': 'Slovenian', 'sq': 'Albanian',
  'sw': 'Swahili', 'ta': 'Tamil', 'te': 'Telugu', 'tl': 'Tagalog',
  'ur': 'Urdu',
  'ar': 'Arabic', 'cs': 'Czech', 'da': 'Danish', 'de': 'German', //
  'el': 'Greek', 'en': 'English', 'es': 'Spanish', 'fi': 'Finnish',
  'fr': 'French', 'he': 'Hebrew', 'hi': 'Hindi', 'hu': 'Hungarian',
  'id': 'Indonesian', 'it': 'Italian', 'ja': 'Japanese', 'ko': 'Korean',
  'nb': 'Norwegian', 'nl': 'Dutch', 'no': 'Norwegian', 'pl': 'Polish',
  'pt': 'Portuguese', 'pt-PT': 'Portuguese (Portugal)', 'ro': 'Romanian',
  'ru': 'Russian', 'sv': 'Swedish', 'th': 'Thai', 'tr': 'Turkish',
  'uk': 'Ukrainian', 'vi': 'Vietnamese', 'zh': 'Chinese',
  'zh-TW': 'Chinese (Traditional)',
};

/// "French" for `fr` or `fr-CA`; the code itself when unknown.
String languageName(String code) =>
    _names[code] ??
    _names[code.split(RegExp('[-_]')).first.toLowerCase()] ??
    code;

final messageTranslatorProvider = Provider<MessageTranslator>(
  (ref) => const DeviceMessageTranslator(),
);

final FutureProvider<TranslateEngine?> translateEngineProvider =
    FutureProvider<TranslateEngine?>(
      (ref) => ref.watch(messageTranslatorProvider).engine(),
    );

final FutureProvider<List<String>> translateLanguagesProvider =
    FutureProvider<List<String>>(
      (ref) => ref.watch(messageTranslatorProvider).languages(),
    );

/// Your language, that messages are translated into: the device's unless
/// Settings → Translation says another.
class MyLanguage extends Notifier<String> {
  static const _key = 'myLanguage';

  @override
  String build() =>
      ref.watch(keyValueStoreProvider).getString(_key) ??
      PlatformDispatcher.instance.locale.languageCode;

  Future<void> choose(String code) async {
    state = code;
    await ref.read(keyValueStoreProvider).setString(_key, code);
  }
}

final translateTargetProvider = NotifierProvider<MyLanguage, String>(
  MyLanguage.new,
);

sealed class LineTranslation {
  const LineTranslation();
}

class Translating extends LineTranslation {
  const Translating();
}

class Translated extends LineTranslation {
  const Translated(this.result);

  final TranslatedText result;
}

class TranslateFailed extends LineTranslation {
  const TranslateFailed(this.problem);

  final TranslateProblem problem;
}

/// The translations shown, by message. Only in memory: never saved.
class LineTranslations extends Notifier<Map<ChatLine, LineTranslation>> {
  @override
  Map<ChatLine, LineTranslation> build() => const {};

  Future<void> translate(ChatLine line) async {
    if (state[line] is Translating) return;
    _set(line, const Translating());
    LineTranslation outcome;
    try {
      outcome = Translated(
        await ref
            .read(messageTranslatorProvider)
            .translate(
              stripFormatting(line.text).trim(),
              to: ref.read(translateTargetProvider),
            ),
      );
    } on TranslateException catch (e) {
      outcome = TranslateFailed(e.problem);
    }
    // Hidden while it was working.
    if (ref.mounted && state[line] is Translating) _set(line, outcome);
  }

  void hide(ChatLine line) => state = {...state}..remove(line);

  void _set(ChatLine line, LineTranslation t) => state = {...state, line: t};
}

final lineTranslationsProvider =
    NotifierProvider<LineTranslations, Map<ChatLine, LineTranslation>>(
      LineTranslations.new,
    );

/// Whether translating is offered in [conversation]. Google's name may not
/// appear on adult content, so on Android not in adult rooms.
bool translateOffered(TranslateEngine? engine, String conversation) =>
    engine != null &&
    !(engine == TranslateEngine.google &&
        isAdultRoom(
          ChannelListEntry(name: conversation, userCount: 0, topic: ''),
        ));

/// Whether [line] is something another person wrote.
bool canTranslate(ChatLine line) =>
    line.sender != null &&
    switch (line.kind) {
      ChatLineKind.message ||
      ChatLineKind.action ||
      ChatLineKind.notice => stripFormatting(line.text).trim().isNotEmpty,
      _ => false,
    };
