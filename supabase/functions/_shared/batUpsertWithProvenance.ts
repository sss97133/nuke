/**
 * _shared/batUpsertWithProvenance.ts — Tetris Write Layer
 *
 * Every vehicle field write goes through this module:
 * 1. GAP FILL: existing is NULL → write value + extraction_metadata receipt + *_source column
 * 2. CONFIRMATION: existing matches new → add verification receipt (no overwrite), at most one a week per source
 * 3. CONFLICT: existing differs from new → quarantine (no overwrite), unless the same conflict is already open
 *
 * A batch reads a lot's receipts once, not once per field, and its open conflicts once when it has any. On 2026-12-24
 * the one-read-per-field lookup was about 592,000 requests in a day (edge logs).
 *
 * This prevents data regression and creates full provenance tracking.
 *
 * Version: 1.0.0
 */

export const TETRIS_VERSION = "tetris:1.0.0";

// Fields that have corresponding *_source columns on vehicles
const SOURCE_COLUMN_MAP: Record<string, string> = {
  make: "make_source",
  model: "model_source",
  year: "year_source",
  vin: "vin_source",
  mileage: "mileage_source",
  color: "color_source",
  exterior_color: "color_source",
  interior_color: "color_source", // shared source column
  transmission: "transmission_source",
  engine_size: "engine_source",
  drivetrain: "drivetrain", // no source column for drivetrain
  description: "description_source",
  series: "series_source",
  trim: "trim_source",
  msrp: "msrp_source",
  listing_location: "listing_location_source",
  platform: "platform_source",
};

// Fields that should use exact numeric comparison
const NUMERIC_FIELDS = new Set([
  "year", "mileage", "sale_price", "high_bid", "bat_bids", "bat_comments",
  "bat_views", "bat_watchers", "bid_count", "comment_count", "view_count", "watcher_count",
]);

export interface ProvenanceMetadata {
  extraction_version: string;
  extraction_method: string; // 'regex' | 'table_parse' | 'html_match' | 'url_slug' | 'json_ld' | etc.
  source_url: string;
  confidence_score: number; // 0-1
  source_signal: string; // 'stats_table' | 'essentials_block' | 'url_slug' | 'title' | etc.
}

export interface UpsertResult {
  action: "gap_fill" | "confirmation" | "conflict" | "skipped";
  field: string;
  value: any;
  existing_value?: any;
}

interface TetrisContext {
  supabase: any;
  vehicleId: string;
  listingUrl: string;
  extractionVersion: string;
}

function normalizeForComparison(val: any): string {
  if (val === null || val === undefined) return "";
  return String(val).trim().toLowerCase();
}

function valuesMatch(existing: any, proposed: any, field: string): boolean {
  if (existing === null || existing === undefined) return false;
  if (proposed === null || proposed === undefined) return false;

  if (NUMERIC_FIELDS.has(field)) {
    const a = Number(existing);
    const b = Number(proposed);
    if (Number.isFinite(a) && Number.isFinite(b)) return a === b;
  }

  return normalizeForComparison(existing) === normalizeForComparison(proposed);
}

/**
 * The values extraction_metadata_validation_status_check accepts
 * (supabase/migrations/20251202_extraction_provenance_system.sql). A receipt with any other status is refused with
 * 23514, and the insert below does not throw on that, so the receipt would be lost without a trace.
 */
type ReceiptStatus = "unvalidated" | "valid" | "invalid" | "conflicting" | "low_confidence";

/**
 * A value that is re-read unchanged leaves one confirmation receipt per window for each (vehicle, field, source),
 * not one per read. Gap fills and conflicts are not on this clock.
 */
const CONFIRMATION_WINDOW_MS = 7 * 24 * 60 * 60 * 1000;

/** The latest receipt on file for one field. */
interface LastReceipt {
  field_value: unknown;
  extracted_at: unknown;
}

/** field → its latest receipt, or null for a field known to have none. A field that is not in the map was not settled. */
type LotReceipts = Map<string, LastReceipt | null>;

