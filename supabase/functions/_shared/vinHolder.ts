/**
 * Which vehicle holds a VIN, for a writer that wants to put a lot on that vehicle.
 *
 *   live       the car: a live row holds it, or a merged row whose chain ends on a live keeper
 *   deleted    only a deleted, unmerged row holds it. NOT the car: nothing may be written to it. The number is still taken
 *              (enforce_vin_uniqueness counts deleted rows), so the lot keeps or makes its own vehicle without the vin column
 *              and reportHeldVin() files the pair
 *   ambiguous  several live rows hold it (a short chassis number is unique per make only): no single car
 *   none       nobody holds it
 *   error      the read failed: not "none"
 *
 * 11,942 deleted, unmerged vehicles held a 17-character VIN on 2026-12-23 (every heap page read, by TID range), 11,764 of
 * them deleted on 2026-03-10. Lookups that did not ask for deleted_at kept landing new lots on them, out of every reader's sight.
 *
 * Rows are classified here, not in the query: PostgREST `.neq("status","merged")` also drops rows whose status is NULL.
 * Match policy (minimum length, check digit, identityConflict) stays with the caller. Tested in vinHolder.test.ts.
 */
import { recordRevision } from './revision.ts';

// deno-lint-ignore no-explicit-any
type Db = any;
interface Row { id: string; status?: string | null; deleted_at?: string | null; merged_into_vehicle_id?: string | null }

export type VehicleState = { kind: 'live'; id: string } | { kind: 'deleted'; id: string } | { kind: 'none' } | { kind: 'error'; message: string };
export type VinHolder = VehicleState | { kind: 'ambiguous'; ids: string[] };

const COLUMNS = 'id,status,deleted_at,merged_into_vehicle_id';
const isMerged = (r: Row) => r.status === 'merged' || !!r.merged_into_vehicle_id;
const isDeleted = (r: Row) => !!r.deleted_at || r.status === 'deleted';
const text = (e: unknown) => (e as { message?: string } | null)?.message ?? String(e);

/** The live end of a merged row's chain. followMergeTerminal is not used: it answers with the merged row itself on a dead chain. */
async function keeperOf(db: Db, id: string): Promise<VehicleState> {
  const { data, error } = await db.rpc('vehicle_merge_terminal', { p_vehicle_id: id });
  if (error) return { kind: 'error', message: text(error) };
  return typeof data === 'string' && data ? { kind: 'live', id: data } : { kind: 'deleted', id };
}

/** The same question for one known vehicle: a resolver's answer before it is written to, or the holder a VIN clash names. */
export async function vehicleState(db: Db, id: string): Promise<VehicleState> {
  try {
    const { data, error } = await db.from('vehicles').select(COLUMNS).eq('id', id).maybeSingle();
    if (error) return { kind: 'error', message: text(error) };
    if (!data) return { kind: 'none' };
    if (isMerged(data)) return await keeperOf(db, id);
    return isDeleted(data) ? { kind: 'deleted', id } : { kind: 'live', id };
  } catch (e) {
    return { kind: 'error', message: text(e) };
  }
}

/** Exact match on the number as given and in upper case (btree idx_vehicles_vin). Several spellings may be passed. */
export async function findVinHolder(db: Db, vin: string | string[] | null | undefined): Promise<VinHolder> {
  const keys = [...new Set([vin ?? []].flat().map((v) => v.trim()).filter(Boolean).flatMap((v) => [v, v.toUpperCase()]))];
  if (!keys.length) return { kind: 'none' };
  try {
    const { data, error } = await db.from('vehicles').select(COLUMNS).in('vin', keys).limit(25);
    if (error) return { kind: 'error', message: text(error) };
    const rows: Row[] = data ?? [];
    let live = [...new Set(rows.filter((r) => !isMerged(r) && !isDeleted(r)).map((r) => r.id))];
    let dead = rows.find((r) => !isMerged(r) && isDeleted(r))?.id ?? null;
    if (!live.length) {
      for (const r of rows.filter(isMerged)) {
        const k = await keeperOf(db, r.id);
        if (k.kind === 'error') return k;
        if (k.kind === 'live') live.push(k.id);
        else dead ??= r.id;
      }
      live = [...new Set(live)];
    }
    if (live.length > 1) return { kind: 'ambiguous', ids: live };
    if (live.length) return { kind: 'live', id: live[0] };
    return dead ? { kind: 'deleted', id: dead } : { kind: 'none' };
  } catch (e) {
    return { kind: 'error', message: text(e) };
  }
}

