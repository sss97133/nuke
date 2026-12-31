// Mode "place": takes the place a photo was taken out of its stored file, a few files a run.
//
// The database hands out the files, keeps the record and says when a file is done (photo_file_place_next, _keep,
// _replaced, _settle, 20261231142300). The order for one file never changes: read it, prove the old file can be made again,
// keep the record, replace the file, give the new one its owner, move what the store kept of the old one to the private
// store, let the store confirm. A run that stops anywhere leaves the old file in place, or the new one with its record; the
// next run finishes it.

import { createHash } from "node:crypto";
import { type KeptCut, putKeptBack } from "../_shared/photoOriginal.ts";
import { headSaysNone, readPlace, takeOut } from "./place.ts";

export interface StoredFile {
  bucket_id: string;
  object_name: string;
  byte_size: number | null;
  content_type: string | null;
  cache_control: string | null;
  etag: string | null;
  row_has_place: boolean;
}

export interface PlaceDeps {
  rpc(name: string, args: Record<string, unknown>): Promise<unknown>;
  /** The stored bytes; with `head`, only the first ones. */
  get(file: StoredFile, head?: number): Promise<Uint8Array>;
  /** Replaces the stored file, same address, type and cache rule. */
  put(file: StoredFile, bytes: Uint8Array): Promise<void>;
  /** Moves a version the store kept of a replaced file to the private store. */
  setAside(file: StoredFile, version: string): Promise<void>;
}

const HEAD_BYTES = 262144;
const RUN_MS = 60_000;

export const sha256 = async (b: Uint8Array) =>
  Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", b as BufferSource)), (v) => v.toString(16).padStart(2, "0")).join("");
const base64 = (b: Uint8Array) => btoa(Array.from(b, (v) => String.fromCharCode(v)).join(""));

async function settle(deps: PlaceDeps, f: StoredFile, state: string, more: Record<string, unknown> = {}): Promise<string> {
  const done = await deps.rpc("photo_file_place_settle", { p_bucket: f.bucket_id, p_name: f.object_name, p_state: state, ...more });
  return done === false ? "" : state;
}

/** The new file has its owner, nothing earlier is left at its address, and the database agrees that the file is done. */
async function finish(deps: PlaceDeps, f: StoredFile, state: string, more: Record<string, unknown> = {}): Promise<string> {
  const earlier = await deps.rpc("photo_file_place_replaced", { p_bucket: f.bucket_id, p_name: f.object_name });
  for (const version of (earlier ?? []) as string[]) await deps.setAside(f, version);
  return await settle(deps, f, state, more);
}

export async function examine(deps: PlaceDeps, f: StoredFile): Promise<string> {
  if (f.byte_size == null) return await settle(deps, f, "waiting", { p_reason: "no stored file" });
  // A row without a place is often a file without one: its head can settle that for a tenth of the bytes.
  if (!f.row_has_place && f.byte_size > HEAD_BYTES) {
    const head = await deps.get(f, HEAD_BYTES);
    if (headSaysNone(head)) return await finish(deps, f, "no_place", { p_bytes: head.length });
  }
  const b = await deps.get(f);
  const md5 = () => createHash("md5").update(b).digest("hex");
  const tag = (f.etag ?? "").replaceAll('"', "").toLowerCase();
  if (b.length !== f.byte_size || (/^[0-9a-f]{32}$/.test(tag) && md5() !== tag)) throw new Error("the file read is not the file stored");
  const original = await sha256(b), read = readPlace(b);
  if (read.refused) return await settle(deps, f, "left_alone", { p_reason: read.refused });
  if (!read.cuts.length) return await finish(deps, f, "no_place", { p_sha256: original });
  if (!takeOut(b, read)) return await settle(deps, f, "left_alone", { p_reason: "a place was left" });
  const clean = await sha256(b), cleanMd5 = md5();
  const kept = {
    original_sha256: original, clean_sha256: clean, original_etag: f.etag, clean_md5: cleanMd5, byte_size: b.length,
    latitude: read.latitude, longitude: read.longitude, cuts: read.cuts.map((c) => ({ at: c.at, was: base64(c.was) })),
  };
  // The way back is tried, from the record as it will be stored, before anything is replaced.
  const back = b.slice();
  putKeptBack(back, kept.cuts);
  if (await sha256(back) !== original) throw new Error("the way back does not give the original");
  await deps.rpc("photo_file_place_keep", { p_bucket: f.bucket_id, p_name: f.object_name, p_read: kept });
  await deps.put(f, b);
  if (await finish(deps, f, "clean")) return "clean";
  // A large file is stored in parts and has no plain fingerprint: read it back.
  if (await settle(deps, f, "clean", { p_sha256: await sha256(await deps.get(f)) })) return "clean";
  throw new Error("the store does not hold the new file");
}

export async function placeRun(deps: PlaceDeps, limit: number): Promise<Record<string, number>> {
  const files = (await deps.rpc("photo_file_place_next", { p_limit: limit })) as StoredFile[] | null;
  const tally: Record<string, number> = {}, started = Date.now();
  for (const f of files ?? []) {
    let state: string;
    if (Date.now() - started > RUN_MS) state = "next_time";   // handed out, not read: it comes back within the hour
    else {
      try {
        state = await examine(deps, f);
        if (!state) throw new Error("the store still keeps an earlier version");
      } catch (e) {
        state = "failed";
        await settle(deps, f, "waiting", { p_reason: String(e instanceof Error ? e.message : e).slice(0, 200) }).catch(() => {});
      }
    }
    tally[state] = (tally[state] ?? 0) + 1;
  }
  return tally;
}

/** One file's way back. Without `write` it only proves that the original comes out bit for bit; nothing is replaced. */
export async function giveBack(
  deps: PlaceDeps, f: StoredFile, kept: { original_sha256: string; clean_sha256: string; cuts: KeptCut[] }, write: boolean,
): Promise<{ stored_file_is_the_clean_one: boolean; original_again: boolean; written: boolean }> {
  const b = await deps.get(f);
  const isClean = await sha256(b) === kept.clean_sha256;
  if (isClean) putKeptBack(b, kept.cuts);
  const again = isClean && await sha256(b) === kept.original_sha256;
  if (again && write) {
    await deps.put(f, b);
    await deps.rpc("photo_file_place_replaced", { p_bucket: f.bucket_id, p_name: f.object_name });
    await settle(deps, f, "put_back", { p_reason: "by hand" });
  }
  return { stored_file_is_the_clean_one: isClean, original_again: again, written: again && write };
}
