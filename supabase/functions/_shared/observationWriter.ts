/**
 * _shared/observationWriter.ts — Observation + Gap-Fill Bridge
 *
 * Wraps ingest-observation (vehicle_observations) + Tetris gap-fill
 * (batUpsertWithProvenance) in one call. Extractors can adopt the
 * observation system incrementally while still back-filling the
 * vehicles table for backward compatibility.
 *
 * Usage:
 *   import { writeObservation, writeObservationBatch } from "../_shared/observationWriter.ts";
 *
 *   const result = await writeObservation(supabase, {
 *     vehicleId: "uuid",
 *     source: { platform: "bat", url: "https://...", trustScore: 0.85 },
 *     fields: { year: 1967, make: "Porsche", model: "911S" },
 *     observationKind: "listing",
 *     extractionMethod: "html_parse",
 *   });
 *
 * Version: 1.0.0
 */

import {
  batchUpsertWithProvenance,
  type ProvenanceMetadata,
} from "./batUpsertWithProvenance.ts";

const WRITER_VERSION = "observation-writer:1.0.0";

// ─── Types ──────────────────────────────────────────────────────

export interface ObservationSource {
  platform: string;       // observation_sources.slug
  url: string;            // source URL
  trustScore?: number;    // override for source base_trust_score (0-1)
  sourceIdentifier?: string; // platform-specific ID (e.g., comment ID)
}

export interface ObservationInput {
  /**
   * Required. The edge function or script making this write, sent as the x-nuke-writer header on every
   * database call this writer makes, so write receipts can attribute the row. Never empty.
   */
  writer: string;
  /** Null only with `unresolved: true`. */
  vehicleId: string | null;
  /**
   * A listing that is not yet any vehicle (a blip): the row is written with vehicle_id NULL and a match confidence of 0,
   * and the vehicle-only gap-fill and field evidence are skipped. Retained, not guessed (AGENTS.md).
   */
  unresolved?: boolean;
  /**
   * Polymorphic subject (engineering-manual/20). Optional + backward-compatible:
   * when omitted, the observation is a vehicle observation exactly as before.
   * When subjectType is non-'vehicle', subjectId is required and the vehicle-only
   * post-processing (gap-fill, field-evidence) is skipped.
   */
  subjectType?: string;               // vehicle|organization|user|asset; default vehicle
  subjectId?: string;                 // required when subjectType !== 'vehicle'
  source: ObservationSource;
  fields: Record<string, any>;       // extracted key-value pairs
  observationKind?: string;           // observation_kind enum; default "specification"
  rawData?: any;                      // optional raw extraction payload
  /** Include rawData in dedup when large evidence is kept outside indexed fields. Omitted preserves legacy hashes. */
  hashRawData?: boolean;
  extractionMethod?: string;          // "html_parse" | "regex" | "ai" | etc.
  observedAt?: string;                // ISO timestamp; defaults to now
  contentText?: string;               // optional free-text content
  agentTier?: string;                 // LLM provenance
  agentModel?: string;
  agentCostCents?: number;
  agentDurationMs?: number;
  /**
   * Keys of `fields` that stay testimony on the observation row only: not gap-filled onto the vehicle and not
   * written as field_evidence. For a caller that has just created the vehicle from the same page, so the values are
   * already on it and a receipt for each would only repeat them. Omitted = every field is processed, as before.
   */
  testimonyOnly?: string[];
  /**
   * Values written as field_evidence only, never onto the vehicle and not part of `fields`: a VIN the page states that
   * another vehicle already holds. The evidence row is what files the pair for the duplicate reader.
   */
  evidenceOnly?: Record<string, unknown>;
  /** listing_page_snapshots.id the fields were read from. Omitted = column left NULL, as before. */
  sourceSnapshotId?: string;
  /** Verbatim text from that document backing the fields (e.g. the VIN line). Omitted = NULL, as before. */
  citationExcerpt?: string;
}

export interface WriteResult {
  observationId?: string;
  duplicate?: boolean;
  gapFilled: string[];
  confirmed: string[];
  conflicted: string[];
  evidenceIds: string[];
  errors: string[];
}

