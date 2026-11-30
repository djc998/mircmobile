# Welcome (onboarding)

Available on iOS, Android and macOS (shared Flutter code). Phase 4 of the
[IRCage UI redesign](../design/ui-redesign.md).

## What the user sees

The first screen is the Networks screen ([networks.md](networks.md)) with a
welcome on top:

- **Welcome to IRCage** with the app's mark and the line "Chat rooms, the
  way they used to be. Only better."
- The **IRCage** card: create a free account or sign in.
- **Add a network**: a searchable list of about 80 networks, largest
  first; **Add** asks for a nickname and Always on or Direct.
- **Add by server address** for any other server or bouncer
  ([custom-networks.md](custom-networks.md)).

Everything else is behind **Advanced options**: nickname, rooms to join,
rejoin favorites, account login (account name, password, remember
password), username, real name, saving chat history, camera and microphone
access, hiding your IP on calls, and deleting saved history. It opens by
itself when you log in with an account.

Returning users get **Continue on Libera.Chat as dennis** at the top, which
reconnects every network that was open with its favorite rooms
([multi-network.md](multi-network.md)), and **Your networks**.

After connecting with no rooms to join, Rooms home says **Find your first
room** with a **Discover rooms** button.

**Add a network** (from You) opens the same screen without the welcome,
titled "Networks", with a back button to the chat.

On phones the page is 560 points wide at most; on wide windows it has two
panes.

## Accessibility

- Section titles are headings; each Add button is read as "Add EFnet".
- On phones the whole page is built at once, so screen readers reach
  Advanced options and every network without scrolling first.

## Code

- `lib/features/connection/presentation/network_picker_screen.dart`:
  `NetworkPickerScreen` (route `/`), `_Hero`, `_IrcageCard`,
  `_YourNetworkRow`, `_ListedNetworkRow`, `_advanced()`.
- `lib/features/chat/presentation/chat_shell.dart`: the "Find your first
  room" empty state in `RoomsHome`.

## Tests

- `test/features/discovery/discover_test.dart`: "welcome: IRCage, the
  list to add from, advanced folded" and "step 3: Rooms home sends you to
  Discover".
- `test/features/chat_flow_test.dart`: connecting, rooms to join, account
  login, rejoin favorites (through Advanced options).
