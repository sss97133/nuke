#!/usr/bin/env node
// migration-needs-transaction: refuses an added migration that uses, outside BEGIN ... COMMIT, a statement that only
// works inside a transaction.
//
// Why: supabase-deploy.yml runs each file with `psql -f`, so a file without its own BEGIN commits after every statement.
// 2026-12-30: 20261230101500_gmc_truck_vin_layouts_1967_71.sql (#5697) made its working table ON COMMIT DROP without
// BEGIN. Every pull request check was green, because none of them ran the file, and deploy run 52699829515 stopped at the
// next statement with `relation "_gmc_rule" does not exist`. Of the 3,952 migrations that day it was the only one with
// that shape; 23 others set a timeout with SET LOCAL that held for no statement.
//
// Outside a transaction:
//   CREATE TEMP TABLE ... ON COMMIT DROP | DELETE ROWS   the table, or its rows, are gone at the next statement
//   LOCK TABLE, SAVEPOINT, DECLARE ... CURSOR            Postgres refuses the statement
//   SET LOCAL, SET TRANSACTION                           a warning; the setting holds for no statement
// Function and DO bodies are not read: each runs in one transaction. An exception names its kind (first column below):
//   -- guardrail-allow(needs-transaction): <kind>: <reason of 12+ characters>
//
// Exits 1 with one line per statement, 2 when no base revision is found.
//   node scripts/guardrails/migration-needs-transaction.mjs [--base <rev> | --files a.sql b.sql] [--json]
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { addedMigrations, allowMarkers, splitStatements } from "./no-raw-testimony-insert.mjs";

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..");

const NEEDS = [
  ["temp_table", /^create (?:global |local )?temp(?:orary)? table\b.*\bon commit (?:drop|delete rows)\b/i, "is gone at the next statement"],
  ["lock", /^lock\b/i, "is refused"],
  ["savepoint", /^(?:savepoint|release|rollback(?: work| transaction)? to)\b/i, "is refused"],
  ["cursor", /^declare\b(?!.*\bwith hold\b).*\bcursor\b/i, "is refused"],
  ["set", /^set (?:local|transaction)\b/i, "holds for no statement"],
];
const NOISE = /--[^\n]*|\/\*[\s\S]*?\*\/|'(?:[^']|'')*'|\$([A-Za-z_]\w*)?\$[\s\S]*?\$\1\$/g;

// psql's own lines are not SQL. \gset and its kin end a statement the way a semicolon does; \if, \else and \endif stand
// between two, and read as the start of the next one they hid its BEGIN. Same length, so line numbers hold.
const PSQL_ENDS = /\\g(?:set|exec|desc|x)?(?=[ \t]|$)[^\n]*/gm, PSQL_LINE = /^[ \t]*\\[a-z!?][^\n]*/gm;
const withoutPsql = (sql) => sql.replace(PSQL_ENDS, (m) => ";".padEnd(m.length)).replace(PSQL_LINE, (m) => " ".repeat(m.length));

// A statement on one line, without its comments, literals and quoted bodies.
const bare = (text) => text.replace(NOISE, (m) => (/^(?:--|\/\*)/.test(m) ? " " : "''")).replace(/\s+/g, " ").trim();

export function violations(sql) {
  const allowed = allowMarkers(sql).get("needs-transaction") || new Set();
  const out = [];
  let open = false, atomic = false;
  for (const { text, start } of splitStatements(withoutPsql(sql))) {
    const s = bare(text);
    if (atomic) { atomic = !/^end\b/i.test(s); continue; } // CREATE FUNCTION ... BEGIN ATOMIC ...; ...; END
    if (/^create\b.*\bbegin atomic\b/i.test(s)) { atomic = !/\bend$/i.test(s); continue; }
    if (/^(?:begin|start transaction)\b/i.test(s)) { open = true; continue; }
    if (/^(?:commit|end|abort|rollback)\b(?!(?: work| transaction)? to\b)/i.test(s)) { open = /\band chain\b/i.test(s); continue; }
    if (open) continue;
    for (const [kind, re, effect] of NEEDS) {
      if (!re.test(s) || allowed.has(kind)) continue;
      const lead = /^(?:\s|--[^\n]*|\/\*[\s\S]*?\*\/)*/.exec(text)[0].length;
      out.push({ line: sql.slice(0, start + lead).split("\n").length, kind, effect, statement: s.slice(0, 110) });
    }
  }
  return out;
}

function main(argv) {
  const files = addedMigrations(argv);
  if (!files) { console.error("migration-needs-transaction: could not find the base revision (fetch origin/main, or pass --base <rev>)"); process.exit(2); }
  const hits = files.flatMap((f) => violations(fs.readFileSync(path.isAbsolute(f) ? f : path.join(REPO, f), "utf8")).map((v) => ({ file: f, ...v })));
  if (argv.includes("--json")) { console.log(JSON.stringify({ files: files.length, hits }, null, 2)); process.exit(hits.length ? 1 : 0); }
  for (const h of hits) console.log(`FAIL  ${h.file}:${h.line}  outside a transaction this ${h.effect}: ${h.statement}`);
  if (hits.length) { console.log("The deploy runs a migration one statement at a time: put BEGIN; before the first such statement and COMMIT; after the last one that needs it."); process.exit(1); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main(process.argv.slice(2));
