// Pure helpers for scripts/album-adjacent/scan.mjs (tested in lib.test.mjs).

export const appleToMs = (d) => Math.round((Number(d) + 978307200) * 1000);

export function haversineM(lat1, lon1, lat2, lon2) {
  const R = 6371000, rad = Math.PI / 180;
  const dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad;
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(a));
}

// A vehicle album is one the owner named for a car: its title starts with a model year ("1973 Pontiac Firebird").
export const vehicleAlbum = (title) => /^(19|20)\d\d\s/.test(title || '');

const hasGps = (lat, lon) => lat != null && lon != null && lat >= -90 && lat <= 90 && !(lat === 0 && lon === 0)
  && !(lat === -180 && lon === -180);

// The Photos asset of a Nuke row: by the uuid kept at ingest, else by capture time to the millisecond (±1 ms).
export function assetIndex(assets) {
  const byUuid = new Map(assets.map((a) => [a.uuid, a]));
  const byMs = new Map(assets.map((a) => [a.ms, a]));
  return (row) => (row.uuid && byUuid.get(row.uuid))
    || [0, -1, 1].map((k) => byMs.get(Date.parse(row.taken_at) + k)).find(Boolean) || null;
}

// Filed rows whose Photos asset sits in a vehicle album: the album anchors the database scores with.
export function albumAnchorIds({ assets, rows }) {
  const assetOf = assetIndex(assets);
  return rows.filter((r) => r.vehicle_id && assetOf(r)?.albums.some(vehicleAlbum)).map((r) => r.id);
}

// assets: Photos rows {uuid, ms, lat, lon, kind, albums[]}; rows: the user's vehicle_images rows in the padded window;
// anchorIds: the filed rows that may anchor (album members and reviewed filings; null = every filed row).
// Returns every asset in [fromMs, toMs) that is a still photo, has GPS, is in no vehicle album and sits within windowS
// and radiusM of an anchor, with its status: in_nuke_unfiled (scored by the database), in_nuke_filed (already on a
// car) or not_in_nuke (needs ingest first). An asset taken within 1 s of its anchor is a second copy of that photo
// (same_capture) and is counted apart, not as a candidate.
export function findCandidates({ assets, rows, fromMs, toMs, windowS, radiusM, onlyVehicle = null, anchorIds = null }) {
  const byUuid = new Map(rows.filter((r) => r.uuid).map((r) => [r.uuid, r]));
  const byMs = new Map(rows.map((r) => [Date.parse(r.taken_at), r]));
  const filed = rows.filter((r) => r.vehicle_id && r.latitude != null && r.longitude != null)
    .filter((r) => !anchorIds || anchorIds.has(r.id))
    .map((r) => ({ ...r, ms: Date.parse(r.taken_at), lat: Number(r.latitude), lon: Number(r.longitude) }))
    .sort((a, b) => a.ms - b.ms);
  const counts = { assets_in_window: 0, still_with_gps: 0, in_vehicle_album: 0, candidates: 0,
    in_nuke_unfiled: 0, in_nuke_filed: 0, in_nuke_filed_elsewhere: 0, not_in_nuke: 0, same_capture: 0 };
  const candidates = [];
  const lo = (ms) => { let a = 0, b = filed.length; while (a < b) { const m = (a + b) >> 1; if (filed[m].ms < ms) a = m + 1; else b = m; } return a; };
  for (const x of assets) {
    if (x.ms < fromMs || x.ms >= toMs) continue;
    counts.assets_in_window++;
    if (x.kind !== 0 || !hasGps(x.lat, x.lon)) continue;
    counts.still_with_gps++;
    if (x.albums.some(vehicleAlbum)) { counts.in_vehicle_album++; continue; }
    const row = byUuid.get(x.uuid) || byMs.get(x.ms) || byMs.get(x.ms - 1) || byMs.get(x.ms + 1) || null;
    const near = new Map();
    for (let i = lo(x.ms - windowS * 1000); i < filed.length && filed[i].ms <= x.ms + windowS * 1000; i++) {
      const f = filed[i];
      if (row && f.id === row.id) continue;
      const d = haversineM(x.lat, x.lon, f.lat, f.lon);
      if (d > radiusM) continue;
      const dt = Math.abs(f.ms - x.ms) / 1000;
      const cur = near.get(f.vehicle_id);
      if (!cur || dt < cur.dt) near.set(f.vehicle_id, { dt, d: Math.round(d), anchor: f.id });
    }
    if (!near.size || (onlyVehicle && !near.has(onlyVehicle))) continue;
    if ([...near.values()].some((n) => n.dt < 1)) { counts.same_capture++; continue; }
    counts.candidates++;
    const status = !row ? 'not_in_nuke' : row.vehicle_id ? 'in_nuke_filed' : 'in_nuke_unfiled';
    counts[status]++;
    if (row?.vehicle_id && !near.has(row.vehicle_id)) counts.in_nuke_filed_elsewhere++;
    candidates.push({ uuid: x.uuid, taken_at: new Date(x.ms).toISOString(), image_id: row?.id ?? null, status,
      filed_vehicle: row?.vehicle_id ?? null, near: Object.fromEntries(near) });
  }
  return { counts, candidates };
}
