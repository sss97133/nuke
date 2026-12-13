// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import VehicleEvidenceView from './VehicleEvidenceView';

const fixture = vi.hoisted(() => {
  const shot = { id: 'imported', vehicle_id: 'car', source: 'bat_import', image_url: 'https://example.org/a.jpg',
    taken_at: '2026-07-03T12:00:00Z', created_at: '2026-07-03T12:00:00Z', ai_processing_status: 'completed' };
  return { images: [shot, { ...shot, id: 'camera', source: 'user_upload', image_url: 'https://example.org/b.jpg',
    taken_at: '2026-04-08T12:00:00Z', ai_processing_status: 'pending' }], read: vi.fn() };
});
vi.mock('../../lib/supabase', () => ({ supabase: {} }));
vi.mock('../../contexts/AuthContext', () => ({}));
vi.mock('./FieldEvidencePopup', () => ({ default: () => null }));
vi.mock('./VehicleProfileContext', () => ({
  useVehicleProfile: () => ({ vehicle: { id: 'car', interior_color: 'Red', color: 'White' },
    leadImageUrl: fixture.images[0].image_url, observationCount: 0 }),
}));
vi.mock('./hooks/useVehicleImageEvidence', async original => ({
  ...await original<typeof import('./hooks/useVehicleImageEvidence')>(),
  useVehicleImageEvidence: () => ({ data: { images: fixture.images, total: 3, complete: false } }),
}));
vi.mock('./hooks/useFieldProvenance', async original => ({
  ...await original<typeof import('./hooks/useFieldProvenance')>(), useFieldProvenance: fixture.read,
}));
const host = document.createElement('div');
let root: ReturnType<typeof createRoot>;
const report = { vehicle_id: 'car', field: 'interior_color', evidence: [
  { image_id: 'imported', source: 'field_evidence', verified: false },
  { image_id: 'camera', source: 'field_evidence', verified: true },
  { image_id: 'outside-inventory', source: 'field_evidence', verified: true },
] };
const mount = () => act(async () => root.render(<MemoryRouter><VehicleEvidenceView /></MemoryRouter>));
const stat = () => host.querySelector<HTMLButtonElement>('.ev-coverage-stats button')!;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  document.body.append(host);
  root = createRoot(host);
  fixture.read.mockReturnValue({ data: report });
  Object.defineProperty(Element.prototype, 'scrollIntoView', { configurable: true, value: vi.fn() });
});
afterEach(async () => {
  await act(async () => root.unmount());
  host.remove();
  Reflect.deleteProperty(Element.prototype, 'scrollIntoView');
});

it('counts visible field citations, keeps import dates out of captures and opens the cited image', async () => {
  await mount();
  expect(host.textContent).toContain('Partial inventory: 2 of 3');
  expect(host.textContent).not.toContain('PROCESSING COMPLETED');
  expect(host.querySelector('.ev-image-meta')?.textContent).toContain('Capture date unknown');
  expect(host.querySelector('.ev-coverage-stats > :last-child')?.textContent).toContain('1 / 2');
  expect(stat().textContent).toContain('1 / 2');
  expect(host.querySelectorAll('.ev-coverage-dots .cited')).toHaveLength(1);
  await act(async () => stat().click());
  const matches = host.querySelectorAll<HTMLButtonElement>('[data-image-id]');
  expect([...matches].map(m => m.dataset.imageId)).toEqual(['camera']);
  await act(async () => matches[0].click());
  expect(host.querySelector('.ev-image-meta a')?.getAttribute('href')).toBe('/vehicle/car/image/camera');
  expect(host.querySelector('.ev-image-meta')?.textContent).not.toContain('Capture date unknown');
  await act(async () => host.querySelector<HTMLButtonElement>('.ev-fields button')!.click());
  expect(stat().disabled).toBe(true);
  expect(host.querySelectorAll('.ev-coverage-dots .cited')).toHaveLength(0);
});

it('distinguishes a readable field with zero citations from missing and processing-only evidence', async () => {
  fixture.read.mockReturnValue({ data: { ...report, evidence: [] } });
  await mount();
  expect(stat().disabled).toBe(false);
  expect(stat().textContent).toContain('0 / 2');
  expect(host.querySelector('.ev-coverage-dots')).toBeNull();
  await act(async () => stat().click());
  expect(host.textContent).toContain('No validated image citation returned for interior color.');
});

it.each([{ data: null }, { data: { ...report, withheld: true } }, { data: { ...report, vehicle_id: 'another' } },
  { data: { ...report, coverage: { status: 'unavailable' } } }, { data: report, error: new Error('offline') }])(
  'keeps unavailable coverage distinct from zero', async response => {
    fixture.read.mockReturnValue(response);
    await mount();
    expect(stat().disabled).toBe(true);
    expect(stat().textContent).toContain('?');
    expect(host.querySelector('.ev-coverage-dots')).toBeNull();
  });
