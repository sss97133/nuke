/**
 * extract-joopiter: car lots of Joopiter (joopiter.com) auctions into vehicles + vehicle_events + vehicle_images.
 * Joopiter sells cars only sometimes; a car lot is a lot whose productType is "Vehicle" (see _shared/joopiterLot.ts).
 * CURATED (wearecurated.com, Miami) is its automotive partner and the consignor of the Icons sale: the lot copy's last
 * ownership line names it, which lands as vehicle_events.seller_identifier plus metadata.consignor_business_id.
 *
 *   POST {}                                   -> discover: /auctions (current + upcoming sales), read each sale page, land its car lots
 *   POST { "backfill": true }                 -> also every sale slug in sitemap.xml (closed sales, one car each so far)
 *   POST { "url": "<lot url>" }               -> one lot
 *   POST { ..., "dry_run": true }             -> read and parse, resolve the vehicle, write nothing but the retained page captures; returns what would land
 *   POST { "action": "revert", "run_id": R }  -> report what run R wrote; with "confirm": true, undo it (below); "scope": "fills" undoes only the columns it filled on existing vehicles
 *
 * Writes go through the shared landers: resolveExistingVehicleId (listing key, then discovery_url), a VIN lookup before any
 * insert (a car another source already holds gets this sale as one more vehicle_events row, never a second vehicle; its
 * empty columns are filled, nothing is overwritten), identityConflict/recordRevision for a VIN that names a different car,
 * writeVehicleEventByKey (extraction_method / extraction_run_id on every insert), archiveFetch for every page read.
 * Reads are 1.2 s apart, direct HTTP only (no Firecrawl), and the run stops on a 403/429.
 *
 * Revert (by run id): deletes the vehicle_events inserted by the run (extraction_run_id), the vehicle_images tagged
 * exif_data.run_id, nulls the vehicle columns the run filled on an existing vehicle (metadata.vehicle_fill, only where the value
 * is still the one written), and soft-deletes vehicles the run created (origin_metadata.joopiter_run_id) that hold no other event.
 */
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
import { requireAdminOrService, requireWriteAuth } from '../_shared/writeGuard.ts';
import { projectSecretKey } from '../_shared/supabaseKeys.ts';
import { archiveFetch } from '../_shared/archiveFetch.ts';
import { normalizeListingUrlKey } from '../_shared/listingUrl.ts';
import { resolveExistingVehicleId, discoveryUrlIlikePattern } from '../_shared/resolveVehicleForListing.ts';
import { writeVehicleEventByKey } from '../_shared/vehicleEventWrite.ts';
import { identityConflict } from '../_shared/identityMatch.ts';
import { recordRevision } from '../_shared/revision.ts';
import { normalizeMake } from '../_shared/normalizeVehicle.ts';
import { writeObservation } from '../_shared/observationWriter.ts';
import { mustWrite } from '../_shared/writeResult.ts';
import {
  canonicalJoopiterUrl, JOOPITER_ORIGIN, lotPhase, parseAuctionIndex, parseAuctionPage, parseLotPage, sitemapAuctionSlugs, type JoopiterLot, type JoopiterLotRef,
} from '../_shared/joopiterLot.ts';
import { eventRowFor, fillOnly, FILLABLE_COLUMNS, PLATFORM, VERSION, vehicleColumnsFor, WRITER, type Phase } from './landing.ts';

const READ_GAP_MS = 1200;
const MAX_IMAGES = 150;
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });

// deno-lint-ignore no-explicit-any
type Sb = any;
class Blocked extends Error {}

export function newRunId(): string {
  return `${WRITER}:${VERSION}${Deno.env.get('GIT_SHA') ? `+${Deno.env.get('GIT_SHA')!.slice(0, 9)}` : ''}:${new Date().toISOString().slice(0, 10)}:${crypto.randomUUID()}`;
}

