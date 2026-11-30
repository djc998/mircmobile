# Your own networks

Available on iOS, Android and macOS (shared Flutter code).

## What the user sees

On the Networks screen ([networks.md](networks.md)), **Add by server
address** opens a form for a server that isn't in the list:

- **Server address**, such as `irc.example.net`. Typing
  `irc.example.net:7000`, `irc.example.net:+7000` or an
  `ircs://irc.example.net:6697/#room` link fills in the port (and TLS for
  `+port` and `ircs://`).
- **Port**: 6697 to start with.
- **Secure connection (TLS)**: on by default. Turning it off moves the port
  to 6667 unless another port was typed, and warns that messages and
  passwords are sent unencrypted.
- **Name (optional)**: shown in the list; the address is used without one.
- **Server password (optional)**: sent as `PASS` before registering, for
  bouncers such as soju or ZNC and private servers. Kept in the device
  keychain, never in the settings file.
- **Registered nickname (optional)**: **Account** and **Account password**,
  your nickname account on that network. Logs in each time it connects
  (SASL, or NickServ where the network has no SASL); the password is in
  the device keychain.

**Connect** saves the network and connects as you (Settings → You). It shows in **Your networks** as **Direct**, with a menu whose
**Edit** reopens the form with **Save**, **Save and connect** and
**Remove**. Networks added from the list Direct are saved the same way, so
they can be edited too.

The same form opens from chat, once connected: **Edit <network>** in the
network's menu (You → the network's ⋮) and in its server messages' info
sheet (tap the title). **Save and connect** reconnects with the change
(a new server address closes the old one and opens the new);
**Save** keeps it for the next connect; **Remove** forgets the network and
closes it. A bouncer's own networks have no Edit.

**Continue** reconnects them next launch, and self-signed certificates get
the same trust-once prompt. Rooms on them assume standard NickServ and
ChanServ.

## Code

- `lib/features/connection/data/custom_networks.dart`: `CustomNetwork`,
  `parseServer`, `defaultPort`, `customNetworksProvider`
  (`CustomNetworksController`: `save`, `remove`, `password`), stored under
  `customNetworks`; passwords under `pass:<host>` in the `SecretStore`.
- `lib/features/connection/presentation/custom_network_sheet.dart`:
  `showCustomNetworkSheet`, `CustomNetworkAction`.
- `lib/features/chat/presentation/edit_network.dart`: `canEditNetwork`,
  `editAddedNetwork` (used by `NetworkActions` and the server info sheet).
- `lib/features/connection/presentation/network_picker_screen.dart`: lists
  them in Your networks (`_YourNetworkRow`), and `serverPassword` when
  connecting.

## Tests

`test/features/connection/custom_networks_test.dart`: address parsing,
saving/editing/removing with the password, adding and connecting (port,
TLS off, `PASS`), editing and removing from Your networks and from chat (a
new port and password reconnect), and a network added from the list being
editable from chat.
