/**
 * BATCH EXTRACT SNAPSHOTS v2 — Full structured extraction (NO LLM)
 *
 * Parses archived HTML snapshots using regex/JSON/structured parsing.
 * Supports: BaT, Barrett-Jackson, Mecum, Cars & Bids, Bonhams, classiccars.com
 *
 * POST /functions/v1/batch-extract-snapshots
 * Body: {
 *   "batch_size": number,       // default 50, max 200
 *   "platform": string,         // "bat", "bonhams", "mecum", "barrett-jackson", "carsandbids", "classiccars"
 *   "dry_run": boolean,
 *   "offset": number,           // for pagination (default 0)
 *   "mode": string,             // "skeleton" | "sparse" | "deep" | "force" (re-extract everything)
 *   "force": boolean,           // re-extract even if already processed by this version
 *   "use_queue": boolean,       // claim from snapshot_extraction_queue instead of scanning vehicles
 *   "no_ai": boolean            // never call the model (see aiGate.ts); default false
 * }
 *
 * The regex parser runs first. Without no_ai, a row it reads as empty on content over 500 characters goes to
 * claude-sonnet-5-5, and mode "ai" and platforms with no regex parser use the model as the parser. With no_ai: true none of
 * that runs: the response counts regex_empty rows and ai_blocked calls, and a regex-empty queue row ends with status
 * 'regex_empty' rather than 'completed'. no_ai with mode "ai" or a platform that has no regex parser is a 400.
 *
 * Two database refusals no longer fail a row (writeRules.ts): a parsed sale_price is written only to a vehicle already marked
 * sold (guard_vehicle_sale_price refuses any other, and refused the whole update with it), and a VIN already on another
 * vehicle is dropped from the update (enforce_vin_uniqueness, which the old retry did not recognize). The response counts
 * sale_price_withheld and vin_conflicts.
 *
 * Queue mode: a claimed row whose vehicle no longer exists ends with status 'no_vehicle'. It used to stay 'processing',
 * come back to 'pending' after 5 minutes and be claimed first again (the claim orders by vehicle_id): measured
 * 2026-10-14, 43% of the first 2,000 pending Barrett-Jackson rows and all 127 Bonhams rows have no vehicle.
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { callTier, parseJsonResponse } from "../_shared/agentTiers.ts";
import { vinExcerpt } from "./vinCitation.ts";
import { authenticateWriter, requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { drainBatSaleQueue } from "./batSaleQueue.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { makeAiGate, noAiConflict, readNoAi, terminalQueueStatus } from "./aiGate.ts";
import { applyLotSlugYear } from "./lotYear.ts";
import { orphanVehicleIds } from "./queueRows.ts";
import { admitSnapshotObservation, isUniqueViolation, keepHeldVin, salePriceWritable } from "./writeRules.ts";
import { mustWrite, softWrite } from '../_shared/writeResult.ts';
import { identityConflict } from '../_shared/identityMatch.ts';
import { judge, pickBjLotPrice, urlVariants, type LotPage } from "./snapshotCompare.ts";
import { decodeSnapshotStorageText } from "../_shared/snapshotStorageBody.ts";
import { chassisNumber, parseClassicCarsHtml } from "./classicCars.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const VERSION = "batch-extract-snapshots:2.0.2";

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  const startTime = Date.now();
  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      projectSecretKey() ?? "",
    );

    const body = req.method === "POST" ? await req.json().catch(() => ({})) : {};
    if (body.mode === "retained_properties") {
      const verdict = await authenticateWriter(req);
      if (!verdict.ok || verdict.caller.kind !== "service_role") {
        return new Response(JSON.stringify({ error: "Retained properties require a service writer" }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      return await replayNativeProperties(supabase, body);
    }
    // Separate, service-only deterministic source qualification. Explicit-ID calls
    // default to preview; the registered queue requires explicit writes. No AI fallback.
    if (body.mode === "source_sale_qualification") {
      const verdict = await authenticateWriter(req);
      if (!verdict.ok || verdict.caller.kind !== "service_role") {
        return new Response(JSON.stringify({ error: "Source qualification requires a service writer" }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      if (body.use_source_queue === true) return await drainBatSaleQueue(supabase, body);
      return await qualifySourceSales(supabase, body);
    }
    // Read-only: does each vehicle's row name the same car as the house pages of the lots it carries? No writes.
    if (body.mode === "compare_snapshot") {
      const verdict = await authenticateWriter(req);
      if (!verdict.ok || verdict.caller.kind !== "service_role") {
        return new Response(JSON.stringify({ error: "Snapshot comparison requires a service caller" }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      return await compareSnapshots(supabase, body);
    }
    const batchSize = Math.min(Math.max(Number(body.batch_size) || 50, 1), 200);
    const platform = body.platform || "bat";
    const dryRun = body.dry_run === true;
    const offset = Number(body.offset) || 0;
    const force = body.force === true || body.mode === "force";

    const mode = body.mode || "sparse";
    const useQueue = body.use_queue === true;
    const noAi = readNoAi(body);
    const conflict = noAiConflict(noAi, mode, platform);
    if (conflict) {
      return new Response(JSON.stringify({ error: conflict }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }
    // Every call to the model goes through this gate (aiGate.ts); with no_ai it never makes one.
    const gate = makeAiGate(noAi, parseWithAI);
    console.log(`[batch-extract] v2 batch=${batchSize} platform=${platform} mode=${mode} dry=${dryRun} offset=${offset} force=${force} queue=${useQueue} no_ai=${noAi}`);

    const selectFields = `id, year, make, model, trim, vin, mileage, horsepower, torque, engine_type, engine_displacement, transmission, drivetrain, body_style, color, color_primary, interior_color, description, sale_price, sale_status, auction_outcome, bat_auction_url, discovery_url, listing_url, extractor_version`;

    let vehicles: any[] = [];
    let queueItems: { vehicle_id: string; snapshot_url: string }[] = [];
    let orphansMarked = 0;

    if (useQueue) {
      // ============================================================
      // QUEUE MODE: Claim from pre-computed snapshot_extraction_queue
      // Much faster — no OFFSET scanning, no per-vehicle snapshot lookups
      // ============================================================
      const { data: claimed, error: claimErr } = await supabase.rpc("claim_extraction_batch", {
        p_platform: platform,
        p_batch_size: batchSize,
        p_worker_id: `w-${Date.now()}`,
      });
      if (claimErr) throw new Error(`Claim failed: ${claimErr.message}`);
      if (!claimed || claimed.length === 0) {
        return okJson({
          success: true,
          message: "No pending items in queue",
          processed: 0,
          queue_empty: true,
          duration_ms: Date.now() - startTime,
        });
      }
      queueItems = claimed;

      // Fetch vehicle data for claimed items
      const vehicleIds = claimed.map((c: any) => c.vehicle_id);
      const { data: vData, error: vErr } = await supabase
        .from("vehicles")
        .select(selectFields)
        .in("id", vehicleIds);
      if (vErr) throw new Error(`Vehicle fetch failed: ${vErr.message}`);
      vehicles = vData || [];

      // A claimed row whose vehicle no longer exists is never visited by the loop below. It would stay 'processing', go back
      // to 'pending' after 5 minutes and be claimed first again, because the claim takes the lowest vehicle_ids. End it.
      const orphanIds = orphanVehicleIds(claimed, vehicles);
      if (orphanIds.length > 0 && !dryRun) {
        const { error: orphanErr } = await supabase.from("snapshot_extraction_queue")
          .update({ status: "no_vehicle", completed_at: new Date().toISOString() })
          .in("vehicle_id", orphanIds)
          .eq("platform", platform)
          .eq("status", "processing");
        if (orphanErr) console.warn(`[batch-extract] could not end ${orphanIds.length} rows with no vehicle: ${orphanErr.message}`);
        else orphansMarked = orphanIds.length;
      }
    } else {
      // ============================================================
      // LEGACY MODE: OFFSET-based scanning (slower for large datasets)
      // ============================================================

      // Platform-to-URL domain mapping
      const platformDomains: Record<string, string> = {
        bat: "bringatrailer",
        bonhams: "bonhams",
        mecum: "mecum",
        "barrett-jackson": "barrett-jackson",
        carsandbids: "carsandbids",
      };
      const domain = platformDomains[platform] || platform;

      // Build URL filter
      let urlFilter: string;
      if (platform === "bat") {
        urlFilter = `bat_auction_url.not.is.null,listing_url.like.*${domain}*,discovery_url.like.*${domain}*`;
      } else {
        urlFilter = `listing_url.like.*${domain}*,discovery_url.like.*${domain}*`;
      }

      // Build mode filter — what's considered "needing extraction"
      let modeFilter: string;
      if (force) {
        modeFilter = `id.not.is.null`;
      } else if (mode === "skeleton") {
        modeFilter = "year.is.null,make.is.null,model.is.null";
      } else if (mode === "sparse") {
        modeFilter = "vin.is.null,mileage.is.null,engine_type.is.null,transmission.is.null,drivetrain.is.null,color.is.null,interior_color.is.null,sale_price.is.null,body_style.is.null,description.is.null,horsepower.is.null";
      } else {
        modeFilter = "vin.is.null,mileage.is.null,horsepower.is.null,engine_type.is.null,engine_displacement.is.null,transmission.is.null,drivetrain.is.null,body_style.is.null,color.is.null,interior_color.is.null,sale_price.is.null,description.is.null";
      }

      let query = supabase
        .from("vehicles")
        .select(selectFields)
        .or(urlFilter)
        .or(modeFilter)
        .is("deleted_at", null)
        .range(offset, offset + batchSize - 1)
        .order("id");

      if (!force) {
        query = query.or(`extractor_version.is.null,extractor_version.neq.${VERSION}`);
      }

      const { data, error: vErr } = await query;
      if (vErr) throw new Error(`Vehicle query failed: ${vErr.message}`);
      vehicles = data || [];
    }

    if (vehicles.length === 0) {
      return okJson({
        success: true,
        message: orphansMarked > 0 ? "Claimed rows had no vehicle; ended as no_vehicle" : "No vehicles need extraction",
        processed: 0,
        claimed: queueItems.length,
        orphans_marked: orphansMarked,
        no_ai: noAi,
        duration_ms: Date.now() - startTime,
      });
    }

    console.log(`[batch-extract] Found ${vehicles.length} vehicles to process`);

    // Build a map of vehicle_id → snapshot_url from queue items (for queue mode)
    const queueSnapshotMap = new Map<string, string>();
    for (const qi of queueItems) {
      queueSnapshotMap.set(qi.vehicle_id, qi.snapshot_url);
    }

    let extracted = 0;
    let skipped = 0;
    let noSnapshot = 0;
    let errors = 0;
    let fieldsTotal = 0;
    let salePriceWithheld = 0; // parsed prices not written because the vehicle is not marked sold (writeRules.ts)
    let identityRefused = 0; // snapshots whose car is not the vehicle's (identity_match / different_car / relink): nothing written
    let vinConflicts = 0; // parsed VINs not written because another vehicle already holds them (writeRules.ts)
    let observationsStored = 0;
    let observationDuplicates = 0;
    const sampleResults: any[] = [];

    // Helper: read HTML from Supabase Storage when inline html is null
    async function readHtmlFromStorage(storagePath: string): Promise<string | null> {
      try {
        const { data, error } = await supabase.storage
          .from("listing-snapshots")
          .download(storagePath);
        if (error || !data) return null;
        return await decodeSnapshotStorageText(data, storagePath);
      } catch {
        return null;
      }
    }

    for (const vehicle of vehicles) {
      try {
        let snapshotHtml: string | null = null;

        let snapshot: any = null; // Full snapshot record for AI fallback

        if (useQueue) {
          // Queue mode: we already know the snapshot URL
          const snapUrl = queueSnapshotMap.get(vehicle.id);
          if (snapUrl) {
            const { data: snaps } = await supabase
              .from("listing_page_snapshots")
              .select("id, listing_url, fetched_at, html, html_storage_path, markdown")
              .eq("listing_url", snapUrl)
              .eq("platform", platform)
              .eq("success", true)
              .order("fetched_at", { ascending: false })
              .limit(1);
            snapshot = snaps?.[0] || null;
            if (snapshot?.html && snapshot.html.length > 500) {
              snapshotHtml = snapshot.html;
            } else if (snapshot?.html_storage_path) {
              snapshotHtml = await readHtmlFromStorage(snapshot.html_storage_path);
            }
          }
        } else {
          // Legacy mode: search for snapshot by URL variations
          const rawUrls = [
            vehicle.bat_auction_url,
            vehicle.listing_url,
            vehicle.discovery_url,
          ].filter(Boolean);

          const normalizedUrls = new Set<string>();
          for (let url of rawUrls) {
            url = url.replace(/\/(contact|error\.[^/]+|feed|amp|embed|comments|trackback|page\/\d+)\/?.*$/i, "");
            const u = url.replace(/\/$/, "");

            // Generate www / non-www variants
            // e.g. "https://mecum.com/..." <-> "https://www.mecum.com/..."
            const bases = [u];
            if (u.match(/^https?:\/\/www\./)) {
              // Has www — add variant without www
              bases.push(u.replace(/^(https?:\/\/)www\./, "$1"));
            } else {
              // No www — add variant with www
              bases.push(u.replace(/^(https?:\/\/)/, "$1www."));
            }

            for (const base of bases) {
              const baseSlash = base + "/";
              const https = base.replace(/^http:/, "https:");
              const http = base.replace(/^https:/, "http:");
              normalizedUrls.add(base);
              normalizedUrls.add(baseSlash);
              normalizedUrls.add(https);
              normalizedUrls.add(https + "/");
              normalizedUrls.add(http);
              normalizedUrls.add(http + "/");
              if (platform === "carsandbids") {
                normalizedUrls.add(base.toLowerCase());
                normalizedUrls.add(baseSlash.toLowerCase());
                normalizedUrls.add(https.toLowerCase());
                normalizedUrls.add((https + "/").toLowerCase());
              }
            }
          }

          // First try inline HTML, then fall back to storage
          const { data: snaps } = await supabase
            .from("listing_page_snapshots")
            .select("id, listing_url, fetched_at, html, html_storage_path, markdown")
            .in("listing_url", [...normalizedUrls])
            .eq("platform", platform)
            .eq("success", true)
            .order("fetched_at", { ascending: false })
            .limit(1);

          snapshot = snaps?.[0] || null;
          if (snapshot?.html && snapshot.html.length > 500) {
            snapshotHtml = snapshot.html;
          } else if (snapshot?.html_storage_path) {
            snapshotHtml = await readHtmlFromStorage(snapshot.html_storage_path);
          }
        }

        const vehicleUrl = vehicle.listing_url || vehicle.bat_auction_url || vehicle.discovery_url || "";

        if (!snapshotHtml) {
          noSnapshot++;
          // Mark queue item as failed if in queue mode
          if (useQueue) {
            mustWrite('snapshot_extraction_queue update', await supabase.from("snapshot_extraction_queue")
              .update({ status: "failed", completed_at: new Date().toISOString() })
              .eq("vehicle_id", vehicle.id));
          }
          continue;
        }

        // Parse based on platform — try regex first, fall back to AI
        const aiCallsBefore = gate.counters().ai_calls;
        let parsed: Record<string, any>;
        let regexEmpty = false;
        const useAI = mode === "ai";

        if (useAI) {
          // AI mode: skip regex entirely, go straight to LLM
          // Prefer markdown over raw HTML (cleaner for LLM)
          const snapshotMarkdown = snapshot?.markdown || null;
          const content = snapshotMarkdown || snapshotHtml;
          parsed = await gate.primary(content, vehicleUrl, platform);
        } else if (platform === "bat") {
          parsed = parseBatHtml(snapshotHtml);
        } else if (platform === "bonhams") {
          parsed = parseBonhamsHtml(snapshotHtml);
        } else if (platform === "mecum") {
          parsed = parseMecumHtml(snapshotHtml);
        } else if (platform === "barrett-jackson") {
          parsed = parseBarrettJacksonHtml(snapshotHtml);
        } else if (platform === "carsandbids") {
          parsed = parseCarsAndBidsHtml(snapshotHtml);
        } else if (platform === "classiccars") {
          parsed = parseClassicCarsHtml(snapshotHtml, snapshot?.listing_url ?? vehicleUrl);
        } else {
          // Unknown platform: try AI extraction
          const snapshotMarkdown = snapshot?.markdown || null;
          const content = snapshotMarkdown || snapshotHtml;
          parsed = await gate.primary(content, vehicleUrl, platform);
        }

        // AI FALLBACK: If regex parser returned 0 useful fields, try AI (never with no_ai: the row is counted regex-empty)
        if (!useAI) {
          const snapshotMarkdown = snapshot?.markdown || null;
          const content = snapshotMarkdown || snapshotHtml;
          const fb = await gate.fallback(parsed, content, vehicleUrl, platform, vehicle.id);
          parsed = fb.parsed;
          regexEmpty = fb.regexEmpty;
        }
        // A platform whose lot slug starts with the model year (Gooding) cites it there; the model read the auction year.
        if (applyLotSlugYear(parsed, platform, vehicleUrl)) console.log(`[lot-year] ${vehicle.id}: parsed year replaced by lot slug year ${parsed.year}`);
        // 'completed', or under no_ai 'regex_empty' for a row the regex could not read
        const terminal = terminalQueueStatus(noAi, regexEmpty);

        // Extract primary image URL from HTML (works for all platforms)
        if (!parsed.primary_image_url && snapshotHtml) {
          const img = extractPrimaryImage(snapshotHtml, platform);
          if (img) parsed.primary_image_url = img;
        }

        // Identity guard: a snapshot of a different car must not fill, or force-overwrite, this vehicle. The row is left for a
        // relink (revision item: missing identity_match, reason different_car), counted, and its queue row marked failed.
        if (platform === "barrett-jackson" || platform === "classiccars") {
          // A dealer's stock number stored as this car's VIN says nothing about which car it is.
          const vin = platform === "classiccars" ? chassisNumber(vehicle.vin, vehicle.year) : vehicle.vin;
          const conflict = identityConflict(
            { year: vehicle.year, make: vehicle.make, model: vehicle.model, vin },
            { year: parsed.year, make: parsed.make, model: parsed.model, vin: parsed.vin },
          );
          if (conflict) {
            identityRefused++;
            if (sampleResults.length < 5) sampleResults.push({ id: vehicle.id, status: "identity_refused", error: conflict });
            if (!dryRun && useQueue) {
              mustWrite('snapshot_extraction_queue update', await supabase.from("snapshot_extraction_queue")
                .update({ status: "failed", completed_at: new Date().toISOString() })
                .eq("vehicle_id", vehicle.id));
            }
            continue;
          }
        }

        // Build update payload — only fill missing fields (unless force mode)
        const updatePayload: Record<string, any> = {};
        const fieldsUpdated: string[] = [];

        const fieldMap: Record<string, string> = {
          year: "year",
          make: "make",
          model: "model",
          trim: "trim",
          vin: "vin",
          mileage: "mileage",
          horsepower: "horsepower",
          torque: "torque",
          engine_type: "engine_type",
          engine_displacement: "engine_displacement",
          transmission: "transmission",
          drivetrain: "drivetrain",
          body_style: "body_style",
          color: "color",
          color_primary: "color_primary",
          interior_color: "interior_color",
          description: "description",
          sale_price: "sale_price",
          primary_image_url: "primary_image_url",
        };

        for (const [parsedKey, dbField] of Object.entries(fieldMap)) {
          const newVal = parsed[parsedKey];
          if (newVal === null || newVal === undefined) continue;
          if (typeof newVal === "string" && newVal.trim() === "") continue;

          const existing = vehicle[dbField];
          const existingEmpty = existing === null || existing === undefined || String(existing).trim() === "";

          if (existingEmpty) {
            // The database refuses a price on a vehicle that is not marked sold and fails the whole row with it.
            // A price alone is not a sale: leave it unwritten and count it (the snapshot is kept; it can be read again).
            if (dbField === "sale_price" && !salePriceWritable(vehicle)) {
              salePriceWithheld++;
              continue;
            }
            updatePayload[dbField] = newVal;
            fieldsUpdated.push(dbField);
          } else if (force) {
            // In force mode, overwrite if our extraction is more specific
            // But don't overwrite good data with worse data
            if (dbField === "vin" && typeof newVal === "string" && newVal.length >= String(existing).length) {
              updatePayload[dbField] = newVal;
              fieldsUpdated.push(dbField);
            }
          } else if (dbField === "description" && typeof newVal === "string" && typeof existing === "string"
            && newVal.length > existing.length * 1.5 && newVal.length > 500) {
            // Replace short/truncated descriptions with significantly longer ones
            updatePayload[dbField] = newVal;
            fieldsUpdated.push(dbField);
          } else if (dbField === "trim" && typeof existing === "string" && existing.length > 60) {
            updatePayload[dbField] = newVal;
            fieldsUpdated.push(dbField);
          } else if (dbField === "color" && typeof existing === "string" &&
            (existing.length > 60 || /\b(during|aforementioned|powered by|details include)\b/i.test(existing))) {
            updatePayload[dbField] = newVal;
            fieldsUpdated.push(dbField);
          }
        }

        // Preserve every available parsed field, including fields already on the
        // vehicle. Admission precedes projection, so a retry can recover a reading
        // even after an earlier attempt updated the vehicle.
        if (!dryRun) {
          const sourceFields = Object.fromEntries(Object.entries(parsed)
            .filter(([_key, value]) => value != null && String(value).trim() !== ""));
          if (Object.keys(sourceFields).length > 0) {
            const admitted = await admitSnapshotObservation(supabase, {
              vehicleId: vehicle.id, platform, snapshot, fields: sourceFields,
              method: gate.counters().ai_calls > aiCallsBefore ? "snapshot_ai_parse" : "snapshot_regex_parse",
              version: VERSION,
              citationExcerpt: parsed.vin ? vinExcerpt(snapshotHtml, String(parsed.vin)) : null,
            });
            if (admitted.duplicate) observationDuplicates++;
            else observationsStored++;
          }
        }

        if (fieldsUpdated.length === 0) {
          skipped++;
          if (!dryRun) {
            mustWrite('vehicles update', await supabase.from("vehicles").update({
              extractor_version: VERSION,
              updated_at: new Date().toISOString(),
            }).eq("id", vehicle.id));
            if (useQueue) {
              mustWrite('snapshot_extraction_queue update', await supabase.from("snapshot_extraction_queue")
                .update({ status: terminal, completed_at: new Date().toISOString(), fields_filled: 0 })
                .eq("vehicle_id", vehicle.id));
            }
          }
          continue;
        }

        if (!dryRun) {
          updatePayload.extractor_version = VERSION;
          updatePayload.updated_at = new Date().toISOString();

          let { error: uErr } = await supabase
            .from("vehicles")
            .update(updatePayload)
            .eq("id", vehicle.id);

          // If the VIN is already on another vehicle (the unique index, or enforce_vin_uniqueness), retry without it
          if (isUniqueViolation(uErr) && updatePayload.vin) {
            vinConflicts++;
            // only a VIN printed on the page: an AI reading that is not there is no statement of the seller's
            if (vinExcerpt(snapshotHtml, String(updatePayload.vin))) try {
              await keepHeldVin(supabase, { vehicleId: vehicle.id, platform, vin: String(updatePayload.vin), url: snapshot.listing_url,
                method: gate.counters().ai_calls > aiCallsBefore ? "snapshot_ai_parse" : "snapshot_regex_parse" });
            } catch (e) { // the observation admitted above already holds the VIN; the car's other fields still land
              console.error(`[batch-extract-snapshots] held VIN evidence not kept for ${vehicle.id}: ${(e as Error).message}`);
            }
            delete updatePayload.vin;
            const vinIdx = fieldsUpdated.indexOf("vin");
            if (vinIdx >= 0) fieldsUpdated.splice(vinIdx, 1);

            if (fieldsUpdated.length === 0) {
              mustWrite('vehicles update', await supabase.from("vehicles").update({
                extractor_version: VERSION,
                updated_at: new Date().toISOString(),
              }).eq("id", vehicle.id));
              skipped++;
              if (useQueue) {
                mustWrite('snapshot_extraction_queue update', await supabase.from("snapshot_extraction_queue")
                  .update({ status: terminal, completed_at: new Date().toISOString(), fields_filled: 0 })
                  .eq("vehicle_id", vehicle.id));
              }
              continue;
            }

            const retry = await supabase
              .from("vehicles")
              .update(updatePayload)
              .eq("id", vehicle.id);
            uErr = retry.error;
          }

          if (uErr) {
            errors++;
            if (sampleResults.length < 5) {
              sampleResults.push({ id: vehicle.id, status: "error", error: uErr.message });
            }
            if (useQueue) {
              mustWrite('snapshot_extraction_queue update', await supabase.from("snapshot_extraction_queue")
                .update({ status: "failed", completed_at: new Date().toISOString() })
                .eq("vehicle_id", vehicle.id));
            }
            continue;
          }
        }

        extracted++;
        fieldsTotal += fieldsUpdated.length;

        if (useQueue && !dryRun) {
          mustWrite('snapshot_extraction_queue update', await supabase.from("snapshot_extraction_queue")
            .update({ status: terminal, completed_at: new Date().toISOString(), fields_filled: fieldsUpdated.length })
            .eq("vehicle_id", vehicle.id));
        }
        if (sampleResults.length < 10) {
          sampleResults.push({
            id: vehicle.id,
            ymm: `${parsed.year || vehicle.year || "?"} ${parsed.make || vehicle.make || "?"} ${parsed.model || vehicle.model || "?"}`,
            status: dryRun ? "dry_run" : "updated",
            fields: fieldsUpdated,
            parsed_vin: parsed.vin || null,
          });
        }
      } catch (e: any) {
        errors++;
        if (sampleResults.length < 5) {
          sampleResults.push({ id: vehicle.id, status: "error", error: e?.message });
        }
        if (useQueue) {
          softWrite('snapshot_extraction_queue update', await supabase.from("snapshot_extraction_queue")
            .update({ status: "failed", completed_at: new Date().toISOString() })
            .eq("vehicle_id", vehicle.id));
        }
      }
    }

    return okJson({
      success: true,
      version: VERSION,
      dry_run: dryRun,
      platform,
      mode,
      force,
      batch_size: batchSize,
      offset,
      vehicles_found: vehicles.length,
      claimed: queueItems.length,
      orphans_marked: orphansMarked,
      no_ai: noAi,
      ...gate.counters(),
      extracted,
      skipped,
      no_snapshot: noSnapshot,
      sale_price_withheld: salePriceWithheld,
      vin_conflicts: vinConflicts,
      identity_refused: identityRefused,
      errors,
      fields_filled: fieldsTotal,
      observations_stored: observationsStored,
      observation_duplicates: observationDuplicates,
      sample_results: sampleResults,
      duration_ms: Date.now() - startTime,
      next_offset: offset + batchSize,
    });
  } catch (e: any) {
    console.error("[batch-extract] Error:", e);
    return new Response(JSON.stringify({ error: e?.message || String(e) }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});

/** Explicit bounded selection only. The canonical intake derives the raw sale
 * tuple and DB ingestion clock; this producer never writes snapshot metadata.
 */
