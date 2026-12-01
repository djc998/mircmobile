import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {
  corrections,
  createBouncerAccess,
  createBouncerAuth,
  createPlaces,
  MembersFile,
  normalAddr,
  readCap,
  readTesters,
} from '../src/bouncer.js';

const basic = (name, password) =>
  `Basic ${Buffer.from(`${name}:${password}`, 'utf8').toString('base64')}`;

function setup({
  testers = ['ann'],
  blocked = [],
  cap = 0,
  accounts = { ann: 'right-pass' },
  down = false,
  onCheck = () => {},
} = {}) {
  const checked = [];
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'members-')), 'members.json');
  const members = new MembersFile(file);
  const places = createPlaces({
    testers: () => new Set(testers),
    blocked: () => new Set(blocked),
    members,
    cap: () => cap,
  });
  const checkLogin = async (name, password) => {
    checked.push(name);
    if (down) throw new Error('down');
    await onCheck(members, name);
    return accounts[name] === password;
  };
  const auth = createBouncerAuth({ checkLogin, places });
  const route = createBouncerAccess({ checkLogin, places });
  const post = (url, authorization) =>
    new Request(url, { method: 'POST', headers: authorization ? { authorization } : {} });
  const login = (authorization) => auth(post('http://127.0.0.1:8090/v1/soju-auth', authorization));
  const access = (authorization, address = '192.0.2.1') => {
    const url = 'https://push.ircage.com/v1/bouncer/access';
    return route(post(url, authorization), new URL(url), address);
  };
  return { checked, login, access, members, file };
}

test("a tester's IRCage name and password let them in, with no place taken", async () => {
  const { login, members } = setup();
  assert.equal((await login(basic('ann', 'right-pass'))).status, 200);
  assert.equal((await login(basic('ann', 'wrong-pass'))).status, 403);
  assert.equal(members.load().size, 0);
});

test('no places: only testers, in lowercase, are checked at all', async () => {
  const { checked, login } = setup({ accounts: { bob: 'pass', ann: 'right-pass' } });
  assert.equal((await login(basic('bob', 'pass'))).status, 403);
  assert.equal((await login(basic('Ann', 'right-pass'))).status, 403);
  assert.equal((await login(null)).status, 403);
  assert.equal((await login('Basic !!!')).status, 403);
  assert.equal((await login(basic('ann', ''))).status, 403);
  assert.deepEqual(checked, []);
});

test('others take places up to the cap, at the first right login, and keep them', async () => {
  const accounts = { bob: 'p1', cat: 'p2', dan: 'p3', ann: 'right-pass' };
  const { login, members, file } = setup({ cap: 2, accounts });
  assert.equal((await login(basic('bob', 'wrong'))).status, 403);
  assert.equal(members.load().size, 0);
  assert.equal((await login(basic('bob', 'p1'))).status, 200);
  assert.equal((await login(basic('cat', 'p2'))).status, 200);
  assert.equal((await login(basic('dan', 'p3'))).status, 403);
  assert.equal((await login(basic('bob', 'p1'))).status, 200);
  assert.equal((await login(basic('ann', 'right-pass'))).status, 200);
  assert.deepEqual([...new MembersFile(file).load()], ['bob', 'cat']);
});

test('closing (cap 0) keeps those with a place; blocked names are out, testers too', async () => {
  const accounts = { bob: 'p1', cat: 'p2', ann: 'right-pass' };
  const closed = setup({ accounts });
  closed.members.add('bob');
  assert.equal((await closed.login(basic('bob', 'p1'))).status, 200);
  assert.equal((await closed.login(basic('cat', 'p2'))).status, 403);
  const { login, members } = setup({ cap: 5, accounts, blocked: ['bob', 'ann'] });
  members.add('bob');
  assert.equal((await login(basic('bob', 'p1'))).status, 403);
  assert.equal((await login(basic('ann', 'right-pass'))).status, 403);
  assert.equal((await login(basic('cat', 'p2'))).status, 200);
});

test('the last place goes to one person, even when two sign in at once', async () => {
  const { login, members } = setup({
    cap: 1,
    accounts: { bob: 'p', cat: 'p' },
    onCheck: () => new Promise((r) => setTimeout(r, 10)),
  });
  const results = await Promise.all([login(basic('bob', 'p')), login(basic('cat', 'p'))]);
  assert.deepEqual(results.map((r) => r.status).sort(), [200, 403]);
  assert.equal(members.load().size, 1);
});

test("a members file that can't be read lets nobody new in, and is kept", async () => {
  const { login, file } = setup({ cap: 5, accounts: { bob: 'p', ann: 'right-pass' } });
  fs.writeFileSync(file, '{broken');
  assert.equal((await login(basic('bob', 'p'))).status, 502);
  assert.equal((await login(basic('ann', 'right-pass'))).status, 200);
  assert.equal(fs.readFileSync(file, 'utf8'), '{broken');
});