/**
 * The live vehicle a lot may be written to: the one its URL or episode found, else the live holder of its VIN.
 * `deleted` is set when the lot's own vehicle is deleted and nothing live stands in for it: the caller writes nothing and
 * calls reportDeletedTarget. Throws on a failed read, because "no vehicle" would mint a duplicate.
 */
export async function liveTarget(db: Db, foundId: string | null, vin?: string | null): Promise<{ id: string | null; deleted: string | null }> {
  let deleted: string | null = null;
  if (foundId) {
    const s = await vehicleState(db, foundId);
    if (s.kind === 'error') throw new Error(`vehicle check failed: ${s.message}`);
    if (s.kind === 'live') return { id: s.id, deleted: null };
    if (s.kind === 'deleted') deleted = s.id;
  }
  const h = await findVinHolder(db, vin);
  if (h.kind === 'error') throw new Error(`vin lookup failed: ${h.message}`);
  return h.kind === 'live' ? { id: h.id, deleted: null } : { id: null, deleted };
}

/** The vehicle an enforce_vin_uniqueness error names ("VIN or chassis identifier X already exists on vehicle <id>"). */
export function vinClashHolder(message: string | null | undefined): string | null {
  return message?.match(/VIN .*already exists on vehicle ([0-9a-f-]{36})/i)?.[1] ?? null;
}

/** The deleted vehicle behind a failed vehicles write, or null when the error is anything else (a live holder included). */
export async function deletedVinHolder(db: Db, error: { message?: string } | null | undefined, vin?: string | null): Promise<string | null> {
  const named = vinClashHolder(error?.message);
  if (named) {
    const s = await vehicleState(db, named);
    return s.kind === 'deleted' ? s.id : null;
  }
  // The unique indexes on vin name no vehicle.
  if (!vin || !/vehicles_vin_unique/i.test(error?.message ?? '')) return null;
  const h = await findVinHolder(db, vin);
  return h.kind === 'deleted' ? h.id : null;
}

/** writeObservation options for a withheld VIN: kept as testimony and as evidence on this car, never written to its column. */
export const heldVinObservation = (vin: string | null | undefined) => vin ? { testimonyOnly: ['vin'], evidenceOnly: { vin } } : {};

/** File the pair: `vehicle_id` is the live car that landed without its number, `heldBy` the deleted row that has it. */
export function reportHeldVin(db: Db, item: { url: string; raised_by: string; vin: string; heldBy: string; vehicle_id: string | null }): Promise<void> {
  return recordRevision(db, {
    url: item.url, missing: ['vin'], reason: 'duplicate_key', next_action: 'relink', raised_by: item.raised_by, vehicle_id: item.vehicle_id,
    detail: { reason: 'vin_held_by_deleted_vehicle', vin: item.vin, vin_held_by_vehicle_id: item.heldBy },
  });
}

/** File a lot whose own vehicle (by URL or episode) is deleted: refused, because discovery_url is taken by that row too. */
export function reportDeletedTarget(db: Db, item: { url: string; raised_by: string; vehicle_id: string }): Promise<void> {
  return recordRevision(db, {
    url: item.url, missing: ['identity_match'], reason: 'bad_data', next_action: 'relink', raised_by: item.raised_by, vehicle_id: item.vehicle_id,
    detail: { reason: 'lot_on_deleted_vehicle', deleted_vehicle_id: item.vehicle_id },
  });
}
