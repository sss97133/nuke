/**
 * extract-joopiter: car lots of Joopiter (joopiter.com) auctions into vehicles + vehicle_events + vehicle_images.
 * Joopiter sells cars only sometimes; a car lot is a lot whose productType is "Vehicle" (see _shared/joopiterLot.ts).
 * CURATED (wearecurated.com, Miami) is its automotive partner and the consignor of the Icons sale: the lot copy's last
 * ownership line names it, which lands as vehicle_events.seller_identifier plus metadata.consignor_business_id.
 *
 *   POST {}                                   -> discover: /auctions (current + upcoming sales), read each sale page, land its car lots
 *   POST { "backfill": true }                 -> also every sale slug in sitemap.xml, and every /stories/<slug> in it that is also a sale page (a sale the house leaves out of /auctions and the sitemap, like Clutch: 2 Ferraris, keeps its story)
 *   POST { "backfill": true, "slugs": [..] }  -> the same, restricted to those sale slugs (a batch); the response lists every slug in `sale_slugs`
 *   POST { "url": "<lot url>" }               -> one lot
 *   POST { "action": "version" }               -> the code revision that signs runs (see codeRev)
 *   POST { ..., "dry_run": true }             -> read and parse, resolve the vehicle, write nothing but the retained page captures; returns what would land
 *   POST { "action": "revert", "run_id": R }  -> report what run R wrote; with "confirm": true, undo it (below); "scope": "fills" undoes only the columns it filled on existing vehicles
 *
 * Writes go through the shared landers: resolveExistingVehicleId (listing key, then discovery_url), a VIN lookup before any
 * insert (a car another source already holds gets this sale as one more vehicle_events row, never a second vehicle; its
 * empty columns are filled, nothing is overwritten), identityConflict/recordRevision for a VIN that names a different car,
 * writeVehicleEventByKey (extraction_method / extraction_run_id on every insert), archiveFetch for every page read.
 * Reads are 1.2 s apart, direct HTTP only (no Firecrawl), and the run stops on a 403/429.
 *
 * Re-runs update a lot's event in place (outcome, prices, bids, extraction_run_id, updated_at) and keep what they replaced in metadata.update_prior.
 * Revert (by run id): deletes the vehicle_events the run inserted (metadata.created_run_id), restores the ones it updated from update_prior, the vehicle_images tagged
 * exif_data.run_id, nulls the vehicle columns the run filled on an existing vehicle (metadata.vehicle_fill, only where the value
 * is still the one written), and soft-deletes vehicles the run created (origin_metadata.joopiter_run_id) that hold no other event.
 */
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
import { requireAdminOrService, requireWriteAuth } from '../_shared/writeGuard.ts';
import { projectSecretKey } from '../_shared/supabaseKeys.ts';
import { deletedTargetMessage, findVinHolder, heldVinObservation, lotTarget, reportDeletedTarget, reportHeldVin, writeWithoutHeldVin } from '../_shared/vinHolder.ts';
import { archiveFetch } from '../_shared/archiveFetch.ts';
import { normalizeListingUrlKey } from '../_shared/listingUrl.ts';
import { resolveExistingVehicleId, discoveryUrlIlikePattern } from '../_shared/resolveVehicleForListing.ts';
import { writeVehicleEventByKey, type VehicleEventRow } from '../_shared/vehicleEventWrite.ts';
import { identityConflict } from '../_shared/identityMatch.ts';
import { recordRevision } from '../_shared/revision.ts';
import { normalizeMake } from '../_shared/normalizeVehicle.ts';
import { writeObservation } from '../_shared/observationWriter.ts';
import { mustWrite } from '../_shared/writeResult.ts';
import {
  applyBastaListing, canonicalJoopiterUrl, JOOPITER_ORIGIN, lotPhase, parseAuctionIndex, parseAuctionPage, parseBastaItem, parseLotPage, sitemapAuctionSlugs, sitemapStorySlugs, type JoopiterLot, type JoopiterLotRef,
} from '../_shared/joopiterLot.ts';
import { eventRowFor, fillOnly, FILLABLE_COLUMNS, OUTCOME_COLUMNS, PLATFORM, VERSION, vehicleColumnsFor, WRITER, type Phase } from './landing.ts';

