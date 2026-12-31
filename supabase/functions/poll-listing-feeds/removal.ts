/**
 * What a classified's death looks like, and what the poller writes when it sees one.
 *
 * A Craigslist post that is deleted, flagged, expired or sold off-site answers HTTP 404 (posts from 2025 do; 2026-10-15).
 * That is the only evidence taken. A post that merely scrolled off the first page of a search is NOT removed: only the
 * first page is read. So the sweep asks the post itself, one request per 2 s, a few per invocation, oldest check first.
 *
 *   notice page  Craigslist also serves a removed post as a page with a notice and no posting body, at status 200 or 404:
 *                "This posting has been deleted by its author" (deleted), "This posting has expired" (expired),
 *                "This posting has been flagged for removal" (flagged: taken down by readers or staff, a different reason
 *                from the seller's own). The notice is recorded in metadata.removal.notice. A live post always has a
 *                posting body, so a notice phrase inside a seller's own text never counts.
 *   404 or 410   the listing is `ended`: event_status 'ended', ended_at = the fetch time, metadata.removal = the evidence.
 *                Outcome unknown (withdrawn, expired or sold elsewhere); never a sale. The listing observations stay.
 *   200          still live: metadata.last_checked_at is stamped so the post goes to the back of the line. The page also says
 *                what the ad asks now. Another amount than the record's lands the way ingest lands one, with this page as its
 *                receipt; the same amount gets the currency the page states. (2026-12-31: 51 of 370 posts visited again asked
 *                another price than the car's page, because the visit read the status only.)
 *   anything else (403, 429, 5xx, network): stop the sweep, write nothing. A block is not a removal.
 */
import { writeVehicleEventByKey } from "../_shared/vehicleEventWrite.ts";
import { pickCapture, statedCurrency } from "../_shared/craigslistAttributes.ts";
import { writeObservation } from "../_shared/observationWriter.ts";
import { extractFromHtml } from "../extract-craigslist/extract.ts";
import { type CaptureLanding, landCraigslistCapture } from "../ingest/craigslistCapture.ts";

export type Notice = "deleted" | "expired" | "flagged";
export type Probe = {
  status: number | null; observed_at: string; snapshot_id: string | null; notice?: Notice | null;
  /** The page's body, stored under snapshot_id. */
  html?: string | null;
};

/** The ad a visited page shows, as ingest would land it. Null unless the page is stored, is this very post and states a price. */
export function adOnPage(probe: Probe, post: { source_listing_id: string; source_url: string }) {
  if (!probe.html || !probe.snapshot_id) return null;
  const page = extractFromHtml(probe.html, post.source_url);
  if (page.post_id !== post.source_listing_id) return null;
  const capture = pickCapture({ ...page, source_capture: { snapshot_id: probe.snapshot_id, observed_at: probe.observed_at } });
  return capture?.source_capture && capture.asking_price ? { page, capture, price: capture.asking_price } : null;
}

/** The visit's clock is the stored page's own. A page identical to one stored earlier is that older row: the visit keeps its own clock. */
async function pageClock(supabase: any, probe: Probe, askedAt: number): Promise<string> {
  const { data } = await supabase.from("listing_page_snapshots").select("fetched_at").eq("id", probe.snapshot_id).maybeSingle();
  const stored = Date.parse(String(data?.fetched_at ?? ""));
  return stored >= askedAt ? new Date(stored).toISOString() : probe.observed_at;
}

