import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createBouncerServers } from '../src/servers.js';
import { createRelay } from '../src/relay.js';

const SECRET = 'a'.repeat(64);

function setup({ secret = `${SECRET}\n` } = {}) {
  const logins = [];
  const handle = createBouncerServers({
    secret: () => secret,
    testers: () => new Set(['ann', 'bob']),
    login: async (request) => {
      logins.push([new URL(request.url).pathname, request.headers.get('authorization')]);
      return new Response(null, { status: 403 });
    },
  });
  const post = (path, headers = {}, body) => {
    const url = `https://push.ircage.com${path}`;
    return handle(new Request(url, { method: 'POST', headers, body }), new URL(url));
  };
  return { post, logins, handle };
}
const proof = { 'x-ircage-bouncer': SECRET };

test('a login is checked like one on this server', async () => {
  const { post, logins } = setup();
  const r = await post('/v1/bouncer/login', { ...proof, authorization: 'Basic YTpi' });
  assert.equal(r.status, 403);
  assert.deepEqual(logins, [['/v1/soju-auth', 'Basic YTpi']]);
});

test('without the right secret the routes are not there', async () => {
  const { post, logins } = setup();
  for (const headers of [{}, { 'x-ircage-bouncer': '' }, { 'x-ircage-bouncer': 'b'.repeat(64) }]) {
    for (const path of ['/v1/bouncer/login', '/v1/bouncer/testers']) {
      assert.equal((await post(path, { ...headers, authorization: 'Basic YTpi' })).status, 404);
    }
  }
  assert.equal(logins.length, 0);
});

test('a missing or short secret lets nobody in', async () => {
  for (const secret of ['', '\n', 'short']) {
    const { post, logins } = setup({ secret });
    const headers = { 'x-ircage-bouncer': secret.trim(), authorization: 'Basic YTpi' };
    assert.equal((await post('/v1/bouncer/login', headers)).status, 404);
    assert.equal(logins.length, 0);
  }
});

test('testers among the names asked about, and no others', async () => {
  const { post } = setup();
  const r = await post('/v1/bouncer/testers', proof, JSON.stringify({ names: ['bob', 'cat', 7] }));
  assert.deepEqual(await r.json(), { testers: ['bob'] });
  assert.equal((await post('/v1/bouncer/testers', proof, '{}')).status, 400);
  assert.equal((await post('/v1/bouncer/testers', proof, 'x')).status, 400);
});

test('other paths are left to the relay, which serves these', async () => {
  const { handle, post } = setup();
  assert.equal(await post('/v1/bouncer/access', proof), null);
  const relay = createRelay({
    store: {},
    send: async () => 'ok',
    publicUrl: 'https://push.ircage.com',
    vapidKeys: [],
    network: 'irc.ircage.com',
    bouncerServers: handle,
  });
  const r = await relay(
    new Request('https://push.ircage.com/v1/bouncer/testers', {
      method: 'POST',
      headers: proof,
      body: '{"names":["ann"]}',
    }),
    { address: '192.0.2.1' },
  );
  assert.deepEqual(await r.json(), { testers: ['ann'] });
});
