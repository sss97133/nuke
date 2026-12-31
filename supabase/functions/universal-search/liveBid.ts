// The bid standing on a car's open lot. It is read from that lot's own event, never from vehicles.high_bid, which can
// still hold an earlier lot's bid. As in vehicle_live_lot_claim (20261230235741): one open event, not sold, its close
// ahead; two open events are ambiguous and give nothing. eBay and Purple Wave file no close on the event, so the car's
// own close stands in, and an eBay 'listing' event is an asking price unless it counts a bid.
export interface LotEvent {
  vehicle_id: string; event_type: string | null; bid_count: number | null; source_platform: string | null; current_price: number | string | null; currency_code: string | null;
  ended_at: string | null; sold_at: string | null; final_price: number | string | null; duplicate_of_event_id: string | null;
  identity_check: string | null; source_suspect: string[] | null; updated_at: string | null;
}
export interface HouseAge { house: string; bid_max_age: string | null; last_full_read_at: string | null; last_full_read_lots: string[] | null }
export interface LiveBid { current_bid: number; currency: string; auction_end_date: string }

const houseKey = (s: string | null) => String(s ?? '').toLowerCase().replace(/[^a-z0-9]/g, '');

/** Milliseconds in a Postgres interval as PostgREST prints it ("36:00:00", "1 day 12:00:00"); null when unreadable. */
export function intervalMs(text: string | null): number | null {
  const m = /^(?:(\d+) days?)?\s*(?:(\d+):(\d{2}):(\d{2})(?:\.\d+)?)?$/.exec(String(text ?? '').trim());
  if (!m || (!m[1] && !m[2])) return null;
  return ((+(m[1] ?? 0) * 24 + +(m[2] ?? 0)) * 3600 + +(m[3] ?? 0) * 60 + +(m[4] ?? 0)) * 1000;
}

export function liveBids(events: LotEvent[], carEnds: Map<string, string | null>, houses: HouseAge[], now = Date.now()): Map<string, LiveBid> {
  const rules = new Map(houses.map((h) => [houseKey(h.house), h]));
  const lots = new Map<string, LotEvent[]>();
  for (const e of events) {
    if (!(Date.parse(e.ended_at ?? carEnds.get(e.vehicle_id) ?? '') > now) || e.sold_at || e.final_price != null || e.duplicate_of_event_id
      || e.identity_check === 'mismatch' || e.source_suspect?.length) continue;
    lots.set(e.vehicle_id, [...(lots.get(e.vehicle_id) ?? []), e]);
  }
  const bids = new Map<string, LiveBid>();
  for (const [id, open] of lots) {
    const [lot] = open;
    const bid = Number(lot.current_price);
    if (open.length !== 1 || !Number.isFinite(bid) || bid <= 0) continue;
    if (lot.event_type === 'listing' && !(Number(lot.bid_count) > 0)) continue;
    // Past the board's own limit for this house a stored bid is more likely wrong than right, unless the house's last
    // complete read confirmed it.
    const house = rules.get(houseKey(lot.source_platform));
    const limit = intervalMs(house?.bid_max_age ?? null);
    const readAt = Math.max(Date.parse(lot.updated_at ?? '') || 0,
      house?.last_full_read_lots?.includes(id) ? Date.parse(house.last_full_read_at ?? '') || 0 : 0);
    if (limit != null && readAt < now - limit) continue;
    // The board's unit rule: the lot's recorded currency, else dollars. vehicle_events_currency_guard refuses a price
    // without a currency from a house that sells in another one.
    bids.set(id, { current_bid: bid, currency: /^[A-Z]{3}$/.test(lot.currency_code ?? '') ? lot.currency_code! : 'USD', auction_end_date: (lot.ended_at ?? carEnds.get(id))! });
  }
  return bids;
}
