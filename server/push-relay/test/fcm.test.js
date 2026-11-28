import { test } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { makeFcmSender } from '../src/fcm.js';

const { privateKey, publicKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const account = {
  project_id: 'ircage-test',
  client_email: 'relay@ircage-test.iam.gserviceaccount.com',
  token_uri: 'https://oauth2.googleapis.com/token',
  private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
};
const note = {
  title: 'sam',
  body: 'hi',
  thread: 'irc.ircage.com/sam',
  data: { network: 'irc.ircage.com', conversation: 'sam' },
};

function fakeGoogle(sendStatus = 200, sendText = '{}') {
  const calls = [];
  const fetch = async (url, init) => {
    calls.push({ url, init });
    if (url === account.token_uri) {
      return new Response(JSON.stringify({ access_token: 'tok', expires_in: 3600 }));
    }
    return new Response(sendText, { status: sendStatus });
  };
  return { calls, fetch };
}

test('signs in with the service account and sends the message', async () => {
  const google = fakeGoogle();
  const send = makeFcmSender(account, { fetch: google.fetch });
  assert.equal(await send('device-token', note), 'sent');
  assert.equal(await send('device-token', note), 'sent');

  // One sign-in for both (the access token is kept until it expires).
  const signIns = google.calls.filter((c) => c.url === account.token_uri);
  assert.equal(signIns.length, 1);
  const assertion = new URLSearchParams(signIns[0].init.body).get('assertion');
  const [h, p, s] = assertion.split('.');
  assert.ok(crypto.verify('sha256', Buffer.from(`${h}.${p}`), publicKey, Buffer.from(s, 'base64url')));
  const claims = JSON.parse(Buffer.from(p, 'base64url'));
  assert.equal(claims.iss, account.client_email);
  assert.equal(claims.scope, 'https://www.googleapis.com/auth/firebase.messaging');

  const sendCall = google.calls.find((c) => c.url.includes('messages:send'));
  assert.equal(
    sendCall.url,
    'https://fcm.googleapis.com/v1/projects/ircage-test/messages:send',
  );
  assert.equal(sendCall.init.headers.authorization, 'Bearer tok');
  const { message } = JSON.parse(sendCall.init.body);
  assert.equal(message.token, 'device-token');
  assert.deepEqual(message.notification, { title: 'sam', body: 'hi' });
  assert.equal(message.apns.payload.aps['thread-id'], 'irc.ircage.com/sam');
  assert.equal(message.android.notification.channel_id, 'messages');
  assert.equal(message.data.conversation, 'sam');
});

test('an uninstalled app is reported as gone', async () => {
  const google = fakeGoogle(404, '{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}');
  assert.equal(await makeFcmSender(account, { fetch: google.fetch })('t', note), 'gone');
  const other = fakeGoogle(500, 'oops');
  assert.equal(await makeFcmSender(account, { fetch: other.fetch })('t', note), 'failed');
});
