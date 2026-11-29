// What a device doesn't want pushed: its muted rooms and private chats, and
// its quiet hours. The app keeps these itself and sends them on every
// connect and whenever they change (POST /v1/preferences); the IRC server
// knows nothing of them, so the relay drops those pushes.
//
//   {"muted": ["#room", "nick", ...],
//    "quiet": null | {"start": 1320, "end": 420, "utcOffset": -300}}
//
// start and end are minutes after local midnight (22:00 to 07:00 above);
// utcOffset is the device's offset from UTC in minutes, sent again on
// every connect, so a daylight-saving change is picked up then.

const MAX_MUTED = 500;
const MAX_NAME = 64;

/** The preferences in [body], checked; null when they aren't valid. */
export function readPreferences(body) {
  const muted = body?.muted ?? [];
  if (!Array.isArray(muted) || muted.length > MAX_MUTED) return null;
  const names = [];
  for (const name of muted) {
    if (typeof name !== 'string' || !name || name.length > MAX_NAME) return null;
    names.push(name.toLowerCase());
  }
  let quiet = null;
  if (body?.quiet != null) {
    const { start, end, utcOffset } = body.quiet;
    const minute = (v) => Number.isInteger(v) && v >= 0 && v < 1440;
    if (!minute(start) || !minute(end)) return null;
    if (!Number.isInteger(utcOffset) || Math.abs(utcOffset) > 14 * 60) return null;
    if (start !== end) quiet = { start, end, utcOffset };
  }
  return { muted: names, quiet };
}

/** Whether [conversation] (a room, or a private chat's nick) is quiet now. */
export function silenced(prefs, conversation, now) {
  if (!prefs) return false;
  if (prefs.muted?.includes(conversation.toLowerCase())) return true;
  const q = prefs.quiet;
  if (!q) return false;
  const utcMinutes = Math.floor(now / 60_000) % 1440;
  const local = (((utcMinutes + q.utcOffset) % 1440) + 1440) % 1440;
  return q.start < q.end
    ? local >= q.start && local < q.end
    : local >= q.start || local < q.end; // past midnight
}
