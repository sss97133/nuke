#!/usr/bin/env node
// Reads a PR body and finds its "Serves the brief:" and "Learned for the brief:" lines (docs/PRODUCT_BRIEF.md).
//   node scripts/ci/brief-learning.mjs check            # PR_BODY in env; prints ::warning:: lines, always exits 0
//   node scripts/ci/brief-learning.mjs append <file>    # PR_BODY, PR_NUMBER, MERGED_AT in env; appends one entry
// The PR body is untrusted input: it is read from the environment and never interpolated into a shell.
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

const PLACEHOLDER = /^(?:n\/?a|none|nothing|no|-+|_+|\.+|tbd|todo|\?+)\.?$/i;
const MAX = 400;

function clean(v) {
  return v.replace(/`{3,}/g, '').replace(/\s+/g, ' ').trim().replace(/^[*_]+|[*_]+$/g, '').trim();
}

// Returns the text after `label:` on its line (or on the next non-empty line when the label line is bare), or ''.
export function field(body, label) {
  let text = String(body ?? '').replace(/\r\n?/g, '\n');
  for (let prev = null; prev !== text;) { prev = text; text = text.replace(/<!--[\s\S]*?-->/g, ''); }
  text = text.replace(/<!--[\s\S]*$/, '').replace(/<!--|-->/g, '');
  const lines = text.split('\n');
  const esc = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const re = new RegExp(`^\\s*(?:[-*>]\\s*)*(?:\\*\\*|__)?${esc}\\s*:?\\s*(?:\\*\\*|__)?\\s*:?\\s*(.*)$`, 'i');
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i].match(re);
    if (!m) continue;
    let v = clean(m[1]);
    if (!v) {
      const next = lines.slice(i + 1).find((l) => l.trim() !== '');
      if (next && !/^\s*(?:[-*>]\s*)*(?:\*\*|__)?[A-Za-z ]{3,40}:/.test(next) && !/^\s*#/.test(next)) v = clean(next);
    }
    if (PLACEHOLDER.test(v) || /^<[^>]*>$/.test(v)) return '';
    return v.length > MAX ? `${v.slice(0, MAX - 1)}…` : v;
  }
  return '';
}

export function entry({ learned, number, mergedAt }) {
  const day = /^\d{4}-\d{2}-\d{2}/.test(mergedAt ?? '') ? mergedAt.slice(0, 10) : new Date().toISOString().slice(0, 10);
  return `- ${day} #${number}: ${learned}`;
}

// Adds the entry under "## Log" unless that PR already has one. Returns the new text, or null when unchanged.
export function appendEntry(doc, line, number) {
  if (new RegExp(`^- \\d{4}-\\d{2}-\\d{2} #${number}:`, 'm').test(doc)) return null;
  const base = doc.endsWith('\n') ? doc : `${doc}\n`;
  if (!/^## Log\s*$/m.test(base)) return `${base}\n## Log\n\n${line}\n`;
  return `${base}${line}\n`;
}

function main(argv) {
  const [cmd, file] = argv;
  const body = process.env.PR_BODY ?? '';
  if (cmd === 'check') {
    for (const label of ['Serves the brief', 'Learned for the brief']) {
      if (!field(body, label)) console.log(`::warning title=Product brief::PR body has no '${label}:' line (docs/PRODUCT_BRIEF.md). Add one sentence.`);
    }
    return 0;
  }
  if (cmd === 'append') {
    const number = String(process.env.PR_NUMBER ?? '').replace(/\D/g, '');
    if (!number || !file) { console.error('need PR_NUMBER and a file'); return 2; }
    const learned = field(body, 'Learned for the brief');
    if (!learned) { console.log(`#${number} has no 'Learned for the brief:' line; nothing to fold back`); return 0; }
    const doc = fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '# Learnings for the product brief\n\n## Log\n';
    const next = appendEntry(doc, entry({ learned, number, mergedAt: process.env.MERGED_AT }), number);
    if (next === null) { console.log(`#${number} is already in ${file}`); return 0; }
    fs.writeFileSync(file, next);
    console.log(`appended #${number} to ${file}`);
    return 0;
  }
  console.error('usage: brief-learning.mjs check | append <file>');
  return 2;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) process.exit(main(process.argv.slice(2)));