export interface BatchResult {
  results: WriteResult[];
  totals: {
    observations: number;
    duplicates: number;
    gapFills: number;
    confirmations: number;
    conflicts: number;
    evidenceRows: number;
    errors: number;
  };
}

// Fields managed by compute pipelines — never gap-fill these
let _computedFields: Set<string> | null = null;

async function getComputedFields(supabase: any): Promise<Set<string>> {
  if (_computedFields) return _computedFields;
  try {
    const { data } = await supabase
      .from("pipeline_registry")
      .select("column_name")
      .eq("table_name", "vehicles")
      .eq("do_not_write_directly", true);
    _computedFields = new Set((data || []).map((r: any) => r.column_name));
  } catch {
    _computedFields = new Set();
  }
  return _computedFields;
}

// ─── Source Resolution ──────────────────────────────────────────

interface ResolvedSource {
  id: string;
  baseTrustScore: number;
  supportedObservations: string[];
}

const _sourceCache = new Map<string, ResolvedSource>();

async function resolveSource(supabase: any, slug: string): Promise<ResolvedSource | null> {
  if (_sourceCache.has(slug)) return _sourceCache.get(slug)!;
  const { data, error } = await supabase
    .from("observation_sources")
    .select("id, base_trust_score, supported_observations")
    .eq("slug", slug)
    .maybeSingle();
  if (error || !data) return null;
  const resolved: ResolvedSource = {
    id: data.id,
    baseTrustScore: data.base_trust_score,
    supportedObservations: data.supported_observations || [],
  };
  _sourceCache.set(slug, resolved);
  return resolved;
}

// ─── Content Hash ───────────────────────────────────────────────

