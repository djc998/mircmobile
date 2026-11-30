# Translate (trial)

**A trial, Nov 30, 2026; not ready to ship.** Long-press (or right-click)
someone's message and choose **Translate**: the translation, in your
device's language, shows under it with **Hide translation**. It's never sent
or saved.

## What translates

| | iPhone, iPad, Mac | Android | Windows, Linux |
|---|---|---|---|
| Translator | Apple's Translation framework | Google ML Kit | None: no button |
| Needs | iOS 18, macOS 15 (older: no button) | Any Android the app runs on | |
| Languages | 21 languages on the Mac tested (38 with regional variants) | 59 | |
| Text leaves the device | No (per Apple; not stated on the pages we could read) | No, but ML Kit sends Google usage data | |
| Third-party code | None | Google's own libraries | |

ML Kit isn't used on iPhone: its Flutter plugin uses Google's frameworks
repackaged by someone else, and needs `-all_load`, a hand-added bundle and
Google's attribution rules there too.

## What we measured

- **Mac:** about 1 s a message (2 to 4 s for the first). 28 of 28 worked
  through the app after an unexplained first run where all 4 failed.
- **Android emulator:** 45 MB a language, about a minute the first time
  (more than 90 s for the first language), then 0.8 s. The release APK
  (arm64) grows from 37.0 to 54.9 MB.
- **iPhone:** builds; the framework is weakly linked, so iOS 15 to 17 can
  launch. Simulators can't translate. **Not tried on a real iPhone.**

Quality on chat lines (Apple): "dsl j'étais afk" → "Sorry I was afk", "hab
kein bock mehr" → "Don't feel like it anymore", links and #rooms kept.
Misses: "no manches güey" → "Don't get dirty dude", "that's sick" → "C'est
malade". Short lines ("nan", "lg") are often given the wrong language.

## Before it could ship

1. Try it on a real iPhone and Android phone, including a first download.
2. Find why the first Mac run failed; give up and say so after a while.
3. **Google's rules on Android:** the "powered by Google Translate" badge
   beside each translation (only text now), their disclaimer, and Google
   Translate named in the store description and help. Their marks may not
   appear on adult or hateful content, which we can't rule out in rooms:
   read the terms closely first.
4. **Privacy:** ML Kit sends Google device and app information, an
   installation identifier, performance and the languages used. "No
   analytics" would stop being true on Android: policy, Data safety, store
   text.
5. Ask before a download on mobile data; a place to delete languages.

## Later

Translate a whole chat as it arrives; write in your language and send
theirs; Windows and Linux; which parts are Plus.

## Code

`lib/features/translate/` (`message_translator.dart`,
`translation_block.dart`), `_LineActions` in `chat_screen.dart`; channel
`irc_client/translate` in `ios/Runner/AppDelegate.swift`,
`macos/Runner/MainFlutterWindow.swift` and `MainActivity.kt`. Tests:
`test/features/translate/translate_test.dart`.
