import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createBouncerAuth, readTesters } from '../src/bouncer.js';

const basic = (name, password) =>
  `Basic ${Buffer.from(`${name}:${password}`, 'utf8').toString('base64')}`;

function setup({ testers = ['ann'], accounts = { ann: 'right-pass' }, down = false } = {}) {
  const checked = [];
  const handle = createBouncerAuth({
    testers: () => new Set(testers),
    checkLogin: async (name, password) => {
      checked.push(name);
      if (down) throw new Error('down');
      return accounts[name] === password;
    },
  });
  const login = (authorization) =>
    handle(
      new Request('http://127.0.0.1:8090/v1/soju-auth', {
        method: 'POST',
        headers: authorization ? { authorization } : {},
      }),
    );
  return { checked, login };
}

test("a tester's IRCage name and password let them in", async () => {
  const { login } = setup();
  assert.equal((await login(basic('ann', 'right-pass'))).status, 200);
  assert.equal((await login(basic('ann', 'wrong-pass'))).status, 403);
});

test('only testers, in lowercase, are checked at all', async () => {
  const { checked, login } = setup({ accounts: { bob: 'pass', ann: 'right-pass' } });
  assert.equal((await login(basic('bob', 'pass'))).status, 403);
  assert.equal((await login(basic('Ann', 'right-pass'))).status, 403);
  assert.equal((await login(null)).status, 403);
  assert.equal((await login('Basic !!!')).status, 403);
  assert.equal((await login(basic('ann', ''))).status, 403);
  assert.deepEqual(checked, []);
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

test('the testers file: names, comments, blank lines', () => {
  assert.deepEqual(readTesters('# trial\nAnn\n\nbob  # friend\n'), new Set(['ann', 'bob']));
});
