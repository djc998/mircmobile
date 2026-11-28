// Web Push, receiving end: subscription keys, decryption (RFC 8291, the
// "aes128gcm" content coding of RFC 8188) and the sender's VAPID signature
// (RFC 8292). Only Node's own crypto.
import crypto from 'node:crypto';

export const b64url = {
  encode: (buf) => Buffer.from(buf).toString('base64url'),
  decode: (s) => Buffer.from(s.replace(/\s+/g, ''), 'base64url'),
};

/** A new subscription: a P-256 key pair and a 16-byte auth secret. */
export function newSubscriptionKeys() {
  const ecdh = crypto.createECDH('prime256v1');
  ecdh.generateKeys();
  return {
    privateKey: b64url.encode(ecdh.getPrivateKey()),
    publicKey: b64url.encode(ecdh.getPublicKey()), // 65 bytes, uncompressed
    auth: b64url.encode(crypto.randomBytes(16)),
  };
}

function hkdf(ikm, salt, info, length) {
  return Buffer.from(crypto.hkdfSync('sha256', ikm, salt, info, length));
}

/**
 * Decrypts a Web Push body for the subscription [keys]
 * ({privateKey, publicKey, auth}, base64url). Throws on anything wrong.
 */
export function decrypt(body, keys) {
  body = Buffer.from(body);
  if (body.length < 21) throw new Error('Too short');
  const salt = body.subarray(0, 16);
  const recordSize = body.readUInt32BE(16);
  const idLength = body[20];
  const senderPublic = body.subarray(21, 21 + idLength);
  const records = body.subarray(21 + idLength);
  if (idLength !== 65 || recordSize < 18) throw new Error('Bad header');
  // One record is plenty: an IRC line is at most a few hundred bytes.
  if (records.length > recordSize || records.length < 17) {
    throw new Error('Unexpected record layout');
  }

  const ecdh = crypto.createECDH('prime256v1');
  ecdh.setPrivateKey(b64url.decode(keys.privateKey));
  const uaPublic = b64url.decode(keys.publicKey);
  const secret = ecdh.computeSecret(senderPublic);
  const keyInfo = Buffer.concat([Buffer.from('WebPush: info\0'), uaPublic, senderPublic]);
  const ikm = hkdf(secret, b64url.decode(keys.auth), keyInfo, 32);
  const cek = hkdf(ikm, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16);
  const nonce = hkdf(ikm, salt, Buffer.from('Content-Encoding: nonce\0'), 12);

  const decipher = crypto.createDecipheriv('aes-128-gcm', cek, nonce);
  decipher.setAuthTag(records.subarray(records.length - 16));
  const padded = Buffer.concat([
    decipher.update(records.subarray(0, records.length - 16)),
    decipher.final(),
  ]);
  // The last record ends with 0x02, then zero or more 0x00 of padding.
  let end = padded.length - 1;
  while (end >= 0 && padded[end] === 0) end--;
  if (end < 0 || padded[end] !== 2) throw new Error('Bad padding');
  return padded.subarray(0, end);
}

/** Splits `vapid t=<jwt>, k=<key>` into {token, key}, or null. */
export function parseVapid(header) {
  const m = /^vapid\s+(.*)$/i.exec(header ?? '');
  if (!m) return null;
  const parts = Object.fromEntries(
    m[1].split(',').map((p) => {
      const i = p.indexOf('=');
      return [p.slice(0, i).trim(), p.slice(i + 1).trim()];
    }),
  );
  return parts.t && parts.k ? { token: parts.t, key: parts.k } : null;
}

function publicKeyFromRaw(raw) {
  if (raw.length !== 65 || raw[0] !== 4) throw new Error('Bad key');
  return crypto.createPublicKey({
    key: {
      kty: 'EC',
      crv: 'P-256',
      x: b64url.encode(raw.subarray(1, 33)),
      y: b64url.encode(raw.subarray(33)),
    },
    format: 'jwk',
  });
}

/**
 * Whether [header] (the Authorization header) is a valid VAPID signature by
 * one of [allowedKeys] (base64url public keys), for [audience]
 * (https://push.example.com), not expired at [now] (ms).
 */
export function verifyVapid(header, { allowedKeys, audience, now = Date.now() }) {
  const vapid = parseVapid(header);
  if (!vapid) return false;
  const key = vapid.key.replace(/=+$/, '');
  if (!allowedKeys.some((k) => k.replace(/=+$/, '') === key)) return false;
  const [h, p, s] = vapid.token.split('.');
  if (!h || !p || !s) return false;
  try {
    const head = JSON.parse(b64url.decode(h).toString());
    const claims = JSON.parse(b64url.decode(p).toString());
    if (head.alg !== 'ES256') return false;
    if (claims.aud !== audience) return false;
    if (typeof claims.exp !== 'number' || claims.exp * 1000 < now) return false;
    return crypto.verify(
      'sha256',
      Buffer.from(`${h}.${p}`),
      { key: publicKeyFromRaw(b64url.decode(key)), dsaEncoding: 'ieee-p1363' },
      b64url.decode(s),
    );
  } catch {
    return false;
  }
}
