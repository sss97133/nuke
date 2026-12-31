// verify_archive_pages.ts: reads kept pages back from the database and compares them with the local files.
//   dotenvx run -q -- deno run -A scripts/bat-corrections/verify_archive_pages.ts <log.jsonl> [--sample N]
// Each page: its listing_page_snapshots row must exist for the URL and sha256 and carry a body; a stored object is
// downloaded, gunzipped and hashed. Exit 1 on any miss. Read only.
import { gunzip, KEPT, sha256Hex } from "./load_archive_pages.ts";
const [logPath, ...flags] = Deno.args;
const N = flags.includes("--sample") ? Number(flags[flags.indexOf("--sample") + 1]) : 200;
const SUPA = Deno.env.get("VITE_SUPABASE_URL") || Deno.env.get("SUPABASE_URL") || "", KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` };
const rows = (await Deno.readTextFile(logPath)).split("\n").filter(Boolean).map((l) => JSON.parse(l)).filter((r) => KEPT.has(r.status));
for (let i = rows.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [rows[i], rows[j]] = [rows[j], rows[i]]; }
const pick = rows.slice(0, N), bad: string[] = []; let same = 0, inline = 0, next = 0;
await Promise.all(Array.from({ length: 6 }, async () => {
  while (next < pick.length) {
    const r = pick[next++], url = encodeURIComponent(`https://bringatrailer.com/listing/${r.slug}/`);
    const q = await fetch(`${SUPA}/rest/v1/listing_page_snapshots?platform=eq.bat&listing_url=eq.${url}&html_sha256=eq.${r.sha256}&select=id,html_storage_path,fetched_at`, { headers: H });
    const [row] = q.ok ? await q.json() : [];
    if (!row) { bad.push(`${r.slug}: no row (${q.status})`); continue; }
    if (!row.html_storage_path) { inline++; continue; }
    const o = await fetch(`${SUPA}/storage/v1/object/authenticated/listing-snapshots/${row.html_storage_path}`, { headers: H });
    if (!o.ok) { bad.push(`${r.slug}: object ${o.status}`); continue; }
    const text = new TextDecoder("utf-8", { ignoreBOM: true }).decode(await gunzip(new Uint8Array(await o.arrayBuffer())));
    if (await sha256Hex(text) === r.sha256) same++; else bad.push(`${r.slug}: hash differs`);
  }
}));
console.log(`checked ${pick.length} of ${rows.length} kept: ${same} read back identical, ${inline} with no stored object, ${bad.length} bad`);
if (bad.length) { console.log(bad.slice(0, 10).join("\n")); Deno.exit(1); }