async function replayNativeProperties(supabase: any, body: any): Promise<Response> {
  let writes: number | null = 0;
  const reply = (data: any, status = 200) => new Response(JSON.stringify(data),
    { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
  if (Object.keys(body).some(k => !["mode", "vehicle_id", "snapshot_id", "expected_capture_sha256", "dry_run", "no_ai", "platform"].includes(k)) ||
      !uuid.test(body.vehicle_id ?? "") || !uuid.test(body.snapshot_id ?? "") ||
      !/^[0-9a-f]{64}$/i.test(body.expected_capture_sha256 ?? "") ||
      body.no_ai !== true || !["mecum", "barrett-jackson"].includes(body.platform) ||
      (body.dry_run !== undefined && typeof body.dry_run !== "boolean")) return reply({ error: "Pinned vehicle/snapshot/hash selectors required" }, 400);
  const key = (raw: string) => {
    try { const u = new URL(raw); return ["http:", "https:"].includes(u.protocol) && !u.username && !u.password && !u.port
      ? u.hostname.replace(/^www\./, "").toLowerCase() + u.pathname.replace(/\/+$/, "").toLowerCase() : null; }
    catch { return null; }
  };
  const load = async () => {
    const parent = await supabase.from("vehicles").select("id,is_public,deleted_at,listing_kind,listing_url,discovery_url,year,make,model")
      .eq("id", body.vehicle_id).maybeSingle();
    const snapshot = await supabase.from("listing_page_snapshots")
      .select("id,platform,listing_url,success,http_status,html,html_storage_path,html_sha256,fetched_at,created_at,metadata")
      .eq("id", body.snapshot_id).maybeSingle();
    const v = parent.data, s = snapshot.data;
    if (parent.error || snapshot.error || !v || v.is_public !== true || v.deleted_at !== null || v.listing_kind === "non_vehicle_item" ||
        !s || s.platform !== body.platform || !["mecum", "barrett-jackson"].includes(s.platform) || !s.success || s.http_status !== 200 ||
        (s.metadata?.vehicle_id != null && s.metadata.vehicle_id !== v.id) ||
        (s.metadata?.vehicle_matched != null && s.metadata.vehicle_matched !== true) ||
        (s.metadata?.vehicle_matched === true && s.metadata?.vehicle_id !== v.id) ||
        s.html_sha256?.toLowerCase() !== body.expected_capture_sha256.toLowerCase() ||
        !key(s.listing_url) || ![v.listing_url, v.discovery_url].some(url => key(url) === key(s.listing_url))) throw Error("Protected same-vehicle source unavailable");
    const source = new URL(s.listing_url);
    if (s.platform === "mecum" ? !/^(www\.)?mecum\.com$/.test(source.hostname) || !/^\/lots\/\d+\/[^/]+\/?$/.test(source.pathname)
      : !/^(www\.)?barrett-jackson\.com$/.test(source.hostname) || !/^\/[^/]+\/docket\/vehicle\/[^/]+\/?$/.test(source.pathname)) throw Error("Unsupported native lot URL");
    const { observationClockMicroseconds } = await import("../_shared/observationContentHash.ts");
    const captured = observationClockMicroseconds(s.fetched_at), archived = observationClockMicroseconds(s.created_at);
    if (captured === null || archived === null || captured > BigInt(Date.now()) * 1000n ||
        archived > BigInt(Date.now()) * 1000n || archived < captured) throw Error("Capture/archive clocks unavailable");
    let html = s.html;
    if (!html && s.html_storage_path) {
      if (!/^[a-zA-Z0-9_./-]+$/.test(s.html_storage_path) || s.html_storage_path.startsWith("/") || s.html_storage_path.split("/").includes("..")) throw Error("Invalid archive locator");
      const stored = await supabase.storage.from("listing-snapshots").download(s.html_storage_path);
      if (stored.error || !stored.data || stored.data.size > 2_097_152) throw Error("Retained body unavailable");
      html = await decodeSnapshotStorageText(stored.data, s.html_storage_path);
    }
    if (typeof html !== "string" || !html || new TextEncoder().encode(html).length > 2_097_152) throw Error("Retained body unavailable or oversized");
    const hash = [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(html)))].map(x => x.toString(16).padStart(2, "0")).join("");
    if (hash !== s.html_sha256.toLowerCase()) throw Error("Retained capture hash mismatch");
    const parsed = s.platform === "mecum" ? parseMecumHtml(html, true) : parseBarrettJacksonHtml(html);
    // A historically mislinked lot must not donate its specifications to this
    // record. Keep identity disagreement as backlog; no matching or merging here.
    const label = (x: any) => String(x ?? "").trim().toLowerCase().replace(/[^a-z0-9]+/g, "");
    const matched = s.metadata?.vehicle_id === v.id && s.metadata?.vehicle_matched === true;
    // A protected explicit match may supply an absent legacy field. Known
    // disagreements still refuse; unstamped captures require all three labels.
    if (!parsed.year || (v.year == null ? !matched : parsed.year !== v.year) ||
        !label(parsed.make) || (label(v.make) ? label(parsed.make) !== label(v.make) : !matched) ||
        !label(parsed.model) || (label(v.model) ? ![parsed.model, [parsed.model, parsed.publisher_style_label].filter(Boolean).join(" ")]
          .some(model => label(model) === label(v.model)) : !matched)) throw Error("Native lot and retained vehicle labels disagree");
    const fields: Record<string, unknown> = {};
    for (const field of ["year", "make", "model", "body_style", "vin", "color", "interior_color", "transmission"]) {
      if (parsed[field] != null && parsed[field] !== "") fields[field] = parsed[field];
    }
    // Barrett-Jackson's named style field describes the publisher's lot label
    // (for example CUSTOM PICKUP). It does not establish a trim package.
    if (typeof parsed.publisher_style_label === "string" && parsed.publisher_style_label.trim() &&
        parsed.publisher_style_label.length <= 500 && !/[\x00-\x1f\x7f]/.test(parsed.publisher_style_label)) {
      fields.publisher_style_label = parsed.publisher_style_label;
    }
    if (typeof parsed.engine_type === "string" && parsed.engine_type.trim()) fields.engine_size = parsed.engine_type;
    // Existing legacy parsers may infer drive from a title/whole-page match.
    // This route withholds it until an explicit source witness is established.
    // Older capture producers saved the exact listing URL and body but never
    // wrote a vehicle-match stamp. The exact stored record URL plus the native
    // year/make/model checks above associate the source labels to this record;
    // they do not resolve physical identity or override an explicit mismatch.
    const associationBasis = matched
      ? "snapshot_vehicle_match" : "exact_record_url_and_native_labels";
    return { v, s, fields, associationBasis };
  };
  try {
    let capture = await load();
    const dryRun = body.dry_run !== false;
    if (!dryRun) {
      const current = await load();
      if (JSON.stringify(current) !== JSON.stringify(capture)) throw Error("Protected source changed before intake");
      capture = current;
    }
    const { v, s, fields, associationBasis } = capture;
    if (dryRun) return reply({ success: true, mode: body.mode, native_property_profile: "retained_native_fields_v1", dry_run: true, vehicle_id: v.id, snapshot_id: s.id,
      field_keys: Object.keys(fields), source_association_basis: associationBasis, writes: 0, model_calls: 0 });
    const identityVersion = s.platform === "mecum" ? "native-identity-v2" : "publisher-style-v2";
    const input = { source_slug: s.platform, kind: "listing", vehicle_id: v.id, source_url: s.listing_url,
      source_identifier: `retained-native-fields:${s.id}:${associationBasis === "snapshot_vehicle_match" ? identityVersion : `record-url-${identityVersion}`}`, raw_source_ref: `listing_page_snapshots:${s.id}`,
      observed_at: s.fetched_at, extraction_method: "retained_native_fields_v1", defer_analysis: true, agent_cost_cents: 0,
      structured_data: { ...fields, source_capture_sha256: s.html_sha256, source_captured_at: s.fetched_at,
        ...(s.platform === "mecum" ? { identity_extractor_version: "mecum_native_graphql_identity_v1" } : {}),
        ...(s.platform === "barrett-jackson" ? { native_field_semantics_version: "publisher_style_label_v2" } : {}),
        ...(fields.publisher_style_label !== undefined ? { publisher_style_source_field: "barrett-jackson.native.style" } : {}),
        ...(associationBasis === "exact_record_url_and_native_labels" ? { source_association_basis: associationBasis } : {}),
        source_archive_ingested_at: s.created_at, extractor: "batch-extract-snapshots", source_event_time_status: "unknown",
        source_profile: "retained_native_fields_v1", claim_role: "extractor_claim",
        factory_configuration_status: "unknown", current_configuration_status: "unknown" },
      content_text: "Deterministic retained native-field extraction. Source labels and extractor claims only; physical identity, factory/current configuration and source event time remain unverified." };
    // Once intake starts, a lost response cannot establish zero writes. A
    // canonical acknowledgement can establish its own append/duplicate count.
    writes = null;
    const intake = await supabase.functions.invoke("ingest-observation", { body: input });
    if (intake.data?.success === true && typeof intake.data.duplicate === "boolean") writes = intake.data.duplicate ? 0 : 1;
    if (intake.error || intake.data?.success !== true || !uuid.test(intake.data.observation_id ?? "")) throw Error("Native field intake failed");
    const admitted = await supabase.from("vehicle_observations").select("id,vehicle_id,source_id,source_identifier,source_observation_id,property_id,subject_type,subject_id,observed_at,ingested_at,confidence_score,source_url,raw_source_ref,kind,is_superseded,structured_data,extraction_method")
      .eq("id", intake.data.observation_id).maybeSingle();
    const o = admitted.data;
    const { observationClockMicroseconds } = await import("../_shared/observationContentHash.ts");
    const ingested = observationClockMicroseconds(o?.ingested_at), archived = observationClockMicroseconds(s.created_at);
    const sourceId = s.platform === "mecum" ? "fee71d50-c59c-4340-b819-cd9a7d074d7f" : "755185e3-3d21-4373-b806-ddcbf0d5e39c";
    if (admitted.error || !o || o.vehicle_id !== v.id || o.source_url !== s.listing_url || o.raw_source_ref !== input.raw_source_ref ||
        o.source_id !== sourceId || o.source_identifier !== input.source_identifier || o.source_observation_id !== null ||
        o.property_id !== null || o.subject_type !== "vehicle" || o.subject_id !== null ||
        observationClockMicroseconds(o.observed_at) !== observationClockMicroseconds(s.fetched_at) ||
        ingested === null || archived === null || ingested < archived || ingested > BigInt(Date.now()) * 1000n ||
        !Number.isFinite(o.confidence_score) || o.confidence_score < .6 || o.confidence_score > 1 ||
        o.kind !== "listing" || o.is_superseded !== false || o.extraction_method !== input.extraction_method ||
        Object.keys(o.structured_data || {}).sort().join() !== Object.keys(input.structured_data).sort().join() ||
        Object.entries(input.structured_data).some(([k, value]) => o.structured_data[k] !== value)) throw Error("Native receipt withdrawn, relinked or changed");
    return reply({ success: true, mode: body.mode, native_property_profile: "retained_native_fields_v1", dry_run: false, vehicle_id: v.id, snapshot_id: s.id,
      observation_id: o.id, duplicate: intake.data.duplicate, field_keys: Object.keys(fields), model_calls: 0,
      writes: intake.data.duplicate ? 0 : 1, source_association_basis: associationBasis, source_to_reader_verified: false });
  } catch (error) { return reply({ success: false, error: error instanceof Error ? error.message : "Native replay refused", writes,
    receipt_verified: false, model_calls: 0 }, 409); }
}

