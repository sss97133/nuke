// Write one vehicle_events row (a listing episode) by its listing key.
//
// vehicle_events' listing key is the PARTIAL unique index idx_vehicle_events_dedup
// (vehicle_id, source_platform, source_listing_id) WHERE source_listing_id IS NOT NULL. There is no non-partial unique key.
// PostgREST's onConflict cannot carry that WHERE, and Postgres only infers a partial unique index when the conflict
// target states its predicate. So every `.upsert(..., { onConflict: 'source_platform,source_listing_id' })` fails with
// "there is no unique or exclusion constraint matching the ON CONFLICT specification": 60 Gooding lots on 2026-10-06
// 12:10–13:00Z, and 113 such errors in postgres_logs in that hour.
// This helper writes the way extract-bat-core does, by the key. It reads the live row, updates it by id if it exists,
// and otherwise inserts. If the insert loses a race to another writer (23505), it reads and updates once more.
//
// Clocks on a live row are fill-only. The lander writes sold_at or ended_at only where the live row has NULL. It never
// clears a stated clock and never overwrites one in place; corrections go through the supersession writer.
// A row whose clocks were corrected by that writer carries metadata.clock_locked_by_supersession, or a non-empty
// metadata.episode_supersessions. On such a row the lander also leaves the clock metadata (*_method, *_precision,
// sold_at_basis) as it is, keeps the marker, and reports action 'updated_clock_locked'. Metadata is merged into the live
// row's, never replaced, so other writers' keys survive.

export type VehicleEventRow = Record<string, unknown> & {
  vehicle_id: string | null | undefined;
  source_platform: string;
  source_listing_id: string | null | undefined;
  metadata?: Record<string, unknown> | null;
};

export type VehicleEventWriteResult =
  | { action: 'updated' | 'updated_clock_locked' | 'inserted'; id: string | null }
  | { action: 'skipped'; reason: string }
  | { action: 'error'; error: string; code: string | null };

// The minimal PostgREST surface this needs; tests pass a stub.
type Client = { from: (table: string) => any };
type LiveRow = { id: string; metadata: Record<string, unknown> | null; sold_at?: string | null; ended_at?: string | null; event_status?: string; event_type?: string; source_url?: string; identity_check?: string | null; source_suspect?: string[] | null; vehicle_event_metadata_digest?: string };

/** Opt-in retained-listing policy. Existing auction landers keep their current behavior. */
export interface VehicleEventWritePolicy {
  preserveEventStatus?: boolean;
  /** Update only the still-active episode selected before a remote revisit. Never recreate it. */
  expectedListing?: {
    id: string; updatedAt: string; currentPrice: number | null; currency: string | null; bidCount: number | null; digest: string;
    /** Rotate a bound revisit without rewriting metadata, source evidence or price. */
    attemptOnly?: boolean;
  };
  /** Opt-in native active-auction projection; scheduled ends may advance under exact row guards. */
  activeAuction?: { sourceUrl: string; now: string };
  /** Existing service-only digest retains full metadata CAS without placing galleries in request URLs. */
  compactMetadataCas?: boolean;
  sourceObservedAt?: string;
  /** CC snapshot transitions must not arbitrate two different receipts at the same source clock. */
  rejectEqualClockDifferentObservation?: boolean;
  /** Writer name stored as extraction_method on insert (e.g. 'extract-mecum'). Never overwrites a row-supplied value. */
  writer?: string;
  /** Run id stored as extraction_run_id on insert; defaults to one id per isolate. */
  runId?: string;
}

// One run id per isolate (edge invocation lifetime), so rows from one run can be found and reverted together.
const ISOLATE_RUN_ID = `${new Date().toISOString().slice(0, 10)}:${crypto.randomUUID()}`;

/** Provenance for a new row: the caller's writer/run, else this lander's name, so no insert reaches the trigger unattributed. */
export function withProvenance(row: VehicleEventRow, policy: VehicleEventWritePolicy): VehicleEventRow {
  const writer = policy.writer ?? `vehicleEventWrite:${row.source_platform}`;
  return {
    ...row,
    extraction_method: row.extraction_method ?? writer,
    extraction_run_id: row.extraction_run_id ?? policy.runId ?? `${writer}:${ISOLATE_RUN_ID}`,
  };
}

const CLOCK_FIELDS = ['sold_at', 'ended_at'] as const;
const CLOCK_METADATA = [
  'clock_locked_by_supersession', 'episode_supersessions',
  'sold_at_method', 'sold_at_precision', 'ended_at_method', 'ended_at_precision', 'sold_at_basis',
];

export function clocksLocked(metadata: Record<string, unknown> | null | undefined): boolean {
  if (!metadata) return false;
  if (metadata.clock_locked_by_supersession) return true;
  const sup = metadata.episode_supersessions;
  return Array.isArray(sup) && sup.length > 0;
}