const READ_GAP_MS = 1200;
const MAX_IMAGES = 150;
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });

// deno-lint-ignore no-explicit-any
type Sb = any;
class Blocked extends Error {}

/**
 * What code signed a run. The deploy workflow stamps no commit into an edge function, so the signature is the code itself:
 * GIT_SHA when a runner sets it (local runs), else the first 9 hex of the SHA-256 of this producer's three source files
 * ('s' prefix: `git show <sha>:<path> | cat ... | sha256sum` of index.ts, landing.ts, _shared/joopiterLot.ts reproduces it),
 * else the platform's deployment id ('d' prefix). Computed once per isolate.
 */
let revCache: Promise<{ rev: string; source: string }> | null = null;
export function codeRev(): Promise<{ rev: string; source: string }> {
  revCache ??= (async () => {
    const sha = Deno.env.get('GIT_SHA');
    if (sha) return { rev: sha.slice(0, 9), source: 'GIT_SHA' };
    try {
      const parts: string[] = [];
      for (const f of ['./index.ts', './landing.ts', '../_shared/joopiterLot.ts']) parts.push(await Deno.readTextFile(new URL(f, import.meta.url)));
      const d = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(parts.join('\n'))));
      return { rev: `s${[...d].map((x) => x.toString(16).padStart(2, '0')).join('').slice(0, 9)}`, source: 'source_sha256' };
    } catch { /* sources not readable in this runtime */ }
    const dep = Deno.env.get('DENO_DEPLOYMENT_ID');
    return dep ? { rev: `d${dep.replace(/[^A-Za-z0-9]/g, '').slice(-9)}`, source: 'DENO_DEPLOYMENT_ID' } : { rev: 'unstamped', source: 'none' };
  })();
  return revCache;
}

export async function newRunId(): Promise<string> {
  return `${WRITER}:${VERSION}+${(await codeRev()).rev}:${new Date().toISOString().slice(0, 10)}:${crypto.randomUUID()}`;
}

async function read(url: string): Promise<{ html: string; snapshotId: string | null }> {
  const r = await archiveFetch(url, { platform: PLATFORM, useFirecrawl: false, skipCache: true, callerName: WRITER, directFetchOptions: { publicOnly: true, timeout: 25_000 } });
  if (r.statusCode === 403 || r.statusCode === 429) throw new Blocked(`HTTP ${r.statusCode} from ${url}`);
  if (!r.html) throw new Error(`no html for ${url}: ${r.error ?? r.statusCode}`);
  return { html: r.html, snapshotId: r.snapshotId };
}

/** One lot in Basta's public client API (the endpoint joopiter.com's own browser client calls; no key). Null when it cannot be read: the lot then lands only if its page states a status. */
async function fetchBastaItem(saleId: string, itemId: string) {
  const query = 'query($s:String!,$i:String!){ saleItem(saleId:$s,itemId:$i){ status reserveStatus totalBids dates{ openDate closingEnd } } }';
  try {
    const r = await fetch('https://client.api.basta.app/graphql', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ query, variables: { s: saleId, i: itemId } }), signal: AbortSignal.timeout(20_000) }); // guardrail-allow: raw-fetch (Basta JSON GraphQL POST API; archiveFetch reads pages)
    return r.ok ? parseBastaItem(await r.json()) : null;
  } catch { return null; }
}

export interface LandResult { url: string; lot: string; phase: Phase | null; action: string; vehicle_id?: string | null; vehicle_is_new?: boolean; images_added?: number; filled?: string[]; note?: string }