test('the server down is an error, not a wrong password', async () => {
  const { login } = setup({ down: true });
  assert.equal((await login(basic('ann', 'right-pass'))).status, 502);
});

test('five wrong passwords lock the name for ten minutes', async () => {
  const { checked, login } = setup();
  for (let i = 0; i < 5; i++) await login(basic('ann', `wrong-${i}`));
  assert.equal((await login(basic('ann', 'right-pass'))).status, 403);
  assert.equal(checked.length, 5);
});

test('access: what the app may offer, without taking a place', async () => {
  const accounts = { ann: 'right-pass', bob: 'p', cat: 'p', eve: 'p' };
  const { access, members } = setup({ cap: 2, accounts, blocked: ['eve'] });
  members.add('bob');
  const answer = async (a) => (await access(a)).json();
  assert.deepEqual(await answer(null), { access: 'open', networks: 1, any: false });
  assert.deepEqual(await answer(basic('Ann', 'right-pass')), { access: 'tester', networks: 3, any: true });
  assert.deepEqual(await answer(basic('bob', 'p')), { access: 'member', networks: 1, any: false });
  assert.equal((await answer(basic('cat', 'p'))).access, 'open');
  assert.equal((await answer(basic('eve', 'p'))).access, 'blocked');
  assert.equal(members.load().size, 1);
  members.add('dan');
  assert.equal((await answer(null)).access, 'full');
  assert.equal((await answer(basic('cat', 'p'))).access, 'full');
  assert.equal((await answer(basic('bob', 'p'))).access, 'member');
});

test('access: wrong passwords say nothing about the name, and are limited', async () => {
  const { access, checked } = setup({ cap: 2 });
  const first = await access(basic('ann', 'nope'));
  assert.equal(first.status, 401);
  assert.deepEqual(await first.json(), { error: 'Wrong login' });
  assert.equal((await access('Basic !!!')).status, 401);
  for (let i = 0; i < 9; i++) await access(basic('ann', `w${i}`));
  const limited = await access(basic('ann', 'right-pass'));
  assert.equal(limited.status, 429);
  // From elsewhere too: it's by name as well.
  assert.equal((await access(basic('ann', 'right-pass'), '192.0.2.2')).status, 429);
  assert.equal(checked.length, 10);
  // Signing in to the bouncer isn't locked by it.
  const other = setup();
  for (let i = 0; i < 12; i++) await other.access(basic('ann', `w${i}`));
  assert.equal((await other.login(basic('ann', 'right-pass'))).status, 200);
});

test('access: other routes are left alone', () => {
  const { access } = setup();
  assert.ok(access);
  const route = createBouncerAccess({ checkLogin: async () => true, places: {} });
  const url = 'https://push.ircage.com/v1/bouncer/access';
  assert.equal(route(new Request(url), new URL(url), 'x'), null);
});

test('limits: testers 3 and any; others one, encrypted, with IPv6', () => {
  const allowed = new Set(['ircs://irc.libera.chat:6697', 'ircs://irc.oftc.net:6697']);
  const row = (user, network, addr, extra = {}) => ({
    user, network, addr, maxNetworks: -1, enabled: 1, ...extra,
  });
  assert.deepEqual(
    corrections(
      [
        row('ann', 'Undernet', 'irc+insecure://irc.undernet.org:6667', { maxNetworks: 3 }),
        row('bea', null, null),
        row('bob', 'Libera.Chat', 'ircs://irc.libera.chat:6697'),
        row('cat', 'OFTC', 'irc.oftc.net'),
        row('dan', 'Undernet', 'irc+insecure://irc.undernet.org:6667', { maxNetworks: 3 }),
        row('eve', 'home', 'irc+insecure://127.0.0.1:6667'),
        row('fay', 'off', 'ircs://example.org:6697', { enabled: 0 }),
      ],
      { testers: new Set(['ann', 'bea']), allowed },
    ),
    [
      ['user', 'update', 'bea', '-max-networks', '3'],
      ['user', 'update', 'dan', '-max-networks', '-1'],
      ['user', 'run', 'dan', 'network', 'update', 'Undernet', '-enabled', 'false'],
      ['user', 'run', 'eve', 'network', 'update', 'home', '-enabled', 'false'],
    ],
  );
  assert.equal(normalAddr('IRC.OFTC.net'), 'ircs://irc.oftc.net:6697');
});

test('the files: names, comments, blank lines; the cap', () => {
  assert.deepEqual(readTesters('# trial\nAnn\n\nbob  # friend\n'), new Set(['ann', 'bob']));
  assert.equal(readCap('25\n'), 25);
  assert.equal(readCap('# none for now\n'), 0);
  assert.equal(readCap('-4'), 0);
  assert.equal(readCap('lots'), 0);
});
