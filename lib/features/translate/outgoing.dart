/// Writing in your language and sending theirs: a language per chat; what
/// you write is translated and shown first, and only sent when you press
/// Send again (docs/features/translate.md).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/irc/formatting.dart';
import 'package:irc_client/core/irc/hide_secrets.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/core/ui/composer.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/translate/message_translator.dart';

/// The language each chat is written in (buffer key to language); none
/// means as typed. Remembered on the device.
class ChatLanguages extends Notifier<Map<String, String>> {
  static const _key = 'chatLanguages';

  @override
  Map<String, String> build() {
    final raw = ref.watch(keyValueStoreProvider).getString(_key);
    if (raw == null) return const {};
    try {
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(raw) as Map<String, Object?>).entries)
          if (value is String) key: value,
      };
    } on Object {
      return const {};
    }
  }

  /// Sets [buffer]'s language, or with null turns translating off.
  Future<void> choose(String buffer, String? language) async {
    state = {...state}..remove(buffer);
    if (language != null) state = {...state, buffer: language};
    await ref.read(keyValueStoreProvider).setString(_key, jsonEncode(state));
  }
}

final chatLanguagesProvider =
    NotifierProvider<ChatLanguages, Map<String, String>>(ChatLanguages.new);

final _link = RegExp(r'(?:https?|ircs?)://\S+', caseSensitive: false);
final _room = RegExp(r'(?<!\S)[#&][^\s,]+');
final _letter = RegExp(r'\p{L}', unicode: true);

/// Whether [text], typed in [conversation], is words to translate: not a
/// command, not only links, rooms or emoji, and never anything to a service
/// such as NickServ.
bool isTranslatable(String text, {required String conversation}) {
  final t = text.trim();
  if (isService(conversation)) return false;
  if (t.startsWith('/') && !t.startsWith('//')) return false;
  return _letter.hasMatch(
    stripFormatting(t).replaceAll(_link, '').replaceAll(_room, ''),
  );
}

/// Puts back names the translator changed ("alex" to "Alex"), and lists
/// links, rooms and names that are missing from it.
({String text, List<String> missing}) keepNames(
  String original,
  String translated,
  List<String> nicks,
) {
  final names = <String>{
    for (final m in _link.allMatches(original)) m[0]!,
    for (final m in _room.allMatches(original)) m[0]!,
    for (final n in nicks)
      if (_word(n).hasMatch(original)) n,
  };
  var text = translated;
  final missing = <String>[];
  for (final name in names) {
    if (text.contains(name)) continue;
    final changed = RegExp(RegExp.escape(name), caseSensitive: false);
    if (changed.hasMatch(text)) {
      text = text.replaceAll(changed, name);
    } else {
      missing.add(name);
    }
  }
  return (text: text, missing: missing);
}

RegExp _word(String nick) =>
    RegExp('(?<![\\w\\[\\]{}|^-])${RegExp.escape(nick)}(?![\\w\\[\\]{}|^-])');

/// A message being translated before it's sent.
class OutgoingDraft {
  const OutgoingDraft({
    required this.original,
    required this.language,
    this.text,
    this.missing = const [],
    this.problem,
  });

  final String original;
  final String language;

  /// The translation, once there is one.
  final String? text;

  /// Links, rooms and names the translation lost.
  final List<String> missing;
  final TranslateProblem? problem;

  bool get working => text == null && problem == null;
}

/// The message being translated in each chat (buffer key).
class OutgoingDrafts extends Notifier<Map<String, OutgoingDraft>> {
  @override
  Map<String, OutgoingDraft> build() => const {};

  Future<void> translate(
    String buffer,
    String original, {
    required String language,
    List<String> nicks = const [],
  }) async {
    final draft = OutgoingDraft(original: original, language: language);
    state = {...state, buffer: draft};
    OutgoingDraft done;
    try {
      final r = await ref
          .read(messageTranslatorProvider)
          .translate(
            stripFormatting(original).trim().replaceFirst(RegExp('^//'), '/'),
            to: language,
            from: ref.read(translateTargetProvider),
          );
      final kept = keepNames(original, r.text.trim(), nicks);
      done = kept.text.isEmpty
          ? OutgoingDraft(
              original: original,
              language: language,
              problem: TranslateProblem.failed,
            )
          : OutgoingDraft(
              original: original,
              language: language,
              text: kept.text,
              missing: kept.missing,
            );
    } on TranslateException catch (e) {
      done = OutgoingDraft(
        original: original,
        language: language,
        problem: e.problem,
      );
    }
    // Changed, cancelled or asked again while it was working.
    if (ref.mounted && identical(state[buffer], draft)) {
      state = {...state, buffer: done};
    }
  }

