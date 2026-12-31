// SBX Cars listing pages as archived by the Wayback Machine. sbxcars.com closed its auctions in spring 2026 (by
// 2026-05-01 every page serves the "SBX Cars Private Sales" enquiry form), so the archive is the only source left.
// A live listing page (Next.js) carries its listing in the RSC payload (self.__next_f): an object with LotNumber,
// Title, Year, BrandName, ModelName, IdentificationNumber, Usage {Value, Unit}, Images [{Path}] and Auction {Status,
// StartTime, ActualEndTime, SalePrice, HighestBid, BidCount, CurrencyCode, ReserveStatus}. Pure; tested in
// sbxListing.test.ts.

import { decodeHtmlEntities } from "../_shared/normalizeVehicle.ts";
import { redactContact } from "../extract-ebay-motors/deletedMembers.ts";

export interface SbxListing {
  listingId: number; url: string; title: string | null; year: number | null; make: string | null; model: string | null;
  vin: string | null; mileageMiles: number | null; description: string | null; images: string[];
  status: "sold" | "unsold" | "live" | "upcoming" | "unknown"; rawStatus: string | null; reserveStatus: string | null;
  startedAt: string | null; endedAt: string | null; salePrice: number | null; highBid: number | null; bidCount: number | null;
  currency: string | null; refusedFutureEnd: string | null;
}

/** The RSC payload text of a captured page (all self.__next_f string chunks, unescaped). */
export function flightPayload(html: string): string {
  let out = "";
  for (const m of html.matchAll(/self\.__next_f\.push\(\[1,"((?:[^"\\]|\\.)*)"\]\)/g)) {
    try { out += JSON.parse(`"${m[1]}"`); } catch { /* skip a chunk that is not a JSON string */ }
  }
  return out;
}

/**
 * The text a field points at. The payload keeps a long text in its own row, `1e:Tbbb,<0xbbb UTF-8 bytes>`, and the field
 * holds "$1e". A text row has no newline after it, so the rows are walked by length instead of searched for. Null when
 * the capture lacks the row.
 */
export function textRow(p: string, ref: string): string | null {
  const want = ref.slice(1);
  const head = /([0-9a-f]+):(?:T([0-9a-f]+),)?/y;
  for (let at = 0; at < p.length;) {
    head.lastIndex = at;
    const m = head.exec(p);
    if (!m?.[2]) { const nl = p.indexOf("\n", at); if (nl < 0) return null; at = nl + 1; continue; }
    const start = head.lastIndex;
    let end = start, left = parseInt(m[2], 16);
    while (left > 0 && end < p.length) {
      const c = p.codePointAt(end)!;
      left -= c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
      end += c < 0x10000 ? 1 : 2;
    }
    if (m[1] === want) return left === 0 ? p.slice(start, end) : null;
    at = end;
  }
  return null;
}

const MARK: Record<string, string> = { uml: "\u0308", acute: "\u0301", grave: "\u0300", circ: "\u0302", tilde: "\u0303", cedil: "\u0327", ring: "\u030A" };
/** The words of a description: tags out, entities decoded, phone numbers and e-mail addresses masked as every reader masks
 *  them (the VIN is not a phone number). */
export function plainText(html: string, vin: string | null): string {
  const named = html.replace(/<[^>]+>/g, " ")
    .replace(/&([A-Za-z])(uml|acute|grave|circ|tilde|cedil|ring);/g, (_, letter, mark) => (letter + MARK[mark]).normalize("NFC"))
    .replace(/&sup2;/g, "²").replace(/&sup3;/g, "³").replace(/&shy;/g, "");
  const text = decodeHtmlEntities(named)!.replace(/\s+/g, " ").trim();
  return vin ? text.split(vin).map(redactContact).join(vin) : redactContact(text);
}

/** The JSON object that encloses position idx in text, or null. */
function enclosingObject(text: string, idx: number, maxBack = 200_000): Record<string, unknown> | null {
  for (let st = text.lastIndexOf("{", idx); st >= 0 && idx - st < maxBack; st = text.lastIndexOf("{", st - 1)) {
    // Fast reject: the object must open with a key.
    if (text[st + 1] !== '"') continue;
    let depth = 0, inStr = false, esc = false;
    for (let i = st; i < text.length; i++) {
      const c = text[i];
      if (inStr) { if (esc) esc = false; else if (c === "\\") esc = true; else if (c === '"') inStr = false; continue; }
      if (c === '"') inStr = true;
      else if (c === "{") depth++;
      else if (c === "}") { depth--; if (depth === 0) {
        if (i < idx) break;
        try { return JSON.parse(text.slice(st, i + 1)); } catch { break; }
      } }
    }
  }
  return null;
}

