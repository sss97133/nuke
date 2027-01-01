/**
 * Every new auction bid, once per page: reads live_bid_tape every 30 s while the tab is visible and announces each fresh bid as
 * a 'nuke:bid' event at its own rhythm, one read behind. Every marble listens. hot = it landed in the car's last two minutes.
 */
import { supabase } from './supabase';

export type Bid = { vehicleId: string; amount: number; currency: string; at: number; jump: number; hot: boolean };
type Row = { id?: string; vehicle_id?: string; amount?: number; currency?: string; event_kind?: string; bid_at?: string; latest_bid_at?: string | null; end_at?: string | null };
const EVERY = 30_000, FRESH = 5 * 60_000, USUAL = .02;

/** When the bid was placed. A bid_snapshot is a look at a listing: without latest_bid_at its clock is ours, not the bidder's. */
const placed = (r: Row): number => Date.parse((r.event_kind === 'bid' ? r.bid_at : r.latest_bid_at) ?? '');
/** Fold one read into what is already known: the bids not seen before, oldest first, each with its jump over the last one. */
export function freshBids(rows: Row[], seen: Set<string>, last: Map<string, number>, now: number): Bid[] {
  const out: Bid[] = [];
  for (const r of rows.filter(r => r.event_kind !== 'price_snapshot' && r.id && r.vehicle_id && Number(r.amount) > 0 && r.bid_at).sort((a, b) => Date.parse(a.bid_at!) - Date.parse(b.bid_at!))) {
    if (seen.has(r.id!)) continue; seen.add(r.id!);
    const amount = Number(r.amount), before = last.get(r.vehicle_id!), known = placed(r), at = Number.isFinite(known) ? known : Date.parse(r.bid_at!), left = r.end_at ? Date.parse(r.end_at) - known : NaN;
    if (before && amount <= before) continue; last.set(r.vehicle_id!, amount);
    // a price first seen in a look is not news; one that rose since the last look is
    if (!Number.isFinite(known) && !before) continue;
    if (now - at > FRESH || at > now + 60_000) continue;
    out.push({ vehicleId: r.vehicle_id!, amount, currency: r.currency || 'USD', at, jump: before ? amount / before - 1 : USUAL, hot: left >= 0 && left <= 120_000 });
  }
  return out;
}

let newest: Bid | null = null, started = false;
export const newestBid = (): Bid | null => newest;

export function startBidPulse(): void {
  if (started || typeof window === 'undefined' || typeof matchMedia !== 'function') return; started = true;
  const seen = new Set<string>(), last = new Map<string, number>(); let first = true;
  const read = async () => {
    if (!document.hidden) try {
      const { data } = await supabase.rpc('live_bid_tape', { p_minutes: first ? 10 : 2 });
      const now = Date.now(), bids = freshBids((data as { bids?: Row[] } | null)?.bids ?? [], seen, last, now), from = bids[0]?.at ?? now, span = Math.max(1, (bids[bids.length - 1]?.at ?? now) - from);
      if (first) newest = bids[bids.length - 1] ?? null;
      else for (const b of bids) setTimeout(() => { newest = b; dispatchEvent(new CustomEvent<Bid>('nuke:bid', { detail: b })); }, (b.at - from) / span * EVERY * .9);
      first = false;
    } catch { /* the marble rests until the next read */ }
    setTimeout(read, EVERY);
  };
  setTimeout(read, 4000);
}
