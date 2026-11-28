// Call statistics: counts per day, voice and video, read by the admin.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { route } from '../src/index.js';
import { CallStats, countCall, dayOf } from '../src/stats.js';

function statsNamespace() {
  const data = new Map();
  const ctx = {
    storage: {
      get: async (k) => structuredClone(data.get(k)),
      put: async (k, v) => void data.set(k, structuredClone(v)),
    },
  };
  const object = new CallStats(ctx, {});
  return { data, idFromName: (n) => n, get: () => ({ fetch: (r) => object.fetch(r) }) };
}

const DAY = 86400000;
const now = Date.UTC(2026, 10, 28, 12);
const admin = (e, token = 'adm') =>
  route(
    new Request('https://pics.test/admin/stats', {
      headers: token ? { authorization: `Bearer ${token}` } : {},
    }),
    e,
  );

test('counts calls per day, voice and video apart', async () => {
  const STATS = statsNamespace();
  const e = { STATS };
  await countCall(e, { video: true, now });
  await countCall(e, { video: true, now });
  await countCall(e, { video: true, answered: true, now });
  await countCall(e, { video: false, now: now - DAY });
  const stats = await (
    await STATS.get().fetch(new Request(`https://stats/read?now=${now}&days=3`))
  ).json();
  assert.equal(stats.days.length, 3);
  assert.deepEqual(stats.days[0], {
    day: '2026-11-28',
    voiceStarted: 0,
    videoStarted: 2,
    voiceAnswered: 0,
    videoAnswered: 1,
  });
  assert.equal(stats.days[1].day, '2026-11-27');
  assert.equal(stats.days[1].voiceStarted, 1);
  assert.equal(stats.days[2].voiceStarted, 0);
  assert.deepEqual(stats.totals, {
    voiceStarted: 1,
    videoStarted: 2,
    voiceAnswered: 0,
    videoAnswered: 1,
  });
  // Only counts: nothing else is stored.
  assert.deepEqual([...STATS.data.keys()].sort(), ['day:2026-11-27', 'day:2026-11-28']);
});

test('counting never breaks a call', async () => {
  await countCall({}, { video: true });
  const broken = { STATS: { idFromName: () => 'x', get: () => ({ fetch: () => Promise.reject(new Error('down')) }) } };
  await countCall(broken, { video: false });
});

test('/admin/stats needs the admin token', async () => {
  const e = { STATS: statsNamespace(), ADMIN_TOKEN: 'adm' };
  assert.equal((await admin(e, null)).status, 401);
  assert.equal((await admin(e, 'wrong')).status, 401);
  await countCall(e, { video: false });
  const res = await admin(e);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.days.length, 30);
  assert.equal(body.days[0].day, dayOf(Date.now()));
  assert.equal(body.totals.voiceStarted, 1);
});

test('rejects unknown counts', async () => {
  const STATS = statsNamespace();
  const res = await STATS.get().fetch(
    new Request('https://stats/add', {
      method: 'POST',
      body: JSON.stringify({ day: '2026-11-28', field: 'who' }),
    }),
  );
  assert.equal(res.status, 400);
});

test('the stats table shows busy days and totals', async () => {
  const { formatStats } = await import('../tools/format-stats.js');
  const zero = { voiceStarted: 0, voiceAnswered: 0, videoStarted: 0, videoAnswered: 0 };
  const text = formatStats({
    days: [
      { day: '2026-11-28', ...zero, videoStarted: 3, videoAnswered: 2 },
      { day: '2026-11-27', ...zero },
    ],
    totals: { ...zero, videoStarted: 3, videoAnswered: 2 },
  });
  assert.match(text, /2026-11-28 +0 +0 +3 +2/);
  assert.doesNotMatch(text, /2026-11-27/);
  assert.match(text, /2 days +0 +0 +3 +2/);
});
