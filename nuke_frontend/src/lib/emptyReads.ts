/**
 * A car page asks some 66 things of the database at once, and about four in ten come back empty. vehicle_has says in one read which tables hold
 * anything about the car for this person; for the first seconds of a page load the others are answered here, with the empty list they would give.
 *
 * Only a page that announces a car (expectCar) is affected. A failed or slow vehicle_has, a write, or the end of the window: every read goes out.
 */
const TABLES = new Set([
  'analysis_signals', 'auction_events', 'auction_events_canonical', 'build_activity_snapshots',
  'image_sets', 'ownership_verifications', 'receipts_public_summary', 'vehicle_build_manifest',
  'vehicle_comments_unified', 'vehicle_condition_scores', 'vehicle_documents', 'vehicle_listings',
  'vehicle_valuations', 'vehicle_wiring_overlays',
]);
const WINDOW_MS = 5000, PATIENCE_MS = 1200;
type Has = Promise<Set<string> | null>;
const cars = new Map<string, { has: Has; until: number }>();

/** Called once per car when its page opens. ask runs vehicle_has; anything but a list of names means "ask everything". */
export function expectCar(vehicleId: string, ask: () => PromiseLike<{ data: unknown; error: unknown }>): void {
  const known = cars.get(vehicleId);
  if (known && known.until > Date.now()) return;
  const answer: Has = Promise.resolve().then(ask).then(({ data, error }) => (!error && Array.isArray(data) ? new Set(data as string[]) : null), () => null);
  const patience: Has = new Promise(resolve => { setTimeout(() => resolve(null), PATIENCE_MS); });
  cars.clear();
  cars.set(vehicleId, { has: Promise.race([answer, patience]), until: Date.now() + WINDOW_MS });
}

/** The table and car of a plain list read that may be skipped, or null. */
export function skippable(url: string, method: string, headers: Headers): { table: string; vehicleId: string } | null {
  if (method !== 'GET') return null;
  const at = url.indexOf('/rest/v1/'); if (at < 0) return null;
  const { pathname, searchParams } = new URL(url), table = pathname.slice(pathname.indexOf('/rest/v1/') + 9);
  if (!TABLES.has(table)) return null;
  // A single-row read answers "none" with an error, and a count with a header: both keep asking.
  if (headers.get('accept')?.includes('vnd.pgrst') || headers.get('prefer')?.includes('count=')) return null;
  const ids = searchParams.getAll('vehicle_id');
  return ids.length === 1 && ids[0].startsWith('eq.') ? { table, vehicleId: ids[0].slice(3) } : null;
}

export const fetchUnlessEmpty: typeof fetch = async (input, init) => {
  const request = input instanceof Request ? input : null, method = (init?.method ?? request?.method ?? 'GET').toUpperCase();
  const url = request?.url ?? String(input);
  if (cars.size && method !== 'GET' && method !== 'HEAD' && url.includes('/rest/v1/') && !url.includes('/rest/v1/rpc/') && !/\/rest\/v1\/(app_events|vehicle_views)\b/.test(url)) cars.clear();
  const read = cars.size ? skippable(url, method, new Headers(init?.headers ?? request?.headers)) : null, car = read && cars.get(read.vehicleId);
  if (read && car && car.until > Date.now()) {
    const has = await car.has;
    if (has && !has.has(read.table) && cars.get(read.vehicleId) === car && !init?.signal?.aborted) {
      return new Response('[]', { status: 200, headers: { 'content-type': 'application/json; charset=utf-8', 'content-range': '*/*' } });
    }
  }
  return fetch(input, init);
};

export const forgetCars = () => cars.clear();
