// The push relay's routes. Works on standard Request/Response objects, so
// tests call it directly; server.js puts it on HTTPS.
//
//   POST /v1/register     {"token": <Firebase token>, "platform": "ios"|"android"|...}
//                         -> 200 {"endpoint", "keys", "p256dh", "auth"}
//                         The app sends `WEBPUSH REGISTER <endpoint> <keys>`
//                         to the IRC server. Same token, same subscription.
//   POST /v1/unregister   {"token"} -> 200 {"forgotten": true|false}
//                         Signing out: the device's subscription is
//                         deleted, so the IRC server's next push to it
//                         gets 404 and the server drops it too.
//   POST /v1/push/<id>    Web Push from the IRC server (VAPID-signed,
//                         encrypted) -> 201, or 404 when the device is gone
//                         (the IRC server then drops the subscription)
//   /v1/account/...       password reset and name lookup (account.js)
//   GET  /                health check
import crypto from 'node:crypto';
import { decrypt, newSubscriptionKeys, verifyVapid } from './webpush.js';
import { notificationFor } from './notification.js';

const ID = /^[A-Za-z0-9_-]{22}$/;
const MAX_BODY = 8 * 1024;
const REGISTER_LIMIT = 30; // per address per hour

export function createRelay({
  store,
  send,
  publicUrl,
  vapidKeys,
  network,
  accountHelp = null,
  now = () => Date.now(),
}) {
  const origin = new URL(publicUrl).origin;
  const registrations = new Map(); // address -> [times]

  function limited(address) {
    const t = now();
    const recent = (registrations.get(address) ?? []).filter((x) => t - x < 3600_000);
    recent.push(t);
    registrations.set(address, recent);
    return recent.length > REGISTER_LIMIT;
  }

  async function register(request, address) {
    if (limited(address)) return json({ error: 'Too many requests' }, 429);
    let body;
    try {
      body = JSON.parse(await readLimited(request));
    } catch {
      return json({ error: 'Expected JSON' }, 400);
    }
    const token = typeof body?.token === 'string' ? body.token.trim() : '';
    if (token.length < 20 || token.length > 4096) {
      return json({ error: 'Missing device token' }, 400);
    }
    const platform = ['ios', 'android', 'macos'].includes(body.platform) ? body.platform : 'other';
    let sub = store.findByToken(token);
    if (!sub) {
      sub = {
        id: crypto.randomBytes(16).toString('base64url'),
        fcmToken: token,
        platform,
        ...newSubscriptionKeys(),
        createdAt: now(),
      };
    }
    sub.lastUsedAt = now();
    store.put(sub);
    return json({
      endpoint: `${origin}/v1/push/${sub.id}`,
      keys: `p256dh=${sub.publicKey};auth=${sub.auth}`,
      p256dh: sub.publicKey,
      auth: sub.auth,
    });
  }

  async function unregister(request, address) {
    if (limited(address)) return json({ error: 'Too many requests' }, 429);
    let body;
    try {
      body = JSON.parse(await readLimited(request));
    } catch {
      return json({ error: 'Expected JSON' }, 400);
    }
    const token = typeof body?.token === 'string' ? body.token.trim() : '';
    if (token.length < 20 || token.length > 4096) {
      return json({ error: 'Missing device token' }, 400);
    }
    const sub = store.findByToken(token);
    if (sub) store.delete(sub.id);
    return json({ forgotten: Boolean(sub) });
  }

  async function push(request, id) {
    const sub = ID.test(id) ? store.get(id) : null;
    if (!sub) return new Response('Unknown subscription', { status: 404 });
    const allowedKeys = typeof vapidKeys === 'function' ? vapidKeys() : vapidKeys;
    if (
      !verifyVapid(request.headers.get('authorization'), {
        allowedKeys,
        audience: origin,
        now: now(),
      })
    ) {
      return new Response('Not allowed', { status: 401 });
    }
    let line;
    try {
      const body = Buffer.from(await request.arrayBuffer());
      if (body.length > MAX_BODY) return new Response('Too large', { status: 413 });
      line = decrypt(body, sub).toString('utf8');
    } catch {
      return new Response('Could not decrypt', { status: 400 });
    }
    sub.lastUsedAt = now();
    store.put(sub);
    const note = notificationFor(line, { network });
    if (!note) return new Response(null, { status: 201 });
    const result = await send(sub.fcmToken, note);
    if (result === 'gone') {
      store.delete(sub.id);
      return new Response('Device gone', { status: 404 });
    }
    return new Response(null, { status: result === 'sent' ? 201 : 502 });
  }

  return async function handle(request, { address = 'unknown' } = {}) {
    const url = new URL(request.url);
    if (request.method === 'GET' && url.pathname === '/') {
      return new Response('Push relay is running.\n');
    }
    if (request.method === 'POST' && url.pathname === '/v1/register') {
      return register(request, address);
    }
    if (request.method === 'POST' && url.pathname === '/v1/unregister') {
      return unregister(request, address);
    }
    const account = accountHelp?.(request, url, address);
    if (account) return account;
    const m = /^\/v1\/push\/([^/]+)$/.exec(url.pathname);
    if (request.method === 'POST' && m) return push(request, m[1]);
    return json({ error: 'Not found' }, 404);
  };
}

async function readLimited(request) {
  const text = await request.text();
  if (text.length > MAX_BODY) throw new Error('Too large');
  return text;
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  });
}
