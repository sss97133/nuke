#!/usr/bin/env node
/**
 * GUARDRAIL: no-direct-firecrawl
 *
 * Firecrawl is paid by the credit under one monthly cap. supabase/functions/_shared/firecrawl.ts asks the allowance before a
 * scrape and logs it in firecrawl_spend_log. This fails when any other file under supabase/functions names Firecrawl's API
 * host or loads its SDK. The balance endpoint (/team/credit-usage) costs nothing and is allowed.
 *
 * KNOWN holds the files that still call it directly. All of them use /v1/scrape, which Firecrawl removed (HTTP 410
 * ENDPOINT_REMOVED, seen 2026-12-18 and 2026-12-29), so today they spend nothing and get nothing. The list only shrinks: a file
 * that no longer calls directly must leave it, one more call in a listed file fails, and so does a listed file on another address.
 *
 * Test files and fixtures are exempt: they mock the provider. Comments are not.
 *
 * Usage:  node scripts/guardrails/no-direct-firecrawl.mjs
 */
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const FN_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../supabase/functions");
export const DOOR = "_shared/firecrawl.ts";
const REMOVED = "https://api.firecrawl.dev/v1/scrape";

export const KNOWN = {
  "_shared/batFetcher.ts": 1,
  "_shared/batFirecrawlMapper.ts": 1,
  "create-org-from-url/index.ts": 1,
  "discover-organization-full/index.ts": 2,
  "extract-bat-profile-vehicles/index.ts": 2,
  "extract-facebook-marketplace/index.ts": 1,
  "extract-premium-auction/index.ts": 1,
  "extract-specialty-builder/index.ts": 1,
  "import-classic-auction/index.ts": 1,
  "scrape-vehicle/index.ts": 2,
};

/** Line numbers and texts in one source that reach Firecrawl past the door. */
export function scanText(rel, text) {
  if (rel === DOOR) return [];
  return text.split("\n").map((line, i) => ({ line: i + 1, text: line.trim() }))
    .filter(({ text: t }) => /\bfirecrawl\.dev\b(?!\/v\d+\/team\/credit-usage)|firecrawl-js|\bFirecrawlApp\b/i.test(t));
}

/** True when every address in the line is the removed one, whole. */
const onlyRemoved = (line) => {
  const urls = line.match(/https?:\/\/[^\s"'`)]+/g) ?? [];
  return urls.length > 0 && urls.every((u) => u === REMOVED);
};

/** Everything wrong in a set of {rel, text} files, as printable lines. */
export function check(files, known = KNOWN) {
  const out = [], left = new Map(Object.entries(known));
  for (const { rel, text } of files) {
    const hits = scanText(rel, text), allowed = left.get(rel) ?? 0;
    left.delete(rel);
    if (hits.length > allowed) for (const h of hits) out.push(`${rel}:${h.line}: calls Firecrawl past ${DOOR}: ${h.text.slice(0, 120)}`);
    else if (hits.length < allowed) out.push(`${rel}: KNOWN says ${allowed}, found ${hits.length}; lower the number or remove the entry`);
    else for (const h of hits) if (!onlyRemoved(h.text)) out.push(`${rel}:${h.line}: a listed file must not move to a working address; use firecrawlScrape`);
  }
  for (const [rel] of left) out.push(`${rel}: listed in KNOWN but there is no such file`);
  return out;
}

function* walk(dir) {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    if (e.name === "node_modules" || e.name === "fixtures") continue;
    const full = path.join(dir, e.name);
    if (e.isDirectory()) yield* walk(full);
    else if (/\.([cm]?[jt]s|tsx)$/.test(e.name) && !/[._]test\.[cm]?[jt]sx?$/.test(e.name)) yield { rel: path.relative(FN_DIR, full), text: readFileSync(full, "utf8") };
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const bad = check(walk(FN_DIR));
  if (bad.length) {
    console.error(`no-direct-firecrawl: ${bad.length} problem(s). Use firecrawlScrape or firecrawlMap from ${DOOR}.\n${bad.join("\n")}`);
    process.exit(1);
  }
  console.log(`no-direct-firecrawl: clean, ${Object.keys(KNOWN).length} files with a removed address left to move`);
}
