# Submitting to the App Store

Everything App Store Connect asks for IRCage on iPhone and iPad, ready to
paste, and the steps to get a build there. Android (Google Play) is in
[google-play.md](google-play.md).

## Before the first submission

- [ ] `support@ircage.com` receives mail, and someone reads
      `/admin/reports` on the picture host daily: the terms promise 24 hours
      ([safety.md](features/safety.md)).
- [ ] ircage.com/privacy, /terms and /support are live (they are, from
      `website/`).
- [ ] An **Apple Distribution** certificate. Xcode makes one the first time
      you upload (Settings → Accounts → your team → Manage Certificates →
      **+** → Apple Distribution), or `flutter build ipa` makes it if Xcode
      is signed in to the team. The Developer ID certificate for the Mac
      downloads can't be used for the App Store.
- [ ] The app record in App Store Connect: **Apps → + → New App**, iOS,
      name **IRCage**, primary language English (U.S.), bundle ID
      `com.djc998.ircClient`, SKU `ircage-ios`, full access.

## Making a build and uploading it

1. Raise the build number in `pubspec.yaml` (the number after `+`); every
   upload needs a new one, even for the same version.
2. Build:

   ```sh
   flutter build ipa --release
   ```

   This archives with the team in the Xcode project (W4QQ2637KN) and
   writes `build/ios/ipa/IRCage.ipa`.
