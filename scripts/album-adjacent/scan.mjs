#!/usr/bin/env node
// Album-adjacent scan: finds Photos frames that are not in any vehicle album but sit within minutes and metres of a
// filed frame of a car, and hands the ones Nuke already holds (unfiled) to the database rule photo_adjacency_apply.
// The rule, its thresholds and the filing live in SQL (supabase/migrations/20261202230500_photo_adjacency_filer.sql);
// this script only reads the Photos library (read-only, immutable) and the user's rows, and records the scan.
//
//   dotenvx run -- node scripts/album-adjacent/scan.mjs --user <uuid> --from 2026-04-01 --to 2026-06-01 \
//       [--mode dry|gate] [--run <uuid>] [--vehicle <uuid>] [--out /abs/file.json]
//   dotenvx run -- node scripts/album-adjacent/scan.mjs --user <uuid> --apply-run <uuid>     # after the gate passed
//   dotenvx run -- node scripts/album-adjacent/scan.mjs --user <uuid> --apply-passed          # every passed, unfiled run
//   dotenvx run -- node scripts/album-adjacent/scan.mjs --user <uuid> --from .. --to .. --holdout [--limit 400]
//       judges album members as if unfiled and compares the clear answer with the album's car (precision on the key)
//
// The Photos library is never written: sqlite3 opens it with ?mode=ro&immutable=1 (immutable skips the WAL, so the
// receipt records the library file's mtime as the snapshot time).
import { execFileSync } from 'node:child_process';
import { statSync, writeFileSync } from 'node:fs';
import { randomUUID } from 'node:crypto';
import os from 'node:os';
import { albumAnchorIds, appleToMs, findCandidates, vehicleAlbum } from './lib.mjs';

const args = process.argv.slice(2);
const arg = (n, d = null) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : d; };
const flag = (n) => args.includes(n);

const SUPA = process.env.VITE_SUPABASE_URL || process.env.SUPABASE_URL;
const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!SUPA || !KEY) { console.error('album-adjacent: SUPABASE url / service key missing (run under dotenvx)'); process.exit(2); }
const USER = arg('--user', process.env.ALBUM_ADJACENT_USER_ID);
if (!/^[0-9a-f-]{36}$/.test(USER || '')) { console.error('album-adjacent: --user <uuid> required'); process.exit(2); }
const LIB = arg('--library', `${os.homedir()}/Pictures/Photos Library.photoslibrary/database/Photos.sqlite`);
const LAUNCHED_BY = process.env.ALBUM_ADJACENT_LAUNCHED_BY === 'launchd' ? 'launchd' : 'shell';

