// Rule evaluation. Mirrors ui_registry.violating_controls() in the migration (same fields, same semantics);
// scripts/ui-registry/registry.test.mjs keeps the two in sync (seed rows are generated from rules.json).
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

export function loadRules(path = fileURLToPath(new URL('./rules.json', import.meta.url))) {
  return JSON.parse(fs.readFileSync(path, 'utf8'));
}

// A control violates a rule when the rule is for its role, no exception names its file, and any of:
//  - its style is not in allowed_styles (an empty list means no style is allowed for this role),
//  - it has a label (a literal string) and allowed_labels is set and the label is not in it,
//  - it has a symbol and allowed_symbols is set and the symbol is not in it.
export function violationsFor(control, rules) {
  const out = [];
  for (const r of rules) {
    if (r.role !== control.role) continue;
    if ((r.exceptions || []).some(e => control.file === e.file || control.file.endsWith('/' + e.file))) continue;
    const why = [];
    if (r.allowed_styles && !r.allowed_styles.includes(control.style)) why.push(`style '${control.style}' is not one of [${r.allowed_styles.join(', ')}] (canonical '${r.canonical_style}')`);
    if (r.allowed_labels && control.label && !r.allowed_labels.includes(control.label)) why.push(`label '${control.label}' is not one of [${r.allowed_labels.join(', ')}]`);
    if (r.allowed_symbols && control.symbol && !r.allowed_symbols.includes(control.symbol)) why.push(`symbol '${control.symbol}' is not one of [${r.allowed_symbols.join(', ')}]`);
    if (why.length) out.push({ rule_id: r.id, severity: r.severity, reason: why.join('; ') });
  }
  return out;
}

export function sqlQuote(s) { return s === null || s === undefined ? 'NULL' : `'${String(s).replace(/'/g, "''")}'`; }
const arr = (a) => (a === null || a === undefined ? 'NULL' : `ARRAY[${a.map(sqlQuote).join(', ')}]::text[]`);

// The INSERT that seeds ui_registry.rules; the migration embeds exactly this text between its SEED markers.
export function rulesSeedSql(rules) {
  const rows = rules.map(r => `  (${[sqlQuote(r.id), sqlQuote(r.role), sqlQuote(r.canonical_style), arr(r.allowed_styles), arr(r.allowed_labels), arr(r.allowed_symbols),
    `${sqlQuote(JSON.stringify(r.exceptions || []))}::jsonb`, sqlQuote(r.severity), sqlQuote(r.rationale)].join(', ')})`);
  return `INSERT INTO ui_registry.rules (id, role, canonical_style, allowed_styles, allowed_labels, allowed_symbols, exceptions, severity, rationale) VALUES\n${rows.join(',\n')}\nON CONFLICT (id) DO NOTHING;`;
}
