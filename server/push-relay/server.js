// The push relay on HTTPS. Settings from the environment (install.sh writes
// them to /etc/ircage/push.env):
//
//   PUBLIC_URL        https://push.ircage.com
//   NETWORK           irc.ircage.com (shown in notification data)
//   VAPID_KEYS        the IRC server's VAPID public key(s), comma-separated
//   TLS_CERT, TLS_KEY certificate files (omit both for plain HTTP, local tests)
//   PORT              443
//   STORE             /var/lib/ircage-push/subscriptions.json
//   FIREBASE_KEY      the Firebase service account JSON file
//   IRC_HOST, IRC_PORT the IRC server's local plaintext port (127.0.0.1:6667),
//                     for the account help routes
//   INTERNAL_PORT     loopback-only port for soju's login checks (8090)
//   BOUNCER_TESTERS   the bouncer trial's testers file
//                     (/etc/ircage-push/bouncer-testers; docs/bouncer-trial.md)
//   BOUNCER_CAP       how many others may use it (/etc/ircage-push/bouncer-cap)
//   BOUNCER_BLOCKED   who may not (/etc/ircage-push/bouncer-blocked)
//   BOUNCER_MEMBERS   who has a place (/var/lib/ircage-push/bouncer-members.json)
//   BOUNCER_SECRET    what the bouncer's own server proves itself with
//                     (/etc/ircage-push/bouncer-secret; docs/bouncer-server.md)
//   BOUNCER_NETWORKS  the outside networks offered (/opt/ircage-push/bouncer-networks.json)
//   BOUNCER_PINS      fingerprints re-pinned since (/etc/ircage-push/bouncer-pins.json)
//   NETWORK_USERS     user counts refreshed since (/etc/ircage-push/network-users.json)
import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { makeFcmSender } from './src/fcm.js';
import { createAccountHelp } from './src/account.js';
import {
  createBouncerAccess,
  createBouncerAuth,
  createPlaces,
  MembersFile,
  readCap,
  readTesters,
} from './src/bouncer.js';
import { createNetworkList, readNetworks } from './src/networks.js';
import { askNickServ, checkLogin } from './src/nickserv.js';
import { createRelay } from './src/relay.js';
import { createBouncerServers } from './src/servers.js';
import { FileStore } from './src/store.js';

const env = process.env;
const store = new FileStore(env.STORE ?? '/var/lib/ircage-push/subscriptions.json');

let send = async () => {
  console.error('No Firebase key yet (FIREBASE_KEY); push not sent.');
  return 'failed';
};
if (env.FIREBASE_KEY && fs.existsSync(env.FIREBASE_KEY)) {
  send = makeFcmSender(JSON.parse(fs.readFileSync(env.FIREBASE_KEY, 'utf8')));
} else {
  console.error('Warning: FIREBASE_KEY is not set or missing; pushes will fail.');
}

// The IRC server's local plaintext port (no account needed from here).
const irc = { host: env.IRC_HOST ?? '127.0.0.1', port: Number(env.IRC_PORT ?? 6667) };

const textOr = (file, fallback) => {
  try {
    return fs.readFileSync(file, 'utf8');
  } catch {
    return fallback;
  }
};
const testers = () => readTesters(textOr(env.BOUNCER_TESTERS ?? '/etc/ircage-push/bouncer-testers', ''));
const places = createPlaces({
  testers,
  blocked: () => readTesters(textOr(env.BOUNCER_BLOCKED ?? '/etc/ircage-push/bouncer-blocked', '')),
  members: new MembersFile(env.BOUNCER_MEMBERS ?? '/var/lib/ircage-push/bouncer-members.json'),
  cap: () => readCap(textOr(env.BOUNCER_CAP ?? '/etc/ircage-push/bouncer-cap', '0')),
});
const login = {
  checkLogin: (account, password) => checkLogin(account, password, irc),
  places,
};
const bouncerAuth = createBouncerAuth(login);

const handle = createRelay({
  bouncerAccess: createBouncerAccess(login),
  bouncerServers: createBouncerServers({
    secret: () => textOr(env.BOUNCER_SECRET ?? '/etc/ircage-push/bouncer-secret', ''),
    testers,
    login: bouncerAuth,
  }),
  store,
  send,
  publicUrl: env.PUBLIC_URL ?? 'https://push.ircage.com',
  network: env.NETWORK ?? 'irc.ircage.com',
  accountHelp: createAccountHelp({ ask: (command) => askNickServ(command, irc) }),
  networkList: createNetworkList(() => {
    const pins = env.BOUNCER_PINS ?? '/etc/ircage-push/bouncer-pins.json';
    const counts = env.NETWORK_USERS ?? '/etc/ircage-push/network-users.json';
    return readNetworks(
      fs.readFileSync(env.BOUNCER_NETWORKS ?? '/opt/ircage-push/bouncer-networks.json', 'utf8'),
      fs.existsSync(pins) ? fs.readFileSync(pins, 'utf8') : '',
      fs.existsSync(counts) ? fs.readFileSync(counts, 'utf8') : '',
    );
  }),
  vapidKeys: (env.VAPID_KEYS ?? '').split(',').map((k) => k.trim()).filter(Boolean),
});

/** Node's request as a standard Request, for [handler]. */
const serve = (handler) => async (req, res) => {
  try {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const request = new Request(`https://${req.headers.host ?? 'localhost'}${req.url}`, {
      method: req.method,
      headers: req.headers,
      body: ['GET', 'HEAD'].includes(req.method) ? undefined : Buffer.concat(chunks),
    });
    const response = await handler(request, { address: req.socket.remoteAddress });
    res.writeHead(response.status, Object.fromEntries(response.headers));
    res.end(Buffer.from(await response.arrayBuffer()));
  } catch (e) {
    console.error(e);
    res.writeHead(500).end();
  }
};
const onRequest = serve(handle);

const port = Number(env.PORT ?? 443);
const server =
  env.TLS_CERT && env.TLS_KEY
    ? https.createServer(
        { cert: fs.readFileSync(env.TLS_CERT), key: fs.readFileSync(env.TLS_KEY) },
        onRequest,
      )
    : http.createServer(onRequest);
server.listen(port, () => console.log(`Push relay listening on ${port}`));

// Loopback only: soju's login checks.
const internalPort = Number(env.INTERNAL_PORT ?? 8090);
http
  .createServer(serve(bouncerAuth))
  .listen(internalPort, '127.0.0.1', () => console.log(`Login checks on 127.0.0.1:${internalPort}`));

// Forget devices that haven't been used in 60 days.
setInterval(() => store.sweep(Date.now(), 60 * 24 * 3600_000), 24 * 3600_000).unref();
