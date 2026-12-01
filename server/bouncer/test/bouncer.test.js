import { test } from 'node:test';
import assert from 'node:assert/strict';
import { check, readNames } from '../login.js';
import { addressOf, formatIPv6, parseIPv6, userNumber } from '../people.js';

const RANGE = '2603:c020:4023:c901:1::/80';
const basic = (name, pw) => `Basic ${Buffer.from(`${name}:${pw}`).toString('base64')}`;

function login({ status = 200, blocked = [], throws = false } = {}) {
  const asked = [];
  const options = {
    relay: 'https://push.test',
    secret: () => 's3cret',
    blocked: () => new Set(blocked),
    fetch: async (url, o) => {
      asked.push([url, o.headers]);
      if (throws) throw new Error('down');
      return { status };
    },
  };
  return { asked, go: (authorization) => check(authorization, options) };
}

test('asks the relay, with the secret', async () => {
  const { asked, go } = login();
  assert.equal(await go(basic('ann', 'pw')), 200);
  assert.equal(asked[0][0], 'https://push.test/v1/bouncer/login');
  assert.equal(asked[0][1]['x-ircage-bouncer'], 's3cret');
  assert.equal(asked[0][1].authorization, basic('ann', 'pw'));
});

test('a wrong password is refused; anything odd is an error, not a way in', async () => {
  assert.equal(await login({ status: 403 }).go(basic('ann', 'x')), 403);
  for (const status of [204, 301, 404, 500]) assert.equal(await login({ status }).go(basic('ann', 'x')), 502);
  assert.equal(await login({ throws: true }).go(basic('ann', 'x')), 502);
});

test('switched off or no login: refused without asking', async () => {
  const { asked, go } = login({ blocked: ['ann'] });
  assert.equal(await go(basic('Ann', 'pw')), 403);
  assert.equal(await go(undefined), 403);
  assert.equal(await go('Bearer x'), 403);
  assert.equal(asked.length, 0);
});

test('a blocked file that cannot be read lets nobody in', async () => {
  const status = await check(basic('ann', 'pw'), {
    relay: 'https://push.test',
    secret: () => 's',
    blocked: () => {
      throw new Error('gone');
    },
    fetch: async () => ({ status: 200 }),
  });
  assert.equal(status, 502);
});

test('names: one per line, comments', () => {
  assert.deepEqual([...readNames('# x\nAnn\n\nbob # spam\n')], ['ann', 'bob']);
});

test('addresses there and back', () => {
  for (const a of ['2603:c020:4023:c901:1::2', '::1', 'fd00::', '1:2:3:4:5:6:7:8', '2001:db8:0:1::5']) {
    assert.equal(formatIPv6(parseIPv6(a)), a);
  }
  assert.equal(formatIPv6(parseIPv6('2001:0DB8:0000:0000:0001:0000:0000:0001')), '2001:db8::1:0:0:1');
  for (const bad of ['', '1.2.3.4', ':::', '1::2::3', '1:2:3', 'g::1', '12345::', '1:2:3:4:5:6:7:8:9']) {
    assert.equal(parseIPv6(bad), null, bad);
  }
});

test("a user's number from what networks show", () => {
  assert.equal(addressOf(1, RANGE), '2603:c020:4023:c901:1::2');
  assert.equal(addressOf(1042, RANGE), '2603:c020:4023:c901:1::413');
  for (const what of ['uid1042', '~uid1042', 'UID1042', 'nick!~uid1042@host.example', 'nick!uid1042@2603:c020:4023:c901:1::413', '2603:c020:4023:c901:1::413']) {
    assert.equal(userNumber(what, RANGE), 1042, what);
  }
  for (const what of ['ann', 'uid', 'uidx', 'myuid42', '2603:c020:4023:c901:2::413', '2603:c020:4023:c901:1::1', '2603:c020:4023:c901:1::']) {
    assert.equal(userNumber(what, RANGE), null, what);
  }
});
