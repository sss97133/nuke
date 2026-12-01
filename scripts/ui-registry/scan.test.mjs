// Contract for scripts/ui-registry/swift-scan.mjs and rules.mjs, against the Swift snippets in ./fixtures.
//   node --test scripts/ui-registry/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';
import { maskSwift, measure, scanSwift } from './swift-scan.mjs';
import { loadRules, violationsFor, rulesSeedSql } from './rules.mjs';

const fx = (n) => fs.readFileSync(fileURLToPath(new URL(`./fixtures/${n}`, import.meta.url)), 'utf8');
const scan = (n) => scanSwift(fx(n), `apps/nuke-capture-ios/Sources/NukeCapture/${n}`);
const pick = (rows, f) => rows.filter(f);

test('masking blanks comments and string contents but keeps offsets and quotes', () => {
  const src = 'let a = "Button(\\"x\\")" // Button("y")\nButton("z") { }';
  const m = maskSwift(src);
  assert.equal(m.length, src.length);
  assert.ok(!/Button\(\s*\\?"x/.test(m.split('\n')[0]));
  assert.ok(m.split('\n')[1].startsWith('Button("'));
  assert.ok(!m.includes('y'));
});

test('string interpolation does not break bracket matching', () => {
  const src = 'Button("a \\(foo(1)) }") { act() }\nText("n")';
  const m = maskSwift(src);
  const { core } = measure(m, 0);
  assert.equal(src.slice(0, core), 'Button("a \\(foo(1)) }") { act() }');
});

test('measure separates a call from the modifier chain after it', () => {
  const m = maskSwift('Button { a() } label: { Text("x") }\n  .buttonStyle(.plain)\n  .padding()\nText("next")');
  const { core, chain } = measure(m, 0);
  assert.equal(m.slice(core, chain).trim().replace(/\s+/g, ' '), '.buttonStyle(.plain) .padding()');
  assert.ok(!m.slice(0, chain).includes('next'));
});

test('close buttons: placement, label and symbol give the style; comments and strings give no rows', () => {
  const rows = pick(scan('close.swift'), r => r.role === 'close');
  const styles = rows.map(r => `${r.label || r.symbol}:${r.style}`).sort();
  assert.deepEqual(styles, [
    'Done / Cancel:cancel_done_swap', 'Close:close_text', 'Done:done_leading', 'Done:done_trailing', 'Done:done_trailing',
    'xmark:xmark_custom', 'xmark:xmark_glass',
  ].sort());
  assert.equal(pick(scan('close.swift'), r => r.kind === 'Button').length, 8, 'no row for the comment or the string');
  const clear = scan('close.swift').find(r => r.symbol === 'xmark.circle.fill' && r.role !== 'close');
  assert.equal(clear.role, 'action', 'an xmark that clears a selection is not a close');
});

test('a trailing-toolbar xmark counts as glass, an overlay xmark does not', () => {
  const rows = scan('close.swift').filter(r => r.symbol === 'xmark');
  assert.deepEqual(rows.map(r => [r.style, r.placement]).sort(), [['xmark_custom', null], ['xmark_glass', 'topBarTrailing']]);
});

test('open vehicle: push, default-stack push, sheet, cover', () => {
  const rows = scan('vehicle.swift').filter(r => r.role === 'open_vehicle');
  assert.deepEqual(rows.map(r => r.style), ['push', 'push_embedded', 'push', 'sheet', 'fullScreenCover']);
});

test('misc roles and styles', () => {
  const rows = scan('misc.swift');
  const by = (f) => rows.filter(f).map(r => `${r.label || r.symbol || r.kind}:${r.style}`);
  assert.deepEqual(by(r => r.role === 'filter'), ['Lens:segmented', 'slider.horizontal.3:filter_sheet', 'line.3.horizontal.decrease.circle:menu']);
  assert.deepEqual(by(r => r.role === 'retry'), ['Retry:borderedProminent', 'Try again:NukePrimaryButtonStyle', 'Try again:NukePrimaryButtonStyle']);
  assert.deepEqual(by(r => r.role === 'sign_in'), ['Sign In:plain', 'person.circle:icon_person']);
  assert.deepEqual(by(r => r.role === 'primary'), ['Continue:borderedProminent']);
  assert.deepEqual(by(r => r.role === 'share'), ['Share:ShareLink', 'square.and.arrow.up:button', 'UIActivityViewController:UIActivityViewController']);
  assert.deepEqual(by(r => r.role === 'refresh'), ['Refresh:button', 'refreshable:pull']);
  assert.deepEqual(by(r => r.role === 'back'), ['chevron.left:custom_back', 'backHidden:hidden_system_back']);
  assert.deepEqual(by(r => r.role === 'page_indicator'), ['tabViewPage:system_dots', 'tabViewPage:hidden']);
  assert.deepEqual(by(r => r.role === 'swipe'), ['swipeActions:trailing']);
  assert.deepEqual(by(r => r.role === 'confirm'), ['alert:alert']);
  assert.deepEqual(by(r => r.role === 'gesture'), ['DragGesture:drag']);
  assert.ok(rows.some(r => r.role === 'menu' && r.style === 'contextMenu'));
  assert.equal(rows.filter(r => r.role === 'form').length, 1, 'a Picker with no lens/filter hint is a form field');
});

test('rows carry file, line range and a stable key that survives a line move', () => {
  const a = scan('misc.swift'); const shifted = scanSwift('\n\n\n' + fx('misc.swift'), a[0].file);
  assert.equal(shifted[0].line, a[0].line + 3);
  assert.deepEqual(shifted.map(r => r.control_key), a.map(r => r.control_key));
  for (const r of a) { assert.ok(r.line >= 1 && r.end_line >= r.line); assert.equal(r.screen, 'misc'); }
  assert.equal(new Set(a.map(r => r.control_key)).size, a.length, 'keys are unique within a file');
});

test('rules: violations name the rule and why; exceptions exempt a file', () => {
  const rules = loadRules();
  const c = (o) => ({ file: 'apps/x/Sources/NukeCapture/A.swift', label: null, symbol: null, ...o });
  assert.deepEqual(violationsFor(c({ role: 'close', style: 'done_trailing' }), rules), []);
  assert.equal(violationsFor(c({ role: 'close', style: 'done_leading' }), rules)[0].rule_id, 'close-style');
  assert.match(violationsFor(c({ role: 'retry', style: 'NukePrimaryButtonStyle', label: 'Retry' }), rules)[0].reason, /label 'Retry'/);
  assert.equal(violationsFor(c({ role: 'back', style: 'custom_back' }), rules).length, 1);
  assert.deepEqual(violationsFor(c({ role: 'back', style: 'custom_back', file: 'apps/x/Sources/NukeCapture/LedgerMap.swift' }), rules), [], 'the Ledger map back chevron is the named exception');
  assert.equal(violationsFor(c({ role: 'back', style: 'custom_back', file: 'apps/x/Sources/NukeCapture/NotLedgerMap.swift' }), rules).length, 1, 'exceptions match whole path segments');
  assert.deepEqual(violationsFor(c({ role: 'action', style: 'anything' }), rules), [], 'neutral roles have no rule');
});

test('every rule is well formed and its canonical style is allowed (back: none)', () => {
  const rules = loadRules(); const ids = new Set();
  for (const r of rules) {
    assert.ok(!ids.has(r.id)); ids.add(r.id);
    assert.match(r.id, /^[a-z0-9][a-z0-9-]*$/); assert.match(r.role, /^[a-z][a-z_]*$/);
    assert.ok(['error', 'warn', 'info'].includes(r.severity)); assert.ok(r.rationale.length > 40);
    if (r.role !== 'back') assert.ok(r.allowed_styles.includes(r.canonical_style), r.id);
    for (const e of r.exceptions) assert.ok(e.file && e.reason, `${r.id} exception needs file and reason`);
  }
  for (const role of ['close', 'open_vehicle', 'filter', 'primary', 'retry', 'share', 'refresh', 'sign_in', 'page_indicator', 'back']) assert.ok(rules.some(r => r.role === role), role);
});

test('the migration seeds exactly the rules in rules.json', () => {
  const sql = fs.readFileSync(fileURLToPath(new URL('../../supabase/migrations/20261201220000_ui_control_registry.sql', import.meta.url)), 'utf8');
  const seed = /-- SEED BEGIN[^\n]*\n([\s\S]*?)\n-- SEED END/.exec(sql)[1];
  assert.equal(seed, rulesSeedSql(loadRules()), 'run: node scripts/ui-registry/scan.mjs --rules-sql and paste it between the SEED markers');
});

test('the rollback drops only the ui_registry schema', () => {
  const sql = fs.readFileSync(fileURLToPath(new URL('../../supabase/rollbacks/20261201220000_ui_control_registry_rollback.sql', import.meta.url)), 'utf8');
  const stmts = sql.split('\n').filter(l => !l.startsWith('--') && l.trim() && !/^(BEGIN|COMMIT|SET LOCAL)/.test(l));
  assert.deepEqual(stmts, ['DROP SCHEMA IF EXISTS ui_registry CASCADE;']);
});

test('--changed scans only the files git says changed and flags the lines the change adds', async () => {
  const { execFileSync } = await import('node:child_process');
  const os = await import('node:os'); const path = await import('node:path');
  const { main, SOURCES_REL } = await import('./scan.mjs');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ui-reg-'));
  const g = (...a) => execFileSync('git', a, { cwd: root, stdio: 'pipe' });
  g('init', '-q', '-b', 'main'); g('config', 'user.email', 't@t'); g('config', 'user.name', 't');
  const dir = path.join(root, SOURCES_REL); fs.mkdirSync(dir, { recursive: true });
  const old = 'struct A: View { var body: some View { Button("Retry") { } } }\n';
  fs.writeFileSync(path.join(dir, 'Old.swift'), old); fs.writeFileSync(path.join(dir, 'Other.swift'), old);
  g('add', '.'); g('commit', '-qm', 'base'); g('branch', 'base');
  g('checkout', '-qb', 'feature');
  fs.writeFileSync(path.join(dir, 'Old.swift'), old + 'struct B: View { var body: some View { Button { dismiss() } label: { Image(systemName: "xmark") } } }\n');
  g('commit', '-qam', 'change');
  const lines = []; const log = console.log; console.log = (...a) => lines.push(a.join(' '));
  try { assert.equal(main(['--changed', '--base', 'base', '--root', root]), 0); } finally { console.log = log; }
  const out = lines.join('\n');
  assert.match(out, /scanned 1 Swift file\(s\), 2 controls, 2 rule violation\(s\) \(1 on lines this change adds\)/);
  assert.match(out, /On lines this change adds[\s\S]*Old\.swift:2 close-style/);
  assert.match(out, /Already present[\s\S]*Old\.swift:1 retry-label-style/);
  assert.ok(!out.includes('Other.swift'), 'an untouched file is not scanned');
  g('checkout', '-q', 'main');
  assert.equal(main(['--changed', '--base', 'base', '--root', root, '--strict']), 0, 'nothing on added lines: strict passes');
  fs.rmSync(root, { recursive: true, force: true });
});
