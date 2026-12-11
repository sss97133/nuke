/**
 * Mecum's own sale roster, read from its public lot index (Algolia wp_posts_lot): each sale (auction_tax facet value
 * "Name|startEpoch|endEpoch") with its lots, lot type and stated result, for record_sale_event_roster
 * (migration 20261210071100). Same row shapes as scripts/market/mecum-sale-roster.mjs, which loads a saved pull.
 * A sale is returned only when every lot the index states for it was read: a short read writes nothing for that sale.
 */

export interface RosterEvent { sale_event_key: string; name: string; starts_on: string | null; ends_on: string; stated_lots: number; read_at: string }
export interface RosterLot { url: string; sale_event_key: string; sale_at: string | null; lot_kind: string | null; roster_result: "sold" | "bid_goes_on" | "not_sold" | null; read_at: string }

const day = (epoch: number) => new Date(epoch * 1000).toISOString().slice(0, 10);
const first = (hit: any, key: string) => { const v = hit?.taxonomies?.[key]; return Array.isArray(v) ? v[0] : v; };

/** One index hit -> the writer's lot row; null when it names no sale or no lot URL. */
export function rosterLot(hit: any, readAt: string): RosterLot | null {
  const term = hit?.taxonomies?.auction_tax?.[0];
  if (!term?.slug || typeof hit?.permalink !== "string" || !/^\/lots\/[A-Za-z0-9-]+\//.test(hit.permalink)) return null;
  const end = Number(String(term.name ?? "").split("|")[2]);
  const ended = end > 0 && end * 1000 < Date.parse(readAt);
  const result = hit.sold === 1 ? "sold" : hit.bid_goes_on === 1 ? "bid_goes_on" : ended ? "not_sold" : null;
  const runDay = first(hit, "run_date")?.name;
  return {
    url: `https://www.mecum.com${hit.permalink}`,
    sale_event_key: term.slug,
    sale_at: /^\d{4}-\d{2}-\d{2}$/.test(runDay ?? "") ? `${runDay}T00:00:00Z` : null,
    lot_kind: first(hit, "lot_type")?.name ?? null,
    roster_result: result,
    read_at: readAt,
  };
}

/** The sales of the facet whose last day falls in [fromEpoch, toEpoch]. */
export function salesInWindow(facet: Record<string, number>, fromEpoch: number, toEpoch: number): { value: string; count: number }[] {
  return Object.entries(facet)
    .map(([value, count]) => ({ value, count, end: Number(value.split("|")[2]) }))
    .filter((s) => Number.isFinite(s.end) && s.end >= fromEpoch && s.end <= toEpoch && s.count > 0)
    .sort((a, b) => a.end - b.end)
    .map(({ value, count }) => ({ value, count }));
}

type Search = (params: string) => Promise<any>;
const ATTRS = encodeURIComponent(JSON.stringify(["permalink", "sold", "bid_goes_on", "taxonomies.auction_tax", "taxonomies.run_date", "taxonomies.lot_type"]));
const q = (filters: string, extra: string) => `${extra}&filters=${encodeURIComponent(filters)}`;

/** Every lot of one sale, sliced by run day and then lot type until each slice fits the index's 1,000-hit page. */
export async function readSale(search: Search, value: string, stated: number, readAt: string):
  Promise<{ event: RosterEvent | null; lots: RosterLot[]; read: number; refused: string | null }> {
  const base = `taxonomies.auction_tax.name:${JSON.stringify(value)}`;
  const lots = new Map<string, RosterLot>();
  let slug: string | null = null;
  const take = async (filters: string, splits: string[]): Promise<string | null> => {
    const head = await search(q(filters, "hitsPerPage=0"));
    const n = Number(head?.nbHits ?? 0);
    if (n === 0) return null;
    if (n > 1000) {
      const [facet, ...rest] = splits;
      if (!facet) return `slice of ${n} lots over the 1,000-hit page`;
      const f = await search(q(filters, `hitsPerPage=0&maxValuesPerFacet=1000&facets=${encodeURIComponent(JSON.stringify([facet]))}`));
      const values = Object.keys(f?.facets?.[facet] ?? {});
      let covered = 0;
      for (const v of values) {
        covered += Number(f.facets[facet][v]);
        const why = await take(`${filters} AND ${facet}:${JSON.stringify(v)}`, rest);
        if (why) return why;
      }
      if (covered < n) {
        const not = values.map((v) => `NOT ${facet}:${JSON.stringify(v)}`).join(" AND ");
        return await take(`${filters}${not ? ` AND ${not}` : ""}`, rest);
      }
      return null;
    }
    const res = await search(q(filters, `hitsPerPage=1000&attributesToRetrieve=${ATTRS}&attributesToHighlight=[]&attributesToSnippet=[]`));
    for (const hit of res?.hits ?? []) {
      const lot = rosterLot(hit, readAt);
      if (!lot) continue;
      slug = lot.sale_event_key;
      lots.set(lot.url, lot);
    }
    return null;
  };
  const refused = await take(base, ["taxonomies.run_date.name", "taxonomies.lot_type.name"]);
  const [name, start, end] = value.split("|");
  const event = slug && name && Number(end) > 0
    ? { sale_event_key: slug, name, starts_on: Number(start) > 0 ? day(Number(start)) : null, ends_on: day(Number(end)), stated_lots: stated, read_at: readAt }
    : null;
  const short = lots.size < stated ? `read ${lots.size} of ${stated} stated lots` : null;
  return { event, lots: [...lots.values()], read: lots.size, refused: refused ?? short ?? (event ? null : "no lot named the sale") };
}
