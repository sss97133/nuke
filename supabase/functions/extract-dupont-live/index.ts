/**
 * extract-dupont-live: the auction record of duPont REGISTRY Live lots whose car Nuke already holds.
 *
 *   POST {}                    -> home page once: every open lot without a record gets one (active, scheduled end); every lot
 *                                 whose scheduled end has passed is read again and gets its result
 *   POST { "urls": [..] }      -> those lots only (at most 25)
 *   POST { ..., "dry_run": true } -> read, match and report; write nothing but the retained page captures
 *
 * The first read of a lot (car, words, photos) stays with ingest. This one never creates a car, a photo or a field on a car
 * except sale_status, and that only on the car whose own address is this lot: a car another house listed keeps that status.
 * Plain requests only, 2 s apart (the site's Crawl-delay), no Firecrawl, no language model; a 401, 403, 429 or 451 ends the run.
 */
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
import { requireAdminOrService, requireWriteAuth } from '../_shared/writeGuard.ts';
import { projectSecretKey } from '../_shared/supabaseKeys.ts';
import { deletedTargetMessage, lotTarget } from '../_shared/vinHolder.ts';
import { archiveFetch } from '../_shared/archiveFetch.ts';
import { normalizeListingUrlKey } from '../_shared/listingUrl.ts';
import { discoveryUrlIlikePattern, resolveExistingVehicleId } from '../_shared/resolveVehicleForListing.ts';
import { writeVehicleEventByKey, type VehicleEventRow } from '../_shared/vehicleEventWrite.ts';
import { identityConflict, REVISION_DIFFERENT_CAR } from '../_shared/identityMatch.ts';
import { recordRevision } from '../_shared/revision.ts';
import { canonicalDupontUrl, DUPONT_ORIGIN, dupontPrice, type DupontLot, dupontPhase, type DupontPhase, openDupontLots, parseDupontLot } from '../_shared/dupontLot.ts';

export const PLATFORM = 'dupontregistry';
const WRITER = 'extract-dupont-live', VERSION = '1.0.0', READ_GAP_MS = 2000, MAX_LOTS = 25;
/** An auction this long past its scheduled end is no longer asked for: the page has gone or never closed. */
const GIVE_UP_DAYS = 14;
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });

// deno-lint-ignore no-explicit-any
type Sb = any;
class Refused extends Error {}
export type ReadPage = (url: string) => Promise<{ html: string; snapshotId: string | null }>;

async function readPage(url: string) {
  const r = await archiveFetch(url, { platform: PLATFORM, useFirecrawl: false, skipCache: true, callerName: WRITER, directFetchOptions: { publicOnly: true, timeout: 25_000 } });
  if ([401, 403, 429, 451].includes(r.statusCode ?? 0)) throw new Refused(`HTTP ${r.statusCode} from ${url}`);
  if (!r.html) throw new Error(`no page: ${r.error ?? r.statusCode}`);
  return { html: r.html, snapshotId: r.snapshotId };
}

