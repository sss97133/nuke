// derive-image-exif — give every photograph back its clock.
//
// WHY THIS EXISTS
// The theory says a claim carries who said it, WHEN, and on what basis. A photograph
// is mechanical testimony: the camera says "this is what was in front of me, at this
// instant." Strip the instant and the photo stops being evidence and becomes decoration.
//
// 78 photographs of a 1970 Road Runner were uploaded in September 2025 with
// taken_at = null and exif_data = null. The EXIF was never stripped — the upload path
// simply never read it. exiftool on the stored bytes returns DateTimeOriginal
// 2020-07-02. Five years of misplacement, recoverable from the file the system
// already owns.
//
// This reader is a PURE FUNCTION over bytes. No model, no credential, no cost. That
// matters: it proves the derivation loop is not "call an LLM on a schedule" — it is
// "run whichever reader the registry names," and some readers are just arithmetic.
//
// It writes the camera's own claim onto the row (taken_at, exif_data) — the same
// fields every healthy source already populates (iphoto: 10,245/10,354;
// capture_relay_ios: 5,480/5,480). It does NOT invent a time. An image whose bytes
// carry no DateTimeOriginal is left null and reported, never backfilled from
// created_at, because upload time is a different fact than capture time and
// conflating them is how the Road Runner got lost in the first place.
//
// Contract (invoked by derive-dispatch):
//   POST { user_id, image_id?, limit?, dry_run? }  → { derived: [...], skipped: [...] }
//
// Mode "complete" (20261122210000): rows that already have a clock but whose exif_data was never completed from the
// file. POST { user_id, mode: "complete", run_id, granted_by?, limit? (<= 50), dry_run? (default true), after_id? }.
// Reads camera make/model/software/lens and Apple's ContentIdentifier, BurstUUID and RunTime (camera.ts) and hands
// them to capture_exif_complete_v1, which adds only absent keys to exif_data, marks the row examined and never writes
// taken_at, a clock or GPS. A live run needs granted_by. Revert: capture_exif_complete_revert_v1(user, run_id).
//
// Mode "place" (20261231142300): the stored file goes on without the place it was taken; the row keeps it. The service key
// only. POST { mode: "place", limit? (<= 20) } examines the files the database hands out (placeRun.ts, place.ts); a version
// the store kept of a replaced file moves to the private bucket masters.
// POST { mode: "place", put_back: { bucket_id, object_name }, write? (default false) } proves the way back for one file
// and, with write, puts the original back.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { isServiceCaller, requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectPublishableKey, projectSecretKey } from "../_shared/supabaseKeys.ts";
import { parseExif, exifDateToIso } from "./exif.ts";
import { completeFields, readCamera } from "./camera.ts";
import { giveBack, type PlaceDeps, placeRun, type StoredFile } from "./placeRun.ts";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "Authentication required" }, 401);

    const caller = createClient(
      Deno.env.get("SUPABASE_URL")!,
      projectPublishableKey()!,
      { global: { headers: { Authorization: authHeader } } },
    );
    const { data: userData } = await caller.auth.getUser();

    const internal = req.headers.get("x-nuke-internal");
    const isServiceRole = roleOf(authHeader) === "service_role"
      || (!!internal && internal === projectSecretKey());

    const body = await req.json().catch(() => ({}));
    // No person is named here: the files come from the database's own line. Before the session check, which wants one.
    if (body.mode === "place") {
      if (!await isServiceCaller(req)) return json({ error: "service key only" }, 403);
      return json(await place(createClient(Deno.env.get("SUPABASE_URL")!, projectSecretKey()!), body));
    }
    const userId = userData?.user?.id ?? (isServiceRole ? body.user_id : undefined);
    if (!userId) return json({ error: "Invalid session" }, 401);

    const admin = createClient(Deno.env.get("SUPABASE_URL")!, projectSecretKey()!);
    if (body.mode === "complete") return json(await complete(admin, userId, body));
    const dryRun = body.dry_run === true;
    const limit = Math.min(Math.max(Number(body.limit) || 20, 1), 100);

    // Only this owner's images, only ones missing a clock. Idempotent by construction:
    // once taken_at is set the row stops being selected.
    let q = admin.from("vehicle_images")
      .select("id, image_url, vehicle_id")
      .eq("user_id", userId)
      .is("taken_at", null)
      .limit(limit);
    if (body.image_id) q = q.eq("id", body.image_id);

    const { data: images, error } = await q;
    if (error) throw error;
    if (!images?.length) return json({ derived: [], skipped: [], note: "no undated images" });

    const derived: unknown[] = [];
    const skipped: unknown[] = [];

    for (const img of images) {
      if (!img.image_url) { skipped.push({ image_id: img.id, reason: "no url" }); continue; }
      try {
        // EXIF lives in the APP1 segment near the head of a JPEG. Range-request the
        // first 256 KB rather than pulling 3 MB of pixels we will never look at.
        const res = await fetch(img.image_url, { headers: { Range: "bytes=0-262143" } });
        if (!res.ok && res.status !== 206) { skipped.push({ image_id: img.id, reason: `fetch ${res.status}` }); continue; }
        const bytes = new Uint8Array(await res.arrayBuffer());

        const exif = parseExif(bytes);
        if (!exif?.dateTimeOriginal) {
          // Never fall back to created_at. Upload time is not capture time.
          skipped.push({ image_id: img.id, reason: "no DateTimeOriginal in bytes" });
          continue;
        }

        const takenAt = exifDateToIso(exif.dateTimeOriginal, exif.offsetTimeOriginal);
        if (!takenAt) { skipped.push({ image_id: img.id, reason: `unparseable date ${exif.dateTimeOriginal}` }); continue; }

        if (!dryRun) {
          const { error: upErr } = await admin.from("vehicle_images")
            .update({ taken_at: takenAt, exif_data: exif.raw })
            .eq("id", img.id);
          if (upErr) { skipped.push({ image_id: img.id, reason: upErr.message }); continue; }
        }

        derived.push({ image_id: img.id, vehicle_id: img.vehicle_id, taken_at: takenAt, make: exif.make ?? null, model: exif.model ?? null });
      } catch (e) {
        skipped.push({ image_id: img.id, reason: String(e instanceof Error ? e.message : e) });
      }
    }

    return json({ derived, skipped, dry_run: dryRun, credential: "none (pure function)" });
  } catch (e) {
    console.error("[derive-image-exif]", e);
    return json({ error: String(e instanceof Error ? e.message : e) }, 500);
  }
});

