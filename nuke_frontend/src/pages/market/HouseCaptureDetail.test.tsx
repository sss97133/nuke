// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
import { HouseCaptureStrip } from './HouseCaptureStrip';

it('opens both denominators on a phone without an extra read and keeps zero distinct from missing', async () => {
  const shot = { series: 2, series_passing: 1, capture_12m: 0.94, captured_12m: 94, expected_12m: 100,
    capture_prior_12m: 0.8, captured_prior_12m: 72, expected_prior_12m: 90,
    as_of: '2026-12-12T03:00:00Z', newest_sale_at: null };
  rpc.mockResolvedValueOnce({ data: [
    { ...shot, house: 'Mecum', capture_basis: 'sold', sold_24h: 0, next_sale_on: '2027-01-17', next_sale: 'Kissimmee' },
    { ...shot, house: 'Bring a Trailer', capture_basis: 'held', sold_24h: null },
  ] });
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const el = document.createElement('div');
  document.body.append(el);
  const root = createRoot(el);
  try {
    await act(async () => root.render(<HouseCaptureStrip compact />));
    const dialog = document.querySelector<HTMLDialogElement>('.house-proof')!;
    dialog.showModal = vi.fn();
    dialog.close = vi.fn();
    expect(el.textContent).toContain('Coverage · 2 houses');
    el.querySelector('button')!.click();
    expect(dialog.showModal).toHaveBeenCalledOnce();
    const [first, second] = dialog.querySelectorAll('section');
    expect(first.textContent).toContain('reported by the house');
    expect(first.textContent).toContain('0 sold in 24 h');
    expect(first.textContent).toContain('Kissimmee');
    expect(second.textContent).toContain('monthly roster');
    expect(second.textContent).toContain('24 h sales unknown');
    expect(second.textContent).toContain('Dec 12, 2026 UTC');
    expect([...first.querySelectorAll('dd')].map(x => x.textContent)).toEqual(['94 of 100 · 94%', '72 of 90 · 80%']);
    dialog.querySelector('button')!.click();
    expect(dialog.close).toHaveBeenCalledOnce();
    expect(rpc).toHaveBeenCalledOnce();
  } finally {
    await act(async () => root.unmount());
    el.remove();
    vi.unstubAllGlobals();
  }
});
