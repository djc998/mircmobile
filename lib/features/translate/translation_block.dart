/// The translation under a message.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/translate/message_translator.dart';
import 'package:material_ui/material_ui.dart';

const _names = {
  'ar': 'Arabic', 'cs': 'Czech', 'da': 'Danish', 'de': 'German', //
  'el': 'Greek', 'en': 'English', 'es': 'Spanish', 'fi': 'Finnish',
  'fr': 'French', 'he': 'Hebrew', 'hi': 'Hindi', 'hu': 'Hungarian',
  'id': 'Indonesian', 'it': 'Italian', 'ja': 'Japanese', 'ko': 'Korean',
  'nb': 'Norwegian', 'nl': 'Dutch', 'no': 'Norwegian', 'pl': 'Polish',
  'pt': 'Portuguese', 'ro': 'Romanian', 'ru': 'Russian', 'sv': 'Swedish',
  'th': 'Thai', 'tr': 'Turkish', 'uk': 'Ukrainian', 'vi': 'Vietnamese',
  'zh': 'Chinese',
};

/// "French" for `fr` or `fr-CA`; the code itself when unknown.
String languageName(String code) =>
    _names[code.split(RegExp('[-_]')).first.toLowerCase()] ?? code;

class TranslationBlock extends ConsumerWidget {
  const TranslationBlock({required this.line, super.key});

  final ChatLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(lineTranslationsProvider.select((m) => m[line]));
    if (t == null) return const SizedBox.shrink();
    final tokens = AppTokens.of(context);
    final credit = ref.watch(translateEngineProvider).value?.credit ?? '';
    final meta = TypeScale.meta.copyWith(color: tokens.textMuted);
    final target = languageName(ref.watch(translateTargetProvider));
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 12, top: 2, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          switch (t) {
            Translating() => Text(
              'Translating… The first time, the language is downloaded.',
              style: meta,
            ),
            Translated(:final result) => Text(
              result.text,
              style: TypeScale.body.copyWith(color: tokens.textPrimary),
            ),
            TranslateFailed(:final problem) => Text(switch (problem) {
              TranslateProblem.sameLanguage => 'This is already in $target.',
              TranslateProblem.unknownLanguage =>
                "Couldn't tell which language this is.",
              TranslateProblem.unsupported =>
                "This language can't be translated here.",
              TranslateProblem.failed => "Couldn't translate this. Try again.",
            }, style: meta),
          },
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (t case Translated(:final result))
                Text(
                  'From ${languageName(result.from)}, by $credit',
                  style: meta,
                ),
              TextButton(
                onPressed: () =>
                    ref.read(lineTranslationsProvider.notifier).hide(line),
                child: const Text('Hide translation'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
