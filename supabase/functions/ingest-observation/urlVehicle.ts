/**
 * The live vehicle a hinted listing URL names: by the platform's listing id on listing_url/discovery_url, then by the exact
 * URL of a vehicle event, then by its normalized URL. A merged vehicle answers with its keeper. `deleted` is set when the
 * URL names only a deleted vehicle: the caller binds nothing and does not guess by year and make. `failed` is set when a
 * matched vehicle could not be checked and nothing else named a live one: the observation is kept, unbound and unguessed.
 */
import { normalizeListingUrl } from "../_shared/urlNormalization.ts";
import { vehicleState } from "../_shared/vinHolder.ts";

export interface UrlVehicle { id: string | null; confidence: number; signals: Record<string, unknown>; deleted: string | null; failed: string | null }

// deno-lint-ignore no-explicit-any
export async function urlVehicle(db: any, url: string): Promise<UrlVehicle> {
  const norm = normalizeListingUrl(url);
  let deleted: string | null = null, failed: string | null = null;

  /** The single live car behind these ids; several live ones name no single car. Only a sure match may say "deleted". */
  const oneLive = async (ids: string[], sure = true): Promise<string | null> => {
    const live = new Set<string>();
    for (const id of new Set(ids)) {
      const s = await vehicleState(db, id);
      if (s.kind === "error") { failed ??= `vehicle check: ${s.message}`; return null; }
      if (s.kind === "live") live.add(s.id);
      if (s.kind === "deleted" && sure) deleted ??= s.id;
    }
    return live.size === 1 ? [...live][0] : null;
  };

  const canonical = norm?.canonicalListingId;
  if (canonical) {
    const part = canonical.split(":")[1];
    const { data, error } = await db.from("vehicles").select("id, listing_url, discovery_url")
      .or(`listing_url.ilike.%${part}%,discovery_url.ilike.%${part}%`)
      .limit(10);
    // A miss here reads the whole table (listing_url has no trigram index) and may time out: the event lookups below still run.
    if (error) console.warn(`[ingest-observation] listing id lookup: ${error.message}`);
    const rows = (data ?? []) as { id: string; listing_url: string | null; discovery_url: string | null }[];
    // The pattern also matches the id inside another listing's URL: such a row counts only when it is the only one.
    const exact = rows.filter((r) => [r.listing_url, r.discovery_url].some((u) => normalizeListingUrl(u)?.canonicalListingId === canonical));
    const id = await oneLive((exact.length ? exact : rows.length === 1 ? rows : []).map((r) => r.id), exact.length > 0);
    if (id) return { id, confidence: 0.95, signals: { normalized_url_match: true, canonical_id: canonical }, deleted: null, failed: null };
  }

  for (const [key, confidence, signals] of [
    [url, 0.95, { exact_url_match: true }],
    [norm?.normalized, 0.90, { normalized_event_url_match: true }],
  ] as const) {
    if (!key || (key === url && confidence === 0.90)) continue;
    const { data, error } = await db.from("vehicle_events").select("vehicle_id").eq("source_url", key).not("vehicle_id", "is", null).limit(10);
    if (error) console.warn(`[ingest-observation] event url lookup: ${error.message}`);
    const id = await oneLive(((data ?? []) as { vehicle_id: string }[]).map((r) => r.vehicle_id));
    if (id) return { id, confidence, signals: { ...signals }, deleted: null, failed: null };
  }
  return { id: null, confidence: 0, signals: {}, deleted, failed };
}