// deno-lint-ignore no-explicit-any
async function complete(admin: any, userId: string, body: Record<string, unknown>) {
  const dryRun = body.dry_run !== false;
  const runId = String(body.run_id ?? "");
  const grantedBy = body.granted_by == null ? null : String(body.granted_by);
  if (!UUID_RE.test(runId)) return { error: "run_id (uuid) required" };
  if (!dryRun && !(grantedBy && UUID_RE.test(grantedBy))) return { error: "granted_by (uuid) required for a live run" };
  const limit = Math.min(Math.max(Number(body.limit) || 20, 1), 50);

  // Rows with a stored picture whose exif_data was never examined by this pass, never a sensitive, rejected_personal
  // or privacy-held row (their files are not fetched at all). capture_exif_complete_v1 re-checks ownership, privacy
  // and the marker; this is only the work list. after_id pages past rows left unmarked (unreadable files).
  let q = admin.from("vehicle_images")
    .select("id, image_url")
    .eq("user_id", userId)
    .not("image_url", "is", null)
    .neq("image_url", "")
    .or("is_sensitive.is.null,is_sensitive.eq.false")
    .or("vision_gate_status.is.null,vision_gate_status.neq.rejected_personal")
    .is("exif_data->exif_completeness", null)
    .order("id")
    .limit(limit);
  if (body.image_id) q = q.eq("id", body.image_id);
  if (body.after_id && UUID_RE.test(String(body.after_id))) q = q.gt("id", String(body.after_id));
  const { data: picked, error } = await q;
  if (error) throw error;
  const nextAfterId = picked?.length ? picked[picked.length - 1].id : null;
  const held = new Set<string>();
  if (picked?.length) {
    const { data: ex, error: exErr } = await admin.from("capture_privacy_promote_exclude")
      .select("image_id").in("image_id", picked.map((r: { id: string }) => r.id));
    if (exErr) throw exErr;
    for (const e of ex ?? []) held.add(e.image_id);
  }
  const rows = (picked ?? []).filter((r: { id: string }) => !held.has(r.id));

  const items: { image_id: string; fields: Record<string, unknown> }[] = [];
  const unread: { image_id: string; reason: string }[] = [];
  const containers: Record<string, number> = {};
  for (const r of rows ?? []) {
    try {
      const res = await fetch(r.image_url, { headers: { Range: "bytes=0-262143" } });
      if (!res.ok && res.status !== 206) { unread.push({ image_id: r.id, reason: `fetch ${res.status}` }); continue; }
      const cam = readCamera(new Uint8Array(await res.arrayBuffer()));
      const c = cam?.container ?? "none";
      containers[c] = (containers[c] ?? 0) + 1;
      // A file without readable camera fields is still examined (empty fields), so it is not fetched again.
      items.push({ image_id: r.id, fields: cam ? completeFields(cam) : {} });
    } catch (e) {
      unread.push({ image_id: r.id, reason: String(e instanceof Error ? e.message : e) });   // fetched again next time
    }
  }
  if (!items.length) {
    return { mode: "complete", dry_run: dryRun, run_id: runId, selected: picked?.length ?? 0, privacy_held: held.size, unread,
             next_after_id: nextAfterId, result: null };
  }
  const { data: result, error: rpcErr } = await admin.rpc("capture_exif_complete_v1", {
    p_user: userId, p_run: runId, p_granted_by: grantedBy, p_items: items, p_dry: dryRun,
  });
  if (rpcErr) throw rpcErr;
  return { mode: "complete", dry_run: dryRun, run_id: runId, selected: picked?.length ?? 0, privacy_held: held.size, containers,
           unread, next_after_id: nextAfterId, result,
           credential: "none (pure function)" };
}

