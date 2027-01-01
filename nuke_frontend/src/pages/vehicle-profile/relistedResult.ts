import type { ProfileDocument } from '../../kit';
import type { ProfileRead } from './profileDocument';
import type { AuctionPulse, Vehicle } from './types';
import { auctionSourceUrlVariants } from './buildAuctionPulse';

const record = (x: unknown): x is Record<string, unknown> => !!x && typeof x === 'object' && !Array.isArray(x);
const uuid = (x: unknown): x is string => typeof x === 'string' && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const commentId = (id: unknown): id is string => typeof id === 'string' && /^[1-9][0-9]{1,18}$/.test(id);
const wholeAmount = (x: unknown): x is number => typeof x === 'number' && Number.isSafeInteger(x) && x > 0;
const clock = (x: unknown) => typeof x === 'string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|\+00:00)$/.test(x)
  ? Date.parse(x) : NaN;

const pacificDay = new Intl.DateTimeFormat('sv-SE', { timeZone: 'America/Los_Angeles' }).format;
// Date.parse truncates fractions beyond milliseconds. A BaT comment is stamped to a second.
const hasFraction = (x: unknown) => typeof x === 'string' && /[.]\d*[1-9]/.test(x);

function priorSale(x: unknown, current: string, on: string) {
  if (!record(x) || !wholeAmount(x.value) || x.unit !== 'USD' || !record(x.source) || x.source.kind !== 'listing' ||
      x.source.method !== 'sold' || typeof x.source.url !== 'string' || !/^https:\/\/[a-zA-Z0-9.-]+\/[^\s\\]+$/.test(x.source.url) ||
      auctionSourceUrlVariants(current).includes(x.source.url) || typeof x.observed_at !== 'string' ||
      !Number.isFinite(clock(x.observed_at)) || !/T00:00:00(?:\.0+)?(?:Z|\+00:00)$/.test(x.observed_at)) return null;
  const earlier = x.observed_at.slice(0, 10);
  if (earlier >= on || new Date(x.observed_at).toISOString().slice(0, 10) !== earlier) return null;
  if (x.sale_truth_role !== undefined && x.sale_truth_role !== 'hammer_unverified') return null;
  return { url: x.source.url, value: x.value, on: earlier, unverified: x.sale_truth_role === 'hammer_unverified' };
}

// Both reports are on the same BaT post. The earlier comment is the
// unsuccessful auction result. Only the later one supplies the sale price.
function reserveHistory(
  miss: unknown, evidence: Record<string, unknown>, url: string, on: string,
  price: number, posted: number, seen: number, readAt: number,
) {
  if (!record(miss) || miss.reported !== 'reserve_not_met' || miss.currency !== 'USD' ||
      !wholeAmount(miss.amount) || miss.amount >= price ||
      !commentId(miss.comment_id) || !commentId(evidence.comment_id) || miss.comment_id === evidence.comment_id ||
      !uuid(miss.observation_id) || !uuid(evidence.page_observation_id) ||
      new Set([miss.observation_id,evidence.observation_id,evidence.page_observation_id]).size !== 3) return null;
  const end = clock(evidence.ended_at);
  const bid = clock(miss.at);
  const firstSeen = clock(miss.source_checked_at);
  const page = clock(evidence.page_observed_at);
  if (!(end <= bid && bid - end < 60_000 && bid < posted &&
      bid - 60_000 <= firstSeen && firstSeen < posted && firstSeen < seen &&
      seen <= page && page - seen <= 120_000 && page <= readAt) ||
      pacificDay(end) !== on || pacificDay(bid) !== on) return null;
  return [
    { at: bid, label: 'Reserve not met', amount: miss.amount, url: url + '/#comment-' + miss.comment_id },
    { at: posted, label: 'Sale reported', amount: price, url: url + '/#comment-' + evidence.comment_id },
  ];
}