/**
 * Rows asked for in one lot read. Below the REST row limit (1,000), so a page cut short by either limit is seen as full:
 * a field missing from a full page may still have a receipt, and is read on its own.
 */
const LOT_PAGE = 500;

/** The latest receipt of every field in one read. Null when the read failed: each field then reads its own, as before. */
async function readLotReceipts(ctx: TetrisContext, fields: string[]): Promise<LotReceipts | null> {
  try {
    const { data, error } = await ctx.supabase
      .from("extraction_metadata")
      .select("field_name, field_value, extracted_at")
      .eq("vehicle_id", ctx.vehicleId)
      .eq("source_url", ctx.listingUrl)
      .in("field_name", fields)
      .order("extracted_at", { ascending: false, nullsFirst: false })
      .limit(LOT_PAGE);
    if (error || !Array.isArray(data)) throw new Error(error?.message ?? "no rows array");

    const latest: LotReceipts = new Map();
    for (const row of data) {
      if (!latest.has(row.field_name)) latest.set(row.field_name, row);
    }
    if (data.length < LOT_PAGE) {
      for (const field of fields) if (!latest.has(field)) latest.set(field, null);
    }
    return latest;
  } catch (e: any) {
    console.warn(`[tetris] lot receipt read failed, reading per field: ${e?.message}`);
    return null;
  }
}

const conflictKey = (field: string, existing: any, proposed: any): string =>
  JSON.stringify([field, String(existing ?? ""), String(proposed ?? "")]);

/**
 * The conflicts already open for this vehicle and listing URL, newest first, one page. A failed read, or a conflict
 * older than the page, files again: a repeated row is the cheap mistake, a lost conflict is not.
 */
async function readOpenConflicts(ctx: TetrisContext, fields: string[]): Promise<Set<string>> {
  try {
    const { data, error } = await ctx.supabase
      .from("bat_quarantine")
      .select("field_name, existing_value, proposed_value")
      .eq("vehicle_id", ctx.vehicleId)
      .eq("listing_url", ctx.listingUrl)
      .in("field_name", fields)
      .not("resolved", "is", true)
      .order("created_at", { ascending: false })
      .limit(LOT_PAGE);
    if (error || !Array.isArray(data)) throw new Error(error?.message ?? "no rows array");
    return new Set(data.map((r: any) => conflictKey(r.field_name, r.existing_value, r.proposed_value)));
  } catch (e: any) {
    console.warn(`[tetris] open conflict read failed, filing without it: ${e?.message}`);
    return new Set();
  }
}

/**
 * Write an extraction_metadata receipt row.
 *
 * Deduplicate against the latest row for this (vehicle, field, source_url): the same value is not filed twice. With
 * refileAfterMs (a confirmation) the same value is filed again once that row is that old; a different value, or no
 * row, files at once. The lookup is the existence check; extraction_metadata has no unique key on these three columns.
 * In a batch the latest row comes from lotReceipts; a field it did not settle is looked up on its own.
 */
