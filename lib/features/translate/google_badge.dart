/// Google's own "powered by Google Translate" graphic, which its rules ask
/// to be beside each of its translations, unaltered
/// (docs/features/translate.md).
library;

import 'package:irc_client/core/theme/tokens.dart';
import 'package:material_ui/material_ui.dart';

class GoogleTranslateBadge extends StatelessWidget {
  const GoogleTranslateBadge({this.background, super.key});

  /// What it's drawn on: Google's white one on dark, the color one (which it
  /// prefers) on light.
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final on = background ?? AppTokens.of(context).surface;
    final dark = ThemeData.estimateBrightnessForColor(on) == Brightness.dark;
    // Grows with the text; shrinks whole when there's less room.
    final height = MediaQuery.textScalerOf(context).scale(16);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Image.asset(
        'assets/google_translate/${dark ? 'white' : 'color'}.png',
        height: height,
        width: height * 11,
        fit: BoxFit.contain,
        semanticLabel: 'powered by Google Translate',
      ),
    );
  }
}
