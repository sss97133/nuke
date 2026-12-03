// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import WorkingConceptFolio from './WorkingConceptFolio';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
vi.mock('../../contexts/AuthContext', () => ({ useAuthContext: () => ({ user: null }) }));
const vehicle = '11111111-1111-4111-a111-111111111111';
const revision = '22222222-2222-4222-a222-222222222222';
const proposal = { id: revision, title: 'Test truck — Exterior study', brief: '# Test truck — Exterior study\n\n## Mirrors\nThe original line.\n![unsupported](https://invalid.example/image)',
  published_at: '2026-12-01', public_author_id: null, public_author_name: null };
let host: HTMLDivElement, root: Root;
let proposals: typeof proposal[], media: { role: string; content_type: string }[];
beforeEach(() => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  vi.spyOn(window, 'scrollTo').mockImplementation(() => {});
  proposals = [proposal]; media = [];
  rpc.mockImplementation((name: string) => ({ abortSignal: async () => ({
    data: name === 'vehicle_working_concepts' ? { proposals } : media,
  }) }));
  host = document.createElement('div'); document.body.appendChild(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); vi.restoreAllMocks(); });
async function render() {
  await act(async () => root.render(<MemoryRouter><WorkingConceptFolio vehicleId={vehicle} revisionId={revision}/></MemoryRouter>));
}
it('opens the signed-out exact revision with the original images, full-size links, and PDF before the written brief', async () => {
  media = [{ role: 'diagram', content_type: 'image/png' }, { role: 'booklet', content_type: 'application/pdf' }, { role: 'exterior', content_type: 'image/png' }];
  await render();
  const urls = [...host.querySelectorAll('img')].map(img => new URL(img.src));
  expect(urls.map(u => u.searchParams.get('role'))).toEqual(['exterior', 'diagram']);
  for (const u of urls) {
    expect(u.pathname).toBe('/api/working-concept-media'); expect(u.searchParams.get('vehicle_id')).toBe(vehicle); expect(u.searchParams.get('revision_id')).toBe(revision);
  }
  expect(host.querySelector('a[aria-label*="full-size"]')?.getAttribute('target')).toBe('_blank');
  expect(host.querySelector('nav a[href*="role=booklet"]')).toBeTruthy();
  expect(host.querySelector('details')?.open).toBe(false);
  proposals = [];
  await act(async () => window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true })));
  expect(host.textContent).toContain('no longer public');
  expect(host.querySelector('img, a[href*="role="]')).toBeNull();
});
it('opens the source brief when a revision has no published images or booklet', async () => {
  media = [{role:'exterior',content_type:'text/html'}];
  await render();
  expect(host.querySelector('details')?.open).toBe(true);
  expect(host.textContent).toContain('The original line.');
  expect(host.querySelector('img, a[href*="role="]')).toBeNull();
});
