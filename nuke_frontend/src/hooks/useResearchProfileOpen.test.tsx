// @vitest-environment jsdom
import React, { act, StrictMode } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { MemoryRouter, Routes, Route } from 'react-router-dom';
import { AuthContext } from '../contexts/AuthContext';
import { ViewerWorkspace } from '../components/auth/ViewerWorkspace';
import { ResearchVisitScope, setWebResearchEnabled, useResearchPhotoIntent, useResearchProfileOpen } from './useResearchProfileOpen';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../lib/supabase', () => ({ supabase: { rpc } }));

const car = '20000000-0000-4000-8000-000000000001';
const otherCar = '20000000-0000-4000-8000-000000000002';
const a = '10000000-0000-4000-8000-000000000001';
const b = '10000000-0000-4000-8000-000000000002';
const ok = { data: { ok: true, skipped: 0 }, error: null };
let root: Root, container: HTMLDivElement;

// A manual lightbox target binds an account before its full image has loaded.
let visiblePhoto: ((id: string) => void) | undefined;
function Visit({ target }: { target: string | null }) {
  useResearchProfileOpen(target);
  const begin = useResearchPhotoIntent(target);
  return <button onClick={() => { visiblePhoto = begin(); }}>Open photograph</button>;
}

async function visit(route: string, target: string | null, owner: string | null) {
  await act(async () => root.render(
    <StrictMode><MemoryRouter>
      <Routes location={'/vehicle/' + route}><Route path="*" element={
        <AuthContext.Provider value={{ user: owner ? { id: owner } : null, loading: false, session: null }}>
          <ResearchVisitScope>
            <ViewerWorkspace fallback={null}><Visit target={target} /></ViewerWorkspace>
          </ResearchVisitScope>
        </AuthContext.Provider>
      } /></Routes>
    </MemoryRouter></StrictMode>,
  ));
  await act(async () => { await vi.advanceTimersByTimeAsync(16); });
}

beforeEach(() => {
  Object.assign(globalThis, { IS_REACT_ACT_ENVIRONMENT: true });
  vi.useFakeTimers();
  vi.stubGlobal('requestAnimationFrame', (fn: FrameRequestCallback) => setTimeout(() => fn(0), 1));
  vi.stubGlobal('cancelAnimationFrame', (id: number) => clearTimeout(id));
  vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
  const storage = new Map<string, string>();
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => storage.get(key) ?? null,
    setItem: (key: string, value: string) => storage.set(key, value),
    removeItem: (key: string) => storage.delete(key),
  });
  window.history.replaceState(null, '', '/vehicle/' + car + '?q=private-search#private-fragment');
  visiblePhoto = undefined;
  rpc.mockReset().mockImplementation(() => ({ abortSignal: () => Promise.resolve(ok) }));
  container = document.createElement('div');
  document.body.append(container);
  root = createRoot(container);
});

afterEach(async () => {
  await act(async () => root.unmount());
  container.remove();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
  vi.useRealTimers();
});

it('records one visible public opening and retries a transient failure with the same event', async () => {
  setWebResearchEnabled(a, true);
  rpc.mockImplementationOnce(() => ({ abortSignal: async () => ({ data: null, error: { code: '503' } }) }));
  vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('hidden');
  await visit(car, car, a);
  expect(rpc).not.toHaveBeenCalled();
  vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
  await act(async () => {
    document.dispatchEvent(new Event('visibilitychange'));
    document.dispatchEvent(new Event('visibilitychange'));
  });
  expect(rpc).toHaveBeenCalledTimes(2);
  const [name, payload] = rpc.mock.calls[0];
  expect(rpc.mock.calls[1]).toEqual([name, payload]);
  expect(name).toBe('record_my_research_signals');
  expect(payload).toEqual({
    p_capture_user_id: a, p_client: 'web', p_surface: 'vehicle_profile',
    p_events: [{ id: expect.any(String), at: expect.any(String), session_id: expect.any(String),
      item_id: 'vehicle:' + car, vehicle_id: car, kind: 'open_profile', source: 'nuke_web' }],
  });
});