async function read(url: string): Promise<{ html: string; snapshotId: string | null }> {
  const r = await archiveFetch(url, { platform: PLATFORM, useFirecrawl: false, skipCache: true, callerName: WRITER, directFetchOptions: { publicOnly: true, timeout: 25_000 } });
  if (r.statusCode === 403 || r.statusCode === 429) throw new Blocked(`HTTP ${r.statusCode} from ${url}`);
  if (!r.html) throw new Error(`no html for ${url}: ${r.error ?? r.statusCode}`);
  return { html: r.html, snapshotId: r.snapshotId };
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

async function landLot(sb: Sb, lot: JoopiterLot, o: { runId: string; auctionName: string | null; dryRun: boolean; now: Date; snapshotId: string | null; consignorId: string | null; obsRegistered: boolean }): Promise<LandResult> {
  const base = { url: lot.url, lot: `${lot.lotNumber ?? '?'} ${lot.name}` };
  const phase = lotPhase(lot, o.now);
  if (!phase) return { ...base, phase, action: 'skipped', note: 'page states neither a status nor clocks' };
  if (!lot.year || !lot.make || !lot.model) return { ...base, phase, action: 'skipped', note: `identity unreadable (year=${lot.year} make=${lot.make} model=${lot.model})` };
  lot = { ...lot, make: normalizeMake(lot.make) ?? lot.make };
  const key = normalizeListingUrlKey(lot.url)!;
  const cols = vehicleColumnsFor(lot, phase, o.runId);

  // 1. the vehicle this lot already is (its own event / discovery_url), 2. the car by VIN, 3. a new vehicle.
  let { vehicleId } = await resolveExistingVehicleId(sb, { url: lot.url, platform: PLATFORM, discoveryUrlIlikePattern: discoveryUrlIlikePattern(lot.url) });
  let how = vehicleId ? 'listing' : '';
  if (!vehicleId && lot.vin) {
    const { data, error } = await sb.from('vehicles').select('id,year,make,model,vin,status,deleted_at').eq('vin', lot.vin).is('deleted_at', null).neq('status', 'merged').limit(2);
    if (error) throw new Error(`vin lookup failed: ${error.message}`);
    const rows = (data ?? []) as { id: string; year: number | null; make: string | null; model: string | null; vin: string | null }[];
    if (rows.length > 1) return { ...base, phase, action: 'skipped', note: `VIN ${lot.vin} held by ${rows.length} vehicles; not choosing between them` };
    if (rows.length === 1) {
      const conflict = identityConflict(rows[0], { year: lot.year, make: lot.make, model: lot.model, vin: lot.vin });
      if (conflict) {
        if (!o.dryRun) await recordRevision(sb, { url: lot.url, missing: ['identity_match'], reason: 'bad_data', next_action: 'relink', raised_by: WRITER, vehicle_id: rows[0].id, detail: { reason: 'different_car', detail: conflict } });
        return { ...base, phase, action: 'refused', vehicle_id: rows[0].id, note: `identity conflict with the vehicle holding this VIN: ${conflict}` };
      }
      vehicleId = rows[0].id; how = 'vin';
    }
  }

  if (o.dryRun) return { ...base, phase, action: vehicleId ? `would_attach_by_${how}` : 'would_insert_vehicle', vehicle_id: vehicleId, images_added: lot.images.length };

  let isNew = false;
  let fill: { columns: string[]; values: Record<string, unknown> } | null = null;
  if (vehicleId) {
    // An existing vehicle (this lot's earlier landing, or another source's): only its empty columns are filled.
    const { data: ex, error } = await sb.from('vehicles').select(['id', ...FILLABLE_COLUMNS].join(',')).eq('id', vehicleId).maybeSingle();
    if (error || !ex) throw new Error(`vehicle read failed for ${vehicleId}: ${error?.message ?? 'missing'}`);
    const { patch, columns } = fillOnly(ex as Record<string, unknown>, cols);
    if (columns.length) {
      mustWrite('vehicles fill', await sb.from('vehicles').update({ ...patch, updated_at: new Date().toISOString() }).eq('id', vehicleId));
      fill = { columns, values: patch };
    }
  } else {
    const ins = await sb.from('vehicles').insert(cols).select('id').maybeSingle();
    if (ins.error || !ins.data) throw new Error(`vehicle insert failed: ${ins.error?.message ?? 'no row'}`);
    vehicleId = (ins.data as { id: string }).id; isNew = true;
  }

  const ev = await writeVehicleEventByKey(sb, { ...eventRowFor(lot, phase, key, { runId: o.runId, auctionName: o.auctionName, consignorBusinessId: o.consignorId, now: o.now, vehicleFill: fill }), vehicle_id: vehicleId }, { writer: WRITER, runId: o.runId });
  if (ev.action === 'error') throw new Error(`vehicle_events write failed: ${ev.error}`);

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
    await writeObservation(sb, {
      vehicleId, source: { platform: PLATFORM, url: lot.url, trustScore: 0.8 }, fields, observationKind: phase === 'sold' ? 'sale_result' : 'listing',
      extractionMethod: 'next_flight_parse', sourceSnapshotId: o.snapshotId ?? undefined,
    }).catch((e: unknown) => console.warn(`[joopiter] observation write failed for ${vehicleId}: ${e instanceof Error ? e.message : e}`));
  }
  return { ...base, phase, action: isNew ? 'inserted_vehicle' : `attached_by_${how}`, vehicle_id: vehicleId, vehicle_is_new: isNew, images_added: added, filled: fill?.columns, note: `event ${ev.action}` };
}

