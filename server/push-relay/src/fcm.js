// Sends notifications through Firebase Cloud Messaging (HTTP v1), which
// delivers to Android directly and to iPhones and iPads through Apple.
// Signs in with a Google service account (the JSON key from the Firebase
// console); only Node's own crypto, no Google libraries.
import crypto from 'node:crypto';

const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';

export function makeFcmSender(serviceAccount, { fetch = globalThis.fetch, now = () => Date.now() } = {}) {
  let cached = null; // { token, expiresAt }

  async function accessToken() {
    if (cached && cached.expiresAt - 60_000 > now()) return cached.token;
    const iat = Math.floor(now() / 1000);
    const enc = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
    const unsigned = `${enc({ alg: 'RS256', typ: 'JWT' })}.${enc({
      iss: serviceAccount.client_email,
      scope: SCOPE,
      aud: serviceAccount.token_uri,
      iat,
      exp: iat + 3600,
    })}`;
    const signature = crypto
      .sign('sha256', Buffer.from(unsigned), serviceAccount.private_key)
      .toString('base64url');
    const res = await fetch(serviceAccount.token_uri, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        assertion: `${unsigned}.${signature}`,
      }),
    });
    if (!res.ok) throw new Error(`Google sign-in failed: ${res.status}`);
    const body = await res.json();
    cached = { token: body.access_token, expiresAt: now() + body.expires_in * 1000 };
    return cached.token;
  }

  /**
   * Sends [note] ({title, body, thread, data}) to the device [token].
   * Returns 'sent', 'gone' (the app was uninstalled or the token changed)
   * or 'failed'.
   */
  return async function send(token, note) {
    const message = {
      token,
      notification: { title: note.title, body: note.body },
      data: Object.fromEntries(Object.entries(note.data).map(([k, v]) => [k, String(v)])),
      android: {
        priority: 'high',
        notification: { channel_id: 'messages', tag: note.thread },
      },
      apns: {
        headers: { 'apns-priority': '10' },
        payload: { aps: { sound: 'default', 'thread-id': note.thread } },
      },
    };
    const res = await fetch(
      `https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`,
      {
        method: 'POST',
        headers: {
          authorization: `Bearer ${await accessToken()}`,
          'content-type': 'application/json',
        },
        body: JSON.stringify({ message }),
      },
    );
    if (res.ok) return 'sent';
    const text = await res.text().catch(() => '');
    if (res.status === 404 || text.includes('UNREGISTERED')) return 'gone';
    console.error(`FCM ${res.status}: ${text.slice(0, 300)}`);
    return 'failed';
  };
}
