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
//   POST /v1/preferences  {"token", "muted", "quiet"} -> 200, or 404 when the
//                         device isn't registered: what not to push to it
//                         (preferences.js)
//   POST /v1/push/<id>    Web Push from the IRC server (VAPID-signed,
//                         encrypted) -> 201, or 404 when the device is gone
//                         (the IRC server then drops the subscription)
//   /v1/account/...       password reset and name lookup (account.js)
//   GET  /v1/bouncer/networks  the bouncer's outside networks (networks.js)
//   POST /v1/bouncer/access    whether someone may use the bouncer (bouncer.js)
//   POST /v1/bouncer/login, /testers  for the bouncer's own server (servers.js)
//   GET  /                health check
import crypto from 'node:crypto';
import { decrypt, newSubscriptionKeys, verifyVapid } from './webpush.js';
import { notificationFor } from './notification.js';
import { readPreferences, silenced } from './preferences.js';

const ID = /^[A-Za-z0-9_-]{22}$/;
const MAX_BODY = 8 * 1024;
const REGISTER_LIMIT = 30; // per address per hour
// Sent on every connect and every mute change; a muted list can be long.
const PREFERENCES_LIMIT = 300;
const MAX_PREFERENCES = 40 * 1024;

export function createRelay({
  store,
  send,
  publicUrl,
  vapidKeys,
  network,
  accountHelp = null,
  networkList = null,
  bouncerAccess = null,
  bouncerServers = null,
  now = () => Date.now(),
}) {
  const origin = new URL(publicUrl).origin;
  const registrations = new Map(); // `${kind}:${address}` -> [times]

  function limited(address, kind = 'register', limit = REGISTER_LIMIT) {
    const key = `${kind}:${address}`;
    const t = now();
    const recent = (registrations.get(key) ?? []).filter((x) => t - x < 3600_000);
    recent.push(t);
    registrations.set(key, recent);
    if (registrations.size > 50_000) registrations.clear();
    return recent.length > limit;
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

  async function preferences(request, address) {
    if (limited(address, 'preferences', PREFERENCES_LIMIT)) {
      return json({ error: 'Too many requests' }, 429);
    }
    let body;
    try {
      body = JSON.parse(await readLimited(request, MAX_PREFERENCES));
    } catch {
      return json({ error: 'Expected JSON' }, 400);
    }
    const token = typeof body?.token === 'string' ? body.token.trim() : '';
    const prefs = readPreferences(body);
    if (!prefs) return json({ error: 'Invalid preferences' }, 400);
    const sub = token ? store.findByToken(token) : null;
    if (!sub) return json({ error: 'Unknown device' }, 404);
    sub.prefs = prefs;
    store.put(sub);
    return json({ ok: true });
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
    // Muted, or quiet hours: accepted, not shown (the app has it).
    if (silenced(sub.prefs, note.data.conversation, now())) {
      return new Response(null, { status: 201 });
    }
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
    if (request.method === 'POST' && url.pathname === '/v1/preferences') {
      return preferences(request, address);
    }
    if (request.method === 'POST' && url.pathname === '/v1/unregister') {
      return unregister(request, address);
    }
    const account = accountHelp?.(request, url, address);
    if (account) return account;
    const networks = networkList?.(request, url);
    if (networks) return networks;
    const access = bouncerAccess?.(request, url, address);
    if (access) return access;
    const server = bouncerServers?.(request, url);
    if (server) return server;
    const m = /^\/v1\/push\/([^/]+)$/.exec(url.pathname);
    if (request.method === 'POST' && m) return push(request, m[1]);
    return json({ error: 'Not found' }, 404);
  };
}

async function readLimited(request, max = MAX_BODY) {
  const text = await request.text();
  if (text.length > max) throw new Error('Too large');
  return text;
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  });
}
