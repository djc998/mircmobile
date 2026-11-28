// Turns GET /admin/stats JSON (from stdin) into a table, newest day first.
// Days with no calls are left out; totals are over all 30 days.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

export function formatStats(stats) {
  const row = (label, d) =>
    [
      label.padEnd(12),
      String(d.voiceStarted).padStart(7),
      String(d.voiceAnswered).padStart(9),
      String(d.videoStarted).padStart(7),
      String(d.videoAnswered).padStart(9),
    ].join('  ');
  const busy = stats.days.filter(
    (d) => d.voiceStarted + d.voiceAnswered + d.videoStarted + d.videoAnswered > 0,
  );
  const lines = [
    `${''.padEnd(12)}  ${'Voice'.padStart(7)}  ${''.padStart(9)}  ${'Video'.padStart(7)}`,
    `${'Day'.padEnd(12)}  ${'started'.padStart(7)}  ${'answered'.padStart(9)}  ${'started'.padStart(7)}  ${'answered'.padStart(9)}`,
    ...busy.map((d) => row(d.day, d)),
  ];
  if (!busy.length) lines.push(`No calls in the last ${stats.days.length} days.`);
  lines.push(row(`${stats.days.length} days`, stats.totals));
  return lines.join('\n');
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  console.log(formatStats(JSON.parse(readFileSync(0, 'utf8'))));
}
