import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRelay } from '../src/relay.js';
import { MemoryStore } from '../src/store.js';
import { encrypt, vapidHeader, vapidKeyPair } from './sender.js';

const base = 'https://push.ircage.com';
const vapid = vapidKeyPair();
const token = 'fcm-token-1234567890abcdef';

function setup(result = 'sent') {
  const sent = [];
  const store = new MemoryStore();
  const handle = createRelay({
    store,
    publicUrl: base,
    network: 'irc.ircage.com',
    vapidKeys: [vapid.publicKey],
    send: async (t, note) => {
      sent.push({ t, note });
      return result;
    },
  });
  return { handle, store, sent };
}

const register = (handle, body, address = '1.2.3.4') =>
  handle(new Request(`${base}/v1/register`, { method: 'POST', body: JSON.stringify(body) }), {
    address,
  });

async function pushTo(handle, endpoint, keys, line, auth) {
  const [p256dh, a] = keys.split(';').map((kv) => kv.split('=')[1]);
  return handle(
    new Request(endpoint, {
      method: 'POST',
      headers: {
        authorization: auth ?? vapidHeader(vapid, base, Math.floor(Date.now() / 1000) + 600),
        'content-encoding': 'aes128gcm',
      },
      body: encrypt(line, { p256dh, auth: a }),
    }),
  );
}

test('register gives an endpoint and keys; the same device gets the same one', async () => {
  const { handle } = setup();
  const r1 = await (await register(handle, { token, platform: 'ios' })).json();
  assert.match(r1.endpoint, /^https:\/\/push\.ircage\.com\/v1\/push\/[A-Za-z0-9_-]{22}$/);
  assert.match(r1.keys, /^p256dh=[A-Za-z0-9_-]{87};auth=[A-Za-z0-9_-]{22}$/);
  const r2 = await (await register(handle, { token, platform: 'ios' })).json();
  assert.equal(r2.endpoint, r1.endpoint);
  assert.equal((await register(handle, { token: 'short' })).status, 400);
});

test('a signed push becomes a notification on the device', async () => {
  const { handle, sent } = setup();
  const { endpoint, keys } = await (await register(handle, { token, platform: 'android' })).json();
  const res = await pushTo(handle, endpoint, keys, ':sam!u@h PRIVMSG djc998 :hi there');
  assert.equal(res.status, 201);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].t, token);
  assert.equal(sent[0].note.title, 'sam');
  assert.equal(sent[0].note.body, 'hi there');
});

test('unsigned, wrongly signed or unknown pushes are refused', async () => {
  const { handle, sent } = setup();
  const { endpoint, keys } = await (await register(handle, { token })).json();
  const other = vapidKeyPair();
  const bad = vapidHeader(other, base, Math.floor(Date.now() / 1000) + 600);
  assert.equal((await pushTo(handle, endpoint, keys, ':a!b@c PRIVMSG x :y', bad)).status, 401);
  assert.equal((await pushTo(handle, endpoint, keys, ':a!b@c PRIVMSG x :y', 'none')).status, 401);
  const unknown = `${base}/v1/push/AAAAAAAAAAAAAAAAAAAAAA`;
  assert.equal((await pushTo(handle, unknown, keys, ':a!b@c PRIVMSG x :y')).status, 404);
  assert.equal(sent.length, 0);
});

test('a device that is gone is forgotten and reported back (404)', async () => {
  const { handle, store } = setup('gone');
  const { endpoint, keys } = await (await register(handle, { token })).json();
  const res = await pushTo(handle, endpoint, keys, ':sam!u@h PRIVMSG djc998 :hi');
  assert.equal(res.status, 404);
  assert.equal(store.findByToken(token), null);
});

test('lines that show nothing are accepted without a push', async () => {
  const { handle, sent } = setup();
  const { endpoint, keys } = await (await register(handle, { token })).json();
  const res = await pushTo(handle, endpoint, keys, ':sam!u@h PRIVMSG djc998 :\x01VERSION\x01');
  assert.equal(res.status, 201);
  assert.equal(sent.length, 0);
  // Ergo's test push when a phone registers: accepted, or Ergo refuses
  // the registration ("Test push message failed to send").
  const ping = await pushTo(handle, endpoint, keys, 'PING webpush');
  assert.equal(ping.status, 201);
  assert.equal(sent.length, 0);
});

test('signing out forgets the device; its old endpoint is gone (404)', async () => {
  const { handle, store } = setup();
  const { endpoint, keys } = await (await register(handle, { token })).json();
  const out = (body) =>
    handle(new Request(`${base}/v1/unregister`, { method: 'POST', body: JSON.stringify(body) }), {
      address: '1.2.3.4',
    });
  assert.deepEqual(await (await out({ token })).json(), { forgotten: true });
  assert.equal(store.findByToken(token), null);
  assert.equal((await pushTo(handle, endpoint, keys, ':sam!u@h PRIVMSG djc998 :hi')).status, 404);
  assert.deepEqual(await (await out({ token })).json(), { forgotten: false });
  assert.equal((await out({ token: 'short' })).status, 400);
  // Signing in again gets a new subscription.
  const again = await (await register(handle, { token })).json();
  assert.notEqual(again.endpoint, endpoint);
});

test("muted chats and quiet hours aren't pushed", async () => {
  const { handle, sent } = setup();
  const { endpoint, keys } = await (await register(handle, { token })).json();
  const prefs = (body) =>
    handle(
      new Request(`${base}/v1/preferences`, { method: 'POST', body: JSON.stringify(body) }),
      { address: '1.2.3.4' },
    );
  assert.equal((await prefs({ token, muted: ['#Dogs', 'sam'] })).status, 200);
  const line = (from, to, text) => `:${from}!u@h PRIVMSG ${to} :${text}`;
  assert.equal((await pushTo(handle, endpoint, keys, line('sam', 'djc998', 'hi'))).status, 201);
  assert.equal((await pushTo(handle, endpoint, keys, line('ann', '#dogs', 'djc998: hi'))).status, 201);
  assert.equal(sent.length, 0);
  assert.equal((await pushTo(handle, endpoint, keys, line('ann', '#cats', 'djc998: hi'))).status, 201);
  assert.equal(sent.length, 1);

  // Quiet all day but a minute: nothing is pushed.
  const quiet = { start: 0, end: 1439, utcOffset: 0 };
  const minute = Math.floor(Date.now() / 60_000) % 1440;
  if (minute !== 1439) {
    assert.equal((await prefs({ token, quiet })).status, 200);
    await pushTo(handle, endpoint, keys, line('ann', '#cats', 'djc998: hi'));
    assert.equal(sent.length, 1);
  }

  assert.equal((await prefs({ token: 'unknown-token-123456789', muted: [] })).status, 404);
  assert.equal((await prefs({ token, muted: 'x' })).status, 400);
});

test('registration is limited per address', async () => {
  const { handle } = setup();
  let last;
  for (let i = 0; i < 31; i++) {
    last = await register(handle, { token: `${token}-${i}` }, '9.9.9.9');
  }
  assert.equal(last.status, 429);
  assert.equal((await register(handle, { token }, '8.8.8.8')).status, 200);
});
