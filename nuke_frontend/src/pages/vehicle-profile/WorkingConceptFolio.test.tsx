// @vitest-environment jsdom
import { act, type ReactNode } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import WorkingConceptFolio from './WorkingConceptFolio';

vi.mock('./WorkingConceptBooklet', () => ({ default: ({ url, returnLink }: { url: string; returnLink: ReactNode }) =>
  <nav aria-label="Original document pages">{returnLink}<a href={url}>Download PDF</a></nav> }));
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
it('opens the published PDF first and leaves the source files under one disclosure', async () => {
  media = [{ role: 'diagram', content_type: 'image/png' }, { role: 'booklet', content_type: 'application/pdf' }, { role: 'exterior', content_type: 'image/png' }];
  await render();
  const booklet = host.querySelector<HTMLAnchorElement>('nav a[href*="role=booklet"]');
  expect(booklet?.getAttribute('href')).toContain('revision_id=' + revision);
  expect(host.querySelector('details')?.open).toBe(false);
  expect(host.querySelector('img')).toBeNull();
  await act(async () => {
    const details = host.querySelector('details')!;
    details.open = true;
    details.dispatchEvent(new Event('toggle'));
  });
  const urls = [...host.querySelectorAll('img')].map(img => new URL(img.src));
  expect(urls.map(u => u.searchParams.get('role'))).toEqual(['exterior', 'diagram']);
  for (const u of urls) {
    expect(u.pathname).toBe('/api/working-concept-media'); expect(u.searchParams.get('vehicle_id')).toBe(vehicle); expect(u.searchParams.get('revision_id')).toBe(revision);
  }
  expect(host.querySelector('a[aria-label*="full-size"]')?.getAttribute('target')).toBe('_blank');
  proposals = [];
  await act(async () => window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true })));
  expect(host.textContent).toContain('no longer public');
  expect(host.querySelector('img, a[href*="role="]')).toBeNull();
});
it('opens the source brief when a revision has no published images or booklet', async () => {
  media = [{role:'exterior',content_type:'text/html'}];
  await render();
  expect(host.querySelector('details')).toBeNull();
  // the brief's reader is its own lazily loaded chunk
  await vi.waitFor(async () => {
    await act(async () => { await new Promise((r) => setTimeout(r, 10)); });
    expect(host.textContent).toContain('The original line.');
  }, 4000);
  expect(host.querySelector('img, a[href*="role="]')).toBeNull();
});
