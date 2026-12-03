/** Full parsed prose belongs to the existing listing intake, not the vehicle summary. */
import { observationClockMicroseconds, observationContentHash } from '../_shared/observationContentHash.ts';
export async function recordListingDescription(supabase: any, input: {
  vehicleId: string; sourceUrl: string; text: string; capturedAt: string | null; extractorVersion: string;
  captureBasis: "direct" | "snapshot"; captureSha256: string; snapshotId?: string | null;
  snapshotCustody?: { vehicleId?: string; matched?: boolean; sha256?: string | null };
  sourceTextField?: string; sourceArchiveIngestedAt?: string;
  dryRun?: boolean; strictReceipt?: boolean;
}) {
  if (!input.text.trim()) return { status: "unavailable", reason: "Parsed listing prose is empty" };
  if (input.text.length > 32_000) return { status: "refused", reason: "Parsed listing prose exceeds 32000 characters; not truncated" };
  // Intake requires a clock. A missing capture must stay missing, never become now/the sale date.
  const captureClock = observationClockMicroseconds(input.capturedAt);
  if (captureClock === null || captureClock > BigInt(Date.now())*1000n) {
    return { status: "refused", reason: "Source capture clock is unknown" };
  }
  const capturedAt = input.capturedAt;
  if (!/^[0-9a-f]{64}$/i.test(input.captureSha256)) {
    return { status: "refused", reason: "Source capture fingerprint is unknown" };
  }
  if (input.captureBasis === "snapshot" && (!input.snapshotId ||
      input.snapshotCustody?.vehicleId !== input.vehicleId || input.snapshotCustody?.matched !== true ||
      input.snapshotCustody?.sha256?.toLowerCase() !== input.captureSha256.toLowerCase())) {
    return { status: "refused", reason: "Protected same-source snapshot custody is unverified" };
  }
  if (input.strictReceipt && (input.captureBasis !== "snapshot" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(input.snapshotId || ""))) {
    return { status: "refused", reason: "Strict native receipt requires a pinned protected snapshot" };
  }
  if (input.sourceArchiveIngestedAt !== undefined) {
    const archiveClock = observationClockMicroseconds(input.sourceArchiveIngestedAt);
    if (archiveClock === null || archiveClock < captureClock || archiveClock > BigInt(Date.now())*1000n) {
      return { status: "refused", reason: "Source archive ingestion clock is invalid" };
    }
  }
  const body = {
    source_slug: "bat", kind: "listing", vehicle_id: input.vehicleId,
    source_url: input.sourceUrl, observed_at: capturedAt, content_text: input.text,
    structured_data: { description_capture: true, source_captured_at: capturedAt,
      extractor: "extract-bat-core", extractor_version: input.extractorVersion,
      source_event_time_status: "unknown", observation_time_basis: "source_capture",
      source_capture_basis: input.captureBasis === "snapshot" ? "protected_snapshot" : "direct_fetch",
      source_capture_sha256: input.captureSha256, source_completeness: "unknown",
      source_text_field: input.sourceTextField || "extract-bat-core.extractDescription", extractor_input_truncated: false,
      ...(input.sourceArchiveIngestedAt ? { source_archive_ingested_at: input.sourceArchiveIngestedAt } : {}) },
    // extractor_id names an optional registry UUID. A producer label is not that identity.
    extraction_method: "html_description_capture",
    raw_source_ref: input.snapshotId ? `listing_page_snapshots:${input.snapshotId}` : input.sourceUrl,
    // The live unique key includes source_identifier. NULL identifiers do not
    // arbitrate concurrent inserts; reuse this capture's existing source ref.
    ...(input.strictReceipt ? { source_identifier: `listing_page_snapshots:${input.snapshotId}` } : {}),
    defer_analysis: true,
  };
  // A pinned historical operation must not mistake a superseded/relinked hash
  // winner for successful replay. This uses the existing composite source key,
  // content-hash lookup index and observation PK; the hash alone is not unique.
  const payloadHash = input.strictReceipt || input.dryRun ? await observationContentHash(body) : null;
  const receiptColumns = "id,vehicle_id,source_id,source_identifier,kind,subject_type,is_superseded,observed_at,ingested_at,source_url,raw_source_ref,extraction_method,content_text,structured_data,content_hash";
  let registeredSourceId: string | null = null;
  if (input.strictReceipt) {
    const source = await supabase.from("observation_sources").select("id")
      .eq("slug", body.source_slug).maybeSingle();
    if (source.error || !source.data?.id) return { status: "refused", reason: "Registered BaT source unavailable" };
    registeredSourceId = source.data.id;
  }
  const validIngestClock = (row: any) => {
    const clock = observationClockMicroseconds(row?.ingested_at);
    const minimum = input.sourceArchiveIngestedAt
      ? observationClockMicroseconds(input.sourceArchiveIngestedAt) : captureClock;
    return clock !== null && minimum !== null && clock >= minimum && clock <= BigInt(Date.now())*1000n;
  };
  const matches = (row: any) => row && row.vehicle_id === input.vehicleId && row.kind === "listing" &&
    row.subject_type === "vehicle" && row.is_superseded === false &&
    (!input.strictReceipt || (row.source_id === registeredSourceId &&
      row.source_identifier === body.source_identifier)) &&
    validIngestClock(row) &&
    row.source_url === input.sourceUrl &&
    row.raw_source_ref === body.raw_source_ref && row.extraction_method === body.extraction_method &&
    row.content_hash === payloadHash && row.content_text === input.text &&
    observationClockMicroseconds(row.observed_at) === captureClock &&
    Object.keys(row.structured_data || {}).sort().join() === Object.keys(body.structured_data).sort().join() &&
    Object.entries(body.structured_data).every(([key,value]) => row.structured_data[key] === value);
  let existing: any = null;
  if (payloadHash) {
    let query = supabase.from("vehicle_observations").select(receiptColumns).eq("content_hash", payloadHash);
    if (input.strictReceipt) query = query.eq("source_id", registeredSourceId)
      .eq("source_identifier", body.source_identifier).eq("kind", body.kind);
    const lookup = await query.maybeSingle();
    if (lookup.error || (lookup.data && !matches(lookup.data))) {
      return { status: "refused", reason: "Native receipt unavailable or superseded/relinked/changed; replay refused" };
    }
    existing = lookup.data;
  }
  if (input.dryRun) return { status: "preview", observation_payload_sha256: payloadHash,
    existing_observation_id: existing?.id || null, duplicate: !!existing };
  if (input.strictReceipt) {
    // Multi-request admission is not an atomic parent/snapshot SQL constraint.
    // Recheck immediately before intake; current public readers close private parents.
    const parent = await supabase.from("vehicles").select("id").eq("id", input.vehicleId)
      .eq("is_public", true).is("deleted_at", null)
      .or("listing_kind.is.null,listing_kind.neq.non_vehicle_item").maybeSingle();
    if (parent.error || !parent.data) return { status: "refused", reason: "Public vehicle unavailable at native intake" };
  }
  if (!input.strictReceipt) {
    // A live lot is recaptured every ~10 minutes and its prose rarely changes. Each identical copy landed as a new
    // observation (2026-12-02: 4,801 captures, 1,150 distinct texts on 1,143 cars) and re-dirtied the car's model fold,
    // which decodes every copy again (one car: 120 copies, a 6.8 s decode, the model-fold tick cancelled at 10 s).
    // A copy is not new evidence: when the newest active capture of this listing holds the same prose, keep it.
    const prior = await supabase.from("vehicle_observations").select("id,content_text")
      .eq("vehicle_id", input.vehicleId).eq("kind", "listing").eq("is_superseded", false)
      .eq("extraction_method", "html_description_capture").eq("source_url", input.sourceUrl)
      .order("ingested_at", { ascending: false }).limit(1).maybeSingle();
    if (!prior.error && prior.data?.id && prior.data.content_text === input.text) {
      return { status: "recorded", observation_id: prior.data.id, duplicate: true, unchanged: true };
    }
  }
  const { data, error } = await supabase.functions.invoke("ingest-observation", { body });
  if (error || !data?.success || !data?.observation_id) {
    return { status: "failed", reason: error?.message || data?.error || "Description intake returned no receipt" };
  }
  if (input.strictReceipt) {
    const receipt = await supabase.from("vehicle_observations").select(receiptColumns)
      .eq("id", data.observation_id).maybeSingle();
    if (receipt.error || !matches(receipt.data)) {
      return { status: "failed", reason: "Canonical intake returned a changed or unrelated native receipt" };
    }
  }
  return { status: "recorded", observation_id: data.observation_id, duplicate: data.duplicate === true };
}