// The profile read has already attributed and ordered the events. Validate
// the whole addressed result before replacing a live control or its fallback.
// Never infer a close from a clock, a vehicle status, or a stale bid.
export function relistedResult(
  read: ProfileRead | ProfileDocument | undefined | null,
  vehicle: Pick<Vehicle, 'id' | 'listing_url'> | null | undefined,
  pulse: AuctionPulse | null,
) {
  if (!vehicle || !read || read.vehicle_id !== vehicle.id) return null;
  const headers = read.sections.filter(section => section.kind === 'masthead');
  if (headers.length !== 1) return null;
  const [head] = headers;
  const form = head?.header_form;
  if (!head?.price || head.listing || !record(form) || form.version !== 'auction_header_v1' ||
      form.form !== 'auction_result_context' || form.price_scope !== 'appearance_only' || !uuid(form.appearance_id) ||
      !record(form.evidence) || !Array.isArray(form.items) || form.items.length !== 1) return null;

  const { vehicle_id: car, tracker_id: tracker, source_url: url, source_listing_id: post, observation_id,
    auction_event_id, source_checked_at } = form.evidence;
  // A direct receipt has one subject. The two-record relisting rule still
  // requires a distinct tracker and can carry an earlier sale.
  const timed = form.evidence.binding === 'bat_relisted_comment_v1';
  const nativeBid = form.evidence.binding === 'bat_relisted_native_bid_v1';
  const accepted = form.evidence.binding === 'bat_after_reserve_v1';
  const direct = accepted || form.evidence.binding === 'bat_direct_terminal_v1';
  if (!accepted && form.reserve_result !== undefined) return null;
  if (direct) {
    if (vehicle.id !== car || tracker !== undefined || form.prior_sale !== undefined) return null;
  } else if ((!nativeBid && !timed && form.evidence.binding !== undefined) || !uuid(tracker) || car === tracker ||
      (vehicle.id !== car && vehicle.id !== tracker)) return null;
  if (!uuid(car) || !uuid(observation_id) || !uuid(auction_event_id) || typeof post !== 'string' || !/^[1-9]\d{3,}$/.test(post) ||
      typeof url !== 'string' || !/^https:\/\/bringatrailer\.com\/listing\/[a-z0-9-]+$/.test(url)) return null;
  const exact = auctionSourceUrlVariants(url);
  if ((direct || vehicle.id === tracker) && !exact.includes(vehicle.listing_url ?? '')) return null;
  if (pulse && ['active', 'live'].includes(pulse.listing_status) && !exact.includes(pulse.listing_url)) return null;

  const item: unknown = form.items[0];
  if (!record(item) || item.key !== 'auction_state' || item.origin !== 'bat_public_live_v1' ||
      item.status !== 'source_reported' || !record(item.action) || item.action.kind !== 'source_listing' ||
      item.action.url !== url || !record(item.value)) return null;
  const { reported, result_kind, at, on, amount, currency } = item.value;
  const price = head.price;
  const sold = reported === 'sold';
  const method: 'sold' | 'bid' = sold ? 'sold' : 'bid';
  // A relisted bid may have a different currency from the earlier sale.
  // Only the venue's identified closing comment can supply that unit.
  const foreign = currency === 'GBP' || currency === 'EUR';
  const resultReport = (nativeBid || timed) && commentId(form.evidence.comment_id)
    ? url + '/#comment-' + form.evidence.comment_id : null;
  if ((nativeBid || timed) && (!resultReport || (sold && foreign))) return null;
  if (nativeBid && !foreign) return null;
  if (!direct && !timed && form.evidence.ended_at !== undefined) return null;
  const expectedKind = direct ? (sold ? 'reported_sale' : 'reported_unsuccessful') : reported;
  if ((!sold && reported !== 'reserve_not_met') || result_kind !== expectedKind || !wholeAmount(amount) ||
      !(currency === 'USD' || ((direct || nativeBid || timed) && foreign)) ||
      price.value !== amount || price.unit !== currency || price.observed_at !== at || price.source?.kind !== 'listing' ||
      price.source.method !== method || price.source.url !== url || price.source.label !== 'Bring a Trailer' ||
      (pulse && exact.includes(pulse.listing_url) && (pulse.current_bid ?? 0) > amount)) return null;
  // The auction house's calendar can differ from both UTC and the viewer's day.
  const close = clock(at);
  const seen = clock(source_checked_at);
  if (!Number.isFinite(close) || !(seen >= close - 60_000 && seen <= clock(read.read_at)) ||
      typeof on !== 'string' || pacificDay(close) !== on) return null;
  const history = accepted && sold && currency === 'USD'
    ? reserveHistory(form.reserve_result, form.evidence, url, on, amount, close, seen, clock(read.read_at))
    : null;
  if (accepted && !history) return null;
  const end = clock(form.evidence.ended_at);
  if (timed || (direct && !accepted)) {
    if (timed && (hasFraction(form.evidence.ended_at) || hasFraction(at))) return null;
    if (!(end <= close && close - end < 60_000) ||
        pacificDay(end) !== on) return null;
  }
  const prior = priorSale(form.prior_sale, url, on);
  if (form.prior_sale !== undefined && (!prior || sold || vehicle.id !== car)) return null;
  return { car, url, on, at: new Date(close).toISOString(), sold, currency, prior, history, resultReport, deadline: timed ? end : null, priceEvent: { kind: method, on } };
}

const cabUrl = /^https:\/\/carsandbids\.com\/auctions\/([a-zA-Z0-9]{8})\/[a-zA-Z0-9-]+$/;
const ebayUrl = /^https:\/\/www\.ebay\.com\/itm\/([0-9]{12})$/;

