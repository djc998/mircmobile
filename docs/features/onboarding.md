# Welcome (onboarding)

Available on iOS, Android and macOS (shared Flutter code). Phase 4 of the
[IRCage UI redesign](../design/ui-redesign.md).

## What the user sees

On first launch only ([networks.md](networks.md) has the rest):

- **Welcome to IRCage** with the app's mark and the line "Chat rooms, the
  way they used to be. Only better."
- The **IRCage** card: create a free account or sign in.
- **Add a network**: opens the list of about 80 networks, where **Add** asks
  for a nickname and Always on or Direct, and **Add by server address** for
  any other server or bouncer ([custom-networks.md](custom-networks.md)).
- **Appearance** and **Settings** at top right.

There are no advanced options: your nickname is asked for when you add a
network (and kept in **Settings → You**, with username and real name), a
network's account login is in its Add sheet and Edit form, and everything
else is in Settings.

After that, launches skip the welcome: they reconnect every network that
was open, with its favorite rooms ([multi-network.md](multi-network.md)),
and go straight to the app. Your networks are in the **You** tab. The
welcome comes back when nothing is set up any more.

After connecting with no rooms to join, Rooms home says **Find your first
room** with a **Discover rooms** button.

## Accessibility

- Section titles are headings; each Add button is read as "Add EFnet".
- The list of networks is built all at once, so screen readers reach every
  network without scrolling first.

## Code

- `lib/features/connection/presentation/welcome_screen.dart`:
  `WelcomeScreen` (route `/`), `_Hero`, `_IrcageCard`;
  `NetworkHub.continueLast` reconnects.
- `lib/features/chat/presentation/chat_shell.dart`: the "Find your first
  room" empty state in `RoomsHome`.

## Tests

- `test/features/discovery/discover_test.dart`: "welcome: IRCage, Add
  a network, Settings" and "step 3: Rooms home sends you to
  Discover".
- `test/features/chat_flow_test.dart`: connecting, rooms to join, account
  login (in the Add sheet), rejoin favorites (Settings → You).
