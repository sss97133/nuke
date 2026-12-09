// Barrett-Jackson docket and results, read from the JSON the docket page itself loads in the browser (found 2026-12-09
// in the page chunk /_next/static/chunks/320-*.js): /api/docket (an event's consigned lots) and
// /api/previous-docket-results (an event's results). Both are page/size paged with meta.pagination {pageCount, total}.
// The event list is /api/non-past-events. Owner decision 2026-10-16: we read the public catalog, politely; this module
// is the pure part (URLs, lot → result/day rules). Tested in docketApi.test.ts.

export const BJ_ORIGIN = "https://www.barrett-jackson.com";

export type DocketMode = "docket" | "results";

export interface DocketLotAttrs {
  title?: string | null; year?: string | null; make?: string | null; model?: string | null; style?: string | null;
  vin?: string | null; exterior_color?: string | null; interior_color?: string | null; engine_size?: string | null;
  number_of_cylinders?: string | null; transmission_type_name?: string | null; full_description?: string | null;
  short_description?: string | null; lot_number?: string | null; is_sold?: boolean | null; is_canceled?: boolean | null;
  price?: string | null; price_decimal?: number | null; run_datetime?: string | null; event_slug?: string | null;
  slug?: string | null; item_id?: string | null; main_image_url?: string | null;
  images?: { image_url?: string | null; is_main_advertising?: boolean | null }[] | null;
}

export interface DocketPage { lots: DocketLotAttrs[]; page: number; pageCount: number; total: number }

/** The JSON URL for one page of an event's docket or results. */
export function docketApiUrl(mode: DocketMode, slug: string, page: number, size: number): string {
  const q = new URLSearchParams({ page: String(page), type: "Vehicles", size: String(size), slug });
  if (mode === "docket") q.set("validateLot", "1");
  return `${BJ_ORIGIN}/api/${mode === "docket" ? "docket" : "previous-docket-results"}?${q.toString()}`;
}

/** Parse one API page; null when the body is not the docket JSON (a challenge page, an error). */
export function parseDocketPage(text: string | null | undefined): DocketPage | null {
  if (!text) return null;
  let j: unknown;
  try { j = JSON.parse(text); } catch { return null; }
  const o = j as { data?: { attributes?: DocketLotAttrs }[]; meta?: { pagination?: { page?: unknown; pageCount?: unknown; total?: unknown } } };
  if (!Array.isArray(o?.data) || !o.meta?.pagination) return null;
  const p = o.meta.pagination;
  return {
    lots: o.data.map((d) => d?.attributes).filter((a): a is DocketLotAttrs => !!a && typeof a === "object"),
    page: Number(p.page) || 1, pageCount: Number(p.pageCount) || 0, total: Number(p.total) || 0,
  };
}

/** The lot's docket page, the URL every Barrett-Jackson vehicle in Nuke is keyed on. */
export function docketLotUrl(a: DocketLotAttrs): string | null {
  if (!a.event_slug || !a.slug || !/^[a-z0-9-]+$/i.test(a.event_slug) || !/^[a-z0-9-]+$/i.test(a.slug)) return null;
  return `${BJ_ORIGIN}/${a.event_slug}/docket/vehicle/${a.slug}`;
}

/** The lot's run day (its day on the block), never after tomorrow (a future day is not a result date). */
export function docketLotDay(a: DocketLotAttrs, now = new Date()): string | null {
  const m = String(a.run_datetime ?? "").match(/^(\d{4}-\d{2}-\d{2})/);
  if (!m) return null;
  const tomorrow = new Date(now.getTime() + 86_400_000).toISOString().slice(0, 10);
  return m[1] <= tomorrow ? m[1] : null;
}

/**
 * The lot's result. A lot on the docket of an event that has not run is Upcoming (its is_sold false is not a no-sale).
 * Results: is_canceled is Withdrawn, is_sold Sold, otherwise Not Sold for a numbered lot. Sold with no run day yet,
 * or a run day after tomorrow, is not believed: Upcoming.
 */
export function docketLotStatus(a: DocketLotAttrs, mode: DocketMode, now = new Date()): "Sold" | "Not Sold" | "Withdrawn" | "Upcoming" {
  if (a.is_canceled) return "Withdrawn";
  if (a.is_sold) return docketLotDay(a, now) ? "Sold" : "Upcoming";
  if (mode === "docket") return "Upcoming";
  const lot = String(a.lot_number ?? "").trim();
  return lot && !/^preview$/i.test(lot) ? "Not Sold" : "Upcoming";
}

/** The lot's price in dollars (price_decimal, else the "$12,650.00" string), or null when 0 or absent. */
export function docketLotPrice(a: DocketLotAttrs): number | null {
  const n = typeof a.price_decimal === "number" && a.price_decimal > 0 ? a.price_decimal
    : parseFloat(String(a.price ?? "").replace(/[$,]/g, ""));
  return Number.isFinite(n) && n >= 100 && n < 100_000_000 ? Math.round(n) : null;
}

/** Image URLs, main image first, de-duplicated, at most `cap`. */
export function docketLotImages(a: DocketLotAttrs, cap = 40): string[] {
  const imgs = [...(a.images ?? [])].sort((x, y) => Number(!!y?.is_main_advertising) - Number(!!x?.is_main_advertising));
  const out: string[] = [];
  for (const u of [a.main_image_url, ...imgs.map((i) => i?.image_url)]) {
    if (typeof u === "string" && /^https:\/\//.test(u) && !out.includes(u)) out.push(u);
    if (out.length >= cap) break;
  }
  return out;
}
