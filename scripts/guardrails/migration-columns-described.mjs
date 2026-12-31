#!/usr/bin/env node
// migration-columns-described: refuses an added migration that creates a column without saying what it holds.
//
// Why: on 2026-12-30 a day of writing descriptions filled 174 blank columns while 24 new blank ones arrived from other
// pull requests, and 38,845 stayed blank. A column is cheapest to describe in the file that makes it.
//
// Read: CREATE TABLE (plain columns) and ALTER TABLE ... ADD COLUMN, against COMMENT ON COLUMN in the same file.
// Not read: temp tables, PARTITION OF, CREATE TABLE AS, tables in a schema outside SCHEMAS, function and DO bodies.
// Migrations numbered before FROM are left alone, so pull requests already open keep their result.
// An exception names the column or the whole table:
//   -- guardrail-allow(columns-described): <table>[.<column>]: <reason of 12+ characters>
//
// Exits 1 with one line per column, 2 when no base revision is found.
//   node scripts/guardrails/migration-columns-described.mjs [--base <rev> | --files a.sql b.sql] [--json]
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { addedMigrations, allowMarkers, splitStatements } from "./no-raw-testimony-insert.mjs";

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");
export const FROM = "20270101000000";
const SCHEMAS = new Set(["public", "island", "lofficiel", "private", "ui_registry"]);

const NOISE = /--[^\n]*|\/\*[\s\S]*?\*\/|'(?:[^']|'')*'|\$([A-Za-z_]\w*)?\$[\s\S]*?\$\1\$/g;
const bare = (t) => t.replace(NOISE, (m) => (/^(?:--|\/\*)/.test(m) ? " " : m === "''" ? "''" : "'x'")).replace(/\s+/g, " ").trim();
const ID = '(?:"[^"]+"|[A-Za-z_][\\w$]*)';
const unquote = (s) => (s.startsWith('"') ? s.slice(1, -1) : s.toLowerCase());
const NAME = `(${ID}(?: ?\\. ?${ID})?)`;
const CREATE = new RegExp(`^create (?:unlogged )?table (?:if not exists )?${NAME} ?\\(`, "i");
const ALTER = new RegExp(`^alter table (?:if exists )?(?:only )?${NAME} `, "i");
const COMMENT = new RegExp(`^comment on column (${ID}(?: ?\\. ?${ID}){1,2}) is (.*)$`, "i");
const CONSTRAINT = /^(?:constraint|primary key|foreign key|unique|check|exclude|like)\b/i;
const parts = (name) => (name.match(new RegExp(ID, "g")) || []).map(unquote);
const table = (p) => (p.length === 1 ? `public.${p[0]}` : p.join("."));

// Split on commas that sit outside parentheses.
function items(s) {
  const out = []; let depth = 0, from = 0;
  for (let i = 0; i < s.length; i++) {
    if (s[i] === "(") depth++;
    else if (s[i] === ")") depth--;
    else if (s[i] === "," && depth === 0) { out.push(s.slice(from, i)); from = i + 1; }
  }
  return [...out, s.slice(from)].map((x) => x.trim()).filter(Boolean);
}
// The text inside the parenthesis that opens at `at`.
function inside(s, at) {
  let depth = 0;
  for (let i = at; i < s.length; i++) {
    if (s[i] === "(") depth++;
    else if (s[i] === ")" && --depth === 0) return s.slice(at + 1, i);
  }
  return s.slice(at + 1);
}

export function violations(sql) {
  const allowed = allowMarkers(sql).get("columns-described") || new Set();
  const made = new Map(), said = new Set();
  const add = (t, col, line) => { const k = `${t}.${col}`; if (SCHEMAS.has(t.split(".")[0]) && !made.has(k)) made.set(k, { line, table: t, column: col }); };
  for (const { text, start } of splitStatements(sql)) {
    const s = bare(text);
    const lead = /^(?:\s|--[^\n]*|\/\*[\s\S]*?\*\/)*/.exec(text)[0].length;
    const line = sql.slice(0, start + lead).split("\n").length;
    let m;
    if ((m = CREATE.exec(s))) {
      const t = table(parts(m[1]));
      for (const it of items(inside(s, m[0].length - 1))) {
        if (CONSTRAINT.test(it)) continue;
        const col = new RegExp(`^${ID}`).exec(it);
        if (col) add(t, unquote(col[0]), line);
      }
    } else if ((m = ALTER.exec(s))) {
      const t = table(parts(m[1]));
      for (const it of items(s.slice(m[0].length))) {
        const col = new RegExp(`^add (?:column )?(?:if not exists )?(${ID})`, "i").exec(it);
        if (col && !CONSTRAINT.test(it.replace(/^add /i, ""))) add(t, unquote(col[1]), line);
      }
    } else if ((m = COMMENT.exec(s))) {
      const p = parts(m[1]), col = p.pop();
      if (!/^(?:null|'')$/i.test(m[2].trim())) said.add(`${table(p)}.${col}`);
    }
  }
  const short = (k) => k.replace(/^public\./, "");
  return [...made].filter(([k, v]) => !said.has(k) && ![k, short(k), v.table, short(v.table)].some((n) => allowed.has(n))).map(([, v]) => v);
}

export const inScope = (file) => { const v = /^(\d{14})_/.exec(path.basename(file)); return !v || v[1] >= FROM; };

function main(argv) {
  const files = addedMigrations(argv);
  if (!files) { console.error("migration-columns-described: could not find the base revision (fetch origin/main, or pass --base <rev>)"); process.exit(2); }
  const hits = files.filter(inScope).flatMap((f) => violations(fs.readFileSync(path.isAbsolute(f) ? f : path.join(REPO, f), "utf8")).map((v) => ({ file: f, ...v })));
  if (argv.includes("--json")) { console.log(JSON.stringify({ files: files.length, hits }, null, 2)); process.exit(hits.length ? 1 : 0); }
  for (const h of hits) console.log(`FAIL  ${h.file}:${h.line}  ${h.table}.${h.column} has no description`);
  if (hits.length) { console.log("Add COMMENT ON COLUMN <table>.<column> IS '<what one value means, who writes it, what blank means>'; to the same migration."); process.exit(1); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main(process.argv.slice(2));
