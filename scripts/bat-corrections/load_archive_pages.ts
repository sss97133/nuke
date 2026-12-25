// load_archive_pages.ts: BaT lot pages saved on this Mac, kept in the database the way extract-bat-core keeps the
// pages it fetches: one gzip object in the private bucket listing-snapshots plus its listing_page_snapshots row,
// both written by the extractor's own saveBatPageSnapshot. Nothing is fetched from BaT; local files are not touched.
//
//   dotenvx run -q -- deno run -A scripts/bat-corrections/load_archive_pages.ts <log.jsonl> [--write] [--limit N] [--workers N]
//
// Dry run by default. The log is the resume point: a slug logged retained / attached / existing_body at the same
// file size and mtime is skipped, so a daily run sends only new pages. A page is refused (logged, never written)
// when it is cut short, is not UTF-8, holds a NUL, or names another lot as its canonical URL.
// fetched_at is the file's own date: these are old pages and must not read as fetched today.
// REST is probed every 200 pages: over 3 s pauses 60 s, five slow probes in a row or 25 failures stop the run.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { saveBatPageSnapshot } from "../../supabase/functions/extract-bat-core/batPageRetention.ts";

export const LOADER_VERSION = "load-archive-pages:1.0.0";
export const KEPT = new Set(["retained", "attached", "existing_body"]);

export async function gunzip(bytes: Uint8Array): Promise<Uint8Array> {
  return new Uint8Array(await new Response(new Blob([bytes as BlobPart]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer());
}
/** The page text, or why it must not be stored as this lot's page. */
export function readPage(slug: string, raw: Uint8Array): { html: string } | { refused: string } {
  let html: string;
  try { html = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(raw); } catch { return { refused: "not_utf8" }; }
  if (html.includes("\u0000")) return { refused: "nul_in_body" };
  if (!html.trimEnd().toLowerCase().endsWith("</html>")) return { refused: "cut_short" };
  const canonical = html.match(/<link[^>]+rel="canonical"[^>]+href="https:\/\/bringatrailer\.com\/listing\/([^"\/]+)\/?"/)?.[1];
  if (!canonical) return { refused: "no_canonical" };
  const plain = (x: string) => { try { return decodeURIComponent(x).toLowerCase(); } catch { return x.toLowerCase(); } };
  // BaT's own canonical drops characters such as ″ and ² that the listing URL keeps percent-encoded.
  const ascii = (x: string) => plain(x).replace(/[^\x00-\x7f]/g, "");
  if (plain(canonical) !== plain(slug) && plain(canonical) !== ascii(slug)) return { refused: "names_another_lot" };
  return { html };
}
export async function sha256Hex(s: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

if (import.meta.main) {
  const [logPath, ...flags] = Deno.args;
  if (!logPath || logPath.startsWith("--")) { console.error("usage: load_archive_pages.ts <log.jsonl> [--write] [--limit N] [--workers N]"); Deno.exit(2); }
  const num = (f: string, d: number) => flags.includes(f) ? Number(flags[flags.indexOf(f) + 1]) || d : d;
  const WRITE = flags.includes("--write"), LIMIT = num("--limit", Infinity), WORKERS = Math.min(num("--workers", 4), 8);
  const DIR = Deno.env.get("BAT_HTML_DIR") || "/Users/skylar/nuke/scripts/data/bat-lots/html";
  const SUPA = Deno.env.get("VITE_SUPABASE_URL") || Deno.env.get("SUPABASE_URL") || "", KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  if (WRITE && (!SUPA || !KEY)) { console.error("Supabase URL / service key missing (run under dotenvx)"); Deno.exit(2); }
  const supabase = WRITE ? createClient(SUPA, KEY, { auth: { persistSession: false } }) : null;

  const done = new Map<string, string>();
  try {
    for (const l of (await Deno.readTextFile(logPath)).split("\n")) {
      if (!l) continue;
      try { const r = JSON.parse(l); if (KEPT.has(r.status)) done.set(r.slug, `${r.file_bytes}|${r.file_mtime}`); } catch { /* a torn last line */ }
    }
  } catch { /* first run */ }

  const todo: { slug: string; size: number; mtime: string }[] = [];
  let skipped = 0;
  for await (const e of Deno.readDir(DIR)) {
    if (!e.name.endsWith(".html.gz")) continue;
    const slug = e.name.slice(0, -8), st = await Deno.stat(`${DIR}/${e.name}`), mtime = st.mtime!.toISOString();
    if (done.get(slug) === `${st.size}|${mtime}`) { skipped++; continue; }
    todo.push({ slug, size: st.size, mtime });
  }
  todo.sort((a, b) => a.mtime < b.mtime ? 1 : -1);
  todo.length = Math.min(todo.length, LIMIT);
  console.log(`${WRITE ? "write" : "dry run"}: ${todo.length} pages to send, ${skipped} already kept`);

  const count: Record<string, number> = {}, t0 = Date.now();
  let next = 0, failures = 0, slow = 0, stop = "", probing: Promise<void> | null = null;
  const probe = async () => {
    const t = performance.now();
    const r = await fetch(`${SUPA}/rest/v1/vehicles?select=id&limit=1`, { headers: { apikey: KEY, Authorization: `Bearer ${KEY}` } }).catch(() => null);
    await r?.body?.cancel();
    if (r?.ok && performance.now() - t < 3000) { slow = 0; return; }
    if (++slow >= 5) { stop = "database slow five probes in a row"; return; }
    await new Promise((f) => setTimeout(f, 60_000));
  };
  async function worker() {
    while (!stop && next < todo.length) {
      const i = next++, p = todo[i];
      if (WRITE && i % 200 === 199) probing = probe().finally(() => { probing = null; });
      if (probing) await probing;
      const row: Record<string, unknown> = { slug: p.slug, file_bytes: p.size, file_mtime: p.mtime };
      try {
        const page = readPage(p.slug, await gunzip(await Deno.readFile(`${DIR}/${p.slug}.html.gz`)));
        if ("refused" in page) { row.status = "refused"; row.reason = page.refused; }
        else {
          row.sha256 = await sha256Hex(page.html);
          if (!supabase) row.status = "would_send";
          else {
            const r = await saveBatPageSnapshot({
              supabase, listingUrl: `https://bringatrailer.com/listing/${p.slug}/`, httpStatus: 200, success: true, errorMessage: null,
              html: page.html, fetchedAt: p.mtime, sha256Hex, extractorVersion: LOADER_VERSION,
              metadata: { extractor: "load-archive-pages", captured_by: "scripts/bat-lots-local.ts", fetched_at_basis: "local_file_mtime" },
            });
            row.status = r.status; if ("reason" in r) row.reason = r.reason;
          }
        }
      } catch (e) { row.status = "error"; row.reason = String((e as Error)?.message ?? e).slice(0, 160); }
      if (row.status === "receipt_only" || row.status === "error") { if (++failures >= 25) stop = "25 failures"; }
      const k = String(row.status) + (row.reason ? `:${row.reason}` : ""); count[k] = (count[k] ?? 0) + 1;
      if (WRITE) await Deno.writeTextFile(logPath, JSON.stringify(row) + "\n", { append: true });
      if ((i + 1) % 1000 === 0) console.log(`${new Date().toISOString()} ${i + 1}/${todo.length} ${JSON.stringify(count)}`);
    }
  }
  await Promise.all(Array.from({ length: WORKERS }, worker));
  console.log(`${stop ? "STOPPED: " + stop : "finished"} in ${Math.round((Date.now() - t0) / 1000)} s ${JSON.stringify(count)}`);
  if (stop) Deno.exit(1);
}