export function eventRow(lot: DupontLot, phase: DupontPhase, o: { vehicleId: string; runId: string; now: Date; snapshotId: string | null }): VehicleEventRow {
  const nowIso = o.now.toISOString();
  const done = phase === 'sold' || phase === 'unsold';
  const { price, hammer, withheld } = phase === 'sold' ? dupontPrice(lot) : { price: null, hammer: null, withheld: null };
  return {
    vehicle_id: o.vehicleId, source_platform: PLATFORM, event_type: 'auction', source_url: lot.url, source_listing_id: normalizeListingUrlKey(lot.url)!,
    event_status: phase, started_at: lot.startsAt, ended_at: lot.endsAt, sold_at: phase === 'sold' ? lot.soldAt ?? lot.endsAt : null,
    bid_count: lot.bidCount, currency_code: 'USD', current_price: phase === 'sold' ? null : lot.highBid,
    lot_number: lot.lotNumber, lot_number_source_url: lot.url, lot_number_run_id: o.runId, lot_number_read_at: nowIso,
    ...(done ? {
      sale_outcome: phase === 'sold' ? 'sold' : 'no_sale', sale_outcome_source_url: lot.url, sale_outcome_run_id: o.runId, sale_outcome_observed_at: nowIso,
      sale_outcome_evidence: `lot page auction object: status=closed vehicleSold=${lot.sold} vehicleUnsold=${lot.unsold} acceptedOffer=${lot.acceptedOffer}`,
    } : {}),
    // The price is the figure the page prints, premium included; the winning bid stands beside it as the hammer.
    ...(price != null ? {
      final_price: price, price_basis: 'gross_incl_premium', price_basis_run_id: o.runId, price_kind: 'sale',
      price_kind_source: `${WRITER}:${VERSION}: closed, vehicleSold, page prints "Sold For ... Including Buyer's Premium"`,
      gross_price: price, gross_price_source: 'printed sold price on the lot page', gross_price_confidence: 'reported',
    } : {}),
    ...(hammer != null ? {
      hammer_price: hammer, hammer_price_confidence: 'reported',
      hammer_price_source: 'lot page auction.highestBid.amount; with the stated premium it is the printed price',
    } : {}),
    ...(phase === 'unsold' && lot.highBid != null ? {
      high_bid: lot.highBid, high_bid_currency: 'USD', price_kind: 'high_bid_unsold', price_kind_source: `${WRITER}:${VERSION}: closed, vehicleUnsold, highest bid`,
    } : {}),
    extraction_method: WRITER, extraction_run_id: o.runId, extractor_version: `${WRITER}:${VERSION}`, updated_at: nowIso,
    metadata: {
      auction_id: lot.auctionId, lot_title: lot.title, house_status: lot.status, house_end_time: lot.endsAt, seller_type: lot.sellerType,
      comments_count: lot.commentsCount, watchers: lot.watchers, views: lot.views, source_snapshot_id: o.snapshotId, source_observed_at: nowIso,
      ...(phase === 'sold' ? { buyers_premium_pct: lot.premiumPct, price_withheld_reason: withheld } : {}),
    },
  };
}

export interface Landed { url: string; phase?: DupontPhase; action: string; vehicle_id?: string | null; price?: number | null; note?: string }

export async function landLot(sb: Sb, lot: DupontLot, o: { runId: string; now: Date; snapshotId: string | null; dryRun: boolean }): Promise<Landed> {
  const phase = dupontPhase(lot, o.now), base = { url: lot.url, phase };
  if (phase === 'closing') return { ...base, action: 'skipped', note: 'past its end, not closed on the page yet' };
  const key = normalizeListingUrlKey(lot.url)!;
  const found = (await resolveExistingVehicleId(sb, { url: lot.url, platform: PLATFORM, discoveryUrlIlikePattern: discoveryUrlIlikePattern(lot.url) })).vehicleId;
  const target = await lotTarget(sb, { found: [found], urls: [lot.url], vin: lot.vin });
  if (!target.id) return { ...base, action: 'not_held', note: target.deleted ? deletedTargetMessage(lot.url) : undefined };
  const { data: car, error } = await sb.from('vehicles').select('id,year,make,model,vin,sale_status,discovery_url,listing_url').eq('id', target.id).maybeSingle();
  if (error || !car) throw new Error(`vehicle read failed: ${error?.message ?? 'missing'}`);
  const ownAddress = [car.discovery_url, car.listing_url].some((u) => typeof u === 'string' && normalizeListingUrlKey(u) === key);
  // Same address and same VIN is the same car even when the first read named the model differently. Otherwise the names must agree too.
  const sameVin = !!lot.vin && String(car.vin ?? '').toUpperCase() === lot.vin.toUpperCase();
  const conflict = identityConflict(car, { year: lot.year, make: lot.make, model: ownAddress && sameVin ? null : lot.model, vin: lot.vin });
  if (conflict) {
    if (!o.dryRun) await recordRevision(sb, { url: lot.url, missing: [REVISION_DIFFERENT_CAR.missing], reason: REVISION_DIFFERENT_CAR.reason, next_action: REVISION_DIFFERENT_CAR.next_action, raised_by: WRITER, vehicle_id: car.id, detail: { detail: conflict } });
    return { ...base, action: 'refused', vehicle_id: car.id, note: conflict };
  }
  const row = eventRow(lot, phase, { vehicleId: car.id, runId: o.runId, now: o.now, snapshotId: o.snapshotId });
  const price = (row.final_price ?? row.high_bid ?? row.current_price ?? null) as number | null;
  if (o.dryRun) return { ...base, action: 'would_write', vehicle_id: car.id, price };
  const w = await writeVehicleEventByKey(sb, row, {
    writer: WRITER, runId: o.runId,
    // An open lot may move its scheduled end; the guard refuses a row that already has a result.
    ...(phase === 'active' ? { activeAuction: { sourceUrl: lot.url, now: o.now.toISOString() }, sourceObservedAt: o.now.toISOString() } : {}),
  });
  if (w.action === 'error') throw new Error(`vehicle_events write failed: ${w.error}`);
  if (w.action === 'skipped') return { ...base, action: 'skipped', vehicle_id: car.id, note: w.reason };
  const want = phase === 'sold' ? 'sold' : phase === 'unsold' ? 'not_sold' : null;
  if (ownAddress && want && car.sale_status !== want) {
    // Through the cited corrector, with the lot page as its source; `expected` leaves a status changed meanwhile alone.
    const { data, error: statusError } = await sb.rpc('correct_vehicle_sale_provenance_batch', {
      p_rows: [{ vehicle_id: car.id, corrections: { sale_status: { value: want, expected: car.sale_status } },
        source: { type: 'listing_page', ref: lot.url, snapshot_id: o.snapshotId, observed_at: o.now.toISOString(), extractor: `${WRITER}:${VERSION}`, run_id: o.runId } }],
      p_asserted_by: `${WRITER}:${VERSION}`, p_reason: 'duPont REGISTRY Live lot page states the result',
    });
    if (statusError) throw new Error(`record written, sale_status not: ${statusError.message}`);
    return { ...base, action: w.action, vehicle_id: car.id, price, note: `sale_status ${car.sale_status} -> ${want}: ${JSON.stringify(data).slice(0, 200)}` };
  }
  return { ...base, action: w.action, vehicle_id: car.id, price };
}

