import { projectCoverage, projectMethod, readAssessment } from './projectBoard.js';

// Public inputs only. The client and the web cache read the same
// existing boards. Never accept a table, filter or viewer from the URL.
export const discoveryRequests = {
  projects: { rpc: 'classified_ask_finds', body: {
    p_low_ask: false, p_ebay_private: false, p_hours: 72, p_min_taste: null,
    p_sort: 'projects', p_limit: 200, p_offset: 0,
  } },
  auctions: { rpc: 'market_pulse_live', body: {} },
  classifieds: { rpc: 'classified_ask_finds', body: {
    p_low_ask: true, p_ebay_private: false, p_hours: 72, p_min_taste: null,
    p_sort: 'newest', p_limit: 160, p_offset: 0,
  } },
} as const;
export type Pool = keyof typeof discoveryRequests;

export function titleFacts(title: string) {
  const held = title.match(/^(\d{1,2})-Years-(Family-)?Owned\b/i);
  const years = Number(held?.[1] || 0);
  const family = !!held?.[2] || /^(?:One|Single)-Family-Owned\b/i.test(title);
  const original = /^(?:Original-Owner|One-Owner)\b/i.test(title);
  const project = /\bProject\b/i.test(title);
  const miles = title.match(/(?:^|\s)([1-9]\d{0,2}|[1-9],\d{3})-Mile\b/i)?.[1];
  return { years, family, original, project, miles };
}

type RecordFields = Record<string, unknown>;
function pick(obj: unknown, fields: string[]) {
  if (!obj || typeof obj !== 'object') return null;
  const data = obj as RecordFields;
  return Object.fromEntries(fields.map(key => [key, data[key]]));
}

const adFields = [
  'seller_type', 'low_ask_until', 'witnessed_at', 'live_until', 'price_kind', 'event_id', 'vehicle_id',
  'source', 'url', 'asking_price', 'first_seen_at', 'posted_at', 'year', 'make', 'model', 'drivetrain',
  'mileage', 'image', 'listing_mileage', 'odometer', 'title_status', 'observation_id', 'condition', 'city', 'region',
];
const projectFields = [
  'vehicle_id', 'event_id', 'observation_id', 'source', 'url', 'asking_price', 'price_kind',
  'year', 'make', 'model', 'image', 'city', 'region', 'first_seen_at', 'witnessed_at', 'posted_at', 'live_until',
];
const sampleFields = ['year_from', 'year_to', 'n', 'thin', 'p25', 'p50', 'p75', 'at_or_below', 'as_of', 'by_source'];

function publicAd(row: RecordFields) {
  const position = row.position as RecordFields | undefined;
  return { ...pick(row, adFields), position: !position ? null : {
    ...pick(position, ['basis', 'family', 'family_id']),
    asked: pick(position.asked, sampleFields),
    sold: pick(position.sold, [...sampleFields, 'first_on', 'last_on', 'recency']),
  } };
}

export function publicBoard(pool: Pool, raw: RecordFields, now: number) {
  if (pool === 'projects') {
    if (raw.method !== projectMethod || !Array.isArray(raw.rows) || raw.window_hours !== 72 ||
        typeof raw.as_of !== 'string' || !Number.isFinite(Date.parse(raw.as_of))) throw Error('Missing project board');
    const coverage = projectCoverage(raw.coverage);
    if (raw.rows.length !== Math.min(coverage.matching, 200)) throw Error('Incomplete project board');
    const rows = raw.rows.map(row => {
      const project = readAssessment(row?.project);
      if (!project) throw Error('Invalid project');
      return { ...pick(row, projectFields), project };
    });
    return { as_of: raw.as_of, method: projectMethod, coverage, rows };
  }
  if (pool === 'classifieds') {
    if (!Array.isArray(raw.rows) || typeof raw.as_of !== 'string' || !Number.isFinite(Date.parse(raw.as_of))) {
      throw Error('Missing classified board');
    }
    return { as_of: raw.as_of, rows: raw.rows.slice(0, 160).map(publicAd) };
  }
  if (!Array.isArray(raw.auctions) || typeof raw.synced_at !== 'string' || !Number.isFinite(Date.parse(raw.synced_at)) ||
      !Array.isArray(raw.columns) ||
      raw.columns[5] !== 'ends_at' || raw.columns[11] !== 'title') throw Error('Missing auction board');
  // Keep the original positional schema for the market decoder. Drop
  // unrelated lots and leave a margin around the rolling one-day boundary.
  const auctions = raw.auctions.filter(row => {
    if (!Array.isArray(row) || typeof row[11] !== 'string' || Date.parse(row[5]) <= now) return false;
    const t = titleFacts(row[11]);
    return t.family || t.original || t.project || t.years >= 20 || t.miles || Date.parse(row[5]) - now <= 25 * 3600_000;
  }).map(row => row.slice(0, 17));
  return { synced_at: raw.synced_at, columns: raw.columns.slice(0, 17), auctions };
}
