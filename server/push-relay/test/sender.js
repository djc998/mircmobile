// The sending side, as the IRC server does it: encrypt (RFC 8291) and sign
// (VAPID, RFC 8292). Only for tests.
import crypto from 'node:crypto';
import { b64url } from '../src/webpush.js';

export function vapidKeyPair() {
  const ecdh = crypto.createECDH('prime256v1');
  ecdh.generateKeys();
  const pub = ecdh.getPublicKey();
  const privateKey = crypto.createPrivateKey({
    key: {
      kty: 'EC',
      crv: 'P-256',
      x: b64url.encode(pub.subarray(1, 33)),
      y: b64url.encode(pub.subarray(33)),
      d: b64url.encode(ecdh.getPrivateKey()),
    },
    format: 'jwk',
  });
  return { publicKey: b64url.encode(pub), privateKey };
}

export function vapidHeader({ publicKey, privateKey }, audience, exp) {
  const enc = (o) => b64url.encode(Buffer.from(JSON.stringify(o)));
  const unsigned = `${enc({ typ: 'JWT', alg: 'ES256' })}.${enc({
    aud: audience,
    exp,
    sub: 'https://ircage.com/',
  })}`;
  const sig = crypto.sign('sha256', Buffer.from(unsigned), {
    key: privateKey,
    dsaEncoding: 'ieee-p1363',
  });
  return `vapid t=${unsigned}.${b64url.encode(sig)}, k=${publicKey}`;
}

export function encrypt(plaintext, { p256dh, auth }, recordSize = 2048) {
  const sender = crypto.createECDH('prime256v1');
  sender.generateKeys();
  const senderPublic = sender.getPublicKey();
  const uaPublic = b64url.decode(p256dh);
  const secret = sender.computeSecret(uaPublic);
  const salt = crypto.randomBytes(16);
  const hkdf = (ikm, s, info, n) => Buffer.from(crypto.hkdfSync('sha256', ikm, s, info, n));
  const ikm = hkdf(
    secret,
    b64url.decode(auth),
    Buffer.concat([Buffer.from('WebPush: info\0'), uaPublic, senderPublic]),
    32,
  );
  const cek = hkdf(ikm, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16);
  const nonce = hkdf(ikm, salt, Buffer.from('Content-Encoding: nonce\0'), 12);
  const cipher = crypto.createCipheriv('aes-128-gcm', cek, nonce);
  const body = Buffer.concat([
    cipher.update(Buffer.concat([Buffer.from(plaintext), Buffer.from([2])])),
    cipher.final(),
    cipher.getAuthTag(),
  ]);
  const header = Buffer.alloc(21);
  salt.copy(header);
  header.writeUInt32BE(recordSize, 16);
  header[20] = 65;
  return Buffer.concat([header, senderPublic, body]);
}
