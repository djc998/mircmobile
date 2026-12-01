/// Above the message field: the language this chat is written in, and the
/// translation to check before it's sent.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/storage/app_storage.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/translate/google_badge.dart';
import 'package:irc_client/features/translate/message_translator.dart';
import 'package:irc_client/features/translate/outgoing.dart';
import 'package:material_ui/material_ui.dart';

class OutgoingPanel extends ConsumerWidget {
  const OutgoingPanel({
    required this.buffer,
    required this.onSend,
    required this.onSendAsTyped,
    super.key,
  });

  /// The chat's buffer key.
  final String buffer;

  /// Sends the translation.
  final void Function(OutgoingDraft draft) onSend;

  /// Sends what was typed instead.
  final void Function(OutgoingDraft draft) onSendAsTyped;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(translateEngineProvider).value == null) {
      return const SizedBox.shrink();
    }
    final language = ref.watch(chatLanguagesProvider.select((m) => m[buffer]));
    if (language == null) return const SizedBox.shrink();
    final tokens = AppTokens.of(context);
    final draft = ref.watch(outgoingDraftsProvider.select((m) => m[buffer]));
    final name = languageName(language);
    final meta = TypeScale.meta.copyWith(color: tokens.textMuted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.translate, size: 16, color: tokens.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Sending in $name, '
                  '${ref.watch(translateEngineProvider).value!.credit}',
                  style: meta,
                ),
              ),
              TextButton(
                onPressed: () =>
                    unawaited(showChatLanguagePicker(context, ref, buffer)),
                child: const Text('Change'),
              ),
            ],
          ),
          if (draft != null)
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                decoration: BoxDecoration(
                  color: tokens.surfaceOverlay,
                  borderRadius: BorderRadius.circular(
                    tokens.radius(Radii.card),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      draft.text ??
                          switch (draft.problem) {
                            null =>
                              'Translating… The first time, the language is '
                                  'downloaded.',
                            TranslateProblem.sameLanguage =>
                              'This is already in $name.',
                            TranslateProblem.unsupported =>
                              "This can't be translated into $name here.",
                            TranslateProblem.unknownLanguage =>
                              "Couldn't tell which language this is.",
                            TranslateProblem.cancelled =>
                              'Translation cancelled.',
                            TranslateProblem.failed =>
                              "Couldn't translate this.",
                          },
                      style: draft.text == null
                          ? meta
                          : TypeScale.body.copyWith(color: tokens.textPrimary),
                    ),
                    if (draft.text != null &&
                        ref.watch(translateEngineProvider).value ==
                            TranslateEngine.google)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: GoogleTranslateBadge(
                          background: tokens.surfaceOverlay,
                        ),
                      ),
                    if (draft.missing.isNotEmpty)
                      Text(
                        'Not in the translation: ${draft.missing.join(', ')}',
                        style: meta.copyWith(
                          color: tokens.readable(
                            tokens.mention,
                            tokens.surfaceOverlay,
                          ),
                        ),
                      ),
                    Wrap(
                      spacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (draft.text != null)
                          FilledButton(
                            onPressed: () => onSend(draft),
                            child: Text('Send in $name'),
                          ),
                        if (!draft.working)
                          TextButton(
                            onPressed: () => onSendAsTyped(draft),
                            child: const Text('Send as typed'),
                          ),
                        TextButton(
                          onPressed: () => ref
                              .read(outgoingDraftsProvider.notifier)
                              .drop(buffer),
                          child: const Text('Cancel'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// On Android, asks once before Google's translator is used: it downloads
/// each language and sends Google usage data. Apple's asks by itself.
Future<bool> agreeToTranslate(BuildContext context, WidgetRef ref) async {
  const key = 'googleTranslateAgreed';
  final store = ref.read(keyValueStoreProvider);
  if (ref.read(translateEngineProvider).value != TranslateEngine.google ||
      store.getString(key) == '1') {
    return true;
  }
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Translate with Google?'),
      scrollable: true,
      content: const Text(
        'Messages are translated on this device; their text is not sent to '
        'Google or to IRCage. Each language is a download of about 45 MB. '
        "Google's translator sends Google information about your device, "
        "the app, how it performs and the languages used (Google's privacy "
        'policy applies).\n\n$googleTranslateDisclaimer',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Not now'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Use it'),
        ),
      ],
    ),
  );
  if (agreed != true) return false;
  await store.setString(key, '1');
  return true;
}

/// Picks the language [buffer] is written in, or turns translating off.
Future<void> showChatLanguagePicker(
  BuildContext context,
  WidgetRef ref,
  String buffer,
) async {
  if (!await agreeToTranslate(context, ref) || !context.mounted) return;
  final languages = await ref.read(translateLanguagesProvider.future);
  if (!context.mounted) return;
  final mine = ref.read(translateTargetProvider).split('-').first;
  final now = ref.read(chatLanguagesProvider)[buffer];
  final picked = await showLanguageSheet(
    context,
    title: 'Send in',
    languages: [
      for (final l in languages)
        if (l.split('-').first != mine) l,
    ],
    selected: now,
    none: 'As I type it',
  );
  if (picked == null) return;
  ref.read(outgoingDraftsProvider.notifier).drop(buffer);
  await ref
      .read(chatLanguagesProvider.notifier)
      .choose(buffer, picked.isEmpty ? null : picked);
}

/// A list of [languages]; returns the one tapped, `''` for [none], or null
/// when closed.
Future<String?> showLanguageSheet(
  BuildContext context, {
  required String title,
  required List<String> languages,
  String? selected,
  String? none,
}) => showModalBottomSheet<String>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.7,
    ),
    child: ListView(
      shrinkWrap: true,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: TypeScale.heading.copyWith(
                color: AppTokens.of(context).textPrimary,
              ),
            ),
          ),
        ),
        for (final (code, label) in [
          if (none != null) ('', none),
          for (final l in languages) (l, languageName(l)),
        ])
          ListTile(
            title: Text(label),
            trailing: code == (selected ?? '') ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(context, code),
          ),
      ],
    ),
  ),
);