async function discover(sb: Sb, opts: { backfill: boolean; dryRun: boolean; url?: string | null; runId: string }) {
  const now = new Date();
  const out: { run_id: string; dry_run: boolean; sales_read: number; sales_without_cars: string[]; lots: LandResult[]; errors: string[]; stopped?: string } = { run_id: opts.runId, dry_run: opts.dryRun, sales_read: 0, sales_without_cars: [], lots: [], errors: [] };
  const consignorId = await consignorBusinessId(sb);
  const obsRegistered = await observationSourceRegistered(sb);
  let first = true;
  const polite = async () => { if (!first) await sleep(READ_GAP_MS); first = false; };
  try {
    const targets: { auctionSlug: string; ref?: JoopiterLotRef }[] = [];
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
      if (opts.backfill) { await polite(); for (const s of sitemapAuctionSlugs((await read(`${JOOPITER_ORIGIN}/sitemap.xml`)).html)) slugs.add(s); }
      for (const s of slugs) targets.push({ auctionSlug: s });
    }
    for (const t of targets) {
      await polite();
      const { html } = await read(`${JOOPITER_ORIGIN}/auctions/${t.auctionSlug}`);
      const page = parseAuctionPage(html, t.auctionSlug);
      out.sales_read++;
      const lots = t.ref ? page.lots.filter((l) => l.slug === t.ref!.slug) : page.lots;
      if (!lots.length) { out.sales_without_cars.push(t.auctionSlug); continue; }
      for (const ref of lots) {
        try {
          await polite();
          const { html: lotHtml, snapshotId } = await read(ref.url);
          const lot = parseLotPage(lotHtml, ref);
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

async function revert(sb: Sb, runId: string, confirm: boolean, scope: 'run' | 'fills' = 'run') {
  const rep: Record<string, unknown> = { run_id: runId, confirm, scope };
  const { data: events, error } = await sb.from('vehicle_events').select('id,vehicle_id,metadata').eq('extraction_run_id', runId).eq('source_platform', PLATFORM);
  if (error) throw new Error(`events read failed: ${error.message}`);
  const evs = (events ?? []) as { id: string; vehicle_id: string; metadata: { vehicle_fill?: { run_id: string; columns: string[]; values: Record<string, unknown> } } | null }[];
  // Everything below is keyed by the run's vehicle ids (primary-key / vehicle_id reads), never by a JSON path over the whole table.
  const vids = [...new Set(evs.map((e) => e.vehicle_id))];
  const { data: vrows, error: ce } = vids.length ? await sb.from('vehicles').select('id,origin_metadata,deleted_at').in('id', vids) : { data: [], error: null };
  if (ce) throw new Error(`vehicles read failed: ${ce.message}`);
  const createdIds = ((vrows ?? []) as { id: string; origin_metadata: { joopiter_run_id?: string } | null; deleted_at: string | null }[])
    .filter((v) => v.origin_metadata?.joopiter_run_id === runId && !v.deleted_at).map((v) => v.id);
  const { data: irows, error: ie } = vids.length ? await sb.from('vehicle_images').select('id,exif_data').in('vehicle_id', vids).eq('source', PLATFORM).limit(5000) : { data: [], error: null };
  if (ie) throw new Error(`images read failed: ${ie.message}`);
  const imgs = ((irows ?? []) as { id: string; exif_data: { run_id?: string } | null }[]).filter((i) => i.exif_data?.run_id === runId);
  const fills = evs.filter((e) => e.metadata?.vehicle_fill?.run_id === runId && !createdIds.includes(e.vehicle_id));
  Object.assign(rep, { events: evs.length, images: imgs.length, vehicles_created: createdIds.length, vehicles_filled: fills.length });
  if (!confirm) return rep;
  const done = { images_deleted: 0, events_deleted: 0, fills_undone: 0, vehicles_soft_deleted: 0 };
  if (scope === 'run' && imgs.length) { mustWrite('images delete', await sb.from('vehicle_images').delete().in('id', imgs.map((i) => i.id))); done.images_deleted = imgs.length; }
  for (const e of fills) {
    const f = e.metadata!.vehicle_fill!;
    const { data: cur } = await sb.from('vehicles').select(f.columns.join(',')).eq('id', e.vehicle_id).maybeSingle();
    const undo: Record<string, null> = {};
    for (const c of f.columns) if (cur && (cur as Record<string, unknown>)[c] === f.values[c]) undo[c] = null;
    if (Object.keys(undo).length) { mustWrite('fill undo', await sb.from('vehicles').update(undo).eq('id', e.vehicle_id)); done.fills_undone++; }
  }
  if (scope === 'fills') return { ...rep, ...done };
  if (evs.length) { mustWrite('events delete', await sb.from('vehicle_events').delete().in('id', evs.map((e) => e.id))); done.events_deleted = evs.length; }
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
    if (body.action === 'revert') {
      if (typeof body.run_id !== 'string' || !body.run_id.startsWith(`${WRITER}:`)) return json({ error: 'run_id of an extract-joopiter run is required' }, 400);
      return json(await revert(sb, body.run_id, body.confirm === true, body.scope === 'fills' ? 'fills' : 'run'));
    }
    return json(await discover(sb, { backfill: body.backfill === true, dryRun: body.dry_run === true, url: typeof body.url === 'string' ? body.url : null, runId: newRunId() }));
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
