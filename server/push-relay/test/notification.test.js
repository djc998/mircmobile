import { test } from 'node:test';
import assert from 'node:assert/strict';
import { notificationFor, parseLine } from '../src/notification.js';

const network = 'irc.ircage.com';

test('a private message shows the sender and opens their chat', () => {
  const n = notificationFor(
    '@time=2026-11-28T21:00:00.000Z;msgid=abc;account=sam :sam!u@h PRIVMSG djc998 :hey, around?',
    { network },
  );
  assert.equal(n.title, 'sam');
  assert.equal(n.body, 'hey, around?');
  assert.deepEqual(n.data, {
    network,
    conversation: 'sam',
    sender: 'sam',
    msgid: 'abc',
    time: '2026-11-28T21:00:00.000Z',
  });
  assert.equal(n.thread, 'irc.ircage.com/sam');
});

test('a mention in a room names the room; colours and /me', () => {
  const n = notificationFor(':ann!a@h PRIVMSG #IRCage :\x0304djc998\x03: \x02look\x02', { network });
  assert.equal(n.title, 'ann in #IRCage');
  assert.equal(n.body, 'djc998: look');
  assert.equal(n.data.conversation, '#IRCage');
  assert.equal(n.thread, 'irc.ircage.com/#ircage');
  assert.equal(
    notificationFor(':ann!a@h PRIVMSG djc998 :\x01ACTION waves\x01', { network }).body,
    '* ann waves',
  );
});

test('other CTCP and non-messages show nothing; long text is cut', () => {
  assert.equal(notificationFor(':ann!a@h PRIVMSG djc998 :\x01VERSION\x01', { network }), null);
  assert.equal(notificationFor(':ann!a@h MARKREAD #x timestamp=1', { network }), null);
  const long = notificationFor(`:ann!a@h PRIVMSG djc998 :${'a'.repeat(500)}`, { network });
  assert.equal(long.body.length, 240);
  assert.ok(long.body.endsWith('…'));
});

test('tags are unescaped', () => {
  assert.deepEqual(parseLine('@a=x\\sy\\:z;b :n!u@h PING').tags, { a: 'x y;z', b: '' });
});
