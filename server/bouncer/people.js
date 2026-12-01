// Who is who on the bouncer: the IRC networks see uid<number> and an IPv6
// address, which are both soju's user number.

const toBig = (groups) => groups.reduce((n, g) => (n << 16n) | BigInt(`0x${g}`), 0n);

/** An IPv6 address as a number; null when it isn't one. */
export function parseIPv6(text) {
  const t = text.toLowerCase().replace(/^\[|\]$/g, '');
  if (!/^[0-9a-f:]+$/.test(t) || !t.includes(':')) return null;
  const halves = t.split('::');
  if (halves.length > 2) return null;
  const parts = halves.map((h) => (h ? h.split(':') : []));
  const missing = 8 - parts[0].length - (parts[1]?.length ?? 0);
  if (halves.length === 2 ? missing < 1 : missing !== 0) return null;
  const groups = halves.length === 2 ? [...parts[0], ...Array(missing).fill('0'), ...parts[1]] : parts[0];
  return groups.every((g) => /^[0-9a-f]{1,4}$/.test(g)) ? toBig(groups) : null;
}

export function formatIPv6(n) {
  const groups = [];
  for (let i = 0; i < 8; i++) groups.unshift(((n >> BigInt(16 * i)) & 0xffffn).toString(16));
  // The longest run of zeros, as the networks print it.
  const runs = [...groups.join(':').matchAll(/(?:^|:)(0(?::0)+)(?=:|$)/g)].sort((a, b) => b[1].length - a[1].length);
  if (!runs.length) return groups.join(':');
  const text = groups.join(':');
  const start = text.indexOf(runs[0][1], runs[0].index);
  return `${text.slice(0, start).replace(/:$/, '')}::${text.slice(start + runs[0][1].length).replace(/^:/, '')}`;
}

/** soju gives user N the Nth address after the range's first one. */
export function addressOf(id, range) {
  const base = parseIPv6(range.split('/')[0]);
  return formatIPv6(base + BigInt(id) + 1n);
}

/**
 * The user number in [text]: uid42, ~uid42, a whole nick!~uid42@host, or an
 * address in [range]; null when there's none.
 */
export function userNumber(text, range) {
  const uid = /(?:^|[!~])uid(\d{1,10})(?:@|$)/i.exec(text.trim());
  if (uid) return Number(uid[1]);
  const address = parseIPv6(text.trim().replace(/^.*@/, ''));
  if (address === null || !range) return null;
  const [first, bits] = range.split('/');
  const size = 1n << (128n - BigInt(bits));
  const n = address - parseIPv6(first) - 1n;
  return n > 0n && n < size - 1n && n <= BigInt(Number.MAX_SAFE_INTEGER) ? Number(n) : null;
}
