/** Pure helpers for the admin dealer-queue endpoint. No I/O, no secrets. */

export const BAT_MEMBER = "https://bringatrailer.com/member/";
export const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

export type FunctionDealerRow = {
  week_start?: string | null;
  source?: string | null;
  handle?: string | null;
  display_name?: string | null;
  seller_external_identity_id?: string | null;
  first_seen?: string | null;
  seller_type?: string | null;
  vehicle_id?: string | null;
  vehicle_year?: number | null;
  vehicle_make?: string | null;
  vehicle_model?: string | null;
  vehicle_url?: string | null;
  organization_id?: string | null;
  website?: string | null;
  email?: string | null;
  phone?: string | null;
  contact_status?: string | null;
  contact_match_via?: string | null;
};

export type EnrichmentRow = {
  week_start?: string | null;
  source?: string | null;
  handle?: string | null;
  website?: string | null;
  website_source_url?: string | null;
  email?: string | null;
  email_source_url?: string | null;
  phone?: string | null;
  phone_source_url?: string | null;
  location?: string | null;
  location_source_url?: string | null;
  member_page_url?: string | null;
  contact_status?: string | null;
  reachable?: boolean | null;
  listing_status?: string | null;
  listing_matched_name?: string | null;
  listing_matched_location?: string | null;
  listing_source_url?: string | null;
  listing_official_site?: string | null;
  listing_confidence?: string | null;
  listing_why?: string | null;
};

export type QueueStatus = "matched" | "candidate" | "needs_enrichment";

export type ContactField = {
  value: string | null;
  source_url: string | null;
};

export type DealerQueueRow = {
  handle: string;
  display_name: string | null;
  source: string;
  first_seen: string | null;
  location: string | null;
  location_source_url: string | null;
  bat_member_url: string | null;
  vehicle_url: string | null;
  vehicle_year: number | null;
  vehicle_make: string | null;
  vehicle_model: string | null;
  website: ContactField;
  phone: ContactField;
  email: ContactField;
  status: QueueStatus;
  contact_match_via: string | null;
  listing_matched_name: string | null;
  listing_source_url: string | null;
  draft_note: string | null;
};

export type RateRow = {
  week_start: string;
  source: string;
  new_sellers?: number | null;
  new_dealer?: number | null;
  new_private?: number | null;
  new_both?: number | null;
  new_untyped?: number | null;
};

export function utcMonday(input?: string | Date | null): string {
  const date = input
    ? (input instanceof Date ? input : parseIsoDate(String(input)))
    : new Date();
  if (!date || Number.isNaN(date.getTime())) {
    throw new Error("invalid date");
  }
  const day = date.getUTCDay();
  const offset = day === 0 ? -6 : 1 - day;
  const monday = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate() + offset));
  return monday.toISOString().slice(0, 10);
}

export function parseIsoDate(value: string): Date | null {
  if (!ISO_DATE.test(value)) return null;
  const [y, m, d] = value.split("-").map(Number);
  const date = new Date(Date.UTC(y, m - 1, d));
  if (date.getUTCFullYear() !== y || date.getUTCMonth() !== m - 1 || date.getUTCDate() !== d) {
    return null;
  }
  return date;
}

/** null means "current UTC week". Invalid strings return an error message. */
export function parseWeekParam(value: string | null | undefined): { week: string | null; error?: string } {
  const raw = (value ?? "").trim();
  if (!raw) return { week: null };
  const date = parseIsoDate(raw);
  if (!date) return { week: null, error: "week must be YYYY-MM-DD" };
  return { week: utcMonday(date) };
}

export function batMemberUrl(source: string | null | undefined, handle: string | null | undefined): string | null {
  if ((source || "").toLowerCase() !== "bat") return null;
  const h = (handle || "").trim();
  if (!h) return null;
  return `${BAT_MEMBER}${encodeURIComponent(h)}/`;
}

