#!/usr/bin/env node
/**
 * Thread evidence relay: lands evidence from the operator's Messages threads and call history onto the vehicle a thread
 * is about, privately. One bounded, incremental run; launchd runs it every 5 minutes (ag.nuke.thread-evidence-relay,
 * through launchd-entry.mjs so node is the process macOS Full Disk Access is checked against).
 *
 *   cd ~/nuke && dotenvx run -q -- node scripts/thread-relay/relay.mjs [--dry-run]
 *
 * Env: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, THREAD_RELAY_OPERATOR_USER_ID (the Nuke user whose Mac this is),
 *      THREAD_RELAY_TZ (zone for EXIF wall-clock times, default America/Los_Angeles), THREAD_RELAY_LAUNCHED_BY.
 *
 * What it does (rules: thread_relay_rules; tables and writers: migration 20261202221500_thread_evidence_relay.sql):
 *   1. Link. Reads one-to-one threads newer than its cursor and matches them, on this Mac, against the names of the
 *      operator's candidate vehicles (thread_relay_vocab_v1). A thread that names none never leaves the machine. A match
 *      is proposed with its basis (thread_relay_propose_link_v1); the database decides linked or review from the rule row.
 *   2. Land, for linked threads only. The counterparty's photos go to the private user-documents bucket and land as
 *      sensitive, URL-less vehicle_images rows (thread_relay_land_image_v1). The counterparty's words in a session about
 *      the car land verbatim as private contributor_answer observations through ingest-observation. A message naming
 *      another vehicle, a personal message, a reaction or the operator's own message lands nothing (ledger row only).
 *   3. Calls on a linked handle land in thread_calls (thread_relay_record_call_v1).
 * The 2026-05-30 rules hold: only linked threads, texts never public, attributedBody decoded by grammar (lib.mjs), and
 * nothing reaches a public reader (sensitive + no URL + kind outside observation_is_public).
 * Logs carry counts and ids only: never a handle, a name or message text.
 */
import { DatabaseSync } from 'node:sqlite';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs';
import { join } from 'node:path';
import os from 'node:os';
import { messageText, handleKeys, appleDate, exifTakenAt, linkProposals, foreignVehicleMention, anchoredSessions,
  callRow, normalizeForMatch, anyTerm, containsTerm, safeFileName, safeKey } from './lib.mjs';

const DRY = process.argv.includes('--dry-run');
const URL_ = process.env.SUPABASE_URL;
const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
const OPERATOR = process.env.THREAD_RELAY_OPERATOR_USER_ID;
const TZ = process.env.THREAD_RELAY_TZ || 'America/Los_Angeles';
const LAUNCHED_BY = process.env.THREAD_RELAY_LAUNCHED_BY === 'launchd' ? 'launchd' : 'shell';
const HOME = os.homedir();
const CHAT_DB = join(HOME, 'Library/Messages/chat.db');
const CALL_DB = join(HOME, 'Library/Application Support/CallHistoryDB/CallHistory.storedata');
const STATE_DIR = process.env.THREAD_RELAY_STATE_DIR || join(HOME, '.nuke-thread-relay');
const STATE_FILE = join(STATE_DIR, 'state.json');
const FIRST_RUN_DAYS = 30;
// A run stops landing at its budget and closes its run row; the next run carries on (every write is idempotent).
// launchd-entry.mjs kills the child at 290 s, so the budget leaves room to close.
const DEADLINE = Date.now() + Number(process.env.THREAD_RELAY_BUDGET_MS ?? 200000);
const outOfTime = () => Date.now() > DEADLINE;