/** Which removal notice a page carries, or null. Only a page with no posting body can carry one. */
export function noticeFrom(html: string | null | undefined): Notice | null {
  if (!html || /id\s*=\s*["']postingbody["']/i.test(html)) return null;
  const text = html.replace(/<script[\s\S]*?<\/script\b[^>]*>|<style[\s\S]*?<\/style\b[^>]*>/gi, " ").replace(/<[^>]+>/g, " ").replace(/\s+/g, " ");
  if (/flagged for removal/i.test(text)) return "flagged";
  if (/deleted by (its|the) author/i.test(text)) return "deleted";
  if (/(posting|post|ad) has expired|this posting has expired/i.test(text)) return "expired";
  return null;
}
export type SweepOutcome = "ended" | "live" | "stopped" | "error";

export function classifyProbe(status: number | null, notice: Notice | null = null): "ended" | "live" | "blocked" {
  if (status === 404 || status === 410) return "ended";
  if (notice && status !== null && status >= 200 && status < 300) return "ended";
  if (status !== null && status >= 200 && status < 300) return "live";
  return "blocked";
}

/** The event row patch for a listing seen dead. ended_at is fill-only in the writer; an existing close stays. */
export function endedRow(live: { vehicle_id: string; source_listing_id: string; source_url: string }, probe: Probe) {
  return {
    vehicle_id: live.vehicle_id,
    source_platform: "craigslist",
    source_listing_id: live.source_listing_id,
    source_url: live.source_url,
    event_type: "listing",
    event_status: "ended",
    ended_at: probe.observed_at,
    updated_at: probe.observed_at,
    metadata: {
      source_observed_at: probe.observed_at,
      last_checked_at: probe.observed_at,
      removal: { http_status: probe.status, observed_at: probe.observed_at, basis: "revisit", ...(probe.notice ? { notice: probe.notice } : {}), ...(probe.snapshot_id ? { snapshot_id: probe.snapshot_id } : {}) },
    },
  };
}

export interface SweepDeps {
  supabase: any;
  probe: (url: string) => Promise<Probe>;
  /** Milliseconds left in this invocation. */
  remainingMs: () => number;
  sleep: (ms: number) => Promise<void>;
  now?: () => Date;
  /** Lands an ad whose price changed. Ingest's own landing unless a test says otherwise. */
  land?: (args: Parameters<typeof landCraigslistCapture>[1]) => Promise<CaptureLanding>;
}

/** Check up to `max` landed Craigslist listings that are still open (`unknown` or `active`), oldest check first. Never throws. */
export async function sweepCraigslistRemovals(deps: SweepDeps, max = 5, minAgeMs = 24 * 3600_000, spacingMs = 2000, maxMs = Infinity) {
  const startedAt = Date.now();
  const out = { checked: 0, ended: 0, live: 0, repriced: 0, unknown: 0, stopped: null as string | null, errors: [] as string[] };
  const land = deps.land ?? ((args) => landCraigslistCapture({ supabase: deps.supabase, writeObservation }, args));
  let consecutive403 = 0;
  try {
    const before = new Date((deps.now?.() ?? new Date()).getTime() - minAgeMs).toISOString();
    const { data, error } = await deps.supabase.from("vehicle_events")
      .select("id, vehicle_id, source_listing_id, source_url, current_price, metadata")
      // 'active' joined 'unknown' when craigslistCapture began landing new episodes as 'active'
      // (a capture-qualified live sighting); without it those episodes could never be ended here.
      .eq("source_platform", "craigslist").in("event_status", ["unknown", "active"]).lt("updated_at", before)
      .not("source_url", "is", null).not("source_listing_id", "is", null)
      // A search-card episode (cards.ts) ends on its sighting clock; a post check is spent only on detail episodes.
      .not("source_listing_id", "like", "card:%")
      .order("updated_at", { ascending: true }).limit(max);
    if (error) { out.errors.push(error.message); return out; }
    for (const row of data ?? []) {
      if (deps.remainingMs() < 20_000) { out.stopped = "worker_deadline"; break; }
      if (Date.now() - startedAt > maxMs) { out.stopped = "sweep_time"; break; }
      const askedAt = Date.now();
      const probe = await deps.probe(row.source_url);
      const answeredAt = Date.now();
      out.checked++;
      const verdict = classifyProbe(probe.status, probe.notice ?? null);
      if (verdict === "blocked") {
        // One post that answers 403 is unknown, not a reason to end the sweep: stamp it so it goes to the back of the line
        // and carry on. A 429, a server error, no answer, or three 403s in a row means the site is pushing back: stop.
        if (probe.status === 403 && ++out.unknown && ++consecutive403 < 3) {
          await writeVehicleEventByKey(deps.supabase, {
            vehicle_id: row.vehicle_id, source_platform: "craigslist", source_listing_id: row.source_listing_id, source_url: row.source_url,
            updated_at: probe.observed_at, metadata: { last_checked_at: probe.observed_at, last_check_status: 403, source_observed_at: probe.observed_at },
          }, { preserveEventStatus: true, sourceObservedAt: probe.observed_at });
          await deps.sleep(spacingMs);
          continue;
        }
        out.stopped = `http_${probe.status ?? "none"}`; break;
      }
      consecutive403 = 0;
      const base = { vehicle_id: row.vehicle_id, source_listing_id: row.source_listing_id, source_url: row.source_url };
      if (verdict === "live" && probe.html && probe.snapshot_id) probe.observed_at = await pageClock(deps.supabase, probe, askedAt);
      const ad = verdict === "live" ? adOnPage(probe, row) : null;
      const repriced = ad !== null && Number(row.current_price) !== ad.price;
      if (repriced) {
        // Nothing is written yet, so a visit cut short here is made again by the next run.
        if (deps.remainingMs() < 15_000) { out.stopped = "worker_deadline"; break; }
        // A car can have an older ad that is still up. The one the live board shows is the one that speaks for the car.
        const { data: shown } = await deps.supabase.from("classified_asks_live").select("event_id").eq("vehicle_id", row.vehicle_id).maybeSingle();
        const landing = await land({
          vehicleId: row.vehicle_id, listingUrl: row.source_url, capture: ad.capture, sourceDescription: ad.page.description,
          description: ad.page.description, written: { mileage: ad.page.mileage }, isNewVehicle: false,
          speaksForCar: !shown || shown.event_id === row.id, timeoutMs: 5000,
        });
        const written = landing.listing_event?.action;
        if (written === "updated" || written === "updated_clock_locked") out.repriced++;
        else out.errors.push(`price of ${row.source_listing_id}: ${landing.listing_event?.action === "skipped" ? landing.listing_event.reason : landing.observation}`);
        out.errors.push(...landing.errors.slice(0, 2).map((e) => `price of ${row.source_listing_id}: ${e}`));
      }
      const result = verdict === "ended"
        ? await writeVehicleEventByKey(deps.supabase, endedRow(base, probe), { sourceObservedAt: probe.observed_at })
        : await writeVehicleEventByKey(deps.supabase, {
          // A 200 probe is a live sighting, so it also promotes a legacy 'unknown' episode to 'active'
          // (no preserveEventStatus): 'unknown' episodes otherwise had no path to 'active' at all.
          ...base, source_platform: "craigslist", event_type: "listing", event_status: "active", updated_at: probe.observed_at,
          ...(ad?.capture.asking_currency && !repriced ? statedCurrency(ad.capture.asking_currency, ad.capture.source_capture!.snapshot_id) : {}),
          // The page answered: a refusal noted by an earlier visit (403, above) no longer describes this clock.
          metadata: { last_checked_at: probe.observed_at, last_check_status: 200, source_observed_at: probe.observed_at },
        }, { sourceObservedAt: probe.observed_at });
      if (result.action === "error") out.errors.push(result.error);
      else if (verdict === "ended") out.ended++; else out.live++;
      // The site gets its pause after each answer. What was written meanwhile is part of it.
      await deps.sleep(Math.max(0, spacingMs - (Date.now() - answeredAt)));
    }
  } catch (e) {
    out.errors.push(e instanceof Error ? e.message : String(e));
  }
  return out;
}
