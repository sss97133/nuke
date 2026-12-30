// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
const fixture = vi.hoisted(() => ({ asked: [] as string[][] }));
vi.mock('./UserProfileContext', () => ({ useUserProfile: () => ({ userId: 'fixture-person', contributionEvents: [
  { date: '2026-03-01', type: 'image_upload', count: 12, label: '12 photos' }] }) }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: async (name: string, params: { p_date: string }) => {
  fixture.asked.push([name, params.p_date]);
  const photo = (id: string, taken_at: string | null) => ({ id, url: `https://fixture.invalid/${id}`, thumb: `https://fixture.invalid/${id}`, vehicle_id: null, taken_at });
  return { error: null, data: { date: params.p_date, is_owner_view: true, work_sessions: [], receipts: [], facets: { photos: 3, work: 0, receipts: 0 },
    photos: [photo('noon', '2026-03-01T20:00:00+00:00'), photo('evening', '2026-03-02T01:30:00+00:00'), photo('untimed', null)] } };
} } }));
import UserBarcodeTimeline from './UserBarcodeTimeline';
let container: HTMLDivElement; let root: Root;
beforeEach(() => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.asked = [];
  container = document.createElement('div'); document.body.appendChild(container); root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); });
it('opens a day where the person was, and each photo on the journal page that holds it', async () => {
  await act(async () => root.render(<MemoryRouter><UserBarcodeTimeline /></MemoryRouter>));
  await act(async () => (container.querySelector('.hm-c[data-date="2026-03-01"]') as HTMLElement).click());
  expect(fixture.asked).toEqual([['get_user_day_receipt', '2026-03-01']]);
  expect(Array.from(container.querySelectorAll('.up-day-receipt__photos a')).map((a) => a.getAttribute('href')))
    .toEqual(['/journal/2026-03-01', '/journal/2026-03-02', '/journal/2026-03-01']);
});
