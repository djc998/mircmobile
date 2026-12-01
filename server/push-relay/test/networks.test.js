import { test } from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import { createNetworkList, readNetworks } from '../src/networks.js';
import { countUsers, probe } from '../src/networkcheck.js';
import { createRelay } from '../src/relay.js';

const FP = Array.from({ length: 64 }, (_, i) => (i % 256).toString(16).padStart(2, '0').toUpperCase()).join(':');
const FP2 = FP.replace(/^00/, 'FF');

const list = (networks) => JSON.stringify({ networks });
const efnet = { id: 'efnet', name: 'EFnet', host: 'irc.example.no', port: 9999, tls: true, ipv6: true, certfp: FP };
const plain = { id: 'undernet', name: 'Undernet', host: 'irc.example.org', port: 6667, tls: false };

test('the shipped list is valid', () => {
  const networks = readNetworks(fs.readFileSync(new URL('../../soju/networks.json', import.meta.url), 'utf8'));
  assert.ok(networks.length > 50);
  for (const id of ['libera', 'oftc', 'dalnet', 'efnet', 'undernet', 'freenode', 'rizon']) {
    assert.ok(networks.some((n) => n.id === id), id);
  }
  // Largest first; adult networks are listed, flagged.
  assert.equal(networks[0].id, 'libera');
  assert.ok(networks.some((n) => n.adult));
  // Every network says how to log in; never with a password in the clear.
  assert.equal(networks.find((n) => n.id === 'libera').login, 'certificate');
  assert.deepEqual(networks.filter((n) => n.needsLogin).map((n) => n.id), ['libera']);
  assert.equal(networks.find((n) => n.id === 'dalnet').login, 'nickserv');
  for (const n of networks.filter((x) => !x.tls)) assert.equal(n.login, 'none', n.id);
  // Self-signed and unpinned is direct only.
  for (const n of networks.filter((x) => !x.alwaysOn)) assert.equal(n.certfp, null, n.id);
  assert.equal(networks.find((n) => n.id === 'undernet').addr, 'irc+insecure://irc.undernet.org:6667');
  assert.equal(networks.find((n) => n.id === 'efnet').addr, 'ircs://irc.underworld.no:9999');
});

test('addresses, encryption and pins', () => {
  const [e, u] = readNetworks(list([efnet, plain]));
  assert.equal(e.addr, 'ircs://irc.example.no:9999');
  assert.equal(e.certfp, FP);
  assert.equal(u.addr, 'irc+insecure://irc.example.org:6667');
  assert.equal(u.tls, false);
  assert.equal(u.ipv6, false);
  // A re-pinned fingerprint wins; a broken pins file is ignored.
  assert.equal(readNetworks(list([efnet]), JSON.stringify({ efnet: FP2 }))[0].certfp, FP2);
  assert.equal(readNetworks(list([efnet]), '{nope')[0].certfp, FP);
});

test('always-on, adult and user counts', () => {
  const pool = { ...efnet, id: 'pool', certfp: null, alwaysOn: false, adult: true, users: 50 };
  const [p, e] = readNetworks(list([{ ...efnet, users: 10 }, pool]));
  assert.equal(p.id, 'pool');
  assert.equal(p.alwaysOn, false);
  assert.equal(p.adult, true);
  assert.equal(e.alwaysOn, true);
  assert.equal(e.adult, false);
  // A refreshed count wins and re-sorts; a broken counts file is ignored.
  const recounted = readNetworks(list([{ ...efnet, users: 10 }, pool]), '', '{"efnet": 900}');
  assert.deepEqual(
    recounted.map((n) => [n.id, n.users]),
    [
      ['efnet', 900],
      ['pool', 50],
    ],
  );
  assert.equal(readNetworks(list([efnet]), '', '{nope')[0].users, null);
});

test('a broken list is refused', () => {
  for (const bad of [
    [{ ...efnet, id: 'Bad Id' }],
    [efnet, efnet],
    [{ ...efnet, host: 'a b' }],
    [{ ...efnet, port: 0 }],
    [{ ...efnet, tls: 'yes' }],
    [{ ...efnet, certfp: 'abc' }],
    [{ ...plain, certfp: FP }],
    [{ ...efnet, alwaysOn: 'no' }],
    [{ ...efnet, alwaysOn: false }],
    [{ ...efnet, login: 'magic' }],
    [{ ...efnet, login: 'password', needsLogin: true }],
    [{ ...efnet, login: 'certificate', needsLogin: 'yes' }],
    [{ ...plain, login: 'password' }],
  ]) {
    assert.throws(() => readNetworks(list(bad)), JSON.stringify(bad));
  }
  assert.throws(() => readNetworks('{}'));
});

