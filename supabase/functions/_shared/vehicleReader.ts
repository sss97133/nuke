/**
 * vehicleReader — which client an API endpoint reads one car with.
 *
 * The endpoints authenticate the caller and then read with the service key, which sees every row. That is right for
 * the service role and for a person tied to the car. Anyone else gets the publishable-key client, so the row policies,
 * private observation shapes and column grants that apply to a signed-out visitor apply to them too. A car they may not
 * see is null, and the endpoint answers exactly as it does for a car that does not exist.
 */
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";
import { accountId } from "./submitter.ts";
import { projectPublishableKey } from "./supabaseKeys.ts";

// deno-lint-ignore no-explicit-any
type Db = any;
export interface Caller { userId: string | null; isServiceRole?: boolean }
export interface VehicleReader { db: Db; tied: boolean }

/** The database as a logged-out visitor reads it: the publishable key, so row security and column grants apply. */
export function publicClient(): Db {
  const key = projectPublishableKey();
  if (!key) throw new Error("publishable key is not configured");
  return createClient(Deno.env.get("SUPABASE_URL")!, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

/** The car a VIN names, through the indexed lookup. A plain `vin` filter scans the table, and `ilike` takes wildcards. */
export async function vehicleIdForVin(service: Db, vin: string): Promise<string | null> {
  const { data, error } = await service.rpc("find_vehicle_by_vin", { p_vin: vin });
  if (error) throw new Error(`VIN lookup failed: ${error.message}`);
  return data ?? null;
}

/** Null when the caller may not see the car. A failed check throws: it never reads as permission. */
export async function vehicleReader(service: Db, caller: Caller, vehicleId: string): Promise<VehicleReader | null> {
  if (caller.isServiceRole) return { db: service, tied: true };
  if (!caller.userId) return null;

  const { data: car, error } = await service
    .from("vehicles")
    .select("is_public, deleted_at, merged_into_vehicle_id, owner_id, user_id, uploaded_by, created_by_user_id")
    .eq("id", vehicleId)
    .maybeSingle();
  if (error) throw new Error(`vehicle access check failed: ${error.message}`);
  if (!car) return null;
  if (car.deleted_at && !car.merged_into_vehicle_id) return null;

  if ([car.owner_id, car.user_id, car.uploaded_by, car.created_by_user_id].includes(caller.userId)) {
    return { db: service, tied: true };
  }
  const access = await service.rpc("vehicle_user_has_access", { p_vehicle_id: vehicleId, p_user_id: caller.userId });
  if (access.error) throw new Error(`vehicle access check failed: ${access.error.message}`);
  if (access.data === true) return { db: service, tied: true };

  return car.is_public === true ? { db: publicClient(), tied: false } : null;
}

/** A row's words, as text or as captured JSON, and the row they stand in. */
export interface RowWords { words: unknown; relation: string; id?: string | null }

/**
 * The words of these rows as the reader may have them, a list in one call. For a caller not tied to the car the database
 * decides row by row: the contacts in a public page's words follow the label of their type, any other row's are masked.
 * Words it cannot answer for are withheld as null, never passed raw.
 */
export async function wordsForReader(service: Db, reader: VehicleReader, items: RowWords[]): Promise<unknown[]> {
  if (reader.tied || !items.some((i) => i.words !== null && i.words !== undefined)) return items.map((i) => i.words ?? null);
  const { data, error } = await service.rpc("public_words_read", { p_items: items });
  return !error && Array.isArray(data) && data.length === items.length ? data : items.map(() => null);
}

/** The most rows the API hands out in one answer, and how many ids fit one address without nearing the 8 KB a request line may have. */
const ANSWER = 1000, IDS = 100;

/**
 * What the caller sent about this car themselves and a visitor does not get. Row security gives a sender their own rows
 * (vo_own_row_read), but the publishable key a caller not tied to the car is read with says nothing of who asks. `rows` is the
 * endpoint's own query on vehicle_observations, without a limit: all of them come back. Nothing for a caller tied to the car: their
 * read holds the rows already.
 */
export async function ownClosedRows<T extends { id: string }>(service: Db, reader: VehicleReader, caller: Caller, rows: (db: Db) => Db): Promise<T[]> {
  const sender = reader.tied ? null : accountId(caller.userId);
  const closed: T[] = [];
  for (let from = 0, more = !!sender; more; from += ANSWER) {
    const mine = await rows(service).eq("submitted_by_user_id", sender).order("id").range(from, from + ANSWER - 1);
    if (mine.error) throw new Error(`reading the caller's own rows failed: ${mine.error.message}`);
    const sent: T[] = mine.data ?? [], everyones = new Set<string>();
    for (let i = 0; i < sent.length; i += IDS) {
      const open = await reader.db.from("vehicle_observations").select("id").in("id", sent.slice(i, i + IDS).map((r) => r.id));
      if (open.error) throw new Error(`reading the caller's own rows failed: ${open.error.message}`);
      for (const r of open.data ?? []) everyones.add(r.id);
    }
    closed.push(...sent.filter((r) => !everyones.has(r.id)));
    more = sent.length === ANSWER;
  }
  return closed;
}

/** The page a caller asks for: from 1, of 1 to 100 rows, 50 when they do not say. */
export function pageAsked(params: URLSearchParams): { page: number; limit: number; offset: number } {
  const whole = (name: string, otherwise: number) => { const n = parseInt(params.get(name) ?? "", 10); return Number.isNaN(n) ? otherwise : n; };
  const page = Math.max(1, whole("page", 1)), limit = Math.max(1, Math.min(whole("limit", 50), 100));
  return { page, limit, offset: (page - 1) * limit };
}

/**
 * One page of a car's observations. The caller's own closed rows fill the first pages and everyone's follow, so a row stands on one page
 * and the total counts it once; within a page the newest comes first. Without such rows it is the plain page of `everyones`.
 * `own` must not ask for a count: an estimated one stops at 1,001 or the planner's figure, and a range past it is refused, rows or not.
 */
export async function observationPage<T extends { id: string; observed_at: string; structured_data?: unknown }>(
  service: Db, reader: VehicleReader, caller: Caller, page: { offset: number; limit: number }, own: (db: Db) => Db, everyones: (db: Db) => Db,
): Promise<{ rows: T[]; total: number; error: { message: string } | null }> {
  const mine = await ownClosedRows<T>(service, reader, caller, own);
  const first = mine.slice(page.offset, page.offset + page.limit), left = page.limit - first.length, from = Math.max(0, page.offset - mine.length);
  // A page full of the caller's own rows still asks for one more: the total comes with the answer.
  const { data, error, count } = await everyones(reader.db).range(from, from + Math.max(left, 1) - 1);
  if (error) return { rows: [], total: 0, error };
  const rows = [...first, ...await rowsForReader<T>(service, reader, (data ?? []).slice(0, left))];
  return { rows: rows.sort((a, b) => Date.parse(b.observed_at) - Date.parse(a.observed_at)), total: (count ?? 0) + mine.length, error: null };
}

/** Observation rows with their structured_data as the reader may have it. */
export async function rowsForReader<T extends { id: string; structured_data?: unknown }>(service: Db, reader: VehicleReader, rows: T[] | null): Promise<T[]> {
  const list = rows ?? [];
  const words = await wordsForReader(service, reader, list.map((r) => ({ words: r.structured_data, relation: "vehicle_observations", id: r.id })));
  return list.map((r, i) => ({ ...r, structured_data: words[i] }));
}
