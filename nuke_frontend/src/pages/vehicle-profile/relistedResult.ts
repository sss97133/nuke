import type { ProfileDocument } from '../../kit';
import type { ProfileRead } from './profileDocument';
import type { AuctionPulse, Vehicle } from './types';
import { auctionSourceUrlVariants } from './buildAuctionPulse';

const record = (x: unknown): x is Record<string, unknown> => !!x && typeof x === 'object' && !Array.isArray(x);
const uuid = (x: unknown): x is string => typeof x === 'string' && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const usd = (x: unknown): x is number => typeof x === 'number' && Number.isSafeInteger(x) && x > 0;
const clock = (x: unknown) => typeof x === 'string' && /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|\+00:00)$/.test(x)
  ? Date.parse(x) : NaN;

function priorSale(x: unknown, current: string, on: string) {
  if (!record(x) || !usd(x.value) || x.unit !== 'USD' || !record(x.source) || x.source.kind !== 'listing' ||
      x.source.method !== 'sold' || typeof x.source.url !== 'string' || !/^https:\/\/[a-zA-Z0-9.-]+\/[^\s\\]+$/.test(x.source.url) ||
      auctionSourceUrlVariants(current).includes(x.source.url) || typeof x.observed_at !== 'string' ||
      !Number.isFinite(clock(x.observed_at)) || !/T00:00:00(?:\.0+)?(?:Z|\+00:00)$/.test(x.observed_at)) return null;
  const earlier = x.observed_at.slice(0, 10);
  if (earlier >= on || new Date(x.observed_at).toISOString().slice(0, 10) !== earlier) return null;
  return { url: x.source.url, value: x.value, on: earlier };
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
  if (!uuid(car) || !uuid(tracker) || car === tracker || (vehicle.id !== car && vehicle.id !== tracker) ||
      !uuid(observation_id) || !uuid(auction_event_id) || typeof post !== 'string' || !/^[1-9]\d{3,}$/.test(post) ||
      typeof url !== 'string' || !/^https:\/\/bringatrailer\.com\/listing\/[a-z0-9-]+$/.test(url)) return null;
  const exact = auctionSourceUrlVariants(url);
  if (vehicle.id === tracker && !exact.includes(vehicle.listing_url ?? '')) return null;
  if (pulse && ['active', 'live'].includes(pulse.listing_status) && !exact.includes(pulse.listing_url)) return null;

  const item: unknown = form.items[0];
  if (!record(item) || item.key !== 'auction_state' || item.origin !== 'bat_public_live_v1' ||
      item.status !== 'source_reported' || !record(item.action) || item.action.kind !== 'source_listing' ||
      item.action.url !== url || !record(item.value)) return null;
  const { reported, result_kind, at, on, amount, currency } = item.value;
  const price = head.price;
  const sold = reported === 'sold';
  const method: 'sold' | 'bid' = sold ? 'sold' : 'bid';
  if ((!sold && reported !== 'reserve_not_met') || result_kind !== reported || !usd(amount) || currency !== 'USD' ||
      price.value !== amount || price.unit !== currency || price.observed_at !== at || price.source?.kind !== 'listing' ||
      price.source.method !== method || price.source.url !== url || price.source.label !== 'Bring a Trailer' ||
      (pulse && exact.includes(pulse.listing_url) && (pulse.current_bid ?? 0) > amount)) return null;
  // The auction house's calendar can differ from both UTC and the viewer's day.
  const close = clock(at);
  const seen = clock(source_checked_at);
  if (!Number.isFinite(close) || !(seen >= close - 60_000 && seen <= clock(read.read_at)) ||
      typeof on !== 'string' || new Intl.DateTimeFormat('sv-SE', { timeZone: 'America/Los_Angeles' }).format(close) !== on) return null;
  const prior = priorSale(form.prior_sale, url, on);
  if (form.prior_sale !== undefined && (!prior || sold || vehicle.id !== car)) return null;
  return { car, url, on, at: new Date(close).toISOString(), sold, prior, priceEvent: { kind: method, on } };
}