async function consignorBusinessId(sb: Sb): Promise<string | null> {
  const { data } = await sb.from('businesses').select('id').ilike('website', '%wearecurated.com%').order('created_at', { ascending: true }).limit(1);
  return (data as { id: string }[] | null)?.[0]?.id ?? null;
}

async function observationSourceRegistered(sb: Sb): Promise<boolean> {
  const { data } = await sb.from('observation_sources').select('id').eq('slug', PLATFORM).limit(1);
  return !!(data as unknown[] | null)?.length;
}

/** Event columns read before an update: what a re-run changes is compared on these and kept in metadata.update_prior. */
const PRIOR_COLUMNS = ['event_status', 'sold_at', 'current_price', 'bid_count', ...OUTCOME_COLUMNS, 'extraction_method', 'extraction_run_id', 'extractor_version', 'updated_at'];
const BOOKKEEPING = ['extraction_method', 'extraction_run_id', 'extractor_version', 'updated_at', 'sale_outcome_run_id', 'sale_outcome_observed_at', 'price_basis_run_id'];
function sameValue(a: unknown, b: unknown): boolean {
  if (a == null || b == null) return a == null && b == null;
  if (typeof a === 'number' || typeof b === 'number' || /^-?\d+(\.\d+)?$/.test(String(a))) return Number(a) === Number(b);
  if (typeof a === 'string' && /^\d{4}-\d\d-\d\d[T ]/.test(a) && /^\d{4}-\d\d-\d\d[T ]/.test(String(b))) return Date.parse(a) === Date.parse(String(b));
  return JSON.stringify(a) === JSON.stringify(b);
}

