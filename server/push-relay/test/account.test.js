import { test } from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { createAccountHelp } from '../src/account.js';
import { askNickServ, parse } from '../src/nickserv.js';

const base = 'https://push.ircage.com';

// NickServ as Ergo 2.19.1 answers (irc/nickserv.go).
function fakeNickServ(replies) {
  const asked = [];
  const ask = async (command) => {
    asked.push(command);
    const word = command.split(' ')[0];
    const reply = replies[word];
    if (reply instanceof Error) throw reply;
    return typeof reply === 'function' ? reply(command) : reply;
  };
  return { asked, handle: createAccountHelp({ ask }) };
}

async function call(handle, method, path, body, address = '1.2.3.4') {
  const request = new Request(`${base}${path}`, {
    method,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const response = await handle(request, new URL(request.url), address);
  return { status: response.status, body: await response.json() };
}

test('a reset email is asked for', async () => {
  const { asked, handle } = fakeNickServ({ SENDPASS: 'Successfully sent password reset email' });
  const r = await call(handle, 'POST', '/v1/account/reset', { account: 'ann' });
  assert.deepEqual(r, { status: 200, body: { result: 'sent' } });
  assert.deepEqual(asked, ['SENDPASS ann']);
});

test("the reset's other answers", async () => {
  for (const [reply, result] of [
    ['Account does not exist', 'unknown'],
    ['Account is not yet verified', 'unconfirmed'],
    ['That account is not associated with an email address', 'no-email'],
    ['Try again later', 'later'],
    ['An error occurred', 'failed'],
  ]) {
    const { handle } = fakeNickServ({ SENDPASS: reply });
    const r = await call(handle, 'POST', '/v1/account/reset', { account: 'ann' });
    assert.equal(r.body.result, result, reply);
  }
  const { handle } = fakeNickServ({ SENDPASS: new Error('down') });
  assert.equal((await call(handle, 'POST', '/v1/account/reset', { account: 'ann' })).status, 502);
});

test('nothing but a name reaches NickServ', async () => {
  const { asked, handle } = fakeNickServ({});
  for (const account of ['ann bob', 'ann\r\nQUIT', '', '1ann', 'a'.repeat(33)]) {
    const r = await call(handle, 'POST', '/v1/account/reset', { account });
    assert.equal(r.status, 400, JSON.stringify(account));
  }
  assert.equal((await call(handle, 'POST', '/v1/account/reset', 'nope')).status, 400);
  for (const code of ['', 'a b', 'abc\r\n']) {
    const r = await call(handle, 'POST', '/v1/account/reset/confirm', {
      account: 'ann',
      code,
      password: 'longenough',
    });
    assert.equal(r.status, 400, JSON.stringify(code));
  }
  assert.deepEqual(asked, []);
});

test('the new password is set with the emailed code', async () => {
  const { asked, handle } = fakeNickServ({
    RESETPASS: (c) =>
      c.includes(' rightcode ') ? 'Successfully reset account password' : 'Code did not match',
  });
  const ok = await call(handle, 'POST', '/v1/account/reset/confirm', {
    account: 'ann',
    code: 'rightcode',
    password: 'new-password',
  });
  assert.deepEqual(ok.body, { result: 'done' });
  assert.deepEqual(asked, ['RESETPASS ann rightcode new-password']);
  const wrong = await call(handle, 'POST', '/v1/account/reset/confirm', {
    account: 'ann',
    code: 'wrongcode',
    password: 'new-password',
  });
  assert.deepEqual(wrong.body, { result: 'wrong-code' });
});

test('a password with a space, or too short, never reaches NickServ', async () => {
  const { asked, handle } = fakeNickServ({});
  for (const password of ['two words', 'short', 'tab\there1']) {
    const r = await call(handle, 'POST', '/v1/account/reset/confirm', {
      account: 'ann',
      code: 'rightcode',
      password,
    });
    assert.deepEqual(r.body, { result: 'bad-password' }, password);
  }
  assert.deepEqual(asked, []);
});

test('is a name taken?', async () => {
  const { handle } = fakeNickServ({
    INFO: (c) => (c === 'INFO ann' ? 'Account: ann' : 'That nickname is not registered'),
  });
  assert.deepEqual((await call(handle, 'GET', '/v1/account/available?name=ann')).body, {
    available: false,
  });
  assert.deepEqual((await call(handle, 'GET', '/v1/account/available?name=newbie')).body, {
    available: true,
  });
  assert.equal((await call(handle, 'GET', '/v1/account/available?name=a%20b')).status, 400);
});

test('reset requests are limited per address', async () => {
  const { handle } = fakeNickServ({ SENDPASS: 'Try again later' });
  let last;
  for (let i = 0; i < 11; i++) {
    last = await call(handle, 'POST', '/v1/account/reset', { account: 'ann' }, '9.9.9.9');
  }
  assert.equal(last.status, 429);
  const other = await call(handle, 'POST', '/v1/account/reset', { account: 'ann' }, '8.8.8.8');
  assert.equal(other.status, 200);
});

test('other paths are not handled here', () => {
  const { handle } = fakeNickServ({});
  const request = new Request(`${base}/v1/register`, { method: 'POST' });
  assert.equal(handle(request, new URL(request.url), 'x'), null);
});

test('parse reads IRC lines', () => {
  assert.deepEqual(parse('@time=x :NickServ!NickServ@localhost NOTICE relay1 :Account: ann'), {
    source: 'NickServ!NickServ@localhost',
    command: 'NOTICE',
    params: ['relay1', 'Account: ann'],
  });
  assert.deepEqual(parse('PING :abc'), { source: null, command: 'PING', params: ['abc'] });
});

test('askNickServ connects, asks once welcomed, and returns the first reply', async () => {
  const lines = [];
  let fromServer = false;
  const server = net.createServer((socket) => {
    let nick;
    socket.on('error', () => {}); // the helper hangs up at once
    socket.setEncoding('utf8');
    socket.on('data', (chunk) => {
      for (const line of chunk.split('\r\n').filter(Boolean)) {
        lines.push(line);
        if (line.startsWith('NICK ')) nick = line.slice(5);
        if (line.startsWith('USER ')) {
          // A notice before the welcome isn't the answer.
          socket.write(`:irc.test NOTICE ${nick} :*** Looking up your hostname\r\n`);
          socket.write(`PING :x\r\n:irc.test 001 ${nick} :Welcome\r\n`);
        }
        if (line.startsWith('PRIVMSG NickServ') && fromServer) {
          socket.write(`:irc.test NOTICE ${nick} :Try again later\r\n`);
        } else if (line.startsWith('PRIVMSG NickServ')) {
          socket.write(`:NickServ!NickServ@localhost NOTICE ${nick} :Account: ann\r\n`);
          socket.write(`:NickServ!NickServ@localhost NOTICE ${nick} :Registered at: ...\r\n`);
        }
      }
    });
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  try {
    const reply = await askNickServ('INFO ann', { port: server.address().port, timeout: 2000 });
    assert.equal(reply, 'Account: ann');
    // Ergo answers SENDPASS and RESETPASS from the server's own name.
    fromServer = true;
    assert.equal(await askNickServ('SENDPASS ann', { port: server.address().port }), 'Try again later');
    assert.ok(lines.includes('PONG :x'));
    assert.ok(lines.includes('PRIVMSG NickServ :INFO ann'));
    await assert.rejects(askNickServ('INFO ann', { port: 1, timeout: 2000 }));
  } finally {
    server.close();
  }
});
