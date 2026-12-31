/**
 * One run of the Bonhams car walk (mode land), with its reads and writes passed in.
 *
 * The walk's place moves past a page only when every lander call for that page's own lots succeeded, and it is stored page by
 * page, so a run cut off in its second page keeps the first. A try is counted before a page is landed (a run that is
 * killed counts), and after MAX_TRIES the page is marked skipped with its lot ids and the walk goes on to the next.
 */
import type { WalkCursor } from "./landCursor.ts";

/** Lots per lander call. Two calls of 50 lots a run were still stopped for CPU (HTTP 546) on 2026-12-24. */
export const LOTS_PER_CALL = 25;
export const MAX_TRIES = 3;
/** A second page is started only this early in the run: a page takes up to about 60 s and the platform stops a run at 150 s. */
export const SECOND_PAGE_BEFORE_MS = 75_000;

export interface Page<L> { status: number; found: number; totalPages: number; lots: { id: string; lot: L }[]; empty: boolean }
export interface LandAnswer { status: number; body: Record<string, unknown> }

export interface LandDeps<L> {
  fetchPage: (pass: number, page: number) => Promise<Page<L>>;
  /** One lander call. A network error is an answer with status 0, not a throw. */
  land: (lots: L[]) => Promise<LandAnswer>;
  /** How often this page of this pass was started before. Throws when it cannot be read. */
  tries: (at: WalkCursor) => Promise<number>;
  startTry: (at: WalkCursor, tries: number, lotIds: string[]) => Promise<void>;
  failTry: (at: WalkCursor, error: string) => Promise<void>;
  skip: (at: WalkCursor) => Promise<void>;
  clearTries: (at: WalkCursor) => Promise<void>;
  savePlace: (at: WalkCursor, totalPages: number | null) => Promise<void>;
  wait: () => Promise<void>;
  elapsed: () => number;
}

export interface LandRun {
  pass: number; page: number; pagesLanded: number; totalPages: number | null; found: number | null;
  skipped: number[]; failed: { page: number; error: string } | null; upstream: number | null; lander: Record<string, unknown>[];
}

/** Why a lander call did not land its lots, or null when it did. Lots it refused or filed one by one are settled. */
export function callFailure({ status, body }: LandAnswer): string | null {
  if (status < 200 || status > 299) return `HTTP ${status}`;
  if (body?.success !== true) return `lander: ${String(body?.error ?? "no success").slice(0, 200)}`;
  const n = (k: string) => Number(body[k]) || 0;
  if (n("not_attempted") > 0) return `${n("not_attempted")} lots not attempted`;
  if (n("failed") > 0 && n("created") + n("updated") + n("rejected") === 0) return `all ${n("failed")} lots failed`;
  return null;
}

/** `tracked` = the run started from the stored place: only then are tries counted and the place moved. */
export async function landRun<L>(start: { pass: number; page: number }, pagesPerRun: number, tracked: boolean, d: LandDeps<L>): Promise<LandRun> {
  const out: LandRun = { ...start, pagesLanded: 0, totalPages: null, found: null, skipped: [], failed: null, upstream: null, lander: [] };
  let { pass, page } = start, asked = false, wrapped = false;
  while (out.pagesLanded < pagesPerRun) {
    const at = { pass, last_page: page };
    const before = tracked ? await d.tries(at) : 0;
    if (before >= MAX_TRIES) {
      await d.skip(at);
      await d.savePlace(at, out.totalPages);
      out.skipped.push(page++);
      continue;
    }
    if (out.pagesLanded && ((out.totalPages !== null && page > out.totalPages) || d.elapsed() > SECOND_PAGE_BEFORE_MS)) break;
    if (asked) await d.wait();
    asked = true;
    const got = await d.fetchPage(pass, page);
    if (got.status < 200 || got.status > 299) { out.upstream = got.status; break; } // Bonhams' answer, not this page's fault: no try counted
    out.totalPages = got.totalPages;
    out.found = got.found;
    if (got.empty) {
      if (page === 1 || wrapped || out.pagesLanded) break;
      // Past the last page: page 1 of a new pass, whose place outranks every page of this one.
      wrapped = true; pass += 1; page = 1;
      continue;
    }
    if (!out.pagesLanded) { out.pass = pass; out.page = page; }
    if (tracked) await d.startTry(at, before + 1, got.lots.map((l) => l.id));
    let error: string | null = null;
    for (let i = 0; i < got.lots.length; i += LOTS_PER_CALL) {
      const answer = await d.land(got.lots.slice(i, i + LOTS_PER_CALL).map((l) => l.lot));
      out.lander.push(answer.body);
      error ??= callFailure(answer); // the page's other calls still run: their lots should not wait for this one
    }
    if (error) {
      out.failed = { page, error };
      if (tracked) await d.failTry(at, error);
      break;
    }
    if (tracked) { await d.savePlace(at, out.totalPages); await d.clearTries(at); }
    out.pagesLanded += 1;
    page += 1;
  }
  return out;
}
