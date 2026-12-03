import { test } from 'node:test';
import assert from 'node:assert/strict';
import { albumAnchorIds, appleToMs, haversineM, vehicleAlbum, findCandidates } from './lib.mjs';

test('apple epoch converts to unix ms', () => {
  assert.equal(new Date(appleToMs(799095923.267)).toISOString(), '2026-04-28T19:05:23.267Z');
});

test('haversine at the shop is metres', () => {
  const d = haversineM(35.97275, -114.85544, 35.97281, -114.85534);
  assert.ok(d > 5 && d < 15, String(d));
});

test('vehicle albums start with a model year', () => {
  assert.ok(vehicleAlbum('1973 Pontiac Firebird'));
  assert.ok(!vehicleAlbum('WhatsApp'));
  assert.ok(!vehicleAlbum('2022'));
});

const T = Date.parse('2026-04-28T19:05:18.689Z');
const rows = [
  { id: 'anchor', vehicle_id: 'fb', taken_at: new Date(T).toISOString(), latitude: '35.97275', longitude: '-114.85544', uuid: 'A' },
  { id: 'c1', vehicle_id: null, taken_at: new Date(T + 4578).toISOString(), latitude: '35.97281', longitude: '-114.85534', uuid: 'C1' },
];
const asset = (uuid, ms, extra = {}) => ({ uuid, ms, lat: 35.97281, lon: -114.85534, kind: 0, albums: [], ...extra });

test('an unfiled frame 5 s from a filed frame is a candidate in Nuke', () => {
  const r = findCandidates({ assets: [asset('C1', T + 4578)], rows, fromMs: T - 1e6, toMs: T + 1e6, windowS: 900, radiusM: 50 });
  assert.equal(r.counts.in_nuke_unfiled, 1);
  assert.equal(r.candidates[0].image_id, 'c1');
  assert.equal(r.candidates[0].near.fb.dt, 4.578);
});

test('album members, far frames, frames without GPS and videos are not candidates', () => {
  const r = findCandidates({ assets: [
    asset('X1', T + 1000, { albums: ['1973 Pontiac Firebird'] }),
    asset('X2', T + 3600e3),
    asset('X3', T + 1000, { lat: -180, lon: -180 }),
    asset('X4', T + 1000, { kind: 1 }),
    asset('X5', T + 1000, { lat: 36.1, lon: -115.1 }),
  ], rows, fromMs: T - 1e7, toMs: T + 1e7, windowS: 900, radiusM: 50 });
  assert.equal(r.counts.candidates, 0);
  assert.equal(r.counts.in_vehicle_album, 1);
});

test('a frame missing from Nuke is counted as needing ingest', () => {
  const r = findCandidates({ assets: [asset('NEW', T + 60e3)], rows, fromMs: T - 1e6, toMs: T + 1e6, windowS: 900, radiusM: 50 });
  assert.equal(r.counts.not_in_nuke, 1);
});

test('album anchors: only filed rows whose asset is in a vehicle album; same-capture copies are not candidates', () => {
  const t0 = Date.UTC(2026, 3, 28, 19, 5, 18);
  const assets = [
    { uuid: 'A', ms: t0, lat: 35.97278, lon: -114.85536, kind: 0, albums: ['1973 Pontiac Firebird'] },
    { uuid: 'B', ms: t0 + 600000, lat: 35.97278, lon: -114.85536, kind: 0, albums: [] },
    { uuid: 'C', ms: t0 + 5000, lat: 35.97278, lon: -114.85536, kind: 0, albums: [] },
    { uuid: 'D', ms: t0 + 5400, lat: 35.97278, lon: -114.85536, kind: 0, albums: [] },
  ];
  const rows = [
    { id: 'ra', vehicle_id: 'fb', taken_at: new Date(t0).toISOString(), latitude: 35.97278, longitude: -114.85536, uuid: 'A' },
    { id: 'rb', vehicle_id: 'gmc', taken_at: new Date(t0 + 600000).toISOString(), latitude: 35.97278, longitude: -114.85536, uuid: 'B' },
    { id: 'rc', vehicle_id: null, taken_at: new Date(t0 + 5000).toISOString(), latitude: 35.97278, longitude: -114.85536, uuid: 'C' },
  ];
  const album = albumAnchorIds({ assets, rows });
  assert.deepEqual(album, ['ra']);
  const r = findCandidates({ assets, rows, fromMs: t0 - 1, toMs: t0 + 3600e3, windowS: 900, radiusM: 50, anchorIds: new Set(album) });
  assert.deepEqual(r.candidates.map((c) => c.uuid).sort(), ['B', 'C', 'D']);
  assert.ok(!r.candidates.find((c) => c.uuid === 'C').near.gmc, 'the non-album filing is not an anchor');
  const dup = findCandidates({ assets: [...assets, { uuid: 'E', ms: t0 + 300, lat: 35.97278, lon: -114.85536, kind: 0, albums: [] }],
    rows, fromMs: t0 - 1, toMs: t0 + 3600e3, windowS: 900, radiusM: 50, anchorIds: new Set(album) });
  assert.equal(dup.counts.same_capture, 1);
});