async function hashContent(content: string): Promise<string> {
  const data = new TextEncoder().encode(content);
  const buf = await crypto.subtle.digest("SHA-256", data);
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

// ─── Core: Write Single Observation ─────────────────────────────

export async function writeObservation(
  supabase: any,
  params: ObservationInput,
): Promise<WriteResult> {
  const writer = requireWriter(params);
  // Name the writer on this call's own requests, whatever client the caller handed us.
  supabase = withWriterHeader(supabase, writer);
  const errors: string[] = [];
  const result: WriteResult = {
    gapFilled: [],
    confirmed: [],
    conflicted: [],
    evidenceIds: [],
    errors,
  };

  const {
    vehicleId,
    subjectType,
    subjectId,
    source,
    fields,
    observationKind = "specification",
    rawData,
    hashRawData,
    extractionMethod = "unknown",
    observedAt,
    contentText,
    agentTier,
    agentModel,
    agentCostCents,
    agentDurationMs,
    testimonyOnly,
    evidenceOnly,
    unresolved,
    sourceSnapshotId,
    citationExcerpt,
  } = params;

  // The fields the vehicle row and the evidence ledger see; the observation row always keeps all of `fields`.
  const derivedFields = testimonyOnly && testimonyOnly.length > 0
    ? Object.fromEntries(Object.entries(fields).filter(([k]) => !testimonyOnly.includes(k)))
    : fields;

  // A vehicle observation (the default, and every existing caller) requires a
  // vehicleId. A non-vehicle subject requires a subjectId instead.
  const isVehicleSubject = !subjectType || subjectType === "vehicle";

  if (!source.platform || !source.url) {
    errors.push("source.platform and source.url are required");
    return result;
  }
  if (isVehicleSubject && !vehicleId && !unresolved) {
    errors.push("vehicleId is required for vehicle observations");
    return result;
  }
  if (!isVehicleSubject && !subjectId) {
    errors.push(`subjectId is required when subjectType is "${subjectType}"`);
    return result;
  }

  // --- 1. Write observation (independent of gap-fill) ---
  const observationPromise = writeObservationRow(supabase, {
    vehicleId,
    unresolved,
    subjectType,
    subjectId,
    source,
    fields,
    observationKind,
    rawData,
    hashRawData,
    extractionMethod,
    observedAt,
    contentText,
    agentTier,
    agentModel,
    agentCostCents,
    agentDurationMs,
    sourceSnapshotId,
    citationExcerpt,
  }).catch((e: any) => {
    errors.push(`observation: ${e?.message || e}`);
    return null;
  });

  // --- 2 & 3. Gap-fill + field-evidence are VEHICLE-only post-processing.
  // Skip them entirely for non-vehicle subjects (they are keyed on vehicleId).
  // For vehicle observations this path is unchanged.
  const gapFillPromise = isVehicleSubject && vehicleId
    ? gapFillVehicle(supabase, vehicleId, source, derivedFields, extractionMethod).catch((e: any) => {
        errors.push(`gap-fill: ${e?.message || e}`);
        return null;
      })
    : Promise.resolve(null);

  const refused: string[] = [];
  const evidencePromise = isVehicleSubject && vehicleId
    ? writeFieldEvidence(supabase, vehicleId, source, { ...derivedFields, ...evidenceOnly }, extractionMethod, refused).catch((e: any) => {
        errors.push(`field-evidence: ${e?.message || e}`);
        return [];
      })
    : Promise.resolve([] as string[]);

  // Await all three in parallel — failures are isolated
  const [obsResult, gapResult, evidenceResult] = await Promise.all([
    observationPromise,
    gapFillPromise,
    evidencePromise,
  ]);

  // Merge results
  if (obsResult) {
    result.observationId = obsResult.observationId;
    result.duplicate = obsResult.duplicate;
  }

  if (gapResult) {
    result.gapFilled = gapResult.gapFilled;
    result.confirmed = gapResult.confirmed;
    result.conflicted = gapResult.conflicted;
  }

  if (evidenceResult) {
    result.evidenceIds = evidenceResult;
    // Part of the evidence landed: the answer still names what did not. Callers read an empty errors list as "all of it is stored".
    errors.push(...refused.map((r) => `field-evidence: ${r}`));
  }

  return result;
}

const WRITER_HEADER = "x-nuke-writer";

function requireWriter(params: ObservationInput): string {
  const w = typeof params?.writer === "string" ? params.writer.trim() : "";
  if (!w) {
    throw new Error("writeObservation requires params.writer (the calling function's name) so the write can be attributed");
  }
  return w;
}

/**
 * Wrap a Supabase client so every PostgREST request it sends carries the x-nuke-writer header.
 * supabase-js returns a plain query builder from from(), and setHeader only exists on the filter
 * builder that select/insert/upsert/update/delete return, so the wrapper follows the chain and
 * tags each builder once it can carry a header. The caller's client object is not modified.
 */
export function withWriterHeader(client: any, writer: string): any {
  const tag = (b: any) => (b && typeof b.setHeader === "function" ? b.setHeader(WRITER_HEADER, writer) : b);
  const chain = (b: any): any => {
    if (!b || typeof b !== "object") return b;
    if (typeof b.then === "function") return tag(b);
    return new Proxy(b, {
      get(target, prop) {
        const value = Reflect.get(target, prop, target);
        if (typeof value !== "function") return value;
        return (...args: any[]) => {
          const out = value.apply(target, args);
          return out && typeof out === "object" ? chain(out) : out;
        };
      },
    });
  };
  const wrapSchema = (schemaClient: any): any =>
    new Proxy(schemaClient, {
      get(t2, p2) {
        const v2 = Reflect.get(t2, p2, t2);
        if ((p2 === "from" || p2 === "rpc") && typeof v2 === "function") {
          return (...a2: any[]) => chain(v2.apply(t2, a2));
        }
        return typeof v2 === "function" ? v2.bind(t2) : v2;
      },
    });
  return new Proxy(client, {
    get(target, prop) {
      const value = Reflect.get(target, prop, target);
      if ((prop === "from" || prop === "rpc") && typeof value === "function") {
        return (...args: any[]) => chain(value.apply(target, args));
      }
      if (prop === "schema" && typeof value === "function") {
        return (...args: any[]) => wrapSchema(value.apply(target, args));
      }
      return typeof value === "function" ? value.bind(target) : value;
    },
  });
}

// ─── Core: Batch Write ──────────────────────────────────────────

export async function writeObservationBatch(
  supabase: any,
  observations: ObservationInput[],
): Promise<BatchResult> {
  const results: WriteResult[] = [];
  const totals = {
    observations: 0,
    duplicates: 0,
    gapFills: 0,
    confirmations: 0,
    conflicts: 0,
    evidenceRows: 0,
    errors: 0,
  };

  // Process sequentially to avoid overwhelming the DB with parallel writes.
  // Each individual writeObservation already parallelizes its 3 sub-operations.
  for (const obs of observations) {
    const r = await writeObservation(supabase, obs);
    results.push(r);

    if (r.observationId) totals.observations++;
    if (r.duplicate) totals.duplicates++;
    totals.gapFills += r.gapFilled.length;
    totals.confirmations += r.confirmed.length;
    totals.conflicts += r.conflicted.length;
    totals.evidenceRows += r.evidenceIds.length;
    totals.errors += r.errors.length;
  }

  return { results, totals };
}

// ─── Internal: Observation Row ──────────────────────────────────

async function writeObservationRow(
  supabase: any,
  params: {
    vehicleId: string | null;
    unresolved?: boolean;
    subjectType?: string;
    subjectId?: string;
    source: ObservationSource;
    fields: Record<string, any>;
    observationKind: string;
    rawData?: any;
    hashRawData?: boolean;
    extractionMethod: string;
    observedAt?: string;
    contentText?: string;
    agentTier?: string;
    agentModel?: string;
    agentCostCents?: number;
    agentDurationMs?: number;
    sourceSnapshotId?: string;
    citationExcerpt?: string;
  },
): Promise<{ observationId: string; duplicate: boolean } | null> {
  const resolvedSource = await resolveSource(supabase, params.source.platform);
  if (!resolvedSource) {
    throw new Error(`Unknown source slug: ${params.source.platform}`);
  }

  // Validate observation kind is supported
  if (!resolvedSource.supportedObservations.includes(params.observationKind)) {
    // Gracefully skip — some sources haven't registered all kinds yet.
    // Log but don't throw to avoid blocking gap-fill.
    console.warn(
      `[observationWriter] Source ${params.source.platform} does not support kind "${params.observationKind}". ` +
      `Supported: ${resolvedSource.supportedObservations.join(", ")}. Skipping observation row.`
    );
    return null;
  }

  // Content hash for dedup
  const contentForHash = JSON.stringify({
    source: params.source.platform,
    kind: params.observationKind,
    identifier: params.source.sourceIdentifier,
    text: params.contentText,
    data: params.fields,
    ...(params.hashRawData ? { raw: params.rawData } : {}),
  });
  const contentHash = await hashContent(contentForHash);

  // Dedup check
  const { data: existing } = await supabase
    .from("vehicle_observations")
    .select("id")
    .eq("content_hash", contentHash)
    .maybeSingle();

  if (existing) {
    return { observationId: existing.id, duplicate: true };
  }

  // Compute confidence
  const baseTrust = params.source.trustScore ?? resolvedSource.baseTrustScore ?? 0.5;
  const confidenceScore = Math.min(1.0, baseTrust + (params.contentText && params.contentText.length > 100 ? 0.05 : 0));
  const confidenceLevel =
    confidenceScore >= 0.95 ? "verified" :
    confidenceScore >= 0.85 ? "high" :
    confidenceScore >= 0.4 ? "medium" : "low";

  const { data: observation, error } = await supabase
    .from("vehicle_observations")
    .insert({
      vehicle_id: params.vehicleId,
      vehicle_match_confidence: params.unresolved ? 0 : 1.0, // caller provides vehicleId directly, or none (a blip)
      // Polymorphic subject (engineering-manual/20). Conditional spread: when the
      // caller passes no subject, this object is byte-identical to before and the
      // DB default (subject_type='vehicle', subject_id=NULL) applies.
      ...(params.subjectType ? { subject_type: params.subjectType } : {}),
      ...(params.subjectId ? { subject_id: params.subjectId } : {}),
      observed_at: params.observedAt || new Date().toISOString(),
      source_id: resolvedSource.id,
      source_url: params.source.url,
      source_identifier: params.source.sourceIdentifier,
      kind: params.observationKind,
      content_text: params.contentText,
      content_hash: contentHash,
      structured_data: params.fields,
      confidence: confidenceLevel,
      confidence_score: confidenceScore,
      extraction_method: params.extractionMethod,
      extraction_metadata: params.rawData ? { raw: params.rawData } : null,
      agent_tier: params.agentTier,
      agent_model: params.agentModel,
      agent_cost_cents: params.agentCostCents,
      agent_duration_ms: params.agentDurationMs,
      extracted_by: WRITER_VERSION,
      ...(params.sourceSnapshotId ? { source_snapshot_id: params.sourceSnapshotId } : {}),
      ...(params.citationExcerpt ? { citation_excerpt: params.citationExcerpt } : {}),
    })
    .select("id")
    .maybeSingle();

  if (error) {
    throw new Error(`Observation insert failed: ${error.message}`);
  }

  return { observationId: observation?.id, duplicate: false };
}

// ─── Internal: Gap-Fill via Tetris ──────────────────────────────

async function gapFillVehicle(
  supabase: any,
  vehicleId: string,
  source: ObservationSource,
  fields: Record<string, any>,
  extractionMethod: string,
): Promise<{ gapFilled: string[]; confirmed: string[]; conflicted: string[] }> {
  // Filter out computed fields
  const computedFields = await getComputedFields(supabase);
  const safeFields: Record<string, any> = {};
  for (const [k, v] of Object.entries(fields)) {
    if (!computedFields.has(k)) {
      safeFields[k] = v;
    }
  }

  if (Object.keys(safeFields).length === 0) {
    return { gapFilled: [], confirmed: [], conflicted: [] };
  }

  // Fetch existing vehicle row for comparison
  const { data: existing, error: fetchError } = await supabase
    .from("vehicles")
    .select("*")
    .eq("id", vehicleId)
    .maybeSingle();

  if (fetchError || !existing) {
    throw new Error(`Vehicle ${vehicleId} not found: ${fetchError?.message || "no data"}`);
  }

  // Only real vehicles columns gap-fill. Any other field (e.g. mileage_claim) stays testimony in the observation
  // and its field evidence; sending it in the UPDATE would fail the whole gap-fill for every field.
  for (const k of Object.keys(safeFields)) {
    if (!Object.prototype.hasOwnProperty.call(existing, k)) delete safeFields[k];
  }
  if (Object.keys(safeFields).length === 0) {
    return { gapFilled: [], confirmed: [], conflicted: [] };
  }

  const defaultMetadata: ProvenanceMetadata = {
    extraction_version: WRITER_VERSION,
    extraction_method: extractionMethod,
    source_url: source.url,
    confidence_score: source.trustScore ?? 0.7,
    source_signal: source.platform,
  };

  const { updatePayload, results, stats } = await batchUpsertWithProvenance(
    supabase,
    vehicleId,
    source.url,
    WRITER_VERSION,
    existing,
    safeFields,
    {}, // no per-field metadata overrides
    defaultMetadata,
  );

  // Apply gap-filled values to vehicles table
  if (Object.keys(updatePayload).length > 0) {
    const { error: updateError } = await supabase
      .from("vehicles")
      .update(updatePayload)
      .eq("id", vehicleId);

    if (updateError) {
      throw new Error(`Vehicle update failed: ${updateError.message}`);
    }
  }

  return {
    gapFilled: results.filter((r) => r.action === "gap_fill").map((r) => r.field),
    confirmed: results.filter((r) => r.action === "confirmation").map((r) => r.field),
    conflicted: results.filter((r) => r.action === "conflict").map((r) => r.field),
  };
}

// ─── Internal: Field Evidence ───────────────────────────────────

/** Exported for the one-off that lands held VINs read before `evidenceOnly` existed (scripts/data/land-held-vin-evidence.ts). */
export async function writeFieldEvidence(
  supabase: any,
  vehicleId: string,
  source: ObservationSource,
  fields: Record<string, any>,
  extractionMethod: string,
  refused: string[] = [],   // filled with each value the table refused: "description refused, 54000"
): Promise<string[]> {
  const rows = Object.entries(fields)
    .filter(([_, v]) => v !== null && v !== undefined && String(v).trim() !== "")
    .map(([field, value]) => ({
      vehicle_id: vehicleId,
      field_name: field,
      proposed_value: String(value).trim(),
      source_type: source.platform,
      source_confidence: Math.round((source.trustScore ?? 0.7) * 100),
      extraction_context: `${extractionMethod} via ${WRITER_VERSION}`,
      supporting_signals: [{ url: source.url, method: extractionMethod }],
      status: "pending",
    }));

  if (rows.length === 0) return [];

  // Use upsert with onConflict to handle the unique constraint
  // (vehicle_id, field_name, source_type, proposed_value)
  const put = (batch: typeof rows) => supabase
    .from("field_evidence")
    .upsert(batch, { onConflict: "vehicle_id,field_name,source_type,proposed_value", ignoreDuplicates: true })
    .select("id");
  const { data, error } = await put(rows);
  if (!error) return (data || []).map((r: any) => r.id);
  if (!VALUE_REFUSED.test(error.code ?? "")) throw new Error(`field_evidence upsert failed: ${error.message}`);

  // One value the table cannot take refused every row beside it. Row by row only that value is lost, and it is recorded.
  const ids: string[] = [];
  let taken = 0;
  for (const row of rows) {
    const one = await put([row]);
    if (!one.error) { taken++; ids.push(...(one.data || []).map((r: any) => r.id)); continue; }
    if (!VALUE_REFUSED.test(one.error.code ?? "")) throw new Error(`field_evidence upsert failed: ${one.error.message}`);
    refused.push(`${row.field_name} refused, ${one.error.code}`);
    await recordRefusedEvidence(supabase, row, source.url, one.error);
  }
  // A caller that sent one value (a VIN that has to file its pair) must hear that it is not there.
  if (!taken) throw new Error(`field_evidence upsert failed: ${error.message}`);
  return ids;
}

/** SQLSTATEs that speak of a value: bad data, a check, a trigger's refusal, a limit (54000: the unique key takes 2,704 bytes). */
const VALUE_REFUSED = /^(22...|23514|P0001|54...)$/;
/** bat_quarantine.resolution of a value field_evidence refused: what a check counts. */
export const EVIDENCE_REFUSED = "field_evidence_refused";

/**
 * Keep a refused value in bat_quarantine (one row per rejected value), closed on arrival: it is no conflict to review, and an open
 * row would keep the lot out of match_bat_listings_for_propagation. The same value of the same lot is recorded once.
 */
async function recordRefusedEvidence(supabase: any, row: { vehicle_id: string; field_name: string; proposed_value: string }, url: string | undefined, error: { code?: string; message: string }) {
  console.warn(`[field-evidence] refused ${row.field_name} (${row.proposed_value.length} characters) of ${row.vehicle_id}: ${error.code} ${error.message}`);
  try {
    const { data: known } = await supabase.from("bat_quarantine").select("proposed_value")
      .eq("vehicle_id", row.vehicle_id).eq("field_name", row.field_name).eq("resolution", EVIDENCE_REFUSED).limit(50);
    if ((known ?? []).some((k: any) => k.proposed_value === row.proposed_value)) return;
    const { error: e } = await supabase.from("bat_quarantine").insert({
      vehicle_id: row.vehicle_id, listing_url: url ?? "", field_name: row.field_name, proposed_value: row.proposed_value,
      extraction_version: WRITER_VERSION, issues: [`${error.code}: ${error.message}`.slice(0, 300)],
      resolved: true, resolution: EVIDENCE_REFUSED, resolved_at: new Date().toISOString(), resolved_by: WRITER_VERSION,
    });
    if (e) console.warn(`[field-evidence] refusal not recorded: ${e.message}`);
  } catch (e: any) {
    console.warn(`[field-evidence] refusal not recorded: ${e?.message ?? e}`);
  }
}
