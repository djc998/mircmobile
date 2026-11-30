/// Translating one message on the device (trial; docs/features/translate.md):
/// Apple's translator on iPhone, iPad and Mac, Google's ML Kit on Android.
/// The text isn't sent to a server. No translator on Windows and Linux.
library;

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';

enum TranslateEngine {
  apple('Translate', 'Apple'),

  /// Google asks for this wording on the button and beside the result.
  google('Translate with Google', 'Google Translate');

  TranslateEngine(this.action, this.credit);

  final String action;
  final String credit;
}

/// Why a message couldn't be translated.
enum TranslateProblem { sameLanguage, unknownLanguage, unsupported, failed }

class TranslateException implements Exception {
  const TranslateException(this.problem);

  final TranslateProblem problem;
}

typedef TranslatedText = ({String text, String from});

abstract interface class MessageTranslator {
  /// What translates here, or null when nothing can.
  Future<TranslateEngine?> engine();

  /// [text] in the language [to] (such as `en`). Throws
  /// [TranslateException].
  Future<TranslatedText> translate(String text, {required String to});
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
  Future<TranslatedText> translate(String text, {required String to}) async {
    try {
      final r = await _channel.invokeMapMethod<String, String>('translate', {
        'text': text,
        'to': to,
      });
      return (text: r!['text']!, from: r['from'] ?? '');
    } on PlatformException catch (e) {
      throw TranslateException(switch (e.code) {
        'same-language' => TranslateProblem.sameLanguage,
        'unknown-language' => TranslateProblem.unknownLanguage,
        'unsupported' => TranslateProblem.unsupported,
        _ => TranslateProblem.failed,
      });
    } on Object {
      throw const TranslateException(TranslateProblem.failed);
    }
  }
}

final messageTranslatorProvider = Provider<MessageTranslator>(
  (ref) => const DeviceMessageTranslator(),
);

final FutureProvider<TranslateEngine?> translateEngineProvider =
    FutureProvider<TranslateEngine?>(
      (ref) => ref.watch(messageTranslatorProvider).engine(),
    );

/// The language to translate into: the device's.
final translateTargetProvider = Provider<String>(
  (ref) => PlatformDispatcher.instance.locale.languageCode,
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

/// Whether [line] is something another person wrote.
bool canTranslate(ChatLine line) =>
    line.sender != null &&
    switch (line.kind) {
      ChatLineKind.message ||
      ChatLineKind.action ||
      ChatLineKind.notice => stripFormatting(line.text).trim().isNotEmpty,
      _ => false,
    };
