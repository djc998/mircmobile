// Usage counts: how many calls start and get answered each day, voice and
// video apart. Only numbers per day are kept: nothing about who called whom,
// no IP addresses, no call links. Read them at GET /admin/stats.
//
// One CallStats Durable Object holds every count, so increments never race.

/** How many days /admin/stats shows. */
export const STATS_DAYS = 30;

const FIELDS = ['voiceStarted', 'videoStarted', 'voiceAnswered', 'videoAnswered'];

/** `2026-11-28` for a time in ms (UTC). */
export function dayOf(now) {
  return new Date(now).toISOString().slice(0, 10);
}

/**
 * Adds one to a count. Never throws: a call must not fail because of its
 * statistics.
 */
export async function countCall(env, { video, answered = false, now = Date.now() }) {
  if (!env?.STATS) return;
  const field = `${video ? 'video' : 'voice'}${answered ? 'Answered' : 'Started'}`;
  try {
    const stub = env.STATS.get(env.STATS.idFromName('all'));
    await stub.fetch(
      new Request('https://stats/add', {
        method: 'POST',
        body: JSON.stringify({ day: dayOf(now), field }),
      }),
    );
  } catch (e) {
    console.error(e);
  }
}

/** The last [days] days, newest first, and the totals over them. */
export async function readStats(env, now = Date.now(), days = STATS_DAYS) {
  if (!env?.STATS) return null;
  const stub = env.STATS.get(env.STATS.idFromName('all'));
  const res = await stub.fetch(
    new Request(`https://stats/read?now=${now}&days=${days}`),
  );
  return res.json();
}

function emptyDay(day) {
  return { day, ...Object.fromEntries(FIELDS.map((f) => [f, 0])) };
}

export class CallStats {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname === '/add' && request.method === 'POST') {
      const { day, field } = await request.json();
      if (!FIELDS.includes(field) || !/^\d{4}-\d{2}-\d{2}$/.test(day)) {
        return new Response('bad', { status: 400 });
      }
      const key = `day:${day}`;
      const counts = (await this.ctx.storage.get(key)) ?? emptyDay(day);
      counts[field] = (counts[field] ?? 0) + 1;
      await this.ctx.storage.put(key, counts);
      return new Response('ok');
    }
    if (url.pathname === '/read') {
      const now = Number(url.searchParams.get('now')) || Date.now();
      const days = Math.min(Number(url.searchParams.get('days')) || STATS_DAYS, 366);
      const list = [];
      for (let i = 0; i < days; i++) {
        const day = dayOf(now - i * 86400000);
        list.push((await this.ctx.storage.get(`day:${day}`)) ?? emptyDay(day));
      }
      const totals = Object.fromEntries(
        FIELDS.map((f) => [f, list.reduce((sum, d) => sum + (d[f] ?? 0), 0)]),
      );
      return new Response(JSON.stringify({ days: list, totals }), {
        headers: { 'content-type': 'application/json' },
      });
    }
    return new Response('Not found', { status: 404 });
  }
}