function reported(item: unknown, key: string, origin: string, urlPattern: RegExp, zone: string) {
  if (!record(item) || item.key !== key || item.origin !== origin || item.status !== 'source_reported' ||
      !record(item.action) || item.action.kind !== 'source_listing' || !record(item.value) ||
      typeof item.action.url !== 'string' || !urlPattern.test(item.action.url)) return null;
  const { amount, currency, reported: result, at, on } = item.value;
  const time = clock(at);
  if (!wholeAmount(amount) || currency !== 'USD' || typeof on !== 'string' || !Number.isFinite(time) ||
      new Intl.DateTimeFormat('sv-SE', { timeZone: zone }).format(time) !== on) return null;
  return { amount, result, at, on, time, url: item.action.url };
}

// Keep the C&B result on the car it names. Each additional price has
// its own source action. The date on an ask is when the ad was read.
export function pairedResult(
  read: ProfileRead | ProfileDocument | undefined | null,
  vehicle: Pick<Vehicle, 'id' | 'listing_url'> | null | undefined,
) {
  if (!read || !vehicle || read.vehicle_id !== vehicle.id || !uuid(vehicle.id)) return null;
  const headers = read.sections.filter(section => section.kind === 'masthead');
  if (headers.length !== 1) return null;
  const { header_form: form, price, listing } = headers[0];
  if (!price || listing || price.reported_agreement || price.qualification || !record(form) ||
      form.version !== 'auction_header_v1' || form.form !== 'auction_result_context' || form.price_scope !== 'appearance_only' ||
      !uuid(form.appearance_id) || !record(form.evidence) || form.evidence.vehicle_id !== vehicle.id ||
      !uuid(form.evidence.observation_id) || !uuid(form.evidence.auction_event_id) ||
      !Array.isArray(form.items) || form.items.length < 2 || form.items.length > 3) return null;
  const [state, ...additional]: unknown[] = form.items;
  const close = reported(state, 'auction_state', 'carsandbids_snapshot', cabUrl, 'America/New_York');
  const seen = clock(form.evidence.source_checked_at);
  const readAt = clock(read.read_at);
  if (!close || !record(state) || !record(state.value) || state.value.result_kind !== close.result ||
      (close.result !== 'sold' && close.result !== 'reserve_not_met') || !(close.time < seen && seen <= readAt) ||
      form.evidence.source_url !== close.url || form.evidence.source_listing_id !== cabUrl.exec(close.url)?.[1]) return null;

  const sold = close.result === 'sold';
  const kind: 'bid' | 'sold' = sold ? 'sold' : 'bid';
  if ((sold && additional.length !== 1) || price.value !== close.amount || price.unit !== 'USD' ||
      price.source?.kind !== 'listing' || price.source.url !== close.url || price.source.method !== kind ||
      price.source.label !== 'Cars & Bids' || price.observed_at !== close.at) return null;

  const ids = new Set([form.appearance_id]);
  const history: { url: string; on: string; amount: number }[] = [];
  let previous = Infinity;
  for (const item of additional) {
    if (!record(item) || !uuid(item.appearance_id) || ids.has(item.appearance_id)) return null;
    const link = sold
      ? reported(item, 'earlier_bid', 'cars_and_bids', cabUrl, 'America/New_York')
      : reported(item, 'observed_ask', 'ebay_motors', ebayUrl, 'UTC');
    if (!link || link.time > readAt || link.time >= previous || history.some(h => h.url === link.url)) return null;
    if (sold ? link.result !== 'reserve_not_met' || link.time >= close.time ||
        cabUrl.exec(link.url)?.[1] === form.evidence.source_listing_id : link.result !== 'buy_it_now') return null;
    ids.add(item.appearance_id);
    previous = link.time;
    history.push({ url: link.url, on: link.on, amount: link.amount });
  }
  if (!history.some(h => (sold ? h.url : h.url.replace('https://www.ebay.com/', 'https://ebay.com/')) === vehicle.listing_url)) return null;
  return { sold, url: close.url, on: close.on, priceEvent: { kind, on: close.on }, history };
}

