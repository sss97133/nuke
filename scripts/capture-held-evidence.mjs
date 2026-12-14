// Operator-only extension of capture-sessions. No suggestion or filing writer.
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

export function queryFor(args) {
  const { values: v } = parseArgs({ args, options: {
    'held-evidence': { type: 'boolean' }, 'user-id': { type: 'string' },
    'arrived-utc': { type: 'string' }, hour: { type: 'string' }, 'save-private': { type: 'boolean' },
  } });
  const user = v['user-id'], day = v['arrived-utc'];
  if (!v['held-evidence'] || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(user) ||
      !/^\d{4}-\d{2}-\d{2}$/.test(day) || (v.hour !== undefined && !/^([01]?\d|2[0-3])$/.test(v.hour))) {
    throw Error('Expected owner UUID, UTC date and optional hour');
  }
  const start = new Date(day + 'T00:00:00Z');
  if (start.toISOString().slice(0, 10) !== day) throw Error('Invalid date');
  start.setUTCHours(Number(v.hour ?? 0));
  const end = new Date(start.getTime() + (v.hour === undefined ? 24 : 1) * 3600000);
  const sql = readFileSync(new URL('./capture-held-evidence.sql', import.meta.url), 'utf8')
    .replace('__USER__', user).replace('__START__', start.toISOString()).replace('__END__', end.toISOString());
  return { sql, save: v['save-private'], window: [start.toISOString(), end.toISOString()] };
}

export function heldEvidence(args, query = sql => JSON.parse(execFileSync('bash',
  [fileURLToPath(new URL('./data/q.sh', import.meta.url)), sql], {
    timeout: 60000, maxBuffer: 8 * 1024 * 1024, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'],
  }))) {
  const { sql, save, window } = queryFor(args);
  const rows = query(sql);
  if (!Array.isArray(rows) || rows.length !== 1) throw Error('Source unavailable');
  const { checked_at, arrivals, held, ambiguous_review, frames } = rows[0];
  if (rows[0].configured !== true || !Number.isFinite(Date.parse(checked_at)) || ![arrivals, held, ambiguous_review].every(n => Number.isInteger(n) && n >= 0)
      || !Array.isArray(frames) || arrivals < held || held < frames.length + ambiguous_review) throw Error('Incomplete source');
  if (arrivals > 500) throw Error('Narrow the window');
  const count = test => frames.filter(test).length;
  const summary = {
    checked_at, window, arrivals, held, ambiguous_review, eligible: frames.length,
    other_exclusions: held - ambiguous_review - frames.length,
    no_matching_family: count(f => !f.matches),
    badge_frames: count(f => f.matches > 0),
    badge_and_make_frames: count(f => f.paired > 0),
    several_possible_vehicles: count(f => f.matches > 1),
    same_frame_pair_in_top_candidate: count(f => f.alternatives?.some(a => a.rank === 1 && a.make_lines.length)),
    no_badge_overlap_with_prior: count(f => f.prior_candidates.length && f.matches && !f.alternatives.some(a => a.candidate)),
    reviews_with_distinct_vin_readings: new Set(frames.filter(f => f.review_vin_variants > 1).map(f => f.review_id)).size,
    reviews_with_failed_checksum: new Set(frames.filter(f => f.review_checksum_failure).map(f => f.review_id)).size,
  };
  if (save) {
    const root = join(homedir(), 'nuke-logs');
    mkdirSync(root, { mode: 0o700, recursive: true });
    const output = join(mkdtempSync(join(root, 'capture-evidence-')), 'held.json');
    writeFileSync(output, JSON.stringify({ summary, frames }), { mode: 0o600, flag: 'wx' });
    console.error('Private packet saved in ~/nuke-logs/' + output.slice(root.length + 1));
  }
  return summary;
}
