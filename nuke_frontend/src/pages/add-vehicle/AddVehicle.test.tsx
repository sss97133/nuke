// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { AuthContext } from '../../contexts/AuthContext';

const fixture = vi.hoisted(() => ({
  ingest: vi.fn(), queue: vi.fn(), read: vi.fn(), event: vi.fn(), upsert: vi.fn(),
  getUser: vi.fn(), close: vi.fn(), success: vi.fn(), navigate: vi.fn(), preview: vi.fn(),
  type: (() => {}) as (name: string, value: string) => void, known: vi.fn(),
}));
vi.mock('react-router-dom', async original => ({
  ...await original<typeof import('react-router-dom')>(), useNavigate: () => fixture.navigate,
}));
vi.mock('../../lib/supabase', () => ({ supabase: {
  auth: { getUser: fixture.getUser }, rpc: fixture.read, functions: { invoke: fixture.preview },
  from: (table: string) => {
    if (table === 'vehicles') return { select: () => ({ eq: () => ({ single: fixture.known }) }) };
    if (table === 'user_contributions') return { select: () => ({ eq: () => ({ eq: async () => ({ count: 0 }) }) }), insert: async () => ({ error: null }) };
    if (table === 'timeline_events') return { insert: async () => ({ error: null }) };
    if (table !== 'discovered_vehicles') throw new Error('Unexpected access');
    return { upsert: fixture.upsert };
  },
} }));
vi.mock('../../services/aiDataIngestion', () => ({ ingestVehicle: fixture.ingest }));
vi.mock('../../services/globalUploadQueue', () => ({ uploadQueue: { addFiles: fixture.queue } }));
vi.mock('../../services/timelineEventService', () => ({
  TimelineEventService: { createVehicleCreationEvent: fixture.event },
}));
vi.mock('../../components/TitleScan', () => ({ default: () => null }));
vi.mock('./components/VehicleFormFields', () => ({
  default: ({ onFieldChange }: { onFieldChange: typeof fixture.type }) => { fixture.type = onFieldChange; return null; },
}));
vi.mock('./components/VerificationProgress', () => ({ default: () => null }));
vi.mock('../../utils/imageMetadata', () => ({
  extractImageMetadata: async (file: File) => ({ fileName: file.name, fileSize: file.size }),
  getEventLocationFromImages: () => null,
}));
import AddVehicle from './AddVehicle';

let root: Root, host: HTMLDivElement;
const draft = JSON.stringify({ make: 'Fixture', model: 'Coupe' });
const button = (label: string) => [...host.querySelectorAll('button')].find(el => el.textContent?.includes(label))!;
const click = (label: string) => act(async () => button(label).click());
const render = (id: string, mode: 'page' | 'modal' = 'modal') => act(async () => {
  const user = { id };
  root.render(<MemoryRouter><AuthContext.Provider value={{ user, session: { user }, loading: false }}>
    <AddVehicle mode={mode} onClose={fixture.close} onSuccess={fixture.success} />
  </AuthContext.Provider></MemoryRouter>);
});
async function submit(files: File[]) {
  if (files.length) {
    const input = host.querySelector('input[type=file]')!;
    Object.defineProperty(input, 'files', { value: files });
    await act(async () => { input.dispatchEvent(new Event('change', { bubbles: true })); });
  }
  await act(async () => host.querySelector<HTMLButtonElement>('button[type=submit]')!.click());
  await click('Confirm & Create Vehicle');
}
beforeEach(() => {
  vi.resetAllMocks();
  Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
  const store = new Map<string, string>();
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => store.get(key) ?? null,
    setItem: (key: string, value: string) => { store.set(key, value); },
    removeItem: (key: string) => { store.delete(key); },
  });
  vi.stubGlobal('URL', class extends URL { static createObjectURL = vi.fn(() => 'blob:fixture'); static revokeObjectURL = vi.fn(); });
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  localStorage.setItem('addVehicleFormData', draft);
  fixture.getUser.mockResolvedValue({ data: { user: { id: 'A' } }, error: null });
  fixture.ingest.mockResolvedValue({ status: 'created', vehicle_id: 'saved-id' });
  fixture.read.mockResolvedValue({ data: { year: 1973, make: 'Fixture', model: 'Coupe' } });
  fixture.upsert.mockResolvedValue({ error: null });
  fixture.queue.mockResolvedValue(true);
  fixture.known.mockResolvedValue({ data: null, error: { code: 'PGRST116' } });
});
afterEach(async () => {
  await act(async () => root.unmount());
  host.remove();
  localStorage.removeItem('addVehicleFormData');
  vi.restoreAllMocks(); vi.unstubAllGlobals();
});

