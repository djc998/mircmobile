# Translate

iPhone and iPad (iOS 18), Mac (macOS 15) and Android. Not on Windows, Linux
and older systems, which have nothing to translate with: nothing is offered
there.

## Reading

Long-press (or right-click) someone's message and choose **Translate**
(**Translate with Google** on Android). The translation, in your language,
shows under it with **Hide translation**. It isn't sent or saved. **Settings
→ Translation → My language** changes the language (your device's at first).

## Writing

**+ → Translate what I send** picks a language for that chat, remembered on
the device. Then:

1. Type in your language and press Send: the translation shows above the
   field. Nothing has been sent.
2. Press Send again, or **Send in French**. Or **Send as typed**, or
   **Cancel**; editing the message drops the translation.

Nicknames come back as they were ("Alex" to "alex"); links, rooms and names
the translation lost are listed. Commands, links alone, emoji and anything
to a service (NickServ, BouncerServ…) are never translated, and a
translation can't turn into a command. Your message shows **You wrote: …**
under it until the app closes. **Change** picks another language or **As I
type it**.

## Who translates

| | iPhone, iPad, Mac | Android |
|---|---|---|
| Translator | Apple's Translation framework | Google ML Kit |
| Languages | 24 listed | 59 |
| Text sent to a server to translate | Not by us; Apple's documentation couldn't be read to confirm | No (Google's terms) |
| Usage data | Apple's policy | Sent to Google, after agreeing |
| First use | Apple asks before a download | Our dialog asks once; about 45 MB a language, about a minute |
| App size | Barely changes | 18 MB more |

Apple's is used on iPhone because ML Kit's plugin for it needs Google's
frameworks repackaged by someone else. ML Kit's start-up provider is removed
from the manifest: it starts at the first translation, after the dialog.

**Google's rules:** the button wording and "powered by Google Translate" are
there, and the disclaimer (dialog, Settings, support page). Its badge (`assets/google_translate/`, Google's
files unaltered: color on light, white on dark) is beside each translation:
under a message, in the preview before sending and under what you sent.
Its rules also keep its
name off adult and hateful content. It was hidden in rooms with an adult name
at first and is offered everywhere now (the owner's decision).

**Adult and offensive words:** neither translator skips them. Checked with
seven French and English messages, six with sexual words or swearing: Apple (Mac) and
Google (Android emulator) translated every one. With **Hide offensive words** on,
translations under a message are masked like messages are ("s***"); that list
is English slurs and swearing, not sexual words, and what you send is shown
as it will be sent.

## Measured (Nov 30, 2026)

Apple on a Mac: 1 to 1.7 s a message, 2 to 3.5 s for the first; 44 of 44
tries did what they should, after one unexplained first run where all 4
failed (the app now tries twice, and gives up after 15 s without a
translator). Reading worked on a real iPhone in a French room. Android
emulator: 17 to 40 s a language download, then 0.1 to 1.8 s.

**Not tried:** writing on a real iPhone; a real Android phone; downloads on
mobile data.

Quality: good on everyday chat ("dsl j'étais afk" → "Sorry I was afk"; "brb"
→ "Je reviens bientôt" with Apple, left as "brb" by Google). Misses: "that's
sick" → "C'est malade". Short lines read from others are often given the
wrong language.

## Code

`lib/features/translate/`: `message_translator.dart`, `outgoing.dart`
(chat languages, drafts, names), `outgoing_panel.dart`,
`translation_block.dart`; hooks in `Composer` (`beforeSend`, `clearCount`,
`extraActions`) and `chat_screen.dart`. Channel `irc_client/translate`:
`AppDelegate.swift`, `MainFlutterWindow.swift`, `MainActivity.kt`. Tests:
`test/features/translate/translate_test.dart`.

## Later

Translate a whole chat as it arrives; Windows and Linux; deleting downloaded
languages; which parts are Plus.
