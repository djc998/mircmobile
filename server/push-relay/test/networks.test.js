import { test } from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter } from 'node:events';
import fs from 'node:fs';
import { createNetworkList, readNetworks } from '../src/networks.js';
import { probe } from '../src/networkcheck.js';
import { createRelay } from '../src/relay.js';

const FP = Array.from({ length: 64 }, (_, i) => (i % 256).toString(16).padStart(2, '0').toUpperCase()).join(':');
const FP2 = FP.replace(/^00/, 'FF');

const list = (networks) => JSON.stringify({ networks });
const efnet = { id: 'efnet', name: 'EFnet', host: 'irc.example.no', port: 9999, tls: true, ipv6: true, certfp: FP };
const plain = { id: 'undernet', name: 'Undernet', host: 'irc.example.org', port: 6667, tls: false };

test('the shipped list is valid', () => {
  const networks = readNetworks(fs.readFileSync(new URL('../../soju/networks.json', import.meta.url), 'utf8'));
  assert.deepEqual(
    networks.map((n) => n.id),
    ['dalnet', 'efnet', 'undernet'],
  );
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

test('a broken list is refused', () => {
  for (const bad of [
    [{ ...efnet, id: 'Bad Id' }],
    [efnet, efnet],
    [{ ...efnet, host: 'a b' }],
    [{ ...efnet, port: 0 }],
    [{ ...efnet, tls: 'yes' }],
    [{ ...efnet, certfp: 'abc' }],
    [{ ...plain, certfp: FP }],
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