3. Upload: open `build/ios/archive/Runner.xcarchive` in Xcode (Organizer →
   **Distribute App → App Store Connect → Upload**), or drag the .ipa into
   Apple's **Transporter** app, or:

   ```sh
   xcrun altool --upload-app -t ios -f build/ios/ipa/IRCage.ipa \
     --apiKey KEY_ID --apiIssuer ISSUER_ID
   ```

   (`altool` looks for `AuthKey_KEY_ID.p8` in `~/.appstoreconnect/private_keys/`.
   It's the same API key the Mac release uses.)
4. After 5–15 minutes the build shows in **TestFlight**. Add yourself as
   an internal tester to try it before sending it for review.

## Export compliance

Each build asks about encryption. IRCage uses TLS (to IRC networks and
our server) and encrypts photos and files itself with AES-256-GCM, a
standard algorithm, so the honest answers are:

- Does your app use encryption? **Yes**
- Does it qualify for an exemption (Category 5, Part 2)? It uses standard
  encryption, not Apple's only, so choose **standard encryption
  algorithms instead of, or in addition to, using or accessing the
  encryption within Apple's operating system**.

That usually needs no documents for distribution outside France; for
France, Apple asks for a French declaration or you can leave France out.
This is a legal question, so check it if you're unsure. Some developers
of apps with standard encryption also file a yearly self-classification
report with the US Bureau of Industry and Security.

`ios/Runner/Info.plist` deliberately has **no**
`ITSAppUsesNonExemptEncryption` key, so App Store Connect asks these
questions for each build (answer as above). Setting it to `true` makes
Apple require an `ITSEncryptionExportComplianceCode`, which exists only
after Apple approves uploaded export documents; uploads without one fail
with "Invalid Export Compliance Code". Setting it to `false` would claim
the app has no non-exempt encryption, which needs legal advice first.

## App information

| Field | Value |
|---|---|
| Name (30) | IRCage |
| Subtitle (30) | IRC chat rooms, made easy |
| Category | Social Networking (secondary: Utilities) |
| Content rights | No third-party content |
| Privacy policy URL | https://ircage.com/privacy |
| Support URL | https://ircage.com/support |
| Marketing URL | https://ircage.com |
| Copyright | 2026 IRCage |
| Price | Free |

### Promotional text (170)

> Find a room, say hello. IRCage brings the classic chat rooms of IRC to
> your iPhone and iPad: no account needed, no ads, no tracking.

### Description

> IRCage is a modern app for IRC, the open chat network that has hosted
> real-time chat rooms for decades. Pick a nickname, pick a network, and
> you're in. No account needed; a free IRCage account is optional and keeps
> you in your rooms on IRCage's own network while the app is closed.
>
> FIND YOUR ROOMS
> • Discover every room on a network, sorted by size, with topics and
> categories like Tech, Gaming, Music and Social
> • Preview a room before you join, star favorites to rejoin them next time
> • Libera.Chat, OFTC, EFnet, Undernet, DALnet and Rizon are one tap away,
> or add your own server
>
> A CHAT THAT READS WELL
> • Grouped messages, replies, mentions and typing indicators
> • Classic mIRC colours and styles, always readable in light and dark mode
> • Tap links; images and videos show right in the chat when you want them
>
> PRIVATE AND SAFE
> • Send photos and files in private chats, encrypted on your device;
> links expire within hours and photos can be seen once
> • Voice and video calls, with an option to hide your IP address
> • Hide offensive words and adult rooms (both on by default), report
> messages and ignore people
>
> TRANSLATE
> • Translate messages, and write in your language and send theirs, with
> Apple's translator (iOS 18)
>
> FOR IRC REGULARS
> • Several networks at once, SASL login, server passwords
> • Works with bouncers such as soju and ZNC, with missed messages and
> older history
> • /commands, a classic mIRC theme and compact layout
>
> No ads, no analytics and no tracking. Your chats go between your device
> and the networks you connect to; with an IRCage account, our server keeps
> your messages on IRCage's network so you can catch up.

### Keywords (100)

```
irc,chat,chat rooms,mirc,libera,oftc,bouncer,soju,znc,community,group chat,messenger
```

### What's New (for later versions)

Paste the version's section from `CHANGELOG.md`, in plain words.

## App Privacy

Matches `ios/Runner/PrivacyInfo.xcprivacy` and the privacy policy.

- Do you or your third-party partners collect data from this app? **Yes**
- **Photos or Videos**: photos and files sent in private chats. Not
  linked to the user, not used for tracking. Purpose: **App
  Functionality**. (They're encrypted before upload and deleted within
  hours; we can't open them, but declaring them is the safe side.)
- **Other User Content**: reports (the reason, details and the reported
  message). Not linked, no tracking. Purpose: **App Functionality**.
- **IRCage network** (our own server, irc.ircage.com), all **linked** to
  the user, not used for tracking, purpose **App Functionality**:
  - **Contact Info → Email Address**: confirms the IRCage account.
  - **Identifiers → User ID**: the IRCage account name.
  - **Identifiers → Device ID**: the push token, for push notifications.
  - **User Content → Emails or Text Messages**: IRCage keeps messages
    (history for a year, and delivery while you're away); push
    notifications carry their text through Firebase and Apple.
  - **Always on networks** (IRCage's bouncer keeps you on DALnet,
    Libera.Chat…): their messages are kept for up to 90 days (the same
    **Emails or Text Messages** type), and, when you log in to a
    registered nickname there, its login: a certificate, or on some
    networks the password (**Other User Content**, linked, App
    Functionality).
- Nothing else: no location, usage data, diagnostics or purchases.
  Messages on networks you connect to directly (Direct) go to those
  networks, not to us.

**Other User Content** is declared linked in the manifest, because Always
on logins are (reports alone aren't). The label will read **Data Linked to
You: Contact Info, User Content, Identifiers** and **Data Not Linked to
You: User Content** (photos).

**Not ready: account deletion.** Apple requires deleting the account inside
the app (Guideline 5.1.1(v)); today it's by email only.

## Age rating

The answers given for the first build (App Store Connect's questionnaire,
November 2026):

- Parental controls: No. Age assurance: No.
- Unrestricted web access: No (links open in Safari). User-generated
  content: **Yes**. Social media: No (no feed; you see only rooms you join
  and chats you open). Under-13 social media: No. Messaging and chat:
  **Yes**. Shared location: No. Advertising: No.
- Profanity or crude humor: **Infrequent** (people swear in public rooms;
  the word filter hides most of it). Horror, alcohol/drugs: None. Dating:
  No.
- Mature or suggestive themes: **Infrequent**. Sexual content or nudity,
  graphic sexual content: None (answered with the safety settings on, as
  the form asks; adult rooms are hidden by default).
- Violence, gambling, contests, medical: None.

That calculates **9+**, which is too low for open chat with strangers, so
choose **Override to Higher Age Rating → 18+**. The terms (in the app and
at ircage.com/terms) and the privacy policy say you must be 18 or older,
and Apple requires the rating to match a minimum age in the terms. Google
Play's target audience is 18+ too.

## Notes for the reviewer

Paste into **App Review Information → Notes**. Fill in a demo
IRCage account (create one for reviewers): Apple asks for one when an app
has accounts, even optional ones.

> IRCage is a client for IRC, an open chat protocol. Most networks are
> independent; we also run one, irc.ircage.com, with an optional free
> account. No sign-in is needed for the rest. Demo IRCage account: [name
> and password].
>
> To try it:
> 1. Agree to the terms, tap Add a network, tap Add beside Libera.Chat,
>    choose a nickname (any, such as "reviewer42") and Only while the app
>    is open.
> 2. Open Discover to browse rooms, or join #libera to chat.
> 3. Long-press someone's message for Report message. Profiles have Ignore
>    and Report. Settings → Safety has the word filter and adult-room
>    filter (both on by default).
>
> Photos, files and voice/video calls are in private (one-to-one) chats
> and need a second person; they go through our server
> (share.ircage.com), encrypted.
>
> Reports go to support@ircage.com's review queue and are handled within
> 24 hours; the reporter stops seeing the sender right away.

Contact: your name, phone and support@ircage.com.

## Screenshots

`store/ios/screenshots/` has the sizes App Store Connect asks for:

- iPhone 6.9" (1320 × 2868): `iphone-*.png`, from the iPhone 17 Pro Max
  simulator
- iPad 13" (2064 × 2752): `ipad-*.png`, from the iPad Pro 13-inch simulator

They're taken against `tool/demo_ircd.py`, a pretend network with made-up
rooms and people, so no real person's messages appear. To take new ones:
run it, add your own network `127.0.0.1`, port 6667, TLS off, name
`Demo`, then:

```sh
xcrun simctl io booted screenshot store/ios/screenshots/iphone-1-discover.png
```

## After approval

- Choose manual or automatic release; the first one is usually manual.
- Add an App Store badge to `website/index.html` next to the downloads.
- Tick the iOS item in `docs/roadmap.md`.