describe('saved vehicle with unconfirmed photos', () => {
  it('keeps both originals after false and thrown handoffs, then retries just the photos once', async () => {
    const files = ['a', 'b'].map(byte => new File([byte], 'same.png', { type: 'image/png', lastModified: 1 }));
    fixture.queue.mockResolvedValueOnce(false).mockRejectedValueOnce(new Error('storage unavailable'));
    await render('A');
    await submit(files);
    expect(host.textContent).toContain('Vehicle saved');
    expect(host.querySelector('[role=alert]')?.textContent).toContain('2 photos');
    expect(button('Confirm & Create Vehicle')).toBeUndefined();
    expect(localStorage.getItem('addVehicleFormData')).toBe(draft);
    const download = vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {});
    await click('Save 2.');
    expect(download).toHaveBeenCalledOnce();
    expect(URL.createObjectURL).toHaveBeenLastCalledWith(files[1]);
    await click('Retry photos only');
    expect(fixture.close).not.toHaveBeenCalled();
    expect(fixture.success).not.toHaveBeenCalled();
    expect(fixture.navigate).not.toHaveBeenCalled();
    await click('Retry photos only');
    expect(fixture.queue).toHaveBeenCalledTimes(3);
    for (const [id, name, originals, owner] of fixture.queue.mock.calls) {
      expect([id, name, owner]).toEqual(['saved-id', '1973 Fixture Coupe', 'A']);
      files.forEach((file, i) => expect(originals[i]).toBe(file));
    }
    expect(fixture.ingest).toHaveBeenCalledOnce();
    expect(fixture.event).toHaveBeenCalledOnce();
    expect(fixture.upsert).toHaveBeenCalledOnce();
    expect(fixture.success).toHaveBeenCalledExactlyOnceWith('saved-id');
    expect(fixture.close).toHaveBeenCalledOnce();
    expect(localStorage.getItem('addVehicleFormData')).toBeNull();
  });

  it('retains a late refusal only for the selecting account and prevents double retry', async () => {
    const original = new File(['paper'], 'title-a.png', { type: 'image/png' });
    let resolve!: (accepted: boolean) => void;
    fixture.queue.mockImplementation(() => new Promise<boolean>(done => { resolve = done; }));
    await render('A', 'page');
    await submit([original]);
    await render('B', 'page');
    await act(async () => resolve(false));
    expect(host.textContent).not.toContain('title-a.png');
    expect(host.textContent).not.toContain('Vehicle saved');
    expect(button('Retry photos only')).toBeUndefined();
    expect(fixture.navigate).not.toHaveBeenCalled();
    fixture.getUser.mockResolvedValueOnce({ data: { user: { id: 'B' } } });
    await render('A', 'page');
    expect(host.textContent).not.toContain('title-a.png');
    expect(button('Finish without retrying').disabled).toBe(true);
    await render('B', 'page');
    await render('A', 'page');
    expect(host.textContent).toContain('title-a.png');
    await click('Retry photos only');
    await click('Retry photos only');
    expect(fixture.queue).toHaveBeenCalledTimes(2);
    expect(fixture.queue.mock.calls[1][2][0]).toBe(original);
    expect(fixture.queue.mock.calls[1][3]).toBe('A');
    await act(async () => resolve(true));
    expect(fixture.navigate).toHaveBeenCalledExactlyOnceWith('/vehicle/saved-id');
    expect(fixture.ingest).toHaveBeenCalledOnce();
  });

  it('uses the confirmed vehicle ID even when readback fails after save', async () => {
    fixture.read.mockRejectedValueOnce(new Error('lost connection'));
    await render('A');
    await submit([new File(['pixel'], 'photo.jpg', { type: 'image/jpeg' })]);
    expect(host.textContent).toContain('Vehicle saved');
    expect(fixture.queue).not.toHaveBeenCalled();
    await click('Retry photos only');
    expect(fixture.queue).toHaveBeenCalledExactlyOnceWith('saved-id', 'Vehicle', expect.any(Array), 'A');
    expect(fixture.ingest).toHaveBeenCalledOnce();
    expect(fixture.success).toHaveBeenCalledExactlyOnceWith('saved-id');
  });

  it('keeps a late vehicle receipt with its original account across a switch during readback', async () => {
    let finishRead!: (value: unknown) => void;
    fixture.read.mockImplementationOnce(() => new Promise(resolve => { finishRead = resolve; }));
    await render('A');
    await submit([new File(['pixel'], 'private.png', { type: 'image/png' })]);
    await render('B');
    await act(async () => finishRead({ data: { id: 'saved-id' } }));
    expect(fixture.event).not.toHaveBeenCalled();
    expect(fixture.queue).not.toHaveBeenCalled();
    expect(host.textContent).not.toContain('private.png');
    await render('A');
    expect(host.textContent).toContain('private.png');
    await click('Retry photos only');
    expect(fixture.queue).toHaveBeenCalledExactlyOnceWith('saved-id', 'Vehicle', expect.any(Array), 'A');
    expect(fixture.ingest).toHaveBeenCalledOnce();
  });

  it('requires an explicit choice to release a refused selection without another submission', async () => {
    fixture.queue.mockResolvedValueOnce(false);
    vi.spyOn(window, 'confirm').mockReturnValueOnce(false).mockReturnValueOnce(true);
    await render('A');
    await submit([new File(['pixel'], 'photo.jpg', { type: 'image/jpeg' })]);
    await click('Finish without retrying');
    expect(fixture.success).not.toHaveBeenCalled();
    expect(host.textContent).toContain('photo.jpg');
    await click('Finish without retrying');
    expect(fixture.success).toHaveBeenCalledExactlyOnceWith('saved-id');
    expect(fixture.close).toHaveBeenCalledOnce();
    expect(fixture.queue).toHaveBeenCalledOnce();
    expect(fixture.ingest).toHaveBeenCalledOnce();
  });

  it('completes a vehicle with no selected files without a queue operation', async () => {
    await render('A', 'page');
    await submit([]);
    expect(fixture.queue).not.toHaveBeenCalled();
    expect(fixture.navigate).toHaveBeenCalledExactlyOnceWith('/vehicle/saved-id');
  });
});