const H = { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json' };
async function rest(path, init = {}) {
  const r = await fetch(`${SUPA}/rest/v1/${path}`, { ...init, headers: { ...H, ...(init.headers || {}) } });
  const t = await r.text();
  if (!r.ok) throw new Error(`${r.status} ${path.split('?')[0]}: ${t.slice(0, 400)}`);
  return t ? JSON.parse(t) : null;
}
const rpc = (fn, body) => rest(`rpc/${fn}`, { method: 'POST', body: JSON.stringify(body) });

function photos(sql) {
  const uri = `file:${encodeURI(LIB)}?mode=ro&immutable=1`;
  const out = execFileSync('/usr/bin/sqlite3', ['-json', uri, sql], { encoding: 'utf8', maxBuffer: 256 << 20 });
  return out.trim() ? JSON.parse(out) : [];
}

// One scoring call reads every user row near its frames; the rules row bounds the frames per call.
const perCall = async () => Number((await rules()).max_images_per_call) || 10;

async function rules() {
  const rows = await rest('photo_adjacency_rules?select=rule_key,num_value,text_values&enabled=eq.true');
  return Object.fromEntries(rows.map((r) => [r.rule_key, r.num_value ?? r.text_values]));
}

// The user's rows in [from, to), paged by taken_at (user_id + taken_at is indexed).
async function nukeRows(fromIso, toIso) {
  const out = [];
  let cursor = fromIso;
  for (;;) {
    const q = `vehicle_images?select=id,vehicle_id,taken_at,latitude,longitude,source,uuid:exif_data->>uuid`
      + `&user_id=eq.${USER}&taken_at=gte.${encodeURIComponent(cursor)}&taken_at=lt.${encodeURIComponent(toIso)}`
      + `&order=taken_at.asc,id.asc&limit=1000`;
    const page = await rest(q);
    out.push(...page);
    if (page.length < 1000) break;
    const last = page[page.length - 1].taken_at;
    if (last === cursor) throw new Error('album-adjacent: >1000 rows share one taken_at; narrow the window');
    cursor = last;
    // rows equal to the new cursor are re-read; drop duplicates by id below
  }
  const seen = new Set();
  return out.filter((r) => (seen.has(r.id) ? false : (seen.add(r.id), true)));
}

function libraryAssets(fromMs, toMs) {
  const a = Math.floor(fromMs / 1000) - 978307200, b = Math.ceil(toMs / 1000) - 978307200;
  return photos(`select a.ZUUID uuid, a.ZDATECREATED d, a.ZLATITUDE lat, a.ZLONGITUDE lon, a.ZKIND kind,
      (select group_concat(g.ZTITLE, char(31)) from Z_33ASSETS j join ZGENERICALBUM g on g.Z_PK = j.Z_33ALBUMS
        where j.Z_3ASSETS = a.Z_PK and g.ZKIND = 2 and g.ZTRASHEDSTATE = 0) albums
    from ZASSET a where a.ZTRASHEDSTATE = 0 and a.ZHIDDEN = 0 and a.ZDATECREATED >= ${a} and a.ZDATECREATED < ${b}`)
    .map((x) => ({ uuid: x.uuid, ms: appleToMs(x.d), lat: x.lat, lon: x.lon, kind: x.kind,
      albums: x.albums ? x.albums.split('\u001f') : [] }));
}

// Filed rows the scorer will trust by their attribution signal (reattribution_audit, newest row for the current car).
async function reviewedIds(rows, trustedSignals) {
  const filed = rows.filter((r) => r.vehicle_id);
  const ok = new Set();
  for (let i = 0; i < filed.length; i += 150) {
    const chunk = filed.slice(i, i + 150);
    const audits = await rest(`reattribution_audit?select=old_observation_id,new_vehicle_id,reason,created_at`
      + `&old_observation_id=in.(${chunk.map((r) => r.id).join(',')})&order=created_at.desc`);
    const seen = new Set();
    for (const a of audits) {
      const r = chunk.find((x) => x.id === a.old_observation_id);
      if (!r || a.new_vehicle_id !== r.vehicle_id || seen.has(r.id)) continue;
      seen.add(r.id);
      const sig = (a.reason || '').split('signal=')[1]?.split(';')[0];
      if ((trustedSignals || []).includes(sig)) ok.add(r.id);
    }
  }
  return ok;
}

// The anchors of a window: album members (passed to the database, recorded on the run) and reviewed filings.
async function anchorsFor(from, to, R) {
  const padMs = Math.max(R.contest_s ?? 3600, (R.context_days ?? 3) * 86400) * 1000;
  const assets = libraryAssets(from.getTime() - padMs, to.getTime() + padMs);
  const rows = await nukeRows(new Date(from.getTime() - padMs).toISOString(), new Date(to.getTime() + padMs).toISOString());
  const album = albumAnchorIds({ assets, rows });
  const reviewed = await reviewedIds(rows, R.trusted_signals);
  return { assets, rows, album, anchors: new Set([...album, ...reviewed]) };
}

async function scan() {
  const from = new Date(arg('--from') || new Date(Date.now() - 3 * 864e5).toISOString().slice(0, 10));
  const to = new Date(arg('--to') || new Date(Date.now() + 864e5).toISOString().slice(0, 10));
  const mode = arg('--mode', 'dry');
  if (!['dry', 'gate'].includes(mode)) throw new Error('--mode dry|gate (apply is --apply-run after the gate passes)');
  const R = await rules();
  const { assets, rows, album, anchors } = await anchorsFor(from, to, R);
  const res = findCandidates({ assets, rows, fromMs: from.getTime(), toMs: to.getTime(),
    windowS: R.window_s, radiusM: R.radius_m, onlyVehicle: arg('--vehicle'), anchorIds: anchors });
  const run = arg('--run', randomUUID());
  const snapshot = new Date(statSync(LIB).mtimeMs).toISOString();
  const receipt = { launched_by: LAUNCHED_BY, window_from: from.toISOString(), window_to: to.toISOString(),
    photos_snapshot_at: snapshot, scan: { ...res.counts, album_anchors: album.length, anchors: anchors.size } };
  const results = [];
  if (mode === 'gate') {
    await rpc('photo_adjacency_run_record', { p_run_id: run, p_user: USER, p_receipt: { ...receipt, album_anchor_ids: album } });
  }
  const ids = res.candidates.filter((c) => c.status === 'in_nuke_unfiled').map((c) => c.image_id);
  const per = await perCall();
  for (let i = 0; i < ids.length; i += per) {
    const chunk = ids.slice(i, i + per);
    if (mode === 'gate') {
      results.push(await rpc('photo_adjacency_apply', { p_run_id: run, p_user: USER, p_image_ids: chunk, p_mode: mode }));
    } else {
      // dry writes nothing, so it scores directly with the album anchors instead of through a run row
      const items = await rpc('photo_adjacency_score', { p_user: USER, p_image_ids: chunk, p_holdout: false, p_album_anchor_ids: album });
      const top = items.filter((x) => x.rank === 1);
      results.push({ scored: new Set(items.map((x) => x.image_id)).size, items,
        clear: top.filter((x) => x.band === 'clear').length, likely: top.filter((x) => x.band === 'likely').length,
        tie: top.filter((x) => x.band === 'tie').length });
    }
  }
  const sum = (k) => results.reduce((s, r) => s + (r?.[k] ?? 0), 0);
  const summary = { run, mode, ...receipt, scored: sum('scored'), clear: sum('clear'), likely: sum('likely'), tie: sum('tie'),
    queued: sum('queued'), gate: results.map((r) => r.gate).filter(Boolean) };
  if (arg('--out')) writeFileSync(arg('--out'), JSON.stringify({ summary, candidates: res.candidates,
    items: results.flatMap((r) => r.items || []) }, null, 1));
  console.log(JSON.stringify(summary));
}

async function applyRun(run) {
  const cands = await rest(`capture_set_candidates?select=image_ids&run_id=eq.${run}&user_id=eq.${USER}`
    + `&method=eq.album_adjacent_v1&band=eq.clear&rank=eq.1&revoked_at=is.null`);
  const ids = [...new Set(cands.map((c) => c.image_ids[0]))];
  const out = [];
  const per = await perCall();
  for (let i = 0; i < ids.length; i += per) {
    out.push(await rpc('photo_adjacency_apply', { p_run_id: run, p_user: USER, p_image_ids: ids.slice(i, i + per), p_mode: 'apply' }));
  }
  return { run, clear_candidates: ids.length, filed: out.reduce((s, r) => s + (r.filed || 0), 0), refused: out.flatMap((r) => r.refused || []) };
}

async function applyPassed() {
  const since = new Date(Date.now() - 14 * 864e5).toISOString();
  const runs = await rest(`photo_adjacency_runs?select=run_id&user_id=eq.${USER}&clear=gt.0&filed=eq.0&created_at=gte.${since}`);
  for (const { run_id } of runs) {
    const g = await rest(`filing_run_gate?select=passed&run_id=eq.${run_id}`);
    if (!g[0]?.passed) { console.log(JSON.stringify({ run: run_id, gate: g[0] ? 'not passed' : 'missing' })); continue; }
    console.log(JSON.stringify(await applyRun(run_id)));
  }
}

async function holdout() {
  const from = new Date(arg('--from')), to = new Date(arg('--to'));
  const limit = Number(arg('--limit', 400));
  const R = await rules();
  const { assets, rows, album } = await anchorsFor(from, to, R);
  const byUuid = new Map(rows.filter((r) => r.uuid).map((r) => [r.uuid, r]));
  // album members already filed in Nuke, judged as if they were not
  const members = [];
  for (const a of assets) {
    if (a.ms < from.getTime() || a.ms >= to.getTime() || !a.albums.some(vehicleAlbum) || a.lat == null || a.lat < -90) continue;
    const r = byUuid.get(a.uuid) || rows.find((x) => Math.abs(Date.parse(x.taken_at) - a.ms) < 2);
    if (r?.vehicle_id) members.push(r);
  }
  const sample = members.sort(() => Math.random() - 0.5).slice(0, limit);
  const scored = [];
  const per = await perCall();
  for (let i = 0; i < sample.length; i += per) {
    scored.push(...await rpc('photo_adjacency_score', { p_user: USER, p_image_ids: sample.slice(i, i + per).map((r) => r.id),
      p_holdout: true, p_album_anchor_ids: album }));
  }
  const clear = scored.filter((s) => s.band === 'clear' && s.rank === 1);
  const right = clear.filter((s) => s.vehicle_id === s.signals.holdout_filed_vehicle).length;
  const adjacentAny = new Set(scored.map((s) => s.image_id)).size;
  const out = { from: from.toISOString(), to: to.toISOString(), album_members_in_nuke: members.length, sampled: sample.length,
    adjacent_to_another_anchor: adjacentAny, clear: clear.length, clear_right: right, clear_wrong: clear.length - right,
    precision: clear.length ? +(right / clear.length).toFixed(4) : null };
  if (arg('--out')) writeFileSync(arg('--out'), JSON.stringify({ out, clear }, null, 1));
  console.log(JSON.stringify(out));
}

const main = flag('--holdout') ? holdout
  : arg('--apply-run') ? async () => console.log(JSON.stringify(await applyRun(arg('--apply-run'))))
  : flag('--apply-passed') ? applyPassed : scan;
main().catch((e) => { console.error(`album-adjacent: ${e.message}`); process.exit(1); });