/** The update for a live row: clocks fill-only, metadata merged; on a locked row, no clock column or clock metadata. */
export function patchForLiveRow(live: LiveRow, row: VehicleEventRow): { patch: Record<string, unknown>; locked: boolean } {
  const locked = clocksLocked(live.metadata);
  const patch: Record<string, unknown> = { ...row };
  const merged: Record<string, unknown> = { ...(live.metadata ?? {}), ...(row.metadata ?? {}) };
  for (const f of CLOCK_FIELDS) {
    if (locked || patch[f] == null || live[f] != null) delete patch[f];
  }
  if (locked) {
    for (const k of CLOCK_METADATA) {
      if (live.metadata && k in live.metadata) merged[k] = live.metadata[k];
      else delete merged[k];
    }
  }
  patch.metadata = merged;
  return { patch, locked };
}

async function readByKey(supabase: Client, row: VehicleEventRow, policy: VehicleEventWritePolicy) {
  return await supabase
    .from('vehicle_events')
    .select('id, metadata, sold_at, ended_at' + (policy.activeAuction || policy.expectedListing ? ',event_status,event_type,source_url,identity_check,source_suspect' : '') + (policy.compactMetadataCas ? ',vehicle_event_metadata_digest' : ''))
    .eq('vehicle_id', row.vehicle_id)
    .eq('source_platform', row.source_platform)
    .eq('source_listing_id', row.source_listing_id)
    .limit(1);
}

function err(e: { message?: string; code?: string } | string): VehicleEventWriteResult {
  return typeof e === 'string'
    ? { action: 'error', error: e, code: null }
    : { action: 'error', error: String(e.message ?? e), code: e.code ?? null };
}

async function updateLive(supabase: Client, live: LiveRow, row: VehicleEventRow, policy: VehicleEventWritePolicy): Promise<VehicleEventWriteResult> {
  const expected = policy.expectedListing;
  if (expected && (expected.id !== live.id || live.sold_at != null || live.ended_at != null || clocksLocked(live.metadata)
    || live.identity_check === 'mismatch' || (live.source_suspect?.length ?? 0) > 0
    || expected.digest !== live.vehicle_event_metadata_digest)) {
    return { action: 'skipped', reason: 'listing changed before revisit' };
  }
  if (policy.activeAuction) {
    const clock = Date.parse(policy.activeAuction.now);
    if (!Number.isFinite(clock) || live.event_type !== 'auction' || !['active', 'live'].includes(live.event_status ?? '')
      || live.source_url !== policy.activeAuction.sourceUrl || live.sold_at != null
      || live.identity_check === 'mismatch' || (live.source_suspect?.length ?? 0) > 0 || clocksLocked(live.metadata))
      return { action: 'skipped', reason: 'active auction ownership, terminal or clock guard' };
  }
  if (policy.compactMetadataCas && !/^[0-9a-f]{64}$/.test(live.vehicle_event_metadata_digest ?? ''))
    return { action: 'skipped', reason: 'metadata digest unavailable' };
  const prior = Date.parse(String(live.metadata?.source_observed_at ?? ''));
  const incoming = Date.parse(policy.sourceObservedAt ?? '');
  if (Number.isFinite(prior) && Number.isFinite(incoming) && incoming < prior) {
    return { action: 'skipped', reason: 'older source observation' };
  }
  if (policy.activeAuction && live.ended_at != null && Date.parse(String(row.ended_at)) !== Date.parse(live.ended_at)
    && Number.isFinite(prior) && !(incoming > prior)) return { action: 'skipped', reason: 'scheduled end requires a newer source observation' };
  if (policy.rejectEqualClockDifferentObservation && Number.isFinite(prior) && incoming === prior
    && (typeof row.metadata?.auction_observation_id !== 'string' || !row.metadata.auction_observation_id
      || live.metadata?.auction_observation_id !== row.metadata.auction_observation_id))
    return { action: 'skipped', reason: 'different auction observations at the same source clock' };
  const { patch, locked } = patchForLiveRow(live, row);
  if (policy.preserveEventStatus) delete patch.event_status;
  if (policy.activeAuction && row.ended_at != null && Date.parse(String(row.ended_at)) > Date.parse(policy.activeAuction.now))
    patch.ended_at = row.ended_at; // This guarded active row owns a scheduled end, never a terminal outcome.
  const changes = expected?.attemptOnly ? { updated_at: policy.sourceObservedAt } : patch;
  let update = supabase.from('vehicle_events').update(changes).eq('id', live.id);
  if (policy.sourceObservedAt) {
    // Compare the metadata version we merged, including supersession locks: a concurrent writer must win.
    update = policy.compactMetadataCas ? update.eq('vehicle_event_metadata_digest', live.vehicle_event_metadata_digest)
      : live.metadata == null ? update.is('metadata', null) : update.eq('metadata', JSON.stringify(live.metadata));
  }
  if (expected) {
    update = update.eq('updated_at', expected.updatedAt).eq('event_status', 'active').eq('event_type', 'listing')
      .eq('vehicle_id', row.vehicle_id).eq('source_platform', row.source_platform).eq('source_listing_id', row.source_listing_id)
      .eq('source_url', row.source_url).is('sold_at', null).is('ended_at', null);
    update = expected.currency == null ? update.is('currency_code', null) : update.eq('currency_code', expected.currency);
    update = expected.bidCount == null ? update.is('bid_count', null) : update.eq('bid_count', expected.bidCount);
    update = expected.currentPrice == null ? update.is('current_price', null) : update.eq('current_price', expected.currentPrice);
  }
  if (policy.activeAuction) {
    update = update.eq('event_status', live.event_status).eq('event_type', 'auction').eq('source_url', live.source_url).is('sold_at', null);
    update = live.ended_at == null ? update.is('ended_at', null) : update.eq('ended_at', live.ended_at);
  }
  if (policy.activeAuction || expected) {
    update = live.identity_check == null ? update.is('identity_check', null) : update.eq('identity_check', live.identity_check);
    update = live.source_suspect == null ? update.is('source_suspect', null) : update.eq('source_suspect', '{}');
  }
  const upd = await update.select('id').limit(1);
  if (upd.error) return err(upd.error);
  if (policy.sourceObservedAt && (!Array.isArray(upd.data) || upd.data.length === 0)) {
    return { action: 'skipped', reason: 'listing changed during projection; retry' };
  }
  return { action: locked ? 'updated_clock_locked' : 'updated', id: live.id };
}

