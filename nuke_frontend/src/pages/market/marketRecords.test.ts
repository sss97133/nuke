import { describe, expect, it, vi } from 'vitest';
vi.mock('../../lib/supabase', () => ({ supabase: {} }));

import { ChangedMarket, readMemberPage, type MemberRequest } from './marketRecords';

const date = '2026-01-02';
const request: MemberRequest = {
  through: date, days: 1, expected: { n: 1, usd: 9900 }, lastSettled: date,
  house: 'A', houses: ['A', 'B'], exclude: false, brand: 'Marque', familyKey: 'F',
  asOf: '2026-01-03T08:13:59.821765+00:00',
};
const revision = 'a'.repeat(64);
const id = (n: number) => '12345678-9000-4000-abcd-' + String(n).padStart(12, '0');
const row = { vehicle_id: id(1), sale_date: date, brand: 'Marque', family_key: 'F',
  model: 'Coupe', year: 1975, source: 'A', usd: 9900, image_url: 'https://img.example/photo' };
const page = { state: 'ok', scope: { brand: 'Marque', family_key: 'F' }, grain: 'vehicle_record',
  from: date, through: date, days: 1, n: 1, usd: 9900, house: 'A', exclude: false,
  as_of: request.asOf, last_settled: date, revision, check: 'exact', next: null, rows: [row] };
const first = { after: null, seen: 0, subtotal: 0 };

describe('market_pace_members', () => {
  it('only admits the requested public projection and absolute HTTPS photos', () => {
    expect(readMemberPage(page, request, first).rows[0]).toEqual({ vehicleId: row.vehicle_id, make: row.brand,
      model: row.model, year: row.year, day: date, house: 'A', usd: 9900, imageUrl: row.image_url });
    for (const url of [null, '/asset', 'http://example.test/a', 'https://name@example.test/a']) {
      const result = readMemberPage({ ...page, rows: [{ ...row, image_url: url }] }, request, first);
      expect(result.rows[0].imageUrl).toBeNull();
    }
  });

  it('will not widen a stale, incomplete, unmeasured or differently qualified result', () => {
    for (const patch of [
      { state: 'stale' }, { grain: 'reported_lot' }, { through: '2026-01-03' }, { house: null }, { exclude: true },
      { days: 7 }, { n: 2 }, { usd: 9901 }, { check: 'rounded' }, { last_settled: '2026-01-03' },
      { as_of: '2026-01-02T00:00:00Z' }, { scope: { ...page.scope, family_key: null } },
      { rows: [] }, { revision: '' }, { next: { vehicle_id: id(1), usd: row.usd, revision } },
    ]) expect(() => readMemberPage({ ...page, ...patch }, request, first)).toThrow(ChangedMarket);
    for (const patch of [
      { vehicle_id: '' }, { usd: 9901 }, { sale_date: '2026-01-01' }, { brand: 'Other' },
      { source: 'unmeasured' }, { source: 'B' }, { family_key: 'G' },
    ]) expect(() => readMemberPage({ ...page, rows: [{ ...row, ...patch }] }, request, first)).toThrow(ChangedMarket);
    expect(() => readMemberPage({ state: 'unavailable' }, request, first)).toThrow('unavailable');
  });

  it('excludes a venue on every member and respects measured zero', () => {
    const except = { ...request, exclude: true };
    expect(() => readMemberPage({ ...page, exclude: true }, except, first)).toThrow(ChangedMarket);
    expect(readMemberPage({ ...page, exclude: true, rows: [{ ...row, source: 'B' }] }, except, first).n).toBe(1);
    expect(readMemberPage({ ...page, n: 0, usd: 0, rows: [] }, { ...request, expected: { n: 0, usd: 0 } }, first).rows).toEqual([]);
  });

  it('accepts a measured historical total that rounds to the plotted value', () => {
    const q: MemberRequest = { ...request, days: 30, expected: { paceN: 0.03, paceUsd: 330 } };
    const past = { ...page, days: 30, from: '2025-12-04', check: 'rounded', usd: 9904, rows: [{ ...row, usd: 9904 }] };
    expect(readMemberPage(past, q, first).usd).toBe(9904);
    expect(() => readMemberPage({ ...past, usd: 9916, rows: [{ ...row, usd: 9916 }] }, q, first)).toThrow(ChangedMarket);
  });

  it('binds a tied continuation to the last record and verifies the total on completion', () => {
    const rows = Array.from({ length: 12 }, (_, i) => ({ ...row, vehicle_id: id(i + 1) }));
    const expected = { n: 13, usd: 13 * row.usd };
    const q = { ...request, expected };
    const next = { revision, usd: row.usd, vehicle_id: id(12) };
    const head = { ...page, ...expected, rows, next };
    const after = readMemberPage(head, q, first).next;
    const second = { seen: 12, after, subtotal: 12 * row.usd };
    const tail = { ...page, ...expected, rows: [{ ...row, vehicle_id: id(13) }] };
    expect(readMemberPage(tail, q, second).next).toBeNull();
    expect(() => readMemberPage({ ...head, next: { ...next, vehicle_id: id(11) } }, q, first)).toThrow(ChangedMarket);
    expect(() => readMemberPage({ ...head, rows: rows.toReversed() }, q, first)).toThrow(ChangedMarket);
    expect(() => readMemberPage({ ...tail, rows: [row] }, q, second)).toThrow(ChangedMarket);
    expect(() => readMemberPage({ ...tail, revision: 'b'.repeat(64) }, q, second)).toThrow(ChangedMarket);
    expect(() => readMemberPage(tail, q, { ...second, subtotal: 0 })).toThrow(ChangedMarket);
  });
});