export async function landLot(sb: Sb, lot: JoopiterLot, o: { runId: string; auctionName: string | null; dryRun: boolean; now: Date; snapshotId: string | null; consignorId: string | null; obsRegistered: boolean }): Promise<LandResult> {
  const base = { url: lot.url, lot: `${lot.lotNumber ?? '?'} ${lot.name}` };
  const phase = lotPhase(lot, o.now);
  if (!phase) return { ...base, phase, action: 'skipped', note: 'page states neither a status nor clocks' };
  if (!lot.year || !lot.make || !lot.model) return { ...base, phase, action: 'skipped', note: `identity unreadable (year=${lot.year} make=${lot.make} model=${lot.model})` };
  lot = { ...lot, make: normalizeMake(lot.make) ?? lot.make };
  const key = normalizeListingUrlKey(lot.url)!;
  const cols = vehicleColumnsFor(lot, phase, o.runId);

  // 1. the vehicle this lot already is (its own event / discovery_url), 2. the car by VIN, 3. a new vehicle.
  // Each is checked for a deleted or merged row: a merged one answers with its live keeper, a deleted one is never written to.
  const found = (await resolveExistingVehicleId(sb, { url: lot.url, platform: PLATFORM, discoveryUrlIlikePattern: discoveryUrlIlikePattern(lot.url) })).vehicleId;
  const own = await lotTarget(sb, { found: [found], urls: [lot.url] });
  let vehicleId = own.id;
  let how = vehicleId ? 'listing' : '';
  if (!vehicleId && lot.vin) {
    const holder = await findVinHolder(sb, lot.vin);
    if (holder.kind === 'error') throw new Error(`vin lookup failed: ${holder.message}`);
    if (holder.kind === 'ambiguous') return { ...base, phase, action: 'skipped', note: `VIN ${lot.vin} held by ${holder.ids.length} vehicles; not choosing between them` };
    if (holder.kind === 'live') {
      const { data: row, error } = await sb.from('vehicles').select('id,year,make,model,vin').eq('id', holder.id).maybeSingle();
      if (error || !row) throw new Error(`vin lookup failed: ${error?.message ?? 'holder missing'}`);
      const conflict = identityConflict(row as { year: number | null; make: string | null; model: string | null; vin: string | null }, { year: lot.year, make: lot.make, model: lot.model, vin: lot.vin });
      if (conflict) {
        if (!o.dryRun) await recordRevision(sb, { url: lot.url, missing: ['identity_match'], reason: 'bad_data', next_action: 'relink', raised_by: WRITER, vehicle_id: holder.id, detail: { reason: 'different_car', detail: conflict } });
        return { ...base, phase, action: 'refused', vehicle_id: holder.id, note: `identity conflict with the vehicle holding this VIN: ${conflict}` };
      }
      vehicleId = holder.id; how = 'vin';
    }
  }
  if (!vehicleId && own.deleted) {
    if (!o.dryRun) await reportDeletedTarget(sb, { url: lot.url, raised_by: WRITER, vehicle_id: own.deleted });
    return { ...base, phase, action: 'refused', vehicle_id: own.deleted, note: deletedTargetMessage(lot.url) };
  }

  if (o.dryRun) return { ...base, phase, action: vehicleId ? `would_attach_by_${how}` : 'would_insert_vehicle', vehicle_id: vehicleId, images_added: lot.images.length };

  let isNew = false;
  let heldBy: string | null = null; // the deleted vehicle that has this lot's VIN
  let fill: { columns: string[]; values: Record<string, unknown> } | null = null;
  let saleStatus: { from: string | null; to: string } | null = null;
  if (vehicleId) {
    // An existing vehicle (this lot's earlier landing, or another source's): only its empty columns are filled.
    const { data: ex, error } = await sb.from('vehicles').select(['id', 'vin', 'sale_status', 'discovery_url', 'listing_url', ...FILLABLE_COLUMNS].join(',')).eq('id', vehicleId).maybeSingle();
    if (error || !ex) throw new Error(`vehicle read failed for ${vehicleId}: ${error?.message ?? 'missing'}`);
    // The fill never carries a VIN, but the observation below would: a number a deleted vehicle has stays out of it.
    if (lot.vin && !(ex as { vin?: string | null }).vin) {
      const holder = await findVinHolder(sb, lot.vin);
      if (holder.kind === 'error') throw new Error(`vin lookup failed: ${holder.message}`);
      if (holder.kind === 'deleted') heldBy = holder.id;
    }
    const { patch, columns } = fillOnly(ex as Record<string, unknown>, cols);
    if (columns.length) {
      mustWrite('vehicles fill', await sb.from('vehicles').update({ ...patch, updated_at: new Date().toISOString() }).eq('id', vehicleId));
      fill = { columns, values: patch };
    }
    // sale_status follows this lot's outcome, but only on the vehicle that IS this lot (its own listing/discovery url). A car another
    // source holds (Foreman's Diablo, Mecum's) keeps that source's status: this sale is one more event on it, not its status.
    const isThisLot = [ex.discovery_url, ex.listing_url].some((u) => typeof u === 'string' && normalizeListingUrlKey(u) === key);
    const want = cols.sale_status as string | null;
    const have = (ex as Record<string, unknown>).sale_status as string | null;
    if (isThisLot && want && want !== have) {
      mustWrite('vehicles sale_status', await sb.from('vehicles').update({ sale_status: want, updated_at: new Date().toISOString() }).eq('id', vehicleId));
      saleStatus = { from: have ?? null, to: want };
    }
  } else {
    const { result: ins, heldBy: dead } = await writeWithoutHeldVin(sb, cols, (values) => sb.from('vehicles').insert(values).select('id').maybeSingle());
    heldBy = dead;
    if (ins.error || !ins.data) throw new Error(`vehicle insert failed: ${ins.error?.message ?? 'no row'}`);
    vehicleId = (ins.data as { id: string }).id; isNew = true;
  }
  if (heldBy && lot.vin) await reportHeldVin(sb, { url: lot.url, raised_by: WRITER, vin: lot.vin, heldBy, vehicle_id: vehicleId });

  // The episode row. A re-run of a known lot updates it in place (outcome, prices, bids, extraction_run_id, updated_at); what it replaced is kept in
  // metadata.update_prior so that run can be reverted, and metadata.created_run_id names the run that inserted the row (extraction_run_id advances).
  const { data: priorRows, error: pe } = await sb.from('vehicle_events').select(['id', 'metadata', ...PRIOR_COLUMNS].join(',')).eq('vehicle_id', vehicleId).eq('source_platform', PLATFORM).eq('source_listing_id', key).limit(1);
  if (pe) throw new Error(`vehicle_events read failed: ${pe.message}`);
  const prior = ((priorRows ?? []) as Record<string, any>[])[0] ?? null;
  const row = { ...eventRowFor(lot, phase, key, { runId: o.runId, auctionName: o.auctionName, consignorBusinessId: o.consignorId, now: o.now, vehicleFill: fill, vehicleSaleStatus: saleStatus }), vehicle_id: vehicleId } as Record<string, any>;
  let evAction: string;
  if (prior) {
    const changed = PRIOR_COLUMNS.filter((c) => !BOOKKEEPING.includes(c) && c in row && !sameValue(prior[c], row[c]));
    const metaChanged = ['house_lot_status', 'house_item_status', 'house_reserve_status', 'house_final_price_usd', 'price_withheld_reason'].some((k) => !sameValue(prior.metadata?.[k], row.metadata[k]));
    if (!changed.length && !metaChanged && !fill && !saleStatus) evAction = 'unchanged';
    else {
      row.metadata = { ...row.metadata, created_run_id: prior.metadata?.created_run_id ?? prior.extraction_run_id,
        update_prior: { run_id: o.runId, values: Object.fromEntries(PRIOR_COLUMNS.map((c) => [c, prior[c] ?? null])) } };
      const w = await writeVehicleEventByKey(sb, row as VehicleEventRow, { writer: WRITER, runId: o.runId });
      if (w.action === 'error') throw new Error(`vehicle_events write failed: ${w.error}`);
      evAction = w.action;
    }
  } else {
    row.metadata = { ...row.metadata, created_run_id: o.runId };
    const w = await writeVehicleEventByKey(sb, row as VehicleEventRow, { writer: WRITER, runId: o.runId });
    if (w.action === 'error') throw new Error(`vehicle_events write failed: ${w.error}`);
    evAction = w.action;
  }
  const ev = { action: evAction };

  // Photos: only the ones the vehicle does not hold yet.
  let added = 0;
  if (lot.images.length) {
    const { data: have, error } = await sb.from('vehicle_images').select('image_url').eq('vehicle_id', vehicleId).limit(1000);
    if (error) throw new Error(`vehicle_images read failed: ${error.message}`);
    const held = new Set(((have ?? []) as { image_url: string }[]).map((r) => r.image_url));
    const rows = lot.images.slice(0, MAX_IMAGES).filter((u) => !held.has(u)).map((u, i) => ({
      vehicle_id: vehicleId, image_url: u, source: PLATFORM, source_url: u, is_external: true, approval_status: 'auto_approved', is_approved: true, redaction_level: 'none',
      position: held.size + i, display_order: held.size + i, is_primary: held.size === 0 && i === 0,
      exif_data: { source_url: lot.url, discovery_url: lot.url, imported_from: PLATFORM, auction_slug: lot.auctionSlug, lot_number: lot.lotNumber, run_id: o.runId },
    }));
    if (rows.length) {
      const ins = await sb.from('vehicle_images').insert(rows).select('id');
      if (ins.error) throw new Error(`vehicle_images insert failed: ${ins.error.message}`);
      added = ins.data?.length ?? 0;
    }
  }

  // Field evidence, once the source is registered in observation_sources (a migration; before it the vehicle row and event carry the provenance).
  if (o.obsRegistered) {
    const fields: Record<string, unknown> = { year: lot.year, make: lot.make, model: lot.model };
    if (lot.vin) fields.vin = lot.vin;
    if (cols.mileage) fields.mileage = cols.mileage;
    if (lot.exteriorColor) fields.color = lot.exteriorColor;
    if (lot.interiorColor) fields.interior_color = lot.interiorColor;
    if (lot.transmission) fields.transmission = lot.transmission;
    await writeObservation(sb, { writer: "extract-joopiter",
      vehicleId, source: { platform: PLATFORM, url: lot.url, trustScore: 0.8 }, fields, observationKind: phase === 'sold' ? 'sale_result' : 'listing',
      extractionMethod: 'next_flight_parse', sourceSnapshotId: o.snapshotId ?? undefined,
      ...heldVinObservation(heldBy ? lot.vin : null),
    }).catch((e: unknown) => console.warn(`[joopiter] observation write failed for ${vehicleId}: ${e instanceof Error ? e.message : e}`));
  }
  return { ...base, phase, action: isNew ? 'inserted_vehicle' : `attached_by_${how}`, vehicle_id: vehicleId, vehicle_is_new: isNew, images_added: added, filled: fill?.columns, note: `event ${ev.action}` };
}

