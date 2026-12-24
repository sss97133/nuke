/**
 * The page loop of the art/automobilia walk (mode art_land), with its reads and writes passed in.
 *
 * The place moves past a page once the page was read and its lots were accepted, new or not. It stays on a page that was
 * refused by the source (403/429), failed, answered without the lots its own count promises, or was not accepted by the
 * writer. Each page is marked before the next is read, so a later failure never undoes an earlier page.
 */

export interface Place {
  pass: number;
  last_page: number;
}

export interface WalkDeps<Doc, Lot> {
  /** One page of the index. */
  fetchPage: (page: number) => Promise<Response>;
  /** The writer's input for one document, or null when it is outside the slice. */
  toLot: (doc: Doc, at: { readAt: string; page: number; pass: number }) => Lot | null;
  /** record_asset_lots. */
  land: (lots: Lot[]) => Promise<{ data: unknown; error: { message: string } | null }>;
  /** asset_lot_walk_mark; null = a repair of one named page, which never moves the place. */
  mark: ((at: { pass: number; page: number; found: number; totalPages: number }) => Promise<{ data: unknown; error: { message: string } | null }>) | null;
  wait: (ms: number) => Promise<void>;
}

export interface WalkResult {
  /** null = every page asked for was read, or the walk reached the end of the index. */
  stopped: null | { kind: "backoff"; status: number } | { kind: "failed"; status: number; error: string };
  /** The page the run stood on when it ended. */
  page: number;
  pass: number;
  pagesRead: number;
  found: number;
  totalPages: number;
  mapped: number;
  outside: number;
  /** Pages the place moved past in this run, as pass:page. */
  marked: string[];
  receipts: Record<string, unknown>[];
}

export async function walkPages<Doc, Lot>(
  start: { pass: number; page: number },
  opts: { pages: number; size: number },
  deps: WalkDeps<Doc, Lot>,
): Promise<WalkResult> {
  const r: WalkResult = {
    stopped: null, page: start.page, pass: start.pass, pagesRead: 0, found: 0, totalPages: 0, mapped: 0, outside: 0, marked: [], receipts: [],
  };
  const fail = (status: number, error: string): WalkResult => ({ ...r, stopped: { kind: "failed", status, error } });

  const read = async (): Promise<Doc[] | null> => {
    const res = await deps.fetchPage(r.page);
    if (res.status === 403 || res.status === 429) { r.stopped = { kind: "backoff", status: res.status }; return null; }
    if (!res.ok) { r.stopped = { kind: "failed", status: 502, error: `Typesense HTTP ${res.status}` }; return null; }
    const data = await res.json() as { found?: number; hits?: Array<{ document: Doc }> };
    if (!Number.isFinite(data.found)) { r.stopped = { kind: "failed", status: 502, error: "the index answered without a count" }; return null; }
    r.found = Number(data.found);
    r.totalPages = Math.max(1, Math.ceil(r.found / opts.size));
    return (data.hits ?? []).map((h) => h.document);
  };

  for (let i = 0; i < opts.pages; i++) {
    if (i > 0) await deps.wait(2000);
    let docs = await read();
    if (!docs) return r;
    if (!docs.length && r.page > r.totalPages) {
      // Past the last page: wrap to page 1 as a new pass (a revisit, so published hammers supersede upcoming rows).
      await deps.wait(2000);
      r.page = 1; r.pass += 1;
      docs = await read();
      if (!docs) return r;
    }
    // An empty page inside the index's own count, or an index that says it holds nothing, is not a page that was read.
    if (!docs.length) return fail(502, `page ${r.page} came back empty (found ${r.found})`);
    r.pagesRead += 1;

    const readAt = new Date().toISOString();
    const lots: Lot[] = [];
    for (const d of docs) {
      const lot = deps.toLot(d, { readAt, page: r.page, pass: r.pass });
      if (lot) lots.push(lot); else r.outside += 1;
    }
    r.mapped += lots.length;
    if (lots.length) {
      const { data, error } = await deps.land(lots);
      if (error) return fail(500, `record_asset_lots failed: ${error.message}`);
      const receipt = (data ?? {}) as Record<string, unknown>;
      const accepted = (Number(receipt.observations_new) || 0) + (Number(receipt.observations_same) || 0);
      r.receipts.push({ page: r.page, pass: r.pass, ...receipt });
      if (accepted === 0) return fail(500, `record_asset_lots accepted none of ${lots.length} lots`);
    }
    if (deps.mark) {
      const { data, error } = await deps.mark({ pass: r.pass, page: r.page, found: r.found, totalPages: r.totalPages });
      if (error) return fail(500, `the page was landed but its place was not saved: ${error.message}`);
      if (data === true) r.marked.push(`${r.pass}:${r.page}`);
    }
    if (r.page >= r.totalPages) break;
    if (i + 1 < opts.pages) r.page += 1;
  }
  return r;
}