  void drop(String buffer) {
    if (state.containsKey(buffer)) state = {...state}..remove(buffer);
  }
}

final outgoingDraftsProvider =
    NotifierProvider<OutgoingDrafts, Map<String, OutgoingDraft>>(
      OutgoingDrafts.new,
    );

/// What you wrote, by what was sent, to show under your own message. Only
/// in memory.
class SentOriginals extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void add(String sent, String original) => state = {...state, sent: original};

  /// What was written for [line], when it was sent translated.
  static String? of(Map<String, String> sent, ChatLine line) {
    if (line.kind != ChatLineKind.own || sent.isEmpty) return null;
    final text = stripFormatting(line.text);
    return sent[text] ??
        // A reply is sent as "nick: text".
        sent[text.replaceFirst(RegExp(r'^\S+: '), '')];
  }
}

final sentOriginalsProvider =
    NotifierProvider<SentOriginals, Map<String, String>>(SentOriginals.new);

/// How [text] is submitted as a plain message: a leading `/` is doubled so
/// a translation can't turn into a command, and it stays one line.
String asPlainMessage(String text) {
  final line = text.replaceAll(RegExp(r'\s*[\r\n]+\s*'), ' ');
  return line.startsWith('/') ? '/$line' : line;
}

/// Counts what each chat sent from the panel, so its field empties.
class SentCount extends Notifier<Map<String, int>> {
  @override
  Map<String, int> build() => const {};

  void bump(String buffer) =>
      state = {...state, buffer: (state[buffer] ?? 0) + 1};
}

final sentCountProvider = NotifierProvider<SentCount, Map<String, int>>(
  SentCount.new,
);

/// Pressing Send: in a chat with a language, the first press translates and
/// the second, with the translation showing, sends it.
BeforeSend translateBeforeSend(
  WidgetRef ref, {
  required String buffer,
  required String conversation,
  required String text,
  required List<String> nicks,
}) {
  final language = ref.read(chatLanguagesProvider)[buffer];
  if (language == null ||
      !translateOffered(
        ref.read(translateEngineProvider).value,
        conversation,
      ) ||
      !isTranslatable(text, conversation: conversation)) {
    return BeforeSend.send;
  }
  final draft = ref.read(outgoingDraftsProvider)[buffer];
  if (draft != null && draft.original == text) {
    if (draft.working) return BeforeSend.keep;
    if (draft.text != null) {
      _submitTranslated(ref, buffer, draft);
      return BeforeSend.clear;
    }
  }
  unawaited(
    ref
        .read(outgoingDraftsProvider.notifier)
        .translate(buffer, text, language: language, nicks: nicks),
  );
  return BeforeSend.keep;
}

void _submitTranslated(WidgetRef ref, String buffer, OutgoingDraft draft) {
  final text = asPlainMessage(draft.text!);
  ref.read(outgoingDraftsProvider.notifier).drop(buffer);
  ref
      .read(sentOriginalsProvider.notifier)
      .add(
        text.startsWith('//') ? text.substring(1) : text,
        stripFormatting(draft.original).trim(),
      );
  ref.read(chatControllerProvider.notifier).submit(text);
}

/// The panel's Send button.
void sendTranslated(WidgetRef ref, String buffer, OutgoingDraft draft) {
  if (draft.text == null) return;
  _submitTranslated(ref, buffer, draft);
  ref.read(sentCountProvider.notifier).bump(buffer);
}

/// The panel's Send as typed button.
void sendAsTyped(WidgetRef ref, String buffer, OutgoingDraft draft) {
  ref.read(outgoingDraftsProvider.notifier).drop(buffer);
  ref.read(chatControllerProvider.notifier).submit(draft.original);
  ref.read(sentCountProvider.notifier).bump(buffer);
}