export async function writeVehicleEventByKey(supabase: Client, row: VehicleEventRow, policy: VehicleEventWritePolicy = {}): Promise<VehicleEventWriteResult> {
  if (!row.vehicle_id) return { action: 'skipped', reason: 'no vehicle_id' };
  if (!row.source_platform) return { action: 'skipped', reason: 'no source_platform' };
  if (!row.source_listing_id) return { action: 'skipped', reason: 'no source_listing_id' };
  if (policy.sourceObservedAt && !Number.isFinite(Date.parse(policy.sourceObservedAt))) return { action: 'skipped', reason: 'invalid source observation clock' };

  if ((policy.compactMetadataCas || policy.rejectEqualClockDifferentObservation) && !policy.sourceObservedAt) return { action: 'skipped', reason: 'compact CAS requires source observation clock' };
  if (policy.activeAuction && (!policy.sourceObservedAt || !Number.isFinite(Date.parse(policy.sourceObservedAt)) || row.event_type !== 'auction' || row.source_url !== policy.activeAuction.sourceUrl
    || !['active', 'live'].includes(String(row.event_status)) || !Number.isFinite(Date.parse(policy.activeAuction.now))
    || !Number.isFinite(Date.parse(String(row.ended_at))) || Date.parse(String(row.ended_at)) <= Date.parse(policy.activeAuction.now)))
    return { action: 'skipped', reason: 'invalid active auction projection' };
  if (policy.expectedListing && (!policy.compactMetadataCas || !policy.expectedListing.updatedAt || row.event_type !== 'listing' || !row.source_url))
    return { action: 'skipped', reason: 'invalid listing revisit' };
  const sel = await readByKey(supabase, row, policy);
  if (sel.error) return err(sel.error);
  if (Array.isArray(sel.data) && sel.data.length > 0) return await updateLive(supabase, sel.data[0] as LiveRow, row, policy);

  if (policy.expectedListing) return { action: 'skipped', reason: 'listing disappeared before revisit' };
  const ins = await supabase.from('vehicle_events').insert(withProvenance(row, policy)).select('id').limit(1);
  if (!ins.error) {
    const id = Array.isArray(ins.data) && ins.data.length > 0 ? (ins.data[0] as { id?: string }).id ?? null : null;
    return { action: 'inserted', id };
  }
  if (String(ins.error.code ?? '') === '23505') {
    const again = await readByKey(supabase, row, policy);
    if (again.error) return err(again.error);
    if (Array.isArray(again.data) && again.data.length > 0) return await updateLive(supabase, again.data[0] as LiveRow, row, policy);
  }
  return err(ins.error);
}

/** writeVehicleEventByKey bound to a writer name, so every insert from that function carries its extraction_method. */
export function vehicleEventWriterFor(writer: string) {
  return (supabase: Client, row: VehicleEventRow, policy: VehicleEventWritePolicy = {}) =>
    writeVehicleEventByKey(supabase, row, { writer, ...policy });
}