async function writeReceipt(
  ctx: TetrisContext,
  field: string,
  value: any,
  metadata: ProvenanceMetadata,
  validationStatus: ReceiptStatus = "unvalidated",
  refileAfterMs = 0,
  lotReceipts: LotReceipts | null = null,
): Promise<void> {
  try {
    const v = String(value ?? "").trim();
    if (!v) return;

    let lastRow = lotReceipts?.get(field);
    if (lastRow === undefined) {
      const { data } = await ctx.supabase
        .from("extraction_metadata")
        .select("field_value, extracted_at")
        .eq("vehicle_id", ctx.vehicleId)
        .eq("field_name", field)
        .eq("source_url", ctx.listingUrl)
        .order("extracted_at", { ascending: false, nullsFirst: false })
        .limit(1)
        .maybeSingle();
      lastRow = data;
    }

    if (lastRow && String(lastRow.field_value || "").trim() === v) {
      // An unreadable clock counts as recent: skipping is the cheap mistake.
      const age = Date.now() - Date.parse(String(lastRow.extracted_at ?? ""));
      if (!(refileAfterMs > 0 && age >= refileAfterMs)) return;
    }

    await ctx.supabase.from("extraction_metadata").insert({
      vehicle_id: ctx.vehicleId,
      field_name: field,
      field_value: v,
      extraction_method: metadata.extraction_method,
      scraper_version: metadata.extraction_version,
      source_url: ctx.listingUrl,
      confidence_score: Math.max(0, Math.min(1, Number(metadata.confidence_score) || 0)),
      validation_status: validationStatus,
      extracted_at: new Date().toISOString(),
      raw_extraction_data: {
        source_signal: metadata.source_signal,
        tetris_version: TETRIS_VERSION,
      },
    });
  } catch (e: any) {
    console.warn(`[tetris] extraction_metadata insert failed for ${field}: ${e?.message}`);
  }
}

/** Write a quarantine row for conflicting values */
async function quarantine(
  ctx: TetrisContext,
  field: string,
  existingValue: any,
  proposedValue: any,
  metadata: ProvenanceMetadata,
  issues: string[] = [],
): Promise<void> {
  try {
    await ctx.supabase.from("bat_quarantine").insert({
      vehicle_id: ctx.vehicleId,
      listing_url: ctx.listingUrl,
      field_name: field,
      existing_value: String(existingValue ?? ""),
      proposed_value: String(proposedValue ?? ""),
      extraction_version: metadata.extraction_version,
      quality_score: metadata.confidence_score,
      issues: issues.length > 0 ? issues : [`conflict: existing="${existingValue}" vs proposed="${proposedValue}"`],
    });
  } catch (e: any) {
    console.warn(`[tetris] quarantine insert failed for ${field}: ${e?.message}`);
  }
}

type FieldAction = UpsertResult["action"];

const isEmpty = (v: any): boolean => v === null || v === undefined || String(v).trim() === "";

function classify(field: string, proposedValue: any, existingValue: any): FieldAction {
  if (isEmpty(proposedValue)) return "skipped";
  if (isEmpty(existingValue)) return "gap_fill";
  return valuesMatch(existingValue, proposedValue, field) ? "confirmation" : "conflict";
}

/** What a batch read once for the whole lot. */
interface LotState {
  receipts: LotReceipts | null;
  openConflicts: Set<string>;
}

/**
 * Upsert a single field with full provenance tracking.
 *
 * Rules:
 * 1. If existing is NULL → GAP FILL: write value + receipt + source column
 * 2. If existing matches proposed → CONFIRMATION: add verification receipt only (throttled, see CONFIRMATION_WINDOW_MS)
 * 3. If existing differs → CONFLICT: quarantine unless the same conflict is open, don't overwrite
 */
export async function upsertFieldWithProvenance(
  ctx: TetrisContext,
  field: string,
  proposedValue: any,
  existingValue: any,
  metadata: ProvenanceMetadata,
  lot?: LotState,
): Promise<UpsertResult> {
  const action = classify(field, proposedValue, existingValue);
  const receipts = lot?.receipts ?? null;

  // Skip null/undefined proposed values
  if (action === "skipped") {
    return { action: "skipped", field, value: null };
  }

  if (action === "gap_fill") {
    // GAP FILL
    await writeReceipt(ctx, field, proposedValue, metadata, "unvalidated", 0, receipts);
    return { action: "gap_fill", field, value: proposedValue };
  }

  if (action === "confirmation") {
    // CONFIRMATION — don't overwrite, just add verification receipt, at most one per CONFIRMATION_WINDOW_MS for the
    // same value. "valid" is the CHECK's word for a confirmed value ("Confirmed correct" in the creating migration).
    // This sent "confirmed", which the CHECK refuses, so no confirmation receipt ever landed.
    await writeReceipt(ctx, field, proposedValue, metadata, "valid", CONFIRMATION_WINDOW_MS, receipts);
    return { action: "confirmation", field, value: proposedValue, existing_value: existingValue };
  }

  // CONFLICT — quarantine the disagreement, once while it stays open
  const openConflicts = lot?.openConflicts ?? await readOpenConflicts(ctx, [field]);
  if (!openConflicts.has(conflictKey(field, existingValue, proposedValue))) {
    await quarantine(ctx, field, existingValue, proposedValue, metadata);
  }
  await writeReceipt(ctx, field, proposedValue, metadata, "conflicting", 0, receipts);
  return { action: "conflict", field, value: proposedValue, existing_value: existingValue };
}

