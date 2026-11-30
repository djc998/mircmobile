# Several networks at once

Available on iOS, Android and macOS (shared Flutter code).

## What the user sees

- **Stay on several networks.** Connecting to another network no longer
  closes the current one. Use **Add a network** in **You**
  ([networks.md](networks.md)).
- **The next launch reopens everything.** The app remembers every network
  that was open and reconnects them all, with their favorite rooms.
- **Every network's chats together.** Rooms home and the sidebar list the
  chats of all networks, each with a network chip (`Libera`, `oftc`). In
  **You**, Your networks has a row for each, with a status dot (green
  connected, orange connecting, grey disconnected), your nickname, its
  **Server messages** tab, and its favorite rooms that aren't open with
  **Join**.
- **Room browser across networks.** Opening **Browse rooms** asks every
  connected network for its room list. Each room shows which network it is
  on, and chips (**All networks**, or one network) narrow the list. Search,
  size, sort, favorites and recent rooms work across all of them. Joining
  a room joins it on its own network.
- **Per-network menu.** The ⋮ on each network in **You**: **Disconnect
  from X**, **Reconnect to X**, **Remove X** (disconnects, removes its
  conversations and forgets it) and more ([networks.md](networks.md)). A
  server tab's Chat info has Disconnect, Reconnect and **Close X**, which
  keeps it in Your networks.
- **Reconnecting keeps conversations.** Disconnecting and reconnecting a
  network (or trusting its certificate, or falling back to an unencrypted
  connection) keeps its open conversations and their messages.

## Account login with several networks

Each network keeps its own account login, set in its Add sheet or Edit form
and used whenever it connects ([networks.md](networks.md)).

## Code

- `lib/features/chat/application/chat_controller.dart`:
  - `NetworkSession`: one per network (id = lower-cased host). Holds the
    `IrcClient`, status, network name, nick, the room list (`rooms`,
    `roomsLoading`, `roomsFetchedAt`, `roomsError`) and connection problems
    (`untrustedCertificate`, `secureConnectFailed`).
  - `ChatBuffer.networkId`; buffers are keyed by `ChatState.bufferKey(id,
    name)`. `ChatState.activeNetwork` is the open conversation's network.
  - `ChatState.allRooms` returns `NetworkRoom`s from every network.
  - `ChatController.connect()` adds a network (or replaces the connection of
    one that is already open, keeping its buffers); `disconnect()`,
    `reconnect()`, `removeNetwork()`, `fetchRooms([id])`,
    `fetchMissingRooms()`, `joinRoom(name, networkId:)`.
- `lib/features/connection/data/saved_connection.dart`:
  `SavedConnection.networkHosts` / `openNetworks`,
  `SavedConnectionRepository.removeNetwork()`.
- Screens: `network_hub.dart`, `your_networks.dart`, `chat_screen.dart` (`NetworksPanel`),
  `chat_shell.dart` (Rooms home, sidebar, You),
  `room_browser_screen.dart`.

## Tests

- `test/features/chat_flow_test.dart`: "stay on several networks; rooms and
  favorites span them all".
- `test/features/connection/saved_connection_test.dart`.