async function discover(sb: Sb, opts: { backfill: boolean; dryRun: boolean; url?: string | null; runId: string; slugs?: string[] | null }) {
  const now = new Date();
  const out: { run_id: string; dry_run: boolean; sales_read: number; sales_without_cars: string[]; lots: LandResult[]; errors: string[]; stopped?: string; sale_slugs?: string[] } = { run_id: opts.runId, dry_run: opts.dryRun, sales_read: 0, sales_without_cars: [], lots: [], errors: [] };
  const consignorId = await consignorBusinessId(sb);
  const obsRegistered = await observationSourceRegistered(sb);
  let first = true;
  const polite = async () => { if (!first) await sleep(READ_GAP_MS); first = false; };
  try {
    const targets: { auctionSlug: string; ref?: JoopiterLotRef }[] = [];
    const storyOnly = new Set<string>();
    if (opts.url) {
      const canon = canonicalJoopiterUrl(opts.url);
      const m = canon ? /\/auctions\/([a-z0-9-]+)(?:\/([a-z0-9-]+))?$/.exec(canon) : null;
      if (!m) return { ...out, errors: [`not a joopiter auction or lot url: ${opts.url}`] };
      targets.push({ auctionSlug: m[1] });
      if (m[2]) targets[0].ref = { slug: m[2] } as JoopiterLotRef;
    } else {
      await polite();
      const idx = parseAuctionIndex((await read(`${JOOPITER_ORIGIN}/auctions`)).html);
      const slugs = new Set(idx.map((a) => a.slug));
      if (opts.backfill) {
        await polite();
        const xml = (await read(`${JOOPITER_ORIGIN}/sitemap.xml`)).html;
        for (const s of sitemapAuctionSlugs(xml)) slugs.add(s);
        // A story slug that is no sale just 404s into "sales_without_cars"; it costs one read.
        for (const s of sitemapStorySlugs(xml)) if (!s.startsWith('mkt-') && !slugs.has(s)) { slugs.add(s); storyOnly.add(s); }
      }
      out.sale_slugs = [...slugs];
      for (const s of slugs) if (!opts.slugs || opts.slugs.includes(s)) targets.push({ auctionSlug: s });
    }
    for (const t of targets) {
      await polite();
      let html: string;
      try { html = (await read(`${JOOPITER_ORIGIN}/auctions/${t.auctionSlug}`)).html; } catch (e) {
        if (e instanceof Blocked) throw e;
        // One unreadable sale page does not end the run; a story slug that is no sale is expected to be unreadable.
        if (storyOnly.has(t.auctionSlug)) out.sales_without_cars.push(t.auctionSlug); else out.errors.push(`${t.auctionSlug}: ${e instanceof Error ? e.message : String(e)}`);
        continue;
      }
      const page = parseAuctionPage(html, t.auctionSlug);
      out.sales_read++;
      const lots = t.ref ? page.lots.filter((l) => l.slug === t.ref!.slug) : page.lots;
      if (!lots.length) { out.sales_without_cars.push(t.auctionSlug); continue; }
      for (const ref of lots) {
        try {
          await polite();
          const { html: lotHtml, snapshotId } = await read(ref.url);
          let lot = parseLotPage(lotHtml, ref);
          // A private-sale lot has no bidding state on its page; Basta's public record says whether it is still open.
          if (lot.isPrivateSale && !lot.house && lot.bastaItemId && ref.bastaSaleId) lot = applyBastaListing(lot, await fetchBastaItem(ref.bastaSaleId, lot.bastaItemId));
          out.lots.push(await landLot(sb, lot, { runId: opts.runId, auctionName: page.name, dryRun: opts.dryRun, now, snapshotId, consignorId, obsRegistered }));
        } catch (e) {
          if (e instanceof Blocked) throw e;
          out.errors.push(`${ref.url}: ${e instanceof Error ? e.message : String(e)}`);
        }
      }
    }
  } catch (e) {
    if (e instanceof Blocked) out.stopped = e.message; else out.errors.push(e instanceof Error ? e.message : String(e));
  }
  return out;
}

