# Roadmap

Updated Dec 1, 2026. `[x]` done, `[~]` partly done, `[ ]` to do. Released:
1.0.0 to 1.0.2 and 1.1.0 (Nov 28). 1.2.0 isn't released; what's merged
since is in the [CHANGELOG](../CHANGELOG.md).

## Done

- **Chat:** IRC core, several networks, Discover, favorites, history on the
  device, private rooms, mIRC colours, themes, accessibility, typing and
  read markers, chathistory.
- **Sharing and calls:** encrypted photos and files, DCC, voice and video
  calls.
- **Safety:** terms, word filter, adult rooms hidden (now inside
  run-together names too), reports, ignore.
- **Platforms:** iOS, Android, macOS, Windows and Linux builds; Mac signed
  and notarized.
- **IRCage network:** server live, sign-up, sign-in, password reset,
  sign-out, push on iPhone, mute and quiet hours (M1 to M3).
- **The bouncer (M6 trial):** soju on the VM with IRCage logins and an IPv6
  address per user; DALnet, EFnet and Undernet proven; one-tap Always on
  in the app; 77 checked networks with people counts; certificate,
  password and NickServ logins (not yet tried on a live network).
- **App settings:** Settings → You, logins per network, no Advanced
  options.

## Now

- [~] One home for your networks: the You tab, Add a network as a page, a
      welcome on first launch only
- [ ] **Delete my account in the app.** Accounts are created in the app, so
      the App Store and Google Play require it. Do it before the next
      store release.
- [ ] Try Always on logins on Libera.Chat and DALnet from a new build
- [ ] **Correct the texts that are already wrong:** `website/privacy.html`
      ("In short"), `website/index.html`, and the store texts in
      [app-store.md](app-store.md) and [google-play.md](google-play.md)
      say "no account(s)" and that chats go only between the device and the
      networks. IRCage has accounts, and its network and Always on keep
      messages on our server. ("No ads, no tracking" stays true until the
      ads ship, then changes with them.)
- [ ] Update the App Store and Play privacy answers; upload `website/`
- [ ] Register #ircage and #help; deploy picture-host
- [ ] Push checked on a real Android phone
- [ ] Measure memory per Always on network, and drops, for a week
- [ ] Ask DALnet, Libera.Chat and OFTC staff about the bouncer
- [ ] Release 1.2.0 (when you say)

## Next: Plus, the bouncer as a subscription ([plans.md](plans.md))

- [x] Limits decided: Free 2 networks for 2 hours (always for the first 7
      days), Plus unlimited with fair use (10, 25 on request)
- [ ] **New bouncer server** (high priority): Oracle free, patched soju,
      PostgreSQL, a verified ID per user, limits per network, load test,
      then moving Always on
      ([spec](features/ircage_dual_stack_bouncer_specification.md#roadmap))
- [ ] Networks and abuse page, then exemption emails, before subscriptions
- [ ] Tier service: plans, `/v1/me`, bouncer login by plan, limits, offline
      after the window, warning push
- [ ] Push notifications for Always on networks (soju Web Push)
- [ ] RevenueCat: products, paywall, restore, webhooks (M5)
- [ ] Ads for free users, all removed by Plus, not AdMob: a provider's
      written permission first, then consent, ATT and the store and privacy
      texts in the same release
- [ ] Open the free tier a few accounts at a time
- [ ] Operator tools and a report inbox for the IRCage network (M4)

## Next: IRCv3 ([ircv3.md](ircv3.md))

- [ ] Order 1: account-notify and account-tag, invite-notify, chghost,
      setname, standard replies, labeled-response, no-implicit-names, WHOX,
      UTF8ONLY, STS
- [ ] Pull request to the IRCv3 client table (IRCage under Mobile)
- [ ] Order 2: SASL EXTERNAL and SCRAM-SHA-256, monitor, +reply, bot-mode

## Later

- [ ] IRCv3 drafts: redaction, reactions, multiline, metadata
- [ ] History limits for free users, web checkout
      ([spec](features/IRCage%20Always-On%20Service%20Spec.md), M5)
- [ ] Other IRC apps through IRCage's bouncer; log export
- [ ] Calls: ring when the app is closed, group calls, screen sharing
- [ ] Windows installer and code signing, Linux packages, notifications on
      those desktops
- [ ] A bigger server, or a second one, once the numbers say so
