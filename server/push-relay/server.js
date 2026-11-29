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
import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { makeFcmSender } from './src/fcm.js';
import { createAccountHelp } from './src/account.js';
import { askNickServ } from './src/nickserv.js';
import { createRelay } from './src/relay.js';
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

const handle = createRelay({
  store,
  send,
  publicUrl: env.PUBLIC_URL ?? 'https://push.ircage.com',
  network: env.NETWORK ?? 'irc.ircage.com',
  accountHelp: createAccountHelp({
    ask: (command) =>
      askNickServ(command, {
        host: env.IRC_HOST ?? '127.0.0.1',
        port: Number(env.IRC_PORT ?? 6667),
      }),
  }),
  vapidKeys: (env.VAPID_KEYS ?? '').split(',').map((k) => k.trim()).filter(Boolean),
});

async function onRequest(req, res) {
  try {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const request = new Request(`https://${req.headers.host ?? 'localhost'}${req.url}`, {
      method: req.method,
      headers: req.headers,
      body: ['GET', 'HEAD'].includes(req.method) ? undefined : Buffer.concat(chunks),
    });
    const response = await handle(request, { address: req.socket.remoteAddress });
    res.writeHead(response.status, Object.fromEntries(response.headers));
    res.end(Buffer.from(await response.arrayBuffer()));
  } catch (e) {
    console.error(e);
    res.writeHead(500).end();
  }
}

const port = Number(env.PORT ?? 443);
const server =
  env.TLS_CERT && env.TLS_KEY
    ? https.createServer(
        { cert: fs.readFileSync(env.TLS_CERT), key: fs.readFileSync(env.TLS_KEY) },
        onRequest,
      )
    : http.createServer(onRequest);
server.listen(port, () => console.log(`Push relay listening on ${port}`));

// Forget devices that haven't been used in 60 days.
setInterval(() => store.sweep(Date.now(), 60 * 24 * 3600_000), 24 * 3600_000).unref();