test('GET /v1/bouncer/networks', async () => {
  let broken = false;
  const handle = createRelay({
    store: { get() {}, all: () => [] },
    send: async () => 'sent',
    publicUrl: 'https://push.example.com',
    vapidKeys: [],
    network: 'irc.example.com',
    networkList: createNetworkList(() => {
      if (broken) throw new Error('unreadable');
      return readNetworks(list([efnet, plain]));
    }),
  });
  const get = (method = 'GET') =>
    handle(new Request('https://push.example.com/v1/bouncer/networks', { method }));
  const ok = await get();
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get('cache-control'), 'max-age=600');
  const body = await ok.json();
  assert.deepEqual(body.networks[1], {
    id: 'undernet',
    name: 'Undernet',
    description: '',
    addr: 'irc+insecure://irc.example.org:6667',
    tls: false,
    ipv6: false,
    certfp: null,
    alwaysOn: true,
    adult: false,
    users: null,
    login: 'none',
    needsLogin: false,
  });
  assert.equal(body.networks[0].host, undefined);
  assert.equal((await get('POST')).status, 404);
  broken = true;
  assert.equal((await get()).status, 503);
});

/** A socket that connects (or fails) as told. */
function fakeConnect({ error, fingerprint }) {
  return () => {
    const s = new EventEmitter();
    s.destroy = () => {};
    s.getPeerCertificate = () => ({ fingerprint512: fingerprint });
    queueMicrotask(() => {
      if (error) s.emit('error', error);
      else s.emit(fingerprint ? 'secureConnect' : 'connect');
    });
    return s;
  };
}

test('probe: pinned, changed, plain text and failures', async () => {
  assert.deepEqual(await probe(efnet, { connect: fakeConnect({ fingerprint: FP }) }), {
    ok: true,
    fingerprint: FP,
  });
  const changed = await probe(efnet, { connect: fakeConnect({ fingerprint: FP2 }) });
  assert.equal(changed.ok, false);
  assert.equal(changed.problem, 'certificate changed');
  assert.equal(changed.fingerprint, FP2);
  assert.deepEqual(await probe(plain, { connect: fakeConnect({}) }), { ok: true });
  const refused = Object.assign(new Error('x'), { code: 'ECONNREFUSED' });
  assert.equal((await probe(plain, { connect: fakeConnect({ error: refused }) })).problem, 'connection refused');
  const silent = () => Object.assign(new EventEmitter(), { destroy() {} });
  assert.equal((await probe(plain, { connect: silent, timeout: 20 })).problem, 'no answer');
});

/** A server that sends [lines] once the client has signed in. */
function fakeServer(lines) {
  const written = [];
  const connect = () => {
    const s = new EventEmitter();
    s.destroy = () => {};
    s.end = (l) => written.push(l);
    s.write = (l) => {
      written.push(l);
      if (l.startsWith('NICK')) {
        queueMicrotask(() => s.emit('data', Buffer.from(lines.map((x) => `${x}\r\n`).join(''))));
      }
    };
    queueMicrotask(() => s.emit('connect'));
    return s;
  };
  return { connect, written };
}

test('count users', async () => {
  const both = fakeServer([
    'PING :abc',
    ':irc.x 251 me :There are 100 users and 900 invisible on 5 servers',
    ':irc.x 266 me 1234 5000 :Current global users 1234, max 5000',
  ]);
  assert.equal(await countUsers(plain, { connect: both.connect, nick: 'me' }), 1234);
  assert.ok(both.written.includes('PONG :abc\r\n'));
  assert.ok(both.written.includes('QUIT\r\n'));
  const lusersOnly = fakeServer([':irc.x 251 me :There are 100 users and 900 invisible', ':irc.x 376 me :End']);
  assert.equal(await countUsers(plain, { connect: lusersOnly.connect }), 1000);
  const oldStyle = fakeServer([':irc.x 266 me :Current Global Users: 42  Max: 50']);
  assert.equal(await countUsers(plain, { connect: oldStyle.connect }), 42);
  const silent = () => Object.assign(new EventEmitter(), { destroy() {}, end() {}, write() {} });
  assert.equal(await countUsers(plain, { connect: silent, timeout: 20 }), null);
});