// deno-lint-ignore no-explicit-any
async function place(admin: any, body: Record<string, any>) {
  const key = projectSecretKey()!;
  const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
  const path = (f: StoredFile) => [f.bucket_id, ...f.object_name.split("/")].map(encodeURIComponent).join("/");
  const auth = { apikey: key, Authorization: `Bearer ${key}` };
  const deps: PlaceDeps = {
    async rpc(name, args) {
      const { data, error } = await admin.rpc(name, args);
      if (error) throw new Error(error.message);
      return data;
    },
    async get(f, head) {
      const res = await fetch(`${SUPABASE_URL}/storage/v1/object/${path(f)}?fresh=${Date.now()}`, {
        headers: { ...auth, ...(head ? { Range: `bytes=0-${head - 1}` } : {}) } });
      if (!res.ok) { await res.body?.cancel(); throw new Error(`the store answered ${res.status} to the read`); }
      return new Uint8Array(await res.arrayBuffer());
    },
    async put(f, bytes) {
      const headers = { ...auth, "content-type": f.content_type ?? "application/octet-stream", "cache-control": f.cache_control ?? "no-cache" };
      const res = await fetch(`${SUPABASE_URL}/storage/v1/object/${path(f)}`, { method: "PUT", headers, body: bytes as BodyInit });
      await res.body?.cancel();
      if (!res.ok) throw new Error(`the store answered ${res.status} to the replacement`);
    },
    async setAside(f, version) {
      const res = await fetch(`${SUPABASE_URL}/storage/v1/object/move`, {
        method: "POST", headers: { ...auth, "content-type": "application/json" },
        body: JSON.stringify({ bucketId: f.bucket_id, sourceKey: f.object_name, sourceVersionId: version, destinationBucket: "masters",
          destinationKey: `photo-files/${f.bucket_id}/${f.object_name}/${version}` }),
      });
      await res.body?.cancel();
      if (!res.ok) throw new Error(`the store answered ${res.status} to the move of an earlier version`);
    },
  };
  if (!body.put_back) return { mode: "place", files: await placeRun(deps, Math.min(Math.max(Number(body.limit) || 10, 1), 20)) };
  const { bucket_id, object_name } = body.put_back;
  const { data: kept, error } = await admin.from("photo_file_place_cuts").select("original_sha256, clean_sha256, cuts, byte_size")
    .eq("bucket_id", bucket_id).eq("object_name", object_name).order("recorded_at", { ascending: false }).limit(1).maybeSingle();
  if (error) throw new Error(error.message);
  if (!kept) return { mode: "place", put_back: null, reason: "no record of this file" };
  const { data: held } = await admin.storage.from(bucket_id).info(object_name);
  const file: StoredFile = { bucket_id, object_name, byte_size: kept.byte_size, etag: null, row_has_place: true,
    content_type: held?.contentType ?? null, cache_control: held?.cacheControl ?? null };
  if (body.write === true && !file.content_type) return { mode: "place", put_back: null, reason: "the store does not name the file's type" };
  return { mode: "place", put_back: await giveBack(deps, file, kept, body.write === true) };
}

function roleOf(authHeader: string | null): string | null {
  try {
    const tok = (authHeader ?? "").replace(/^Bearer\s+/i, "");
    const p = tok.split(".")[1];
    if (!p) return null;
    const pad = p + "=".repeat((4 - (p.length % 4)) % 4);
    return JSON.parse(atob(pad.replace(/-/g, "+").replace(/_/g, "/")))?.role ?? null;
  } catch { return null; }
}

function json(obj: unknown, status = 200) {
  return new Response(JSON.stringify(obj), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
}