if (!URL_ || !KEY || !/^[0-9a-f-]{36}$/.test(OPERATOR ?? '')) {
  console.error('thread-relay: needs SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY and THREAD_RELAY_OPERATOR_USER_ID');
  process.exit(2);
}
const headers = { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json' };
async function rpc(name, args) {
  const r = await fetch(`${URL_}/rest/v1/rpc/${name}`, { method: 'POST', headers, body: JSON.stringify(args ?? {}) });
  const body = await r.text();
  if (!r.ok) throw new Error(`rpc ${name} ${r.status}: ${body.slice(0, 200)}`);
  return body ? JSON.parse(body) : null;
}
async function ingestObservation(payload) {
  const r = await fetch(`${URL_}/functions/v1/ingest-observation`, { method: 'POST', headers, body: JSON.stringify(payload) });
  const body = await r.json().catch(() => ({}));
  if (!r.ok || !body.observation_id) throw new Error(`ingest-observation ${r.status}: ${String(body.error ?? '').slice(0, 200)}`);
  return body.observation_id;
}
async function upload(path, bytes, mime) {
  const r = await fetch(`${URL_}/storage/v1/object/${path}`, {
    method: 'POST', headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Content-Type': mime, 'x-upsert': 'false' }, body: bytes });
  if (r.ok) return;
  const t = await r.text();
  if (r.status === 409 || /already exists|Duplicate/i.test(t)) return; // a re-run of the same sha256 path
  throw new Error(`storage ${r.status}: ${t.slice(0, 200)}`);
}

function openReadOnly(path) {
  try { return new DatabaseSync(path, { readOnly: true }); }
  catch (e) { const err = new Error(`fda_denied: ${path.split('/').slice(-2).join('/')}: ${e.message}`); err.fda = true; throw err; }
}
const loadState = () => (existsSync(STATE_FILE) ? JSON.parse(readFileSync(STATE_FILE, 'utf8')) : {});
const saveState = (s) => { mkdirSync(STATE_DIR, { recursive: true, mode: 0o700 }); writeFileSync(STATE_FILE, JSON.stringify(s), { mode: 0o600 }); };
const appleNs = (d) => BigInt(Math.round((d.getTime() - Date.UTC(2001, 0, 1)) * 1e6));

function exif(file) {
  try {
    const [j] = JSON.parse(execFileSync('exiftool', ['-j', '-n', '-DateTimeOriginal', '-OffsetTimeOriginal', '-SubSecTimeOriginal',
      '-GPSLatitude', '-GPSLongitude', '-Make', '-Model', '-LensModel', file], { encoding: 'utf8', timeout: 20000 }));
    const out = {};
    for (const k of ['DateTimeOriginal', 'OffsetTimeOriginal', 'SubSecTimeOriginal', 'Make', 'Model', 'LensModel']) if (j[k] != null) out[k] = String(j[k]);
    if (j.GPSLatitude != null && j.GPSLongitude != null) out.gps = { lat: Number(j.GPSLatitude), lon: Number(j.GPSLongitude) };
    return out;
  } catch { return {}; }
}

async function main() {
  const counts = { scanned: 0, proposals: 0, linked_new: 0, review_new: 0, images: 0, image_dups: 0, testimony: 0,
    review_foreign: 0, skipped: 0, calls: 0, pending_downloads: 0 };
  const runId = DRY ? null : await rpc('thread_relay_run_v1', { p_run_id: null, p_launched_by: LAUNCHED_BY });
  try {
    const chat = openReadOnly(CHAT_DB);
    const calls = openReadOnly(CALL_DB);
    chat.prepare('select 1 from message limit 1').get();
    calls.prepare('select 1 from ZCALLRECORD limit 1').get();
    const rules = await rpc('thread_relay_rules_v1');
    const S = rules.settings;
    const vocab = await rpc('thread_relay_vocab_v1', { p_operator: OPERATOR });

    // Handles: hash every handle once; one-to-one chats only.
    const handleRows = chat.prepare('select ROWID, id from handle').all();
    const keysByRowid = new Map();
    for (const h of handleRows) { const k = handleKeys(h.id); if (k) keysByRowid.set(Number(h.ROWID), k); }
    const oneToOne = new Map(chat.prepare(`select chat_id, min(handle_id) handle_id from chat_handle_join group by chat_id
      having count(*) = 1`).all().map((r) => [Number(r.chat_id), Number(r.handle_id)]));

    // 1. Link: messages past the cursor in one-to-one chats.
    const state = loadState();
    if (state.detect_cursor == null) {
      const since = appleNs(new Date(Date.now() - FIRST_RUN_DAYS * 86400000));
      state.detect_cursor = Number(chat.prepare('select coalesce(max(ROWID), 0) m from message where date < ?').get(since).m);
    }
    const fresh = chat.prepare(`select m.ROWID rowid, m.guid, m.text, m.attributedBody, m.is_from_me, cast(m.date as real) date, cmj.chat_id
      from message m join chat_message_join cmj on cmj.message_id = m.ROWID
      where m.ROWID > ? and m.associated_message_type = 0 and (m.text is not null or m.attributedBody is not null)
      order by m.ROWID limit ?`).all(state.detect_cursor, Number(S.max_detect_messages_per_run ?? 5000)); // matched on this Mac only
    const proposals = new Map();
    for (const m of fresh) {
      counts.scanned++;
      const hid = oneToOne.get(Number(m.chat_id));
      const keys = hid != null ? keysByRowid.get(hid) : null;
      if (!keys) continue;
      const text = messageText(m);
      if (!text) continue;
      const quietNs = appleNs(new Date(appleDate(m.date).getTime() - Number(S.thread_opening_quiet_days ?? 30) * 86400000));
      const opens = Number(chat.prepare(`select count(*) n from chat_message_join c join message p on p.ROWID = c.message_id
        where c.chat_id = ? and p.ROWID < ? and p.date >= ?`).get(m.chat_id, m.rowid, quietNs).n) === 0;
      for (const p of linkProposals(text, vocab, m.is_from_me === 1, opens)) {
        const conf = rules.link_basis[p.basis]?.confidence ?? 0;
        const key = `${keys.sha256}|${p.vehicle_id}`;
        const prev = proposals.get(key);
        if (!prev || conf > prev.conf) proposals.set(key, { ...p, conf, keys, guid: m.guid, rowid: Number(m.rowid), at: appleDate(m.date), from_operator: m.is_from_me === 1 });
      }
    }
    for (const p of proposals.values()) {
      if (outOfTime()) { counts.budget_stop = true; break; }
      counts.proposals++;
      if (DRY) { console.log(`dry-run proposal vehicle=${p.vehicle_id} basis=${p.basis} rowid=${p.rowid}`); continue; }
      const r = await rpc('thread_relay_propose_link_v1', {
        p_operator: OPERATOR, p_handle_sha256: p.keys.sha256, p_identity_sha256s: p.keys.identity, p_vehicle_id: p.vehicle_id,
        p_basis: p.basis, p_valid_from: p.at.toISOString(),
        p_evidence: { message_guid: p.guid, message_rowid: p.rowid, token: p.token, token_kind: p.token_kind, from_operator: p.from_operator } });
      if (r.status === 'linked') counts.linked_new++; else if (r.status === 'review') counts.review_new++;
    }
    if (fresh.length) state.detect_cursor = Number(fresh[fresh.length - 1].rowid);
    if (!DRY) saveState(state);

    // 2. Land, linked threads only.
    const links = (await rpc('thread_relay_links_v1', { p_operator: OPERATOR })).filter((l) => l.status === 'linked');
    const vehicleTerms = rules.vehicle_terms, personalTerms = rules.personal_terms;
    let attachmentBudget = Number(S.max_attachments_per_run ?? 40);
    for (const link of links) {
      const handleIds = [...keysByRowid].filter(([, k]) => k.sha256 === link.handle_sha256).map(([id]) => id);
      const chatIds = [...oneToOne].filter(([, h]) => handleIds.includes(h)).map(([c]) => c);
      if (!chatIds.length) continue;
      const seen = new Set(link.seen_item_keys ?? []);
      // Read from the link's window start, or from the last fully landed message less two session gaps (session context).
      const gapMs = Number(S.session_gap_minutes ?? 120) * 60000;
      const windowStart = new Date(link.valid_from).getTime() - Number(S.lookback_hours_before_link ?? 24) * 3600000;
      const doneAt = state.links?.[link.link_id] ?? 0;
      const from = appleNs(new Date(Math.max(windowStart, doneAt - 2 * gapMs)));
      let doneThrough = doneAt, blocked = false;
      const msgs = chat.prepare(`select m.ROWID rowid, m.guid, m.text, m.attributedBody, m.is_from_me, cast(m.date as real) date,
          m.associated_message_type amt, m.cache_has_attachments att
        from message m join chat_message_join cmj on cmj.message_id = m.ROWID
        where cmj.chat_id in (${chatIds.map(() => '?').join(',')}) and m.date >= ? order by m.ROWID limit ?`)
        .all(...chatIds, from, Number(S.max_messages_per_run ?? 400))
        .map((m) => ({ ...m, rowid: Number(m.rowid), at: appleDate(m.date), body: messageText(m) }));
      const ownTokens = vocab.filter((v) => v.vehicle_id === link.vehicle_id && v.token_kind !== 'listing_url').map((v) => v.token);
      const inSession = anchoredSessions(msgs, Number(S.session_gap_minutes ?? 120), (m) => {
        if (m.amt !== 0) return false;
        if (m.att === 1) return true;
        const n = normalizeForMatch(m.body);
        return !!(anyTerm(n, vehicleTerms) || ownTokens.some((t) => containsTerm(n, t)));
      });
      const attStmt = chat.prepare(`select a.guid, a.filename, a.mime_type, a.transfer_name, a.total_bytes, a.transfer_state
        from message_attachment_join j join attachment a on a.ROWID = j.attachment_id where j.message_id = ?`);
      const record = (key, kind, disposition, at, obs = null, reason = null) => (DRY ? null : rpc('thread_relay_record_item_v1', {
        p_link_id: link.link_id, p_item_key: key, p_item_kind: kind, p_disposition: disposition, p_message_at: at.toISOString(),
        p_observation_id: obs, p_reason: reason }));
      let lastOperatorText = null;
      for (const m of msgs) {
        if (outOfTime()) { counts.budget_stop = true; blocked = true; break; }
        const mkey = `msg:${safeKey(m.guid)}`;
        if (m.is_from_me === 1) {
          if (m.amt === 0 && m.body) lastOperatorText = { text: m.body, guid: m.guid, at: m.at };
          if (!seen.has(mkey)) { await record(mkey, 'text', 'skipped_operator', m.at); counts.skipped++; }
          if (!blocked) doneThrough = Math.max(doneThrough, m.at.getTime());
          continue;
        }
        // Attachments first: a caption's message is only done once its photos are.
        const atts = m.att === 1 ? attStmt.all(m.rowid) : [];
        const landed = [];
        let pending = false;
        for (const a of atts) {
          const akey = `att:${safeKey(a.guid)}`;
          if (seen.has(akey)) { landed.push(a.guid); continue; }
          if (!String(a.mime_type ?? '').startsWith('image/')) { await record(akey, 'attachment', 'skipped_not_image', m.at); counts.skipped++; continue; }
          const file = String(a.filename ?? '').replace(/^~/, HOME);
          if (Number(a.transfer_state) !== 5 || !existsSync(file)) { pending = true; counts.pending_downloads++; continue; }
          if (attachmentBudget-- <= 0) { pending = true; continue; }
          const bytes = readFileSync(file);
          const sha = createHash('sha256').update(bytes).digest('hex');
          const name = safeFileName(a.transfer_name ?? file.split('/').pop());
          const path = `user-documents/${OPERATOR}/thread-relay/${sha}/${name}`;
          const ex = exif(file);
          const taken = exifTakenAt(ex.DateTimeOriginal, ex.OffsetTimeOriginal, TZ);
          if (DRY) { console.log(`dry-run image vehicle=${link.vehicle_id} sha=${sha.slice(0, 12)} taken=${taken?.iso ?? 'unknown'}`); continue; }
          await upload(path, bytes, a.mime_type);
          const r = await rpc('thread_relay_land_image_v1', { p_link_id: link.link_id, p_file: {
            sha256: sha, storage_path: path, attachment_guid: safeKey(a.guid), message_guid: m.guid, mime_type: a.mime_type,
            file_name: name, size_bytes: bytes.length, taken_at: taken?.iso ?? null, taken_at_basis: taken?.basis ?? 'unknown',
            received_at: m.at.toISOString(), exif: ex } });
          if (r.duplicate) counts.image_dups++; else counts.images++;
          landed.push(a.guid);
        }
        if (pending) blocked = true;
        if (!blocked) doneThrough = Math.max(doneThrough, m.at.getTime());
        if (pending || seen.has(mkey)) continue;
        if (m.amt !== 0) { await record(mkey, 'text', 'skipped_reaction', m.at); counts.skipped++; continue; }
        if (!m.body) { await record(mkey, 'text', 'skipped_empty', m.at); counts.skipped++; continue; }
        const n = normalizeForMatch(m.body);
        if (anyTerm(n, personalTerms)) { await record(mkey, 'text', 'skipped_personal', m.at); counts.skipped++; continue; }
        const foreign = foreignVehicleMention(m.body, link, vocab);
        if (foreign) { await record(mkey, 'text', 'review_foreign_vehicle', m.at, null, foreign); counts.review_foreign++; continue; }
        if (!inSession(m.rowid)) { await record(mkey, 'text', 'skipped_out_of_session', m.at); counts.skipped++; continue; }
        if (DRY) { console.log(`dry-run testimony vehicle=${link.vehicle_id} rowid=${m.rowid}`); continue; }
        const prompt = lastOperatorText && m.at - lastOperatorText.at <= Number(S.session_gap_minutes ?? 120) * 60000 ? lastOperatorText : null;
        const obs = await ingestObservation({
          source_slug: 'imessage', kind: 'contributor_answer', vehicle_id: link.vehicle_id, observed_at: m.at.toISOString(),
          source_identifier: `imessage:${m.guid}`, content_text: m.body, extraction_method: 'thread_relay_v1',
          structured_data: { channel: 'imessage_thread', thread_relay_link_id: link.link_id, message_guid: m.guid,
            answer_text: m.body, prompt: prompt?.text ?? null, prompt_message_guid: prompt?.guid ?? null,
            attachment_guids: landed, witness_contributor_id: link.witness_contributor_id, relationship: link.relationship },
          observer_raw: { role: 'thread_counterparty', contributor_id: link.witness_contributor_id,
            external_identity_id: link.witness_external_identity_id, channel: 'imessage' } });
        await record(mkey, 'text', 'testimony', m.at, obs);
        counts.testimony++;
      }
      if (!DRY) { state.links = { ...(state.links ?? {}), [link.link_id]: doneThrough }; saveState(state); }
    }

    // 3. Calls on linked handles.
    for (const link of links) {
      if (outOfTime()) { counts.budget_stop = true; break; }
      const since = (new Date(link.valid_from).getTime() - Number(S.call_lookback_days ?? 14) * 86400000 - Date.UTC(2001, 0, 1)) / 1000;
      for (const c of calls.prepare(`select ZDATE, ZDURATION, ZORIGINATED, ZANSWERED, ZCALLTYPE, ZSERVICE_PROVIDER, ZADDRESS,
          ZUNIQUE_ID from ZCALLRECORD where ZDATE >= ? and ZUNIQUE_ID is not null order by ZDATE`).all(since)) {
        const k = handleKeys(typeof c.ZADDRESS === 'string' ? c.ZADDRESS : Buffer.from(c.ZADDRESS ?? '').toString('utf8'));
        if (!k || k.sha256 !== link.handle_sha256) continue;
        const row = callRow(c);
        if (DRY) { console.log(`dry-run call vehicle=${link.vehicle_id} at=${row.started_at} s=${row.duration_s}`); continue; }
        const r = await rpc('thread_relay_record_call_v1', { p_link_id: link.link_id, p_call: row });
        if (!r.duplicate) counts.calls++;
      }
    }
    if (!DRY) await rpc('thread_relay_run_v1', { p_run_id: runId, p_launched_by: LAUNCHED_BY, p_ok: true, p_counts: counts });
    console.log(`${new Date().toISOString()} thread-relay ok run=${runId ?? 'dry'} ${JSON.stringify(counts)}`);
  } catch (e) {
    const msg = String(e.message ?? e).slice(0, 400);
    if (!DRY && runId) await rpc('thread_relay_run_v1', { p_run_id: runId, p_launched_by: LAUNCHED_BY, p_ok: false, p_counts: counts, p_error: msg }).catch(() => {});
    console.error(`${new Date().toISOString()} thread-relay failed run=${runId ?? 'dry'} ${msg}`);
    process.exit(1);
  }
}
main();
