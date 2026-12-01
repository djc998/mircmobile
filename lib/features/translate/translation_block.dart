/// The translation under a message.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:irc_client/core/safety/content_filter.dart';
import 'package:irc_client/core/theme/tokens.dart';
import 'package:irc_client/features/chat/application/chat_controller.dart';
import 'package:irc_client/features/translate/google_badge.dart';
import 'package:irc_client/features/translate/message_translator.dart';
import 'package:irc_client/features/translate/outgoing.dart';
import 'package:material_ui/material_ui.dart';

class TranslationBlock extends ConsumerWidget {
  const TranslationBlock({required this.line, super.key});

  final ChatLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(lineTranslationsProvider.select((m) => m[line]));
    final written = ref.watch(
      sentOriginalsProvider.select((m) => SentOriginals.of(m, line)),
    );
    final tokens = AppTokens.of(context);
    final engine = ref.watch(translateEngineProvider).value;
    final google = engine == TranslateEngine.google;
    if (written != null) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(start: 12, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'You wrote: $written',
              style: TypeScale.meta.copyWith(color: tokens.textMuted),
            ),
            if (google) const GoogleTranslateBadge(),
          ],
        ),
      );
    }
    if (t == null) return const SizedBox.shrink();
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
              // The original's words may be ones the filter doesn't know;
              // the translation's may not.
              ContentFilter.clean(context, result.text),
              style: TypeScale.body.copyWith(color: tokens.textPrimary),
            ),
            TranslateFailed(:final problem) => Text(switch (problem) {
              TranslateProblem.sameLanguage => 'This is already in $target.',
              TranslateProblem.unknownLanguage =>
                "Couldn't tell which language this is.",
              TranslateProblem.unsupported =>
                "This language can't be translated here.",
              TranslateProblem.cancelled => 'Translation cancelled.',
              TranslateProblem.failed => "Couldn't translate this. Try again.",
            }, style: meta),
          },
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (t case Translated(:final result)) ...[
                Text(
                  google
                      ? 'From ${languageName(result.from)}'
                      : 'From ${languageName(result.from)}, '
                            '${engine?.credit ?? ''}',
                  style: meta,
                ),
                if (google) const GoogleTranslateBadge(),
              ],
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