/**
 * Batch upsert multiple fields for a vehicle.
 *
 * Returns the update payload (only gap-filled fields) ready for supabase.update().
 * Confirmations and conflicts are handled via side effects (receipts + quarantine).
 */
export async function batchUpsertWithProvenance(
  supabase: any,
  vehicleId: string,
  listingUrl: string,
  extractionVersion: string,
  existingVehicle: Record<string, any>,
  proposedFields: Record<string, any>,
  metadataPerField: Record<string, ProvenanceMetadata>,
  defaultMetadata: ProvenanceMetadata,
): Promise<{
  updatePayload: Record<string, any>;
  results: UpsertResult[];
  stats: { gap_fills: number; confirmations: number; conflicts: number; skipped: number };
}> {
  const ctx: TetrisContext = { supabase, vehicleId, listingUrl, extractionVersion };

  const updatePayload: Record<string, any> = {};
  const results: UpsertResult[] = [];
  const stats = { gap_fills: 0, confirmations: 0, conflicts: 0, skipped: 0 };

  const fieldsToFile: string[] = [];
  const conflictFields: string[] = [];
  for (const [field, proposedValue] of Object.entries(proposedFields)) {
    const action = classify(field, proposedValue, existingVehicle[field] ?? null);
    if (action !== "skipped") fieldsToFile.push(field);
    if (action === "conflict") conflictFields.push(field);
  }
  const lot: LotState = {
    receipts: fieldsToFile.length > 0 ? await readLotReceipts(ctx, fieldsToFile) : null,
    openConflicts: conflictFields.length > 0 ? await readOpenConflicts(ctx, conflictFields) : new Set(),
  };

  for (const [field, proposedValue] of Object.entries(proposedFields)) {
    const metadata = metadataPerField[field] || defaultMetadata;
    const existingValue = existingVehicle[field] ?? null;

    const result = await upsertFieldWithProvenance(ctx, field, proposedValue, existingValue, metadata, lot);
    results.push(result);

    switch (result.action) {
      case "gap_fill":
        updatePayload[field] = proposedValue;
        // Also set *_source column if it exists
        const sourceCol = SOURCE_COLUMN_MAP[field];
        if (sourceCol && sourceCol !== field) {
          updatePayload[sourceCol] = metadata.extraction_version;
        }
        stats.gap_fills++;
        break;
      case "confirmation":
        stats.confirmations++;
        break;
      case "conflict":
        stats.conflicts++;
        break;
      case "skipped":
        stats.skipped++;
        break;
    }
  }

  return { updatePayload, results, stats };
}

/**
 * Quarantine an entire record (not field-level).
 * Used when quality gate rejects the whole extraction.
 */
export async function quarantineRecord(
  supabase: any,
  vehicleId: string | null,
  listingUrl: string,
  extractionVersion: string,
  qualityScore: number,
  issues: string[],
): Promise<void> {
  try {
    await supabase.from("bat_quarantine").insert({
      vehicle_id: vehicleId,
      listing_url: listingUrl,
      field_name: null, // whole-record rejection
      existing_value: null,
      proposed_value: null,
      extraction_version: extractionVersion,
      quality_score: qualityScore,
      issues,
    });
  } catch (e: any) {
    console.warn(`[tetris] quarantine record insert failed: ${e?.message}`);
  }
}