async function qualifySourceSales(supabase: any, body: any): Promise<Response> {
  const ids = Array.isArray(body.vehicle_ids)
    ? body.vehicle_ids.map((id: unknown) => typeof id === "string" ? id.toLowerCase() : id) : body.vehicle_ids;
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if (!Array.isArray(ids) || ids.length < 1 || ids.length > 20
    || ids.some((id: unknown) => typeof id !== "string" || !uuid.test(id)) || new Set(ids).size !== ids.length
    || (body.platform !== undefined && body.platform !== "bat") || body.use_queue || body.force) {
    return new Response(JSON.stringify({ error: "Provide 1–20 distinct vehicle UUIDs for BaT source qualification; queue/force modes are unsupported" }),
      { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
  const dryRun = body.dry_run !== false;
  const results: Record<string, unknown>[] = [];
  for (const id of ids) {
    const { data, error } = await supabase.functions.invoke("ingest-observation", {
      body: { mode: "source_sale_qualification", vehicle_id: id, dry_run: dryRun },
    });
    if (error || data?.success !== true) {
      let reason = data?.reason ?? "canonical_intake_failed";
      if (error?.context instanceof Response) {
        try { reason = (await error.context.clone().json())?.reason ?? reason; } catch { /* explicit intake failure */ }
      }
      results.push({ vehicle_id: id, status: "refused", reason });
      continue;
    }
    results.push({ vehicle_id: id, snapshot_id: data.receipt?.snapshot_id,
      status: dryRun ? "qualified_preview" : "stored", receipt: data.receipt,
      observation_id: data.observation_id ?? null, derived_ingested_at: data.derived_ingested_at ?? null,
      duplicate: data.duplicate ?? false, writes: data.writes });
  }
  return new Response(JSON.stringify({ success: true, mode: "source_sale_qualification", dry_run: dryRun, requested: ids.length,
    qualified: results.filter(r => r.status === "qualified_preview" || r.status === "stored").length,
    refused: results.filter(r => r.status === "refused").length,
    writes: results.reduce((total,r) => total + Number(r.writes ?? 0),0), model_calls: 0, results }),
    { headers: { ...corsHeaders, "Content-Type": "application/json" } });
}

/** Read-only. For 1–50 vehicles: each lot the vehicle carries on the platform, its newest HTTP-200 page, what the
 * platform's parser reads there (year, make, model, VIN, price), and a verdict (snapshotCompare.ts): publish,
 * row_disagrees, lots_disagree or no_page. Barrett-Jackson only for now (its lots are vehicle_events 'barrettjackson'). */
async function compareSnapshots(supabase: any, body: any): Promise<Response> {
  const ids = Array.isArray(body.vehicle_ids) ? body.vehicle_ids : [];
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  if (body.platform !== "barrett-jackson" || ids.length < 1 || ids.length > 50
    || ids.some((id: unknown) => typeof id !== "string" || !uuid.test(id)) || new Set(ids).size !== ids.length) {
    return new Response(JSON.stringify({ error: "Provide platform barrett-jackson and 1–50 distinct vehicle UUIDs" }),
      { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
  const { data: rows, error: vErr } = await supabase.from("vehicles")
    .select("id, year, make, model, vin, sale_price, is_public").in("id", ids);
  if (vErr) throw vErr;
  const { data: events, error: eErr } = await supabase.from("vehicle_events")
    .select("id, vehicle_id, source_url, event_status, final_price").in("vehicle_id", ids).eq("source_platform", "barrettjackson");
  if (eErr) throw eErr;
  const results: Record<string, unknown>[] = [];
  let pagesRead = 0;
  for (const row of rows ?? []) {
    const lots: (LotPage & { event_status: string | null; final_price: number | null; page_price: number | null })[] = [];
    for (const ev of (events ?? []).filter((e: any) => e.vehicle_id === row.id && e.source_url)) {
      const { data: snaps } = await supabase.from("listing_page_snapshots")
        .select("id, html, html_storage_path").in("listing_url", urlVariants(ev.source_url))
        .eq("platform", "barrett-jackson").eq("http_status", 200).order("fetched_at", { ascending: false }).limit(1);
      const snap = snaps?.[0];
      let html: string | null = snap?.html && snap.html.length > 500 ? snap.html : null;
      if (!html && snap?.html_storage_path) {
        const { data: file } = await supabase.storage.from("listing-snapshots").download(snap.html_storage_path);
        html = file ? await decodeSnapshotStorageText(file, snap.html_storage_path) : null;
      }
      const parsed = html ? parseBarrettJacksonHtml(html) : null;
      if (parsed) pagesRead++;
      lots.push({ event_id: ev.id, url: ev.source_url, snapshot_id: snap?.id ?? null, event_status: ev.event_status,
        final_price: ev.final_price == null ? null : Number(ev.final_price),
        page: parsed ? { year: parsed.year ?? null, make: parsed.make ?? null, model: parsed.model ?? null, vin: parsed.vin ?? null } : null,
        page_price: parsed?.sale_price ?? null });
    }
    const { verdict, reasons } = judge({ year: row.year, make: row.make, model: row.model, vin: row.vin }, lots);
    results.push({ vehicle_id: row.id, is_public: row.is_public,
      row: { year: row.year, make: row.make, model: row.model, vin: row.vin, sale_price: row.sale_price }, lots, verdict, reasons });
  }
  const tally: Record<string, number> = {};
  for (const r of results) tally[r.verdict as string] = (tally[r.verdict as string] ?? 0) + 1;
  return new Response(JSON.stringify({ success: true, mode: "compare_snapshot", requested: ids.length, pages_read: pagesRead,
    writes: 0, model_calls: 0, tally, results }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
}

// ============================================================
// UTILITY: VIN validation
// ============================================================

function isValidVin(vin: string): boolean {
  if (!vin || vin.length < 5 || vin.length > 17) return false;
  // Reject common false positives
  if (/^[0]+$/.test(vin)) return false;
  if (/^(test|none|na|n\/a|tbd|unknown)/i.test(vin)) return false;
  // For 17-char VINs, validate character set (no I, O, Q)
  if (vin.length === 17 && !/^[A-HJ-NPR-Z0-9]{17}$/.test(vin)) return false;
  // For shorter chassis/serial numbers, be more permissive
  if (vin.length < 17 && !/^[A-HJ-NPR-Z0-9*\- ]{5,17}$/i.test(vin)) return false;
  return true;
}

function cleanVin(raw: string): string | null {
  const cleaned = raw.replace(/[\s\-–—]/g, "").replace(/[oO]/g, "0").trim();
  return isValidVin(cleaned) ? cleaned : null;
}

// ============================================================
// UTILITY: Year/Make/Model from title strings
// ============================================================

const MAKE_PATTERNS = [
  "Alfa Romeo", "Aston Martin", "Austin-Healey", "De Tomaso", "Land Rover", "Mercedes-Benz",
  "Rolls-Royce", "AC", "Acura", "Audi", "Austin", "BMW", "Bentley", "Buick", "Cadillac",
  "Chevrolet", "Chrysler", "Citroën", "Citroen", "Datsun", "DeLorean", "Dodge", "Ferrari", "Fiat",
  "Ford", "GMC", "Honda", "Hummer", "Hyundai", "Infiniti", "International", "Isuzu",
  "Jaguar", "Jeep", "Kia", "Lamborghini", "Lancia", "Lexus", "Lincoln", "Lotus",
  "Maserati", "Mazda", "McLaren", "Mercury", "MG", "Mini", "Mitsubishi", "Nissan",
  "Oldsmobile", "Opel", "Pagani", "Peugeot", "Plymouth", "Pontiac", "Porsche", "RAM",
  "Renault", "Rezvani", "Rivian", "Saab", "Saturn", "Shelby", "Subaru", "Suzuki", "Tesla",
  "Toyota", "Triumph", "Volkswagen", "Volvo", "Willys",
];

function extractYearMakeModel(title: string): { year?: number; make?: string; model?: string } {
  const result: { year?: number; make?: string; model?: string } = {};
  const yearMatch = title.match(/\b(19\d{2}|20[0-2]\d)\b/);
  if (yearMatch) {
    result.year = parseInt(yearMatch[1]);
    const afterYear = title.slice(title.indexOf(yearMatch[1]) + yearMatch[1].length).trim();
    if (afterYear) {
      for (const make of MAKE_PATTERNS) {
        if (afterYear.toLowerCase().startsWith(make.toLowerCase())) {
          result.make = make;
          const rest = afterYear.slice(make.length).trim();
          if (rest) result.model = rest;
          break;
        }
      }
      if (!result.make) {
        const words = afterYear.split(/\s+/);
        if (words.length >= 2) {
          result.make = words[0];
          result.model = words.slice(1).join(" ");
        } else if (words.length === 1) {
          result.make = words[0];
        }
      }
    }
  }
  return result;
}

function normalizeBodyStyle(raw: string): string | null {
  const bs = raw.trim().toLowerCase();
  const map: Record<string, string> = {
    coupe: "Coupe", coupé: "Coupe",
    convertible: "Convertible", cabriolet: "Convertible",
    roadster: "Roadster",
    sedan: "Sedan", saloon: "Sedan",
    wagon: "Wagon", estate: "Wagon",
    hatchback: "Hatchback",
    truck: "Truck", pickup: "Truck",
    suv: "SUV",
    van: "Van",
    targa: "Targa",
    speedster: "Speedster",
  };
  for (const [key, val] of Object.entries(map)) {
    if (bs.includes(key)) return val;
  }
  return null;
}

function normalizeDrivetrain(raw: string): string | null {
  if (/\b(?:4x4|4wd|four.wheel.drive)\b/i.test(raw)) return "4WD";
  if (/\bawd\b|all.wheel.drive/i.test(raw)) return "AWD";
  if (/\bfwd\b|front.wheel.drive/i.test(raw)) return "FWD";
  if (/\brwd\b|rear.wheel.drive/i.test(raw)) return "RWD";
  return null;
}

// ============================================================
// 0. UNIVERSAL AI EXTRACTOR — Haiku-powered, works on any platform
// ============================================================

const AI_EXTRACTION_SYSTEM = `You are a vehicle data extraction expert. Extract structured data from the provided listing page content.

Return ONLY a JSON object with these fields (use null for missing data):
{
  "year": number or null,
  "make": "string or null",
  "model": "string or null",
  "trim": "string or null",
  "vin": "string or null (17 chars, no I/O/Q)",
  "mileage": number or null,
  "engine_type": "string or null (e.g. '5.7L V8')",
  "engine_displacement": "string or null (e.g. '5.7L')",
  "horsepower": number or null,
  "torque": number or null,
  "transmission": "string or null (e.g. '4-Speed Manual')",
  "drivetrain": "string or null (RWD/FWD/AWD/4WD)",
  "body_style": "string or null (e.g. 'Coupe', 'Convertible')",
  "color": "string or null (exterior color)",
  "interior_color": "string or null",
  "sale_price": number or null (final hammer/sold price in USD, no commas),
  "lot_number": "string or null",
  "description": "string or null (2-4 sentence summary of the vehicle)"
}

Rules:
- Extract ONLY from the provided content. Never guess or hallucinate.
- VINs must be exactly 17 characters, alphanumeric, no I/O/Q.
- Prices should be numbers only (no $ or commas). Use the SOLD/HAMMER price, not bid or estimate.
- For mileage, convert "XXk miles" to the full number.
- If "Reserve Not Met" or "Not Sold", sale_price should be null.
- Description should summarize the vehicle, not copy the entire listing text.`;

async function parseWithAI(content: string, url: string, platform: string): Promise<Record<string, any>> {
  try {
    // Truncate content to ~15K chars for cost efficiency
    const truncated = content.length > 15000 ? content.slice(0, 15000) + "\n[truncated]" : content;

    const userMsg = `Platform: ${platform}\nURL: ${url}\n\nListing content:\n${truncated}`;

    const result = await callTier("haiku", AI_EXTRACTION_SYSTEM, userMsg, {
      maxTokens: 1024,
      temperature: 0.0,
    });

    const parsed = parseJsonResponse<Record<string, any>>(result.content);

    // Log cost for monitoring
    console.log(`[AI] ${platform} cost=$${result.costCents.toFixed(4)} tokens=${result.inputTokens}+${result.outputTokens} dur=${result.durationMs}ms`);

    // Clean up the parsed result
    const cleaned: Record<string, any> = {};
    for (const [key, val] of Object.entries(parsed)) {
      if (val === null || val === undefined || val === "null" || val === "") continue;
      if (typeof val === "string" && val.trim() === "") continue;
      cleaned[key] = val;
    }
    return cleaned;
  } catch (e) {
    console.error(`[AI] extraction failed for ${url}: ${(e as Error).message?.slice(0, 200)}`);
    return {};
  }
}

// ============================================================
// 1. BARRETT-JACKSON PARSER — Next.js RSC data extraction
// ============================================================

function parseBarrettJacksonHtml(rawHtml: string): Record<string, any> {
  const result: Record<string, any> = {};

  // BJ uses Next.js RSC with double-escaped JSON in self.__next_f.push() calls.
  // The data arrives as \\"key\\":\\"value\\" — unescape so regexes can match "key":"value".
  const html = rawHtml.replace(/\\\\"/g, '"').replace(/\\"/g, '"');

  // Strategy 1: Full RSC data (newer snapshots ~2024+)
  // Barrett-Jackson embeds vehicle data in self.__next_f.push() calls
  const vinChunkMatch = html.match(/"year"\s*:\s*"(\d{4})"\s*,\s*"make"\s*:\s*"([^"]+)"\s*,\s*"model"\s*:\s*"([^"]+)"\s*,\s*"style"\s*:\s*"([^"]*)"/);
  if (vinChunkMatch) {
    result.year = parseInt(vinChunkMatch[1]);
    result.make = titleCase(vinChunkMatch[2]);
    result.model = titleCase(vinChunkMatch[3]);
    const style = vinChunkMatch[4];
    if (style) {
      result.publisher_style_label = style;
      const bs = normalizeBodyStyle(style);
      if (bs) result.body_style = bs;
    }
  }

  // Strategy 2: Rendered H1 tag (works on CSR shell pages too)
  // Format: <h1 class="...">1967 CHEVROLET CORVETTE </h1>
  if (!result.year || !result.make) {
    const h1Match = html.match(/<h1[^>]*class=["'][^"']*font-black[^"']*["'][^>]*>([^<]+)<\/h1>/i);
    if (h1Match?.[1]) {
      const ymm = extractYearMakeModel(h1Match[1].trim());
      if (!result.year && ymm.year) result.year = ymm.year;
      if (!result.make && ymm.make) result.make = titleCase(ymm.make);
      if (!result.model && ymm.model) result.model = titleCase(ymm.model);
    }
  }

  // Strategy 3: Title tag fallback
  if (!result.year || !result.make) {
    const titleMatch = html.match(/<title[^>]*>([^<]+)<\/title>/i);
    if (titleMatch?.[1]) {
      const cleaned = titleMatch[1].replace(/\s*-\s*Vehicle\s*\|.*$/i, "").trim();
      const ymm = extractYearMakeModel(cleaned);
      if (!result.year && ymm.year) result.year = ymm.year;
      if (!result.make && ymm.make) result.make = titleCase(ymm.make);
      if (!result.model && ymm.model) result.model = titleCase(ymm.model);
    }
  }

  // Extract sold status from badges
  if (html.includes(">Sold<")) {
    // Vehicle was sold (useful for filtering)
  }
  // No reserve
  if (html.includes(">No reserve<") || html.includes(">No Reserve<")) {
    // No reserve auction
  }

  // VIN
  const vinMatch = html.match(/"vin"\s*:\s*"([A-HJ-NPR-Z0-9]{11,17})"/i);
  if (vinMatch?.[1]) {
    const v = cleanVin(vinMatch[1]);
    if (v) result.vin = v;
  }

  // Colors
  const extColorMatch = html.match(/"exterior_color"\s*:\s*"([^"]+)"/);
  if (extColorMatch?.[1] && extColorMatch[1].length > 0) {
    result.color = titleCase(extColorMatch[1]);
  }

  const intColorMatch = html.match(/"interior_color"\s*:\s*"([^"]+)"/);
  if (intColorMatch?.[1] && intColorMatch[1].length > 0) {
    result.interior_color = titleCase(intColorMatch[1]);
  }

  // Engine
  const engineMatch = html.match(/"engine_size"\s*:\s*"([^"]+)"/);
  if (engineMatch?.[1] && engineMatch[1].length > 0) {
    result.engine_type = engineMatch[1];
    const dispMatch = engineMatch[1].match(/([\d.]+)\s*-?\s*(?:liter|litre|l)\b/i);
    if (dispMatch) result.engine_displacement = `${dispMatch[1]}L`;
  }

  // Cylinders → supplement engine_type
  const cylMatch = html.match(/"number_of_cylinders"\s*:\s*"(\d+)"/);
  if (cylMatch?.[1]) {
    const cyl = parseInt(cylMatch[1]);
    if (result.engine_type) {
      result.engine_type = `${result.engine_type} ${cyl}-cylinder`;
    } else {
      result.engine_type = `${cyl}-cylinder`;
    }
  }

  // Transmission
  const transMatch = html.match(/"transmission_type_name"\s*:\s*"([^"]+)"/);
  if (transMatch?.[1] && transMatch[1].length > 0) {
    result.transmission = titleCase(transMatch[1]);
  }

  // Sale price (hammer price)
  const hammerMatch = html.match(/"hammerPrice"\s*:\s*"?(\d+)"?/);
  if (hammerMatch?.[1]) {
    const price = parseInt(hammerMatch[1]);
    if (price > 0) result.sale_price = price;
  }
  // Also look for "hammer_price" variant
  if (!result.sale_price) {
    const hp2 = html.match(/"hammer_price"\s*:\s*"?(\d+)"?/);
    if (hp2?.[1]) {
      const price = parseInt(hp2[1]);
      if (price > 0) result.sale_price = price;
    }
  }

  // Price from "price":"$$99,000.00" format (RSC data): the lot record's price, never the menu's bidder-package promo
  // ("Bidder packages start at $250", read as the sale price on 19 vehicles before 2026-10-15).
  if (!result.sale_price) {
    const price = pickBjLotPrice(html);
    if (price) result.sale_price = price;
  }

  // Description from "full_description" in RSC data
  if (!result.description) {
    const descMatch = html.match(/"full_description"\s*:\s*"([^"]{40,})"/);
    if (descMatch?.[1]) {
      result.description = descMatch[1].replace(/\\n/g, '\n').replace(/\\t/g, ' ').slice(0, 2000);
    }
  }

  // Reserve type
  const reserveMatch = html.match(/"reserve_type_name"\s*:\s*"([^"]+)"/);
  if (reserveMatch?.[1]?.toLowerCase().includes("no reserve")) {
    // No reserve flag (could be useful for metadata later)
  }

  // Lot number (for reference)
  const lotMatch = html.match(/"lot_number"\s*:\s*"?(\d+)"?/);

  // Description from og:description or meta description
  if (!result.description) {
    const ogDesc = html.match(/<meta[^>]*(?:property=["']og:description["']|name=["']description["'])[^>]*content=["']([^"']{40,})["']/i);
    if (ogDesc?.[1]) {
      result.description = decodeHtmlEntities(ogDesc[1]).slice(0, 2000);
    }
  }

  // Fallback: og:title for year/make/model
  if (!result.year || !result.make) {
    const ogTitle = html.match(/<title[^>]*>([^<]+)<\/title>/i) ||
      html.match(/<meta[^>]*property=["']og:title["'][^>]*content=["']([^"']+)["']/i);
    if (ogTitle?.[1]) {
      const cleaned = ogTitle[1].replace(/\s*[-|–].*$/, "").trim();
      const ymm = extractYearMakeModel(cleaned);
      if (!result.year && ymm.year) result.year = ymm.year;
      if (!result.make && ymm.make) result.make = ymm.make;
      if (!result.model && ymm.model) result.model = ymm.model;
    }
  }

  // Mileage from description text
  if (!result.mileage && result.description) {
    const miMatch = result.description.match(/([\d,]+)\s*(?:actual\s+)?miles?\b/i);
    if (miMatch) {
      const mi = parseInt(miMatch[1].replace(/,/g, ""));
      if (mi > 0 && mi < 1_000_000) result.mileage = mi;
    }
  }

  // Drivetrain from description
  if (!result.drivetrain && result.description) {
    const dt = normalizeDrivetrain(result.description);
    if (dt) result.drivetrain = dt;
  }

  return result;
}

// ============================================================
// 2. MECUM PARSER — __NEXT_DATA__ GraphQL extraction
// ============================================================

function parseMecumHtml(html: string, preferNativeIdentity = false): Record<string, any> {
  const result: Record<string, any> = {};

  // Mecum uses __NEXT_DATA__ with GraphQL-shaped data
  const nextData = html.match(/<script[^>]*id=["']__NEXT_DATA__["'][^>]*>([\s\S]*?)<\/script>/i);
  if (nextData?.[1]) {
    try {
      const nd = JSON.parse(nextData[1]);

      // Navigate through GraphQL structure to find lot data
      // Multiple possible paths based on page type
      const pageProps = nd?.props?.pageProps;
      let lot: any = null;

      // Try direct lot
      if (pageProps?.lot) lot = pageProps.lot;
      if (pageProps?.post) lot = pageProps.post;

      // Try dehydrated state (Apollo/urql cache)
      if (!lot && pageProps?.dehydratedState?.queries) {
        for (const q of pageProps.dehydratedState.queries) {
          const data = q?.state?.data;
          if (data?.lot) { lot = data.lot; break; }
          if (data?.lotBy) { lot = data.lotBy; break; }
        }
      }

      // Try __APOLLO_STATE__ style
      if (!lot) {
        const apolloMatch = html.match(/__APOLLO_STATE__\s*=\s*({[\s\S]*?});\s*<\/script>/i);
        if (apolloMatch?.[1]) {
          try {
            const apollo = JSON.parse(apolloMatch[1]);
            for (const [key, val] of Object.entries(apollo)) {
              if (key.startsWith("Lot:") && typeof val === "object" && val !== null) {
                lot = val;
                break;
              }
            }
          } catch { /* ignore */ }
        }
      }

      if (lot) {
        // Title → year/make/model
        const lotTitle = lot.title || lot.name || "";
        if (lotTitle) {
          const ymm = extractYearMakeModel(lotTitle);
          if (ymm.year) result.year = ymm.year;
          if (ymm.make) result.make = ymm.make;
          if (ymm.model) result.model = ymm.model;
        }
        if (preferNativeIdentity) {
          // These are the publisher's named GraphQL fields. The legacy title
          // parser includes body words such as "Pickup" in the model, which
          // makes an otherwise exact C10 source appear to disagree with C10.
          // Multiple native labels are ambiguous; do not choose one by order.
          for (const [field, connection] of [["year", lot.lotYears], ["make", lot.makes], ["model", lot.models]] as const) {
            if (connection == null) continue;
            if (!Array.isArray(connection.edges)) return {};
            const names = connection.edges.map((e: any) => e?.node?.name);
            if (names.some((name: unknown) => typeof name !== "string" || name.trim() !== name || !name.length || name.length > 120 || /[\x00-\x1f\x7f]/.test(name))) return {};
            const labels = [...new Set(names)];
            if (labels.length > 1) return {};
            if (labels.length === 1) {
              if (field === "year") {
                if (!/^(18|19|20)\d{2}$/.test(labels[0] as string)) return {};
                result.year = Number(labels[0]);
              } else result[field] = labels[0];
            }
          }
        }

        // VIN / Serial
        const vinRaw = lot.vinSerial || lot.vin || lot.serialNumber || "";
        if (vinRaw) {
          const v = cleanVin(vinRaw);
          if (v) result.vin = v;
        }

        // Transmission
        if (lot.transmission && lot.transmission.trim()) {
          result.transmission = lot.transmission.trim();
        }

        // Color
        if (lot.color && lot.color.trim()) {
          result.color = lot.color.trim();
        }

        // Interior
        if (lot.interior && lot.interior.trim()) {
          result.interior_color = lot.interior.trim();
        }

        // Engine from lotSeries or engine field
        if (lot.lotSeries && lot.lotSeries.trim()) {
          result.engine_type = lot.lotSeries.trim();
        }
        if (lot.engine && lot.engine.trim() && !result.engine_type) {
          result.engine_type = lot.engine.trim();
        }

        // Mileage / Odometer
        const odo = lot.odometer || lot.mileage;
        if (odo) {
          const mi = parseInt(String(odo).replace(/[^0-9]/g, ""));
          if (mi > 0 && mi < 1_000_000) result.mileage = mi;
        }

        // Sale price (hammer price)
        const hammer = lot.hammerPrice || lot.salePrice || lot.soldPrice;
        if (hammer) {
          const price = parseInt(String(hammer).replace(/[^0-9]/g, ""));
          if (price > 0) result.sale_price = price;
        }

        // Low/High estimates (take midpoint as supplementary info)
        const low = lot.lowEstimate ? parseInt(String(lot.lowEstimate).replace(/[^0-9]/g, "")) : 0;
        const high = lot.highEstimate ? parseInt(String(lot.highEstimate).replace(/[^0-9]/g, "")) : 0;

        // Description
        const content = lot.content || lot.description || lot.excerpt || "";
        if (content) {
          const desc = content.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
          if (desc.length > 40) result.description = desc.slice(0, 2000);
        }

        // HP from description or title
        if (result.description) {
          const hpMatch = result.description.match(/(\d{2,4})\s*(?:hp|bhp|horsepower)/i);
          if (hpMatch) result.horsepower = parseInt(hpMatch[1]);
        }

        // Engine displacement from description or engine type
        const engText = result.engine_type || result.description || "";
        if (engText) {
          const dispMatch = engText.match(/([\d.]+)\s*-?\s*(?:liter|litre|l)\b/i);
          if (dispMatch) result.engine_displacement = `${dispMatch[1]}L`;
          const ciMatch = engText.match(/(\d{2,3})(?:ci|cubic[- ]?inch)/i);
          if (ciMatch && !result.engine_displacement) result.engine_displacement = `${ciMatch[1]}ci`;
          const ccMatch = engText.match(/(\d{3,5})\s*cc/i);
          if (ccMatch && !result.engine_displacement) result.engine_displacement = `${ccMatch[1]}cc`;
        }

        // Drivetrain from description
        if (result.description) {
          const dt = normalizeDrivetrain(result.description);
          if (dt) result.drivetrain = dt;
        }

        // Body style from title or description
        const titleAndDesc = `${lotTitle} ${result.description || ""}`;
        const bs = normalizeBodyStyle(titleAndDesc);
        if (bs) result.body_style = bs;
      }
    } catch (e) {
      console.warn("[mecum-parse] JSON parse error:", e);
    }
  }

  // Fallback: regex extraction from raw HTML if __NEXT_DATA__ parse failed
  if (!result.year) {
    const ogTitle = html.match(/<title[^>]*>([^<]+)<\/title>/i);
    if (ogTitle?.[1]) {
      const cleaned = ogTitle[1].replace(/\s*\|.*$/, "").trim();
      const ymm = extractYearMakeModel(cleaned);
      if (ymm.year) result.year = ymm.year;
      if (ymm.make) result.make = ymm.make;
      if (ymm.model) result.model = ymm.model;
    }
  }

  // Fallback: look for VIN in raw HTML
  if (!result.vin) {
    const vinMatch = html.match(/\bVIN\s*[:;]?\s*([A-HJ-NPR-Z0-9]{11,17})\b/i);
    if (vinMatch?.[1]) {
      const v = cleanVin(vinMatch[1]);
      if (v) result.vin = v;
    }
  }

  // Hammer price from raw JSON in HTML
  if (!result.sale_price) {
    const hpMatch = html.match(/"hammerPrice"\s*:\s*"(\d+)"/);
    if (hpMatch?.[1]) {
      const price = parseInt(hpMatch[1]);
      if (price > 0) result.sale_price = price;
    }
  }

  return result;
}

// ============================================================
// 3. CARS & BIDS PARSER — Clean dt/dd structured extraction
// ============================================================

function parseCarsAndBidsHtml(html: string): Record<string, any> {
  const result: Record<string, any> = {};

  // Title: <h1>YYYY Make Model</h1>
  const h1Match = html.match(/<h1[^>]*>([^<]+)<\/h1>/i);
  if (h1Match?.[1]) {
    const cleaned = h1Match[1].trim();
    const ymm = extractYearMakeModel(cleaned);
    if (ymm.year) result.year = ymm.year;
    if (ymm.make) result.make = ymm.make;
    if (ymm.model) result.model = ymm.model;
  }

  // Subtitle / trim: <h2>descriptor text</h2>
  const h2Match = html.match(/<h2[^>]*>\s*([^<]+?)\s*<\/h2>/i);
  if (h2Match?.[1]) {
    const sub = h2Match[1].trim();
    if (sub.length > 5 && sub.length < 200 && !sub.includes("Cars & Bids")) {
      result.trim = sub;
    }
  }

  // Quick facts: <dt>Label</dt><dd>Value</dd> pairs
  // Note: the quick-facts div may contain nested divs, so we use a broader match
  const quickFacts = html.match(/<div[^>]*class=["'][^"']*quick-facts[^"']*["'][^>]*>([\s\S]*?)<\/div>\s*<div[^>]*class=["']detail/i) ||
    html.match(/<div[^>]*class=["'][^"']*quick-facts[^"']*["'][^>]*>([\s\S]*?)<\/div>/i);
  if (quickFacts?.[1]) {
    const facts = parseQuickFacts(quickFacts[1]);

    // Make/Model from quick facts (more reliable than h1)
    // Clean "Save" button text that leaks into dd values
    if (facts["Make"]) result.make = facts["Make"].replace(/\s*Save\s*$/, "").trim();
    if (facts["Model"]) result.model = facts["Model"].replace(/\s*Save\s*$/, "").trim();

    // VIN
    if (facts["VIN"]) {
      const v = cleanVin(facts["VIN"]);
      if (v) result.vin = v;
    }

    // Mileage: "3,600 Miles Shown - TMU" or "25,000 Miles"
    if (facts["Mileage"]) {
      const miMatch = facts["Mileage"].match(/([\d,]+)\s*(?:miles?)/i);
      if (miMatch) {
        const mi = parseInt(miMatch[1].replace(/,/g, ""));
        if (mi > 0 && mi < 1_000_000) result.mileage = mi;
      }
    }

    // Engine: "2.4L Turbocharged I4"
    if (facts["Engine"]) {
      result.engine_type = facts["Engine"];
      const dispMatch = facts["Engine"].match(/([\d.]+)\s*[Ll]\b/);
      if (dispMatch) result.engine_displacement = `${dispMatch[1]}L`;
      const hpMatch = facts["Engine"].match(/(\d{2,4})\s*(?:hp|bhp)/i);
      if (hpMatch) result.horsepower = parseInt(hpMatch[1]);
    }

    // Drivetrain: "Rear-wheel drive"
    if (facts["Drivetrain"]) {
      const dt = normalizeDrivetrain(facts["Drivetrain"]);
      if (dt) result.drivetrain = dt;
    }

    // Transmission: "Manual (5-Speed)"
    if (facts["Transmission"]) {
      result.transmission = facts["Transmission"];
    }

    // Body Style: "Coupe"
    if (facts["Body Style"]) {
      const bs = normalizeBodyStyle(facts["Body Style"]);
      if (bs) result.body_style = bs;
      else result.body_style = facts["Body Style"];
    }

    // Colors
    if (facts["Exterior Color"]) result.color = facts["Exterior Color"];
    if (facts["Interior Color"]) result.interior_color = facts["Interior Color"];
  }

  // Description from detail sections
  const descSections = [
    html.match(/<div[^>]*class=["'][^"']*detail-highlights[^"']*["'][^>]*>[\s\S]*?<div[^>]*class=["'][^"']*detail-body["'][^>]*>([\s\S]*?)<\/div>/i),
    html.match(/<div[^>]*class=["'][^"']*detail-section\b[^"']*["'][^>]*>[\s\S]*?<div[^>]*class=["'][^"']*detail-body["'][^>]*>([\s\S]*?)<\/div>/i),
  ];
  for (const dm of descSections) {
    if (dm?.[1] && !result.description) {
      const text = dm[1].replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
      if (text.length > 40) result.description = text.slice(0, 2000);
    }
  }

  // Sale price: multiple patterns
  // Pattern 1: "Sold for $XX,XXX"
  const soldMatch = html.match(/Sold\s+(?:for\s+)?\$([\d,]+)/i);
  if (soldMatch) {
    result.sale_price = parseInt(soldMatch[1].replace(/,/g, ""));
  }
  // Pattern 2: bid-value span (C&B specific) — only if auction ended as "Sold"
  if (!result.sale_price) {
    const bidValue = html.match(/class=["']bid-value["'][^>]*>\$([\d,]+)/i);
    const isSold = html.includes("auction-result-sold") || html.includes("status-sold") ||
      /class=["'][^"']*ended[^"']*["'][^>]*>.*?Sold/is.test(html);
    if (bidValue && isSold) {
      result.sale_price = parseInt(bidValue[1].replace(/,/g, ""));
    }
  }
  // Pattern 3: "Final Bid: $XX,XXX" (only if sold)
  if (!result.sale_price) {
    const finalBid = html.match(/Final\s+Bid\s*:?\s*\$([\d,]+)/i);
    if (finalBid && !html.includes("Reserve Not Met")) {
      result.sale_price = parseInt(finalBid[1].replace(/,/g, ""));
    }
  }

  // HP from description
  if (!result.horsepower && result.description) {
    const hpMatch = result.description.match(/(\d{2,4})\s*-?\s*(?:hp|bhp|horsepower)/i);
    if (hpMatch) result.horsepower = parseInt(hpMatch[1]);
  }

  // Torque from description
  if (!result.torque && result.description) {
    const tqMatch = result.description.match(/(\d{2,4})\s*(?:lb[- ]?ft|pound[- ]?feet)/i);
    if (tqMatch) result.torque = parseInt(tqMatch[1]);
  }

  return result;
}

function parseQuickFacts(html: string): Record<string, string> {
  const facts: Record<string, string> = {};
  // Match <dt>Label</dt><dd ...>Value</dd> pairs
  const dtDdRe = /<dt[^>]*>([\s\S]*?)<\/dt>\s*<dd[^>]*>([\s\S]*?)<\/dd>/gi;
  let m: RegExpExecArray | null;
  while ((m = dtDdRe.exec(html)) !== null) {
    const label = m[1].replace(/<[^>]+>/g, "").trim();
    let value = m[2].replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
    // Strip "Save" / "Follow" button text that leaks through
    value = value.replace(/\s*(Save|Follow|Contact)\s*$/i, "").trim();
    if (label && value) {
      facts[label] = value;
    }
  }
  return facts;
}

// ============================================================
// 4. BRING A TRAILER PARSER — Enhanced with better VIN extraction
// ============================================================

function parseBatHtml(html: string): Record<string, any> {
  const result: Record<string, any> = {};

  // --- Title parsing ---
  const titleMatch = html.match(/<title[^>]*>([^<]+)<\/title>/i);
  if (titleMatch?.[1]) {
    const title = titleMatch[1].trim();

    // Sale price from title: "sold for $33,250 on..."
    const priceInTitle = title.match(/sold for \$([\d,]+)/i);
    if (priceInTitle) {
      result.sale_price = parseInt(priceInTitle[1].replace(/,/g, ""));
    }

    // Year, make, model from "YYYY Make Model for sale on BaT..."
    const mainPart = title.split(/\s+for sale on BaT/i)[0] || "";
    const ymm = extractYearMakeModel(mainPart);
    if (ymm.year) result.year = ymm.year;
    if (ymm.make) result.make = ymm.make;
    if (ymm.model) result.model = ymm.model;
  }

  // --- Listing Details section (the richest structured data) ---
  const detailsMatch = html.match(/<strong>Listing Details<\/strong>\s*<ul>([\s\S]*?)<\/ul>/i);
  if (detailsMatch?.[1]) {
    const items: string[] = [];
    const liRe = /<li[^>]*>([\s\S]*?)<\/li>/gi;
    let m: RegExpExecArray | null;
    while ((m = liRe.exec(detailsMatch[1])) !== null) {
      const text = m[1].replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
      if (text) items.push(text);
    }

    for (const item of items) {
      // VIN / Chassis / Serial / Body Number
      if (/^(?:chassis|vin|serial|body\s*(?:number|#|no))/i.test(item)) {
        const vinVal = item.replace(/^(?:chassis|vin|serial|body\s*(?:number|#|no))\s*[:;#]?\s*/i, "").trim();
        const v = cleanVin(vinVal);
        if (v) result.vin = v;
      }

      // Mileage
      if (/\bmiles?\b/i.test(item) && !result.mileage) {
        const miMatch = item.match(/([\d,.]+)\s*k?\s*miles?/i);
        if (miMatch) {
          let mi = miMatch[1].replace(/,/g, "");
          if (/k\s*miles?/i.test(item)) {
            mi = String(parseFloat(mi) * 1000);
          }
          const parsed = parseInt(mi);
          if (parsed > 0 && parsed < 1_000_000) result.mileage = parsed;
        }
      }

      // Engine
      if (/(?:engine|liter|litre|cubic|inline|flat|v\d|cylinder|turbo|supercharg|twin.?cam|dohc|sohc|hemi|\d+ci\b)/i.test(item)
        && !/(transmission|gearbox|speed)/i.test(item)
        && !result.engine_type) {
        result.engine_type = item;
        const dispMatch = item.match(/([\d.]+)\s*-?\s*(?:liter|litre|l\b)/i);
        if (dispMatch) result.engine_displacement = `${dispMatch[1]}L`;
        const ccMatch = item.match(/(\d{3,5})\s*cc/i);
        if (ccMatch) result.engine_displacement = `${ccMatch[1]}cc`;
        const ciMatch = item.match(/(\d{2,3})(?:ci|cubic[- ]?inch)/i);
        if (ciMatch && !result.engine_displacement) result.engine_displacement = `${ciMatch[1]}ci`;
        const hpMatch = item.match(/(\d{2,4})\s*(?:hp|horsepower|bhp)/i);
        if (hpMatch) result.horsepower = parseInt(hpMatch[1]);
      }

      // Horsepower standalone
      if (/(\d{2,4})\s*(?:hp|horsepower|bhp)\b/i.test(item) && !result.horsepower) {
        const hpMatch = item.match(/(\d{2,4})\s*(?:hp|horsepower|bhp)/i);
        if (hpMatch) result.horsepower = parseInt(hpMatch[1]);
      }

      // Torque
      if (/(\d{2,4})\s*(?:lb[- ]?ft|pound[- ]?feet)/i.test(item) && !result.torque) {
        const tqMatch = item.match(/(\d{2,4})\s*(?:lb[- ]?ft|pound[- ]?feet)/i);
        if (tqMatch) result.torque = parseInt(tqMatch[1]);
      }

      // Transmission
      if (/(?:transmission|gearbox|speed\s+(?:manual|automatic|sequential)|(?:manual|auto)\s+transmission|pdk|tiptronic|dsg|cvt|dct)/i.test(item)
        && !result.transmission) {
        result.transmission = item;
      }

      // Drivetrain
      if (/\b(?:4x4|4wd|awd|fwd|rwd|four.wheel.drive|all.wheel.drive|front.wheel.drive|rear.wheel.drive|transfer case)\b/i.test(item)
        && !result.drivetrain) {
        result.drivetrain = normalizeDrivetrain(item) || undefined;
      }

      // Body style
      if (/\b(?:coupe|convertible|roadster|sedan|wagon|hatchback|truck|suv|van|targa|speedster|cabriolet|pickup|estate)\b/i.test(item)
        && !result.body_style && !/(?:engine|transmission|gearbox)/i.test(item)) {
        const bs = normalizeBodyStyle(item);
        if (bs) result.body_style = bs;
      }

      // Color / Paint
      if (/\b(?:paint|repaint|refinish|exterior|color)\b/i.test(item) && !result.color) {
        const colorClean = item
          .replace(/\b(?:repainted|refinished|in|over|original|factory|oem)\b/gi, "")
          .replace(/\b(?:paint|exterior|color|finish)\b/gi, "")
          .trim();
        if (colorClean.length > 1 && colorClean.length < 50) result.color = colorClean;
      }

      // Interior / Upholstery
      if (/\b(?:upholstery|interior|leather|vinyl|cloth|alcantara|seats)\b/i.test(item) && !result.interior_color) {
        const intClean = item
          .replace(/\b(?:original|factory|oem|with|and)\b/gi, "")
          .replace(/\b(?:upholstery|interior)\b/gi, "")
          .trim();
        if (intClean.length > 1 && intClean.length < 60) result.interior_color = intClean;
      }
    }
  }

  // --- VIN from Chassis link (very common BaT pattern) ---
  if (!result.vin) {
    const chassisLink = html.match(/Chassis\s*:?\s*<a[^>]*>([A-HJ-NPR-Z0-9*\-\s]{5,20})<\/a>/i);
    if (chassisLink?.[1]) {
      const v = cleanVin(chassisLink[1]);
      if (v) result.vin = v;
    }
  }

  // --- VIN from "Chassis: XXXXX" in listing details (no link) ---
  if (!result.vin) {
    const chassisText = html.match(/(?:Chassis|Serial|Body\s*(?:Number|No|#))\s*[:;]?\s*([A-HJ-NPR-Z0-9*\-\s]{5,20})\b/i);
    if (chassisText?.[1]) {
      const v = cleanVin(chassisText[1]);
      if (v) result.vin = v;
    }
  }

  // --- VIN standalone 17-char in body text ---
  if (!result.vin) {
    const vinStandalone = html.match(/\bVIN\s*[:;]?\s*([A-HJ-NPR-Z0-9]{11,17})\b/i);
    if (vinStandalone?.[1]) {
      const v = cleanVin(vinStandalone[1]);
      if (v) result.vin = v;
    }
  }

  // --- VIN from "identification number" text (like the Willys example: "assigned identification number NCS103610") ---
  if (!result.vin) {
    const idNumMatch = html.match(/identification\s+number\s+([A-HJ-NPR-Z0-9]{5,17})\b/i);
    if (idNumMatch?.[1]) {
      const v = cleanVin(idNumMatch[1]);
      if (v) result.vin = v;
    }
  }

  // --- Full listing description (listing-post-content has the complete multi-paragraph text) ---
  if (!result.description) {
    // BaT full description: <div class="listing-post-content"> contains <p> tags with the full text
    const fullContentMatch = html.match(/<div[^>]*class=["'][^"']*listing-post-content[^"']*["'][^>]*>([\s\S]*?)<\/div>\s*(?:<\/div>|<div[^>]*class=["'][^"']*listing)/i);
    if (fullContentMatch?.[1]) {
      // Extract all <p> tag contents
      const paragraphs: string[] = [];
      const pRe = /<p[^>]*>([\s\S]*?)<\/p>/gi;
      let pm: RegExpExecArray | null;
      while ((pm = pRe.exec(fullContentMatch[1])) !== null) {
        const text = pm[1].replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
        if (text.length > 10) paragraphs.push(text);
      }
      if (paragraphs.length > 0) {
        const fullText = paragraphs.join("\n\n");
        if (fullText.length > 40 && !fullText.startsWith("Bring a Trailer")) {
          result.description = fullText.slice(0, 4000);
        }
      }
    }
  }
  // Fallback: post-excerpt or post-content (shorter but better than nothing)
  if (!result.description) {
    const excerptMatch =
      html.match(/<div[^>]*class=["'][^"']*post-excerpt[^"']*["'][^>]*>([\s\S]*?)<\/div>/i) ||
      html.match(/<div[^>]*class=["'][^"']*post-content[^"']*["'][^>]*>([\s\S]*?)<\/div>/i);
    if (excerptMatch?.[1]) {
      const text = excerptMatch[1].replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
      if (text.length > 40 && !text.includes("for sale on BaT")) {
        result.description = text.slice(0, 4000);
      }
    }
  }

  // --- Sale price from Sold text ---
  if (!result.sale_price) {
    const soldMatch = html.match(/Sold\s+(?:by\s+\S+\s+)?(?:to\s+\S+\s+)?for\s+(?:USD\s+)?\$([\d,]+)/i);
    if (soldMatch) {
      result.sale_price = parseInt(soldMatch[1].replace(/,/g, ""));
    }
  }

  // --- Also check "Bid to $XX,XXX" for ended-but-not-sold auctions ---
  if (!result.sale_price) {
    const bidTo = html.match(/Bid\s+to\s+\$([\d,]+)/i);
    // Don't set as sale_price since it wasn't sold — BaT shows "Bid to" for reserve-not-met
  }

  // --- Body style from title if not found ---
  if (!result.body_style && titleMatch?.[1]) {
    const bs = normalizeBodyStyle(titleMatch[1]);
    if (bs) result.body_style = bs;
  }

  // --- Drivetrain from title if not found ---
  if (!result.drivetrain && titleMatch?.[1]) {
    const dt = normalizeDrivetrain(titleMatch[1]);
    if (dt) result.drivetrain = dt;
  }

  // --- HP from description if not found ---
  if (!result.horsepower && result.description) {
    const hpMatch = result.description.match(/(\d{2,4})\s*-?\s*(?:hp|bhp|horsepower)/i);
    if (hpMatch) result.horsepower = parseInt(hpMatch[1]);
  }

  return result;
}

// ============================================================
// 5. BONHAMS PARSER — JSON-LD + deep regex
// ============================================================

function parseBonhamsHtml(html: string): Record<string, any> {
  const result: Record<string, any> = {};

  // JSON-LD (primary source)
  const jsonLdMatch = html.match(/<script[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/i);
  if (jsonLdMatch?.[1]) {
    try {
      const ld = JSON.parse(jsonLdMatch[1]);
      if (ld.name) {
        const ymm = extractYearMakeModel(ld.name);
        if (ymm.year) result.year = ymm.year;
        if (ymm.make) result.make = ymm.make;
        if (ymm.model) result.model = ymm.model;
      }
      if (ld.description) result.description = ld.description.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim().slice(0, 2000);
      if (ld.offers?.price) result.sale_price = parseInt(String(ld.offers.price).replace(/[^0-9]/g, ""));
      if (ld.offers?.priceCurrency) { /* could track currency */ }
    } catch { /* ignore */ }
  }

  // Title fallback
  if (!result.year) {
    const ogTitle = html.match(/<title[^>]*>([^<]+)<\/title>/i);
    if (ogTitle?.[1]) {
      const ymm = extractYearMakeModel(ogTitle[1]);
      if (ymm.year) result.year = ymm.year;
      if (ymm.make) result.make = ymm.make;
      if (ymm.model) result.model = ymm.model;
    }
  }

  // ── Clean model: strip Bonhams title suffixes ──
  // Bonhams titles include: "Corniche Convertible Coachwork by Mulliner Park Ward
  //   Registration no. HUC 92W Chassis no. DRH0050454 Engine no. 0050454"
  // We only want: "Corniche Convertible"
  if (result.model) {
    result.model = result.model
      .replace(/\s+coachwork\s+by\s+.*/i, "")
      .replace(/\s+chassis\s+no\.?\s*.*/i, "")
      .replace(/\s+engine\s+no\.?\s*.*/i, "")
      .replace(/\s+registration\s+no\.?\s*.*/i, "")
      .replace(/\s+frame\s+no\.?\s*.*/i, "")
      .replace(/\s+serial\s+no\.?\s*.*/i, "")
      .replace(/\s+body\s+no\.?\s*.*/i, "")
      .trim();
  }

  // ── Body style from model name (higher priority than description) ──
  if (result.model) {
    const modelBs = normalizeBodyStyle(result.model);
    if (modelBs) result.body_style = modelBs;
  }

  // VIN (standard 17-char)
  const vinMatch = html.match(/\bVIN\s*[:;]?\s*([A-HJ-NPR-Z0-9]{11,17})\b/i);
  if (vinMatch?.[1]) {
    const v = cleanVin(vinMatch[1]);
    if (v) result.vin = v;
  }

  // Chassis number (very common for Bonhams — older/European cars)
  // Use tighter regex: no spaces allowed, stop at whitespace/punctuation
  if (!result.vin) {
    const chassisMatch = html.match(/\bChassis\s+(?:[Nn]o\.?\s*)?[:;]?\s*([A-HJ-NPR-Z0-9*\-]{5,20})\b/i);
    if (chassisMatch?.[1]) {
      const v = cleanVin(chassisMatch[1]);
      if (v) result.vin = v;
    }
  }

  // Engine number — store as supplementary info, NOT as VIN
  const engineNoMatch = html.match(/\bEngine\s+(?:[Nn]o\.?\s*)?[:;]?\s*([A-Z0-9\-]{4,15})\b/i);
  // (engine number is useful metadata but should not be used as VIN)

  // ── Sale price: "Sold for" text (common in Bonhams SSR pages) ──
  if (!result.sale_price) {
    // Pattern 1: "Sold for US$35,000 inc. premium" or "Sold for £12,000"
    const soldForMatch = html.match(/Sold\s+for\s+(?:US)?\s*([£€$CHF]*)\s*([\d,]+)/i);
    if (soldForMatch?.[2]) {
      const price = parseInt(soldForMatch[2].replace(/,/g, ""));
      if (price > 0) result.sale_price = price;
    }
  }
  if (!result.sale_price) {
    // Pattern 2: hammerPrice in JSON (some pages have this in inline scripts)
    const hammerMatch = html.match(/"hammerPrice"\s*:\s*"?(\d+)"?/);
    if (hammerMatch?.[1]) {
      const price = parseInt(hammerMatch[1]);
      if (price > 0) result.sale_price = price;
    }
  }
  if (!result.sale_price) {
    // Pattern 3: "hammer_price" variant
    const hp2 = html.match(/"hammer_price"\s*:\s*"?(\d+)"?/);
    if (hp2?.[1]) {
      const price = parseInt(hp2[1]);
      if (price > 0) result.sale_price = price;
    }
  }
  if (!result.sale_price) {
    // Pattern 4: Bonhams auction result JSON: "salePrice" or "soldPrice"
    const spMatch = html.match(/"(?:salePrice|soldPrice)"\s*:\s*"?(\d+)"?/);
    if (spMatch?.[1]) {
      const price = parseInt(spMatch[1]);
      if (price > 0) result.sale_price = price;
    }
  }

  // ── Estimate extraction (when no sale price — common for older Bonhams lots) ──
  if (!result.sale_price) {
    // "Estimate:£23,000 - £28,000" or "Estimate: US$50,000 - US$70,000"
    const estMatch = html.match(/Estimate\s*:?\s*(?:US)?\s*[£€$]?\s*([\d,]+)\s*[-–]\s*(?:US)?\s*[£€$]?\s*([\d,]+)/i);
    if (estMatch?.[1] && estMatch?.[2]) {
      const low = parseInt(estMatch[1].replace(/,/g, ""));
      const high = parseInt(estMatch[2].replace(/,/g, ""));
      if (low > 0 && high > 0) {
        // Store estimate midpoint as a reference, but NOT as sale_price
        // (we don't know if it sold or at what price)
        // Store in metadata via description notes instead
      }
    }
  }

  // Engine from description
  if (result.description) {
    if (!result.engine_displacement) {
      const engMatch = result.description.match(/([\d.]+)\s*-?\s*(?:liter|litre|l)\b/i);
      if (engMatch) result.engine_displacement = `${engMatch[1]}L`;
    }
    if (!result.engine_displacement) {
      const ccMatch = result.description.match(/([\d,]{3,6})\s*cc/i);
      if (ccMatch) result.engine_displacement = `${ccMatch[1].replace(/,/g, "")}cc`;
    }
    if (!result.horsepower) {
      const hpMatch = result.description.match(/(\d{2,4})\s*(?:hp|bhp|horsepower)/i);
      if (hpMatch) result.horsepower = parseInt(hpMatch[1]);
    }
    if (!result.mileage) {
      const miMatch = result.description.match(/([\d,]+)\s*(?:miles?|kilometers?|km)\b/i);
      if (miMatch) {
        let mi = parseInt(miMatch[1].replace(/,/g, ""));
        if (/kilometers?|km/i.test(miMatch[0])) mi = Math.round(mi * 0.621371);
        if (mi > 0 && mi < 1_000_000) result.mileage = mi;
      }
    }
    if (!result.transmission) {
      if (/\bmanual\b/i.test(result.description) && /\b(?:speed|gear)\b/i.test(result.description)) {
        const tmMatch = result.description.match(/(\d)-speed\s+manual/i);
        if (tmMatch) result.transmission = `${tmMatch[1]}-speed Manual`;
      } else if (/\bautomatic\b/i.test(result.description)) {
        result.transmission = "Automatic";
      }
    }
    if (!result.drivetrain) {
      const dt = normalizeDrivetrain(result.description);
      if (dt) result.drivetrain = dt;
    }
    // Body style from description only if not already found from model
    if (!result.body_style) {
      const bs = normalizeBodyStyle(result.description);
      if (bs) result.body_style = bs;
    }

    // ── Engine type from description (V8, V12, inline-6, etc.) ──
    if (!result.engine_type) {
      const etMatch = result.description.match(/\b(V-?8|V-?6|V-?12|V-?10|V-?16|inline[\s-]?[46]|straight[\s-]?[468]|flat[\s-]?[46]|boxer[\s-]?[46])\b/i);
      if (etMatch) {
        result.engine_type = etMatch[1].replace(/-/g, "").replace(/\s+/g, "");
      }
    }

    // ── Color from description (Bonhams uses "presented in X livery" or "finished in X") ──
    if (!result.color) {
      const colorPatterns = [
        /(?:presented|finished|repainted|painted|sprayed)\s+in\s+(\w+(?:\s+\w+)?)\s+(?:livery|with|over|and)/i,
        /(?:livery|color|colour)\s+(?:is\s+)?(\w+)/i,
      ];
      for (const pat of colorPatterns) {
        const cm = result.description.match(pat);
        if (cm?.[1] && cm[1].length > 2 && cm[1].length < 30) {
          result.color = titleCase(cm[1]);
          break;
        }
      }
    }

    // ── Interior color from description ──
    if (!result.interior_color) {
      const intPatterns = [
        /(\w+)\s+leather\s+(?:upholstery|interior|seats|trim)/i,
        /(?:upholstered|trimmed|interior)\s+in\s+(\w+(?:\s+\w+)?)\s+(?:leather|hide|cloth)/i,
      ];
      for (const pat of intPatterns) {
        const im = result.description.match(pat);
        if (im?.[1] && im[1].length > 2 && im[1].length < 30) {
          result.interior_color = titleCase(im[1]);
          break;
        }
      }
    }
  }

  return result;
}

/**
 * Extract primary image URL from HTML via og:image, JSON-LD image, or gallery patterns.
 * Works across all platforms.
 */
function extractPrimaryImage(html: string, platform: string): string | null {
  // 1. og:image meta tag (universal, highest priority)
  const ogImage = html.match(/<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']/i)
    || html.match(/<meta[^>]+content=["']([^"']+)["'][^>]+property=["']og:image["']/i);
  if (ogImage?.[1]) {
    const url = ogImage[1].replace(/&amp;/g, '&');
    if (url.startsWith('http') && !url.includes('logo') && !url.includes('favicon')) return url;
  }

  // 2. JSON-LD image
  const ldMatch = html.match(/"image"\s*:\s*"(https?:\/\/[^"]+)"/);
  if (ldMatch?.[1]) {
    const url = ldMatch[1].replace(/\\\//g, '/');
    if (!url.includes('logo') && !url.includes('favicon')) return url;
  }

  // 3. Platform-specific gallery image patterns
  if (platform === 'bat') {
    const batImg = html.match(/https:\/\/bringatrailer\.com\/wp-content\/uploads\/\d{4}\/\d{2}\/[^"'\s]+\.(?:jpg|jpeg|png|webp)/i);
    if (batImg?.[0]) return batImg[0];
  } else if (platform === 'mecum') {
    const mecumImg = html.match(/https:\/\/(?:www\.)?mecum\.com\/[^"'\s]*\/(?:images?|photos?|gallery)\/[^"'\s]+\.(?:jpg|jpeg|png|webp)/i);
    if (mecumImg?.[0]) return mecumImg[0];
  } else if (platform === 'bonhams') {
    // Bonhams uses Next.js image wrapper: _next/image.jpg?url=<encoded_url>
    // Direct img1.bonhams.com URLs are in the encoded URL param
    const bonDirectImg = html.match(/https:\/\/img1\.bonhams\.com\/image\?src=Images\/live\/[^"'\s&]+\.jpg/i);
    if (bonDirectImg?.[0]) return bonDirectImg[0];
    // Encoded variant in _next/image wrapper
    const bonEncodedImg = html.match(/img1\.bonhams\.com%2Fimage%3Fsrc%3DImages%2Flive%2F[^"'\s&]+\.jpg/i);
    if (bonEncodedImg?.[0]) {
      try {
        return 'https://' + decodeURIComponent(bonEncodedImg[0]);
      } catch { /* fallback below */ }
    }
    // Fallback: any bonhams image URL
    const bonImg = html.match(/https:\/\/[^"'\s]*bonhams[^"'\s]*\.(?:jpg|jpeg|png|webp)/i);
    if (bonImg?.[0] && !bonImg[0].includes('logo') && !bonImg[0].includes('flag')) return bonImg[0];
  } else if (platform === 'barrett-jackson') {
    const bjImg = html.match(/https:\/\/(?:www\.)?barrett-jackson\.com\/[^"'\s]+\.(?:jpg|jpeg|png|webp)/i);
    if (bjImg?.[0] && !bjImg[0].includes('logo')) return bjImg[0];
  }

  return null;
}

// ============================================================
// UTILITY FUNCTIONS
// ============================================================

function titleCase(str: string): string {
  if (!str) return str;
  // If all-caps, title case it. Otherwise leave as-is.
  if (str === str.toUpperCase() && str.length > 3) {
    return str.toLowerCase().replace(/\b\w/g, (c) => c.toUpperCase());
  }
  return str;
}

function decodeHtmlEntities(str: string): string {
  return str
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&#x27;/g, "'")
    .replace(/&#39;/g, "'")
    .replace(/&nbsp;/g, " ");
}

function okJson(data: unknown, status = 200) {
  return new Response(JSON.stringify(data, null, 2), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
