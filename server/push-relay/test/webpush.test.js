import { test } from 'node:test';
import assert from 'node:assert/strict';
import { b64url, decrypt, newSubscriptionKeys, verifyVapid } from '../src/webpush.js';
import { encrypt, vapidHeader, vapidKeyPair } from './sender.js';

test('decrypts the example in RFC 8291 (Section 5 and Appendix A)', () => {
  const keys = {
    privateKey: 'q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94',
    publicKey:
      'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4',
    auth: 'BTBZMqHH6r4Tts7J_aSIgg',
  };
  const header =
    'DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27ml' +
    'mlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8';
  const ciphertext =
    '8pfeW0KbunFT06SuDKoJH9Ql87S1QUrdirN6GcG7sFz1y1sqLgVi1VhjVkHsUoEsbI_0LpXMuGvnzQ';
  const body = Buffer.concat([b64url.decode(header), b64url.decode(ciphertext)]);
  assert.equal(decrypt(body, keys).toString(), 'When I grow up, I want to be a watermelon');
});

test('a fresh subscription round-trips; tampering is caught', () => {
  const keys = newSubscriptionKeys();
  const body = encrypt('hello there', { p256dh: keys.publicKey, auth: keys.auth });
  assert.equal(decrypt(body, keys).toString(), 'hello there');
  body[body.length - 1] ^= 1;
  assert.throws(() => decrypt(body, keys));
  const other = newSubscriptionKeys();
  assert.throws(() =>
    decrypt(encrypt('x', { p256dh: keys.publicKey, auth: keys.auth }), other),
  );
});

test('VAPID: only the IRC server key, for this relay, not expired', () => {
  const vapid = vapidKeyPair();
  const audience = 'https://push.ircage.com';
  const now = 1_800_000_000_000;
  const exp = now / 1000 + 3600;
  const ok = { allowedKeys: [vapid.publicKey], audience, now };
  assert.equal(verifyVapid(vapidHeader(vapid, audience, exp), ok), true);
  // Another key, another audience, expired, garbage.
  assert.equal(verifyVapid(vapidHeader(vapidKeyPair(), audience, exp), ok), false);
  assert.equal(verifyVapid(vapidHeader(vapid, 'https://evil.example', exp), ok), false);
  assert.equal(verifyVapid(vapidHeader(vapid, audience, now / 1000 - 1), ok), false);
  assert.equal(verifyVapid('Bearer x', ok), false);
  assert.equal(verifyVapid(undefined, ok), false);
  // A valid token presented with a different allowed key is refused.
  const forged = vapidHeader(vapidKeyPair(), audience, exp).replace(/k=.*/, `k=${vapid.publicKey}`);
  assert.equal(verifyVapid(forged, ok), false);
});