// The classified report, the last time the ad was checked, and the seller's
// edit date are separate clocks. A removed page says nothing about a sale.
export function classifiedAsk(
  read: ProfileRead | ProfileDocument | undefined | null,
  vehicle: { id: string; listing_url?: string | null } | null | undefined,
) {
  if (!read || !vehicle || read.vehicle_id !== vehicle.id || !uuid(vehicle.id)) return null;
  const headers = read.sections.filter(section => section.kind === 'masthead');
  if (headers.length !== 1) return null;
  const { header_form: form, price, priceLabel, listing } = headers[0];
  if (!record(form) || form.kind !== 'classified_ask' || form.method !== 'craigslist_ask_v1' ||
      form.vehicle_id !== vehicle.id || !uuid(form.event_id) || listing || !price || price.reported_agreement ||
      typeof price.unit !== 'string' || price.source?.kind !== 'listing' || price.source.method !== 'ask' ||
      price.source.label !== 'CRAIGSLIST' || !uuid(price.source.id) || typeof form.url !== 'string' ||
      !/^https:\/\/www\.craigslist\.org\/view\/d\/[a-z0-9-]+\/[A-Za-z0-9]+$/.test(form.url) ||
      form.url !== price.source.url || (vehicle.listing_url !== form.url && vehicle.listing_url !== form.url.replace('www.', '')) ||
      typeof form.post_id !== 'string' || !/^\d{6,24}$/.test(form.post_id) || typeof form.checked_at !== 'string' ||
      !(clock(form.checked_at) <= clock(read.read_at)) || !Array.isArray(form.reports) ||
      form.reports.length < 1 || form.reports.length > 5) return null;
  const removed = form.status === 'removed';
  const expected = (removed ? 'Last ask' : 'Asking') + (price.unit === '' ? ' · currency unrecorded' : '');
  if (priceLabel !== expected || (removed ? (form.http_status !== 410 && form.http_status !== 404) ||
        price.qualification?.role !== 'Last observed ask'
      : form.status !== 'seen' || form.http_status !== null || price.qualification)) return null;
  const reports: Array<{ id: string; at: string; amount: number; unit: string | null }> = [];
  const observations = new Set<string>();
  for (const row of form.reports) {
    if (!record(row) || !uuid(row.id) || observations.has(row.id) ||
        typeof row.observed_at !== 'string' || typeof row.amount !== 'number' ||
        !Number.isSafeInteger(row.amount) || row.amount < 1 || row.amount > 999999999) return null;
    observations.add(row.id);
    // A unit names what stated it: a currency receipt of its own, or the ad's record, which speaks for one quote only.
    let unit: string | null = null;
    if ('unit' in row || 'unit_observation_id' in row || 'unit_event_id' in row) {
      const proof = 'unit_event_id' in row ? row.unit_event_id : row.unit_observation_id;
      if (typeof row.unit !== 'string' || !/^[A-Z]{3}$/.test(row.unit) || !uuid(proof) || observations.has(proof) ||
          ('unit_event_id' in row ? 'unit_observation_id' in row || proof !== form.event_id : row.unit !== 'USD')) return null;
      unit = row.unit;
      observations.add(proof);
    }
    const time = clock(row.observed_at);
    if (!(time <= clock(form.checked_at)) || (reports.length && time >= clock(reports[reports.length - 1].at))) return null;
    reports.push({ id: row.id, at: row.observed_at, amount: row.amount, unit });
  }
  const first = reports[0];
  if (price.unit !== (first.unit ?? '') ||
      first.amount !== price.value || first.id !== price.source.id || first.at !== price.observed_at ||
      (removed && clock(first.at) >= clock(form.checked_at))) return null;
  return { removed, reports, checked: form.checked_at, url: form.url, post: form.post_id };
}

/** What became of the ad behind an asking price, on any site (ad_ask_v1): it is up, it has not been seen for longer than its site's ads
 *  last, or it has ended, which its seller may have stated by marking it sold. One ad and one clock; the amount stays the header's. */
export function adAsk(read: ProfileRead | ProfileDocument | undefined | null, vehicle: { id: string } | null | undefined) {
  if (!read || !vehicle || read.vehicle_id !== vehicle.id || !uuid(vehicle.id)) return null;
  const headers = read.sections.filter(section => section.kind === 'masthead');
  if (headers.length !== 1) return null;
  const { header_form: form, price, priceLabel, listing } = headers[0];
  if (!record(form) || form.kind !== 'classified_ask' || form.method !== 'ad_ask_v1' || form.vehicle_id !== vehicle.id ||
      !uuid(form.event_id) || listing || price?.source?.method !== 'ask' || typeof form.site !== 'string' ||
      typeof form.checked_at !== 'string' || !(clock(form.checked_at) <= clock(read.read_at))) return null;
  const state = form.status;
  // The label and the state say one thing.
  if ((state !== 'seen' && state !== 'unseen' && state !== 'ended') || !priceLabel?.startsWith(state === 'seen' ? 'Asking' : 'Last ask')) return null;
  const { by, listed_at, within } = state === 'ended' && record(form.sold) ? form.sold : {};
  const sold = typeof by === 'string' && clock(by) <= clock(read.read_at) ? { by,
    listed: typeof listed_at === 'string' && clock(listed_at) < clock(by) ? listed_at : null,
    within: typeof within === 'string' && /^[1-9]\d? (hour|day)s?$/.test(within) ? within : null } : null;
  return { state, site: form.site, checked: form.checked_at, amount: price.value, sold,
    url: typeof form.url === 'string' && /^https:\/\/[^\s\\]+$/.test(form.url) ? form.url : null };
}