export function queueStatus(fn: FunctionDealerRow, enrich: EnrichmentRow | null): QueueStatus {
  const listing = (enrich?.listing_status || "").trim();
  if (listing === "match" || (enrich?.contact_status || "") === "matched") return "matched";
  if (listing === "candidate") return "candidate";
  const orgMatched = (fn.contact_status || "") === "matched" &&
    Boolean((fn.website || "").trim() || (fn.email || "").trim() || (fn.phone || "").trim());
  if (orgMatched) return "matched";
  return "needs_enrichment";
}

function field(value: string | null | undefined, sourceUrl: string | null | undefined): ContactField {
  const v = (value || "").trim();
  const src = (sourceUrl || "").trim();
  return { value: v || null, source_url: v && src ? src : null };
}

export function draftOutreachNote(row: {
  handle?: string | null;
  vehicle_year?: number | null;
  vehicle_make?: string | null;
  vehicle_model?: string | null;
  vehicle_url?: string | null;
}): string | null {
  const handle = (row.handle || "").trim();
  const url = (row.vehicle_url || "").trim();
  if (!handle || !url) return null;
  const year = row.vehicle_year != null ? String(row.vehicle_year) : "";
  const make = (row.vehicle_make || "").trim();
  const model = (row.vehicle_model || "").trim();
  const vehicleLine = [year, make, model].filter(Boolean).join(" ");
  return [
    `Subject: your ${vehicleLine} on Nuke`,
    "",
    `Hi ${handle},`,
    "",
    "I run Nuke (nuke.ag), a cited ledger of sale evidence for collector cars.",
    `Your ${vehicleLine} already has a public page here:`,
    "",
    url,
    "",
    `If it is useful as a shareable record for buyers, I can also attach it to a`,
    `dealer page for ${handle}. Happy to walk through it.`,
    "",
    "Skylar",
    "nuke.ag",
  ].join("\n");
}

export function enrichmentKey(source: string | null | undefined, handle: string | null | undefined): string {
  return `${(source || "").trim().toLowerCase()}|${(handle || "").trim().toLowerCase()}`;
}

export function mapDealerRow(fn: FunctionDealerRow, enrich: EnrichmentRow | null = null): DealerQueueRow {
  const handle = (fn.handle || "").trim();
  const source = (fn.source || "").trim();
  const website = field(enrich?.website || fn.website, enrich?.website_source_url);
  const email = field(enrich?.email || fn.email, enrich?.email_source_url);
  const phone = field(enrich?.phone || fn.phone, enrich?.phone_source_url);
  const location = (enrich?.location || "").trim() || null;
  const vehicle_url = (fn.vehicle_url || "").trim() || null;
  const mapped = {
    handle,
    display_name: (fn.display_name || "").trim() || null,
    source,
    first_seen: fn.first_seen || null,
    location,
    location_source_url: location ? (enrich?.location_source_url || null) : null,
    bat_member_url: enrich?.member_page_url || batMemberUrl(source, handle),
    vehicle_url,
    vehicle_year: fn.vehicle_year ?? null,
    vehicle_make: (fn.vehicle_make || "").trim() || null,
    vehicle_model: (fn.vehicle_model || "").trim() || null,
    website,
    phone,
    email,
    status: queueStatus(fn, enrich),
    contact_match_via: (fn.contact_match_via || "").trim() || null,
    listing_matched_name: (enrich?.listing_matched_name || "").trim() || null,
    listing_source_url: (enrich?.listing_source_url || enrich?.listing_official_site || "").trim() || null,
    draft_note: null as string | null,
  };
  mapped.draft_note = draftOutreachNote(mapped);
  return mapped;
}

export function indexEnrichment(rows: EnrichmentRow[] | null | undefined): Map<string, EnrichmentRow> {
  const map = new Map<string, EnrichmentRow>();
  for (const row of rows || []) {
    const key = enrichmentKey(row.source, row.handle);
    if (key !== "|") map.set(key, row);
  }
  return map;
}

export function mapQueue(
  functionRows: FunctionDealerRow[] | null | undefined,
  enrichmentRows: EnrichmentRow[] | null | undefined,
): DealerQueueRow[] {
  const enrich = indexEnrichment(enrichmentRows);
  return (functionRows || []).map((row) =>
    mapDealerRow(row, enrich.get(enrichmentKey(row.source, row.handle)) || null),
  );
}
