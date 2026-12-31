// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const basis = (over = {}) => ({ sessions: 60, hours: 1204.6, vehicles: 12, last_day: '2026-12-02', sessions_without_duration: 20,
  by_status: { derived: { sessions: 40, minutes: 1200 }, auto_inferred: { sessions: 20, minutes: 90 } },
  by_year: [{ year: 2023, sessions: 40, minutes: 570, vehicles: 9 }, { year: 2026, sessions: 20, minutes: null, vehicles: 1 }], ...over });
const answer = (over = {}) => ({ inferred: basis(), owner_confirmed: basis({ sessions: 1, hours: 1.4, vehicles: 1, sessions_without_duration: 0, by_year: [] }),
  as_of: '2026-12-31', rule: 'The rule, in the reader\'s own words.', ...over });
const db = vi.hoisted(() => ({ read: null as unknown, error: null as unknown, asked: [] as string[], tables: [] as string[], days: null as string[] | null, waits: false }));
vi.mock('../../lib/supabase', () => ({ supabase: {
  rpc: (name: string, args: Record<string, unknown>) => { db.asked.push(`${name} ${JSON.stringify(args)}`); return db.waits ? new Promise(() => {}) : Promise.resolve({ data: db.read, error: db.error }); },
  from: (table: string) => {
    let fields = '';
    const rows = () => fields === 'total_job_cost' ? [{ total_job_cost: '410' }, { total_job_cost: 1290 }]
      : [{ id: 'a', session_date: '2026-01-01', days: db.days, duration_minutes: 90, vehicle_id: 'car-1', title: 'Rear brake lines', work_type: null },
        { id: 'b', session_date: '2025-12-30', days: null, duration_minutes: 0, vehicle_id: null, title: null, work_type: 'body_work' }];
    const query: any = { select: (f: string) => { fields = f; db.tables.push(`${table}: ${f}`); return query; }, eq: () => query, gt: () => query, order: () => query,
      limit: async () => ({ data: rows(), error: null }) };
    return query;
  },
} }));
import UserWorkLedger from './UserWorkLedger';

let container: HTMLDivElement; let root: Root;
const show = (own: boolean, userId = 'person') => act(async () => root.render(<MemoryRouter><UserWorkLedger userId={userId} isOwnProfile={own} /></MemoryRouter>));
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  Object.assign(db, { read: answer(), error: null, asked: [], tables: [], days: null, waits: false });
  container = document.createElement('div'); document.body.appendChild(container); root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); });

describe('Builder history', () => {
  it('gives a visitor the totals and years from the reader the phone uses, and reads no session row', async () => {
    await show(false);
    expect(db.asked).toEqual(['profile_labor_read_v1 {"p_user_id":"person"}']);
    expect(db.tables).toEqual([]);
    const text = container.textContent ?? '';
    expect(text).toContain('1,205h inferred');
    expect(text).toContain('60 sessions on 12 vehicles · last Dec 2, 2026');
    expect(text).toContain('1.4h owner-confirmed · 1 session');
    expect(text).toContain('40 of 60 sessions timed');
    expect(text).toContain('The rule, in the reader\'s own words.auto inferred20 sessions · 1.5hderived40 sessions · 20h');
    expect(text).not.toContain('Recorded cost');
  });

  it('draws every year between the first and the last, and an untimed year without hours', async () => {
    await show(false);
    const years = [...container.querySelectorAll('.up-year')];
    expect(years.map(y => y.textContent)).toEqual(['202340 sessions · 9 vehicles · 9.5h', '2024nothing on record', '2025nothing on record', '202620 sessions · 1 vehicle']);
    expect(years.map(y => y.querySelector('.k-share-bar__fill')?.getAttribute('width'))).toEqual(['100', '0', '0', '50']);
  });

  it('adds the newest sessions and the cost for the person only, each dated by the day it ended where the car was', async () => {
    db.days = ['2025-12-31', '2026-01-01'];
    await show(true);
    const text = container.textContent ?? '';
    expect(text).toContain('1.4h confirmed by you · 1 session');
    expect(text).toContain('$1,700 on 2 sessions · only you see this');
    expect(text).toContain('Jan 1, 2026Rear brake lines · 1.5h');
    expect(text).toContain('Dec 30, 2025body work');
    expect(container.querySelector('a')?.getAttribute('href')).toBe('/vehicle/car-1');
  });

  it('says whose cars the work was on, by sessions, and leaves out a kind nobody has', async () => {
    const whose = () => [...container.querySelectorAll('.up-year--whose')];
    db.read = answer({ inferred: basis({ for_whom: { open: { sessions: 40, minutes: 1200, vehicles: 9 }, own: { sessions: 20, minutes: null, vehicles: 1 } } }) });
    await show(false);
    expect(whose().map(row => row.textContent)).toEqual(['Own cars20 sessions · 1 vehicle', 'Not settled40 sessions · 9 vehicles · 20h']);
    expect(whose().map(row => row.querySelector('.k-share-bar__fill')?.getAttribute('width'))).toEqual(['50', '100']);
    expect(container.querySelector('a[href="/work"]')).toBeNull();
  });

  it('shows the person what is not settled yet and where to answer, and a visitor nothing until something is', async () => {
    db.read = answer({ inferred: basis({ for_whom: { open: { sessions: 60, minutes: 1290, vehicles: 12 } } }) });
    await show(true);
    expect(container.querySelector('.up-year--whose a')?.getAttribute('href')).toBe('/work');
    await show(false, 'somebody-else');
    expect(container.querySelector('.up-year--whose')).toBeNull();
  });

  it('draws the totals alone while the reader brings no years', async () => {
    db.read = answer({ inferred: basis({ by_year: undefined }) });
    await show(false);
    expect(container.textContent).toContain('1,205h inferred'); expect(container.querySelector('.up-year')).toBeNull();
  });

  it('holds the column until the answer, then is nothing for a person without sessions', async () => {
    db.waits = true; await show(false);
    expect(container.childElementCount).toBe(1); expect(container.textContent).toBe('');
    db.waits = false; db.read = answer({ inferred: null, owner_confirmed: null }); await show(false, 'somebody-else');
    expect(container.childElementCount).toBe(0);
  });

  it('says so when the read fails', async () => {
    db.read = null; db.error = { message: 'down' }; await show(false);
    expect(container.textContent).toBe('Work history unavailable');
  });
});