describe('what a person types about a car', () => {
  const type = (name: string, value: string) => act(async () => fixture.type(name, value));
  const paste = async () => {
    vi.useFakeTimers();
    await type('import_url', 'https://reno.craigslist.org/cto/d/1973-chevrolet-k5-blazer/7000000001.html');
    await act(async () => { await vi.advanceTimersByTimeAsync(1100); });
    vi.useRealTimers();
  };

  it('goes to ingest as their note, never as the description of the car', async () => {
    await render('A', 'page');
    await type('notes', ' ask 8, my friend knows the seller ');
    await submit([]);
    const [sent] = fixture.ingest.mock.calls[0];
    expect([sent.notes, sent.description]).toEqual(['ask 8, my friend knows the seller', undefined]);
  });

  it('is as they left it after a pasted link filled in the car', async () => {
    fixture.preview.mockResolvedValue({ data: { status: 'preview', parsed: { year: 1973, make: 'Chevrolet', model: 'K5 Blazer' }, price: 9000, location: 'Reno, NV' }, error: null });
    await render('A', 'page');
    await type('notes', 'mine');
    await type('discoverer_opinion', 'worth a look');
    await paste();
    expect(fixture.preview).toHaveBeenCalledOnce();
    await submit([]);
    const [sent] = fixture.ingest.mock.calls[0];
    expect([sent.year, sent.make, sent.notes, sent.description]).toEqual([1973, 'Chevrolet', 'mine', undefined]);
    expect(fixture.upsert.mock.calls[0][0].discovery_context).toBe('worth a look');
  });

  it('goes with the car when the pasted link leads to one that is already here', async () => {
    vi.stubGlobal('alert', vi.fn());
    fixture.known.mockResolvedValue({ data: { id: 'known-id', year: 1973, make: 'Chevrolet', model: 'K5 Blazer' }, error: null });
    await render('A', 'page');
    await type('discoverer_opinion', 'worth a look');
    await paste();
    expect(fixture.navigate).toHaveBeenCalledExactlyOnceWith('/vehicle/known-id');
    expect(fixture.upsert.mock.calls[0][0]).toMatchObject({ vehicle_id: 'known-id', discovery_context: 'worth a look' });
  });

  it('stays in the form when the car is refused, with the reason', async () => {
    fixture.ingest.mockResolvedValue({ status: 'rejected', reason: 'extractor skipped page: a parts listing' });
    await render('A', 'page');
    await type('notes', 'mine');
    await submit([]);
    expect(host.textContent).toContain('extractor skipped page: a parts listing');
    expect(fixture.navigate).not.toHaveBeenCalled();
    await submit([]);
    expect(fixture.ingest.mock.calls[1][0].notes).toBe('mine');
  });
});
