/**
 * Bonhams' own sale roster, read from its public search index (the same Typesense collections the walk reads, 0 credits):
 * each car sale (auctions collection, departments.code MOT-CAR) with its car lots (lots collection, department.code
 * MOT-CAR) and each lot's stated result, for record_sale_event_roster (migration 20261210071100).
 * A sale is returned only when every car lot the index states for it was read: a short read writes nothing for that sale.
 */
import { bonhamsLotOutcome } from "./lotOutcome.ts";

export interface RosterEvent { sale_event_key: string; name: string; starts_on: string | null; ends_on: string; stated_lots: number; read_at: string }
export interface RosterLot { url: string; sale_event_key: string; sale_at: string | null; lot_kind: string | null; roster_result: "sold" | "not_sold" | null; read_at: string }

const ymd = (s: unknown) => (/^\d{4}-\d{2}-\d{2}/.test(String(s ?? "")) ? String(s).slice(0, 10) : null);

/** The sale's key in sale_events and on vehicle_events.metadata.sale_key. */
export const saleEventKey = (auctionId: string | number) => `bonhams-${auctionId}`;

/** One auctions-collection document -> the writer's event row; null without an id, a title or a last day. */
export function rosterEvent(sale: any, stated: number, readAt: string): RosterEvent | null {
  const endsOn = ymd(sale?.dates?.end?.datetime);
  const name = String(sale?.auctionTitle ?? sale?.auctionHeading ?? "").trim();
  if (!sale?.id || !endsOn || !name) return null;
  const startsOn = ymd(sale?.dates?.start?.[0]?.date?.datetime ?? sale?.dates?.start?.datetime ?? sale?.hammerTime?.datetime);
  return { sale_event_key: saleEventKey(sale.id), name, starts_on: startsOn && startsOn <= endsOn ? startsOn : null, ends_on: endsOn, stated_lots: stated, read_at: readAt };
}

/**
 * One lots-collection document -> the writer's lot row. The URL is the lot page the walk lands (auction/<sale>/lot/<lotId>),
 * so source_target_key() matches the landed vehicle. The result is bonhamsLotOutcome's: SOLD is sold; bought in (BI) and
 * withdrawn (WD) are not_sold; no stated result yet is NULL. Every lot of the car department is an automobile (lot_kind auto).
 */
export function rosterLot(doc: any, readAt: string): RosterLot | null {
  if (!doc?.auctionId || doc?.lotId == null || String(doc.lotId) === "") return null;
  const o = bonhamsLotOutcome(doc, new Date(readAt)).auction_status;
  const hammer = doc?.hammerTime?.datetime ?? doc?.auctionEndDate?.datetime;
  return {
    url: `https://www.bonhams.com/auction/${doc.auctionId}/lot/${doc.lotId}/${doc.slug ?? ""}`,
    sale_event_key: saleEventKey(doc.auctionId),
    sale_at: ymd(hammer) ? new Date(String(hammer)).toISOString() : null,
    lot_kind: "auto",
    roster_result: o === "sold" ? "sold" : o === "unsold" || o === "withdrawn" ? "not_sold" : null,
    read_at: readAt,
  };
}

/** The car sales whose last day falls in [from, to] (YYYY-MM-DD), oldest first. */
export function salesInWindow(sales: any[], from: string, to: string): any[] {
  return sales
    .filter((s) => { const e = ymd(s?.dates?.end?.datetime); return !!e && e >= from && e <= to; })
    .sort((a, b) => String(a.dates.end.datetime).localeCompare(String(b.dates.end.datetime)));
}

type Search = (collection: string, params: Record<string, string>) => Promise<any>;
const PER_PAGE = 250;

/** Every car lot of one sale, page by page; refused when the pages read fall short of the index's own count. */
export async function readSale(search: Search, sale: any, readAt: string, pause: () => Promise<void> = async () => {}):
  Promise<{ event: RosterEvent | null; lots: RosterLot[]; stated: number; read: number; refused: string | null }> {
  const lots = new Map<string, RosterLot>();
  let stated = 0;
  let read = 0;
  for (let page = 1; page <= 20; page++) {
    if (page > 1) await pause();
    const r = await search("lots", { q: "*", query_by: "title", per_page: String(PER_PAGE), page: String(page), filter_by: `auctionId:=${sale.id} && department.code:=MOT-CAR` });
    stated = Number(r?.found ?? 0);
    const hits = r?.hits ?? [];
    for (const h of hits) {
      read++;
      const l = rosterLot(h.document, readAt);
      if (l) lots.set(l.url, l);
    }
    if (hits.length < PER_PAGE) break;
  }
  const event = rosterEvent(sale, stated, readAt);
  if (!event) return { event: null, lots: [], stated, read, refused: "sale without an id, title or last day" };
  if (read < stated) return { event: null, lots: [], stated, read, refused: `read ${read} of ${stated} lots` };
  return { event, lots: [...lots.values()], stated, read, refused: null };
}