type RevEvent = { id: string; vehicle_id: string; extraction_run_id: string | null; metadata: Record<string, any> | null };

async function revert(sb: Sb, runId: string, confirm: boolean, scope: 'run' | 'fills' = 'run') {
  const rep: Record<string, unknown> = { run_id: runId, confirm, scope };
  // Reads are keyed by source_platform (this producer's rows only) and then by vehicle ids; never a JSON path over a whole table.
  const { data: events, error } = await sb.from('vehicle_events').select('id,vehicle_id,extraction_run_id,metadata').eq('source_platform', PLATFORM).limit(5000);
  if (error) throw new Error(`events read failed: ${error.message}`);
  const all = (events ?? []) as RevEvent[];
  const created = all.filter((e) => (e.metadata?.created_run_id ?? e.extraction_run_id) === runId);
  const createdSet = new Set(created.map((e) => e.id));
  // Updated by this run: a row it did not insert whose latest update is this run's (update_prior holds what the run replaced).
  const updated = all.filter((e) => !createdSet.has(e.id) && e.extraction_run_id === runId && e.metadata?.update_prior?.run_id === runId);
  const fillEvents = all.filter((e) => e.metadata?.vehicle_fill?.run_id === runId);
  const statusEvents = all.filter((e) => e.metadata?.vehicle_sale_status?.run_id === runId);
  const vids = [...new Set(all.map((e) => e.vehicle_id))];
  const { data: vrows, error: ce } = vids.length ? await sb.from('vehicles').select('id,origin_metadata,deleted_at').in('id', vids) : { data: [], error: null };
  if (ce) throw new Error(`vehicles read failed: ${ce.message}`);
  const createdIds = ((vrows ?? []) as { id: string; origin_metadata: { joopiter_run_id?: string } | null; deleted_at: string | null }[])
    .filter((v) => v.origin_metadata?.joopiter_run_id === runId && !v.deleted_at).map((v) => v.id);
  const imgs: { id: string }[] = [];
  for (let i = 0; i < vids.length; i += 10) {
    const { data: irows, error: ie } = await sb.from('vehicle_images').select('id,exif_data').in('vehicle_id', vids.slice(i, i + 10)).eq('source', PLATFORM).limit(5000);
    if (ie) throw new Error(`images read failed: ${ie.message}`);
    for (const r of (irows ?? []) as { id: string; exif_data: { run_id?: string } | null }[]) if (r.exif_data?.run_id === runId) imgs.push({ id: r.id });
  }
  const fills = fillEvents.filter((e) => !createdIds.includes(e.vehicle_id));
  Object.assign(rep, { events_inserted: created.length, events_updated: updated.length, images: imgs.length, vehicles_created: createdIds.length, vehicles_filled: fills.length, sale_status_changes: statusEvents.length });
  if (!confirm) return rep;
  const done = { images_deleted: 0, events_deleted: 0, events_restored: 0, fills_undone: 0, sale_status_restored: 0, vehicles_soft_deleted: 0 };
  if (scope === 'run' && imgs.length) { mustWrite('images delete', await sb.from('vehicle_images').delete().in('id', imgs.map((i) => i.id))); done.images_deleted = imgs.length; }
  for (const e of fills) {
    const f = e.metadata!.vehicle_fill as { columns: string[]; values: Record<string, unknown> };
    const { data: cur } = await sb.from('vehicles').select(f.columns.join(',')).eq('id', e.vehicle_id).maybeSingle();
    const undo: Record<string, null> = {};
    for (const c of f.columns) if (cur && (cur as Record<string, unknown>)[c] === f.values[c]) undo[c] = null;
    if (Object.keys(undo).length) { mustWrite('fill undo', await sb.from('vehicles').update(undo).eq('id', e.vehicle_id)); done.fills_undone++; }
  }
  if (scope === 'fills') return { ...rep, ...done };
  for (const e of statusEvents) {
    const st = e.metadata!.vehicle_sale_status as { from: string | null; to: string };
    const { data: cur } = await sb.from('vehicles').select('sale_status').eq('id', e.vehicle_id).maybeSingle();
    if (cur && (cur as { sale_status: string | null }).sale_status === st.to && !createdIds.includes(e.vehicle_id)) {
      mustWrite('sale_status restore', await sb.from('vehicles').update({ sale_status: st.from, updated_at: new Date().toISOString() }).eq('id', e.vehicle_id)); done.sale_status_restored++;
    }
  }
  // Rows the run updated go back to what it replaced (all the columns it compared, extraction_run_id and updated_at included).
  for (const e of updated) {
    const { update_prior, vehicle_sale_status: _vs, ...meta } = e.metadata!;
    mustWrite('event restore', await sb.from('vehicle_events').update({ ...update_prior.values, metadata: { ...meta, reverted_runs: [...(meta.reverted_runs ?? []), runId] } }).eq('id', e.id));
    done.events_restored++;
  }
  if (created.length) { mustWrite('events delete', await sb.from('vehicle_events').delete().in('id', created.map((e) => e.id))); done.events_deleted = created.length; }
  for (const id of createdIds) {
    const { count } = await sb.from('vehicle_events').select('id', { count: 'exact', head: true }).eq('vehicle_id', id);
    if (!count) { mustWrite('vehicle soft delete', await sb.from('vehicles').update({ deleted_at: new Date().toISOString(), is_public: false }).eq('id', id)); done.vehicles_soft_deleted++; }
  }
  return { ...rep, ...done };
}

if (import.meta.main) Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  try {
    const sb = createClient(Deno.env.get('SUPABASE_URL') ?? '', projectSecretKey() ?? '');
    const body = req.method === 'POST' ? await req.json().catch(() => ({})) : {};
    if (body.action === 'version') { const r = await codeRev(); return json({ writer: WRITER, version: VERSION, code_rev: r.rev, rev_source: r.source }); }
    if (body.action === 'revert') {
      if (typeof body.run_id !== 'string' || !body.run_id.startsWith(`${WRITER}:`)) return json({ error: 'run_id of an extract-joopiter run is required' }, 400);
      return json(await revert(sb, body.run_id, body.confirm === true, body.scope === 'fills' ? 'fills' : 'run'));
    }
    return json(await discover(sb, { backfill: body.backfill === true, dryRun: body.dry_run === true, url: typeof body.url === 'string' ? body.url : null, runId: await newRunId(), slugs: Array.isArray(body.slugs) ? body.slugs.filter((x: unknown): x is string => typeof x === 'string') : null }));
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
