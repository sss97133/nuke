// What the runner needs of Nuke: its queue, the rows and photos of a car for the tools, the earlier chats about it, and a place for files.
// Holds the database key. Nothing here prints it, and no session is given it.
import { execFile } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { client, PROJECT_URL } from '../doubts/db.mjs';
import { TABLES } from './tables.mjs';

const run = promisify(execFile); const DAY = 86_400_000;

// One picture as the model gets it: a JPEG of at most 1600 points a side. With an area, that part of the full picture.
export async function picture(bytes, area) {
  const dir = mkdtempSync(join(tmpdir(), 'nuke-photo-')); const raw = join(dir, 'raw'); const out = join(dir, 'out.jpg');
  try {
    writeFileSync(raw, bytes);
    if (area) {
      const { stdout } = await run('sips', ['-g', 'pixelWidth', '-g', 'pixelHeight', raw]); const size = (k) => Number(stdout.match(new RegExp(`${k}: (\\d+)`))?.[1]);
      const [w, h] = [size('pixelWidth'), size('pixelHeight')]; const [l, t, r, b] = area.map((x, i) => Math.round(x * (i % 2 ? h : w)));
      await run('sips', ['-s', 'format', 'jpeg', '-c', String(b - t), String(r - l), '--cropOffset', String(t), String(l), raw, '--out', out]);
      if (Math.max(b - t, r - l) > 1600) await run('sips', ['-Z', '1600', out]);
    } else await run('sips', ['-s', 'format', 'jpeg', '-Z', '1600', raw, '--out', out]);
    return readFileSync(out).toString('base64');
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

// store: a folder of the runner's own, for what the database says about its tables (33 MB asked for once a day, a few hundred KB kept).
export function nuke(env, person, store) {
  const { req, rpc } = client(env); const url = env.SUPABASE_URL ?? env.VITE_SUPABASE_URL ?? PROJECT_URL;
  const own = env.SUPABASE_SECRET_KEY ?? env.SUPABASE_SERVICE_ROLE_KEY; const open = env.VITE_SUPABASE_ANON_KEY ?? env.SUPABASE_ANON_KEY;
  let known = null; const seen = new Map();

  const read = async (path, key) => {
    const res = await fetch(`${url}/rest/v1/${path}`, { headers: { apikey: key, Authorization: `Bearer ${key}`, Prefer: 'count=estimated' }, signal: AbortSignal.timeout(30_000) });
    const body = await res.text(); let json; try { json = JSON.parse(body); } catch { json = null; }
    if (!res.ok || !Array.isArray(json)) throw new Error(`the rows could not be read: ${json?.message ?? `answer ${res.status}`}${json?.hint ? ` (${json.hint})` : ''}`);
    const total = Number.parseInt(res.headers.get('content-range')?.split('/')[1], 10); return { rows: json, total: Number.isNaN(total) ? null : total };
  };
  // What each readable table and column means, in the database's own words.
  const shapes = async () => {
    const file = join(store, 'tables.json');
    if (!known) { try { if (Date.now() - statSync(file).mtimeMs < DAY) known = JSON.parse(readFileSync(file, 'utf8')); } catch { /* not there yet */ } }
    if (!known || !Object.keys(TABLES).every((t) => known[t] !== undefined)) {
      const all = (await req('', { headers: { Accept: 'application/openapi+json' } })).definitions;
      const column = ([c, p]) => [c, `${p.format}. ${(p.description ?? '').split('\n')[0]}`.trim()];
      known = Object.fromEntries(Object.keys(TABLES).map((t) => [t, all[t] ? { what: all[t].description ?? null, columns: Object.fromEntries(Object.entries(all[t].properties).map(column)) } : null]));
      writeFileSync(file, JSON.stringify(known));
    }
    return known;
  };
  // A car that is the person's is read with the runner's key, any other as a visitor would see it. Asked again every ten minutes.
  const keyFor = async (car) => {
    const s = seen.get(car); if (s && Date.now() - s.at < 600_000) return s.key;
    const key = await rpc('vehicle_user_has_access', { p_vehicle_id: car, p_user_id: person }) === true ? own : open;
    seen.set(car, { key, at: Date.now() }); return key;
  };

  return {
    beat: (agent, name, plan) => rpc('agent_runner_beat', { p_user: person, p_agent: agent, p_name: name, p_plan_used: plan?.used ?? null, p_plan_resets_at: plan?.resetsAt ?? null }),
    tell: (body) => rpc('chat_tell', body),
    // how many messages of a chat are there already
    have: async (chat) => (await req(`agent_chat_turns?select=seq&chat_id=eq.${chat}&order=seq.desc&limit=1`))[0]?.seq ?? 0,
    land: (agent, door, rows) => rpc('chats_land', { p_user: person, p_agent: agent, p_door: door, p_rows: rows }),
    cars: () => req(`vehicles?select=id,year,make,model,vin&user_id=eq.${person}&deleted_at=is.null&merged_into_vehicle_id=is.null&limit=500`),
    whichAreCars: async (ids) => (await req(`vehicles?select=id&id=in.(${ids.join(',')})`)).map((v) => v.id),
    car: async (id) => (await req(`vehicles?select=id,year,make,model,trim&id=eq.${id}`))[0] ?? null,
    // A file for the person: their own folder of the private bucket, which only they can open.
    keep: async (chat, turn, f) => {
      const path = `${person}/chats/${chat}/${turn.slice(0, 8)}-${f.name.normalize('NFKD').replace(/[^A-Za-z0-9._-]+/g, '-').slice(-100)}`;
      const res = await fetch(`${url}/storage/v1/object/user-documents/${path}`, { method: 'POST', headers: { apikey: own, Authorization: `Bearer ${own}`, 'content-type': f.type, 'x-upsert': 'true' }, body: f.bytes, signal: AbortSignal.timeout(120_000) });
      if (!res.ok) throw new Error(`the file could not be handed over: answer ${res.status} ${(await res.text()).slice(0, 200)}`);
      return path;
    },
    forCar: (car) => ({
      shapes,
      rows: async (path) => read(path, await keyFor(car)),
      photo: async (id, area) => {
        const { rows: [row] } = await read(`vehicle_images?select=id,image_url,taken_at&id=eq.${id}&vehicle_id=eq.${car}`, await keyFor(car));
        if (!row?.image_url) return null;
        const res = await fetch(row.image_url, { signal: AbortSignal.timeout(60_000) }); if (!res.ok) throw new Error(`the photo could not be fetched: answer ${res.status}`);
        return { data: await picture(Buffer.from(await res.arrayBuffer()), area), taken_at: row.taken_at };
      },
      // The person's own chats about this car, and theirs alone.
      chats: async ({ words, chat, seq }) => {
        const mine = `user_id=eq.${person}`;
        if (chat) {
          const from = Math.max((seq ?? 1) - 6, 1);
          const { rows } = await read(`agent_chat_turns?select=seq,who,kind,body,said_at,agent_chats!inner()&chat_id=eq.${chat}&agent_chats.${mine}&seq=gte.${from}&order=seq.asc&limit=${seq ? 14 : 60}`, own);
          return rows.map((t) => ({ ...t, body: t.body.slice(0, 6000) }));
        }
        if (words) {
          const like = encodeURIComponent(`*${words.replace(/[*%_\\]/g, ' ')}*`);
          const { rows } = await read(`agent_chat_turns?select=chat_id,seq,who,body,said_at,agent_chats!inner(title,door,agent_chat_cars!inner())&agent_chats.${mine}&agent_chats.agent_chat_cars.vehicle_id=eq.${car}`
            + `&kind=eq.text&body=ilike.${like}&order=said_at.desc&limit=40`, own);
          return rows.map(({ agent_chats: c, body, ...t }) => { const at = Math.max(body.toLowerCase().indexOf(words.toLowerCase()) - 250, 0); return { ...t, chat: c.title, door: c.door, body: body.slice(at, at + 700) }; });
        }
        const { rows } = await read(`agent_chats?select=id,title,door,said,turns,started_at,last_at,agent_chat_cars!inner(basis,about)&${mine}&agent_chat_cars.vehicle_id=eq.${car}&order=last_at.desc&limit=150`, own);
        return rows.map(({ agent_chat_cars: [c], ...k }) => ({ ...k, basis: c.basis, about: c.about }));
      },
    }),
  };
}
