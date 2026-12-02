import { test } from 'node:test';
import assert from 'node:assert/strict';
import { appleToMs, haversineM, vehicleAlbum, findCandidates } from './lib.mjs';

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