it('binds a visit to its account before the public vehicle read resolves', async () => {
  setWebResearchEnabled(a, true);
  setWebResearchEnabled(b, true);
  await visit(car, null, a);
  await visit(car, car, b);
  await visit(car, car, a);
  expect(rpc).not.toHaveBeenCalled();
  await visit(otherCar, otherCar, b);
  expect(rpc).toHaveBeenCalledTimes(1);
  expect(rpc.mock.calls[0][1].p_capture_user_id).toBe(b);
});

it('retains a sent visit across real ViewerWorkspace remounts until a new route opens', async () => {
  setWebResearchEnabled(a, true);
  setWebResearchEnabled(b, true);
  await visit(car, car, a);
  await visit(car, car, b);
  await visit(car, car, a);
  expect(rpc).toHaveBeenCalledTimes(1);
  await visit(otherCar, otherCar, b);
  expect(rpc.mock.calls.map(([, payload]) => payload.p_capture_user_id)).toEqual([a, b]);
});

it('keeps private, signed-out, and opted-out visits outside the map after sign-in or re-enabling', async () => {
  setWebResearchEnabled(a, true);
  await visit(car, null, a);
  await visit(otherCar, otherCar, null);
  await visit(otherCar, otherCar, a);
  setWebResearchEnabled(a, false);
  await visit(car, car, a);
  setWebResearchEnabled(a, true);
  await act(async () => { document.dispatchEvent(new Event('visibilitychange')); });
  expect(rpc).not.toHaveBeenCalled();
});

it('requires separate photo permission, binds each deliberate open, and sends only the exact image and public vehicle', async () => {
  setWebResearchEnabled(a, true);
  await visit(car, car, a);
  await act(async () => container.querySelector('button')!.click());
  expect(visiblePhoto).toBeUndefined();
  setWebResearchEnabled(a, false);
  setWebResearchEnabled(a, true, 'photos');
  await visit(otherCar, otherCar, a);
  rpc.mockClear();
  await act(async () => container.querySelector('button')!.click());
  expect(rpc).not.toHaveBeenCalled();
  const image = '30000000-0000-4000-8000-000000000001';
  await act(async () => { visiblePhoto?.(image); visiblePhoto?.(image); });
  expect(rpc).toHaveBeenCalledTimes(1);
  expect(rpc.mock.calls[0][1]).toEqual({
    p_capture_user_id: a, p_client: 'web', p_surface: 'vehicle_profile', p_events: [{
      id: expect.any(String), session_id: expect.any(String), at: expect.any(String), image_id: image, item_id: 'image:' + image,
      vehicle_id: otherCar, source: 'nuke_web', kind: 'photo_open',
    }],
  });
  await act(async () => { container.querySelector('button')!.click(); visiblePhoto?.(image); });
  expect(rpc).toHaveBeenCalledTimes(2);
  expect(rpc.mock.calls[0][1].p_events[0].id).not.toEqual(rpc.mock.calls[1][1].p_events[0].id);
});

it('drops an image that loads after opt-out, after a switch or after leaving the public vehicle', async () => {
  setWebResearchEnabled(a, true, 'photos');
  setWebResearchEnabled(b, true, 'photos');
  await visit(car, car, a); await act(async () => container.querySelector('button')!.click());
  const pending = visiblePhoto;
  setWebResearchEnabled(a, false, 'photos');
  await act(async () => pending?.('image'));
  setWebResearchEnabled(a, true, 'photos');
  await visit(car, car, b); await act(async () => { pending?.('image'); container.querySelector('button')!.click(); });
  expect(visiblePhoto).toBeUndefined();
  await visit(otherCar, null, b); await act(async () => container.querySelector('button')!.click());
  expect(visiblePhoto).toBeUndefined();
  expect(rpc).not.toHaveBeenCalled();
});