const day = (s: unknown): string | null => {
  const m = String(s ?? "").match(/^(\d{4}-\d{2}-\d{2})T?/);
  return m && !m[1].startsWith("9999") && !m[1].startsWith("0001") ? String(s) : null;
};

/** The listing on a captured SBX listing page, or null when the page carries none (the private-sales page). */
export function parseSbxListing(html: string, url: string, now = new Date()): SbxListing | null {
  const id = Number(url.match(/sbxcars\.com\/listing\/(\d+)/)?.[1]);
  if (!Number.isFinite(id)) return null;
  const p = flightPayload(html);
  let obj: Record<string, unknown> | null = null;
  for (const m of p.matchAll(/"LotNumber":(\d+),"LegalEntityType"/g)) {
    if (Number(m[1]) !== id) continue;
    obj = enclosingObject(p, m.index! + 1);
    if (obj && typeof obj.Auction === "object") break;
    obj = null;
  }
  if (!obj) return null;
  const a = (obj.Auction ?? {}) as Record<string, unknown>;
  const usage = (obj.Usage ?? {}) as { Value?: number; Unit?: string; IsEmpty?: boolean };
  let miles: number | null = null;
  if (typeof usage.Value === "number" && usage.Value > 0 && !usage.IsEmpty) {
    miles = /kilomet/i.test(String(usage.Unit)) ? Math.round(usage.Value * 0.621371) : Math.round(usage.Value);
    if (miles > 2_000_000) miles = null;
  }
  const raw = typeof a.Status === "string" ? a.Status : null;
  const s = (raw ?? "").toLowerCase();
  let status: SbxListing["status"] = s === "sold" ? "sold" : s === "unsold" ? "unsold" : s === "live" || s === "active" ? "live"
    : s === "preview" || s === "scheduled" || s === "upcoming" ? "upcoming" : "unknown";
  let endedAt = day(a.ActualEndTime);
  let refusedFutureEnd: string | null = null;
  const tomorrow = new Date(now.getTime() + 86_400_000).toISOString();
  if (endedAt && endedAt > tomorrow) { refusedFutureEnd = endedAt; endedAt = null; if (status === "sold" || status === "unsold") status = "unknown"; }
  const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) && v > 0 ? Math.round(v) : null);
  const vin = typeof obj.IdentificationNumber === "string" && /^[A-HJ-NPR-Z0-9]{11,17}$/i.test(obj.IdentificationNumber.trim())
    ? obj.IdentificationNumber.trim().toUpperCase() : null;
  const images = Array.isArray(obj.Images)
    ? [...new Set((obj.Images as { Path?: string }[]).map((i) => i?.Path).filter((x): x is string => typeof x === "string" && /^[\w./-]+$/.test(x))
      .map((x) => `https://i.sbxcars.com/${x}`))].slice(0, 60) : [];
  const words = typeof obj.Description === "string" && /^\$[0-9a-f]+$/.test(obj.Description) ? textRow(p, obj.Description) : obj.Description;
  const desc = typeof words === "string" ? plainText(words, vin) : null;
  const y = Number(obj.Year);
  return {
    listingId: id, url: `https://sbxcars.com/listing/${id}/${typeof obj.Slug === "string" ? obj.Slug : ""}`.replace(/\/$/, ""),
    title: typeof obj.Title === "string" ? obj.Title : null, year: y >= 1880 && y <= now.getFullYear() + 2 ? y : null,
    make: typeof obj.BrandName === "string" ? obj.BrandName : null, model: typeof obj.ModelName === "string" ? obj.ModelName : null,
    vin, mileageMiles: miles, description: desc || null, images, status, rawStatus: raw,
    reserveStatus: typeof a.ReserveStatus === "string" ? a.ReserveStatus : null,
    startedAt: day(a.StartTime), endedAt,
    salePrice: status === "sold" ? num(a.SalePrice) ?? num(a.HighestBid) : null,
    highBid: num(a.HighestBid), bidCount: num(a.BidCount), currency: typeof a.CurrencyCode === "string" ? a.CurrencyCode : null,
    refusedFutureEnd,
  };
}