export async function run(sb: Sb, o: { urls: string[] | null; dryRun: boolean; runId: string; read?: ReadPage; sleep?: (ms: number) => Promise<unknown>; now?: () => Date }) {
  const read = o.read ?? readPage, sleep = o.sleep ?? ((ms: number) => new Promise((r) => setTimeout(r, ms))), now = o.now ?? (() => new Date());
  const out = { run_id: o.runId, dry_run: o.dryRun, open_on_home: null as number | null, lots: [] as Landed[], left: 0, stopped: null as string | null };
  try {
    let todo: string[];
    if (o.urls) todo = [...new Set(o.urls.map((u) => canonicalDupontUrl(u)).filter((u): u is string => !!u))];
    else {
      const { data, error } = await sb.from('vehicle_events').select('source_url,event_status,ended_at').eq('source_platform', PLATFORM).order('ended_at', { ascending: false }).limit(1000);
      if (error) throw new Error(`events read failed: ${error.message}`);
      const rows = (data ?? []) as { source_url: string; event_status: string; ended_at: string | null }[], at = now().getTime();
      const due = rows.filter((r) => r.event_status === 'active' && r.ended_at && Date.parse(r.ended_at) < at && Date.parse(r.ended_at) > at - GIVE_UP_DAYS * 86_400_000).map((r) => r.source_url);
      const open = openDupontLots((await read(`${DUPONT_ORIGIN}/`)).html), held = new Set(rows.map((r) => r.source_url));
      out.open_on_home = open.length;
      todo = [...due, ...open.filter((u) => !held.has(u))];
      await sleep(READ_GAP_MS);
    }
    out.left = Math.max(0, todo.length - MAX_LOTS);
    for (const [i, url] of todo.slice(0, MAX_LOTS).entries()) {
      if (i) await sleep(READ_GAP_MS);
      try {
        const { html, snapshotId } = await read(url), lot = parseDupontLot(html, url);
        out.lots.push(lot ? await landLot(sb, lot, { runId: o.runId, now: now(), snapshotId, dryRun: o.dryRun }) : { url, action: 'unreadable', note: 'no auction object for this address on the page' });
      } catch (e) {
        if (e instanceof Refused) throw e;
        out.lots.push({ url, action: 'error', note: e instanceof Error ? e.message : String(e) });
      }
    }
  } catch (e) {
    if (!(e instanceof Refused)) throw e;
    out.stopped = e.message;
  }
  return out;
}

/** For tests: the error that ends a run. */
export const refused = (message: string) => new Refused(message);

if (import.meta.main) Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  try {
    const sb = createClient(Deno.env.get('SUPABASE_URL') ?? '', projectSecretKey() ?? '');
    const body = req.method === 'POST' ? await req.json().catch(() => ({})) : {};
    const out = await run(sb, { urls: Array.isArray(body.urls) ? body.urls.map(String) : null, dryRun: body.dry_run === true, runId: `${WRITER}:${VERSION}:${new Date().toISOString().slice(0, 10)}:${crypto.randomUUID()}` });
    return json(out, out.stopped ? 502 : 200);
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
