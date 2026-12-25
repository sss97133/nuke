// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({
  rows: [] as any[], events: [] as any[], sessions: [] as any[], citedIds: [] as string[], fetch: vi.fn(), requests: [] as any[],
  session: null as { user: { id: string }; access_token: string } | null,
  authEvent: vi.fn(), count: vi.fn(), add: vi.fn(), resume: vi.fn(),
}));
vi.mock('../../pages/vehicle-profile/hooks/useVehicleImageEvidence', async original => ({
  ...await original<typeof import('../../pages/vehicle-profile/hooks/useVehicleImageEvidence')>(),
  useVehicleImageEvidence: () => ({ data: { citedImages: fixture.citedIds.map(id => ({ image: { id }, citations: [] })) }, isPending: false, isError: false }),
}));
vi.mock('../../lib/fetchVehicleImages', () => ({ fetchVehicleImages: (...args: any[]) => fixture.fetch(...args) }));
vi.mock('../../lib/supabase', () => {
  const meta = { id: 'vehicle-fixture', year: 2006, make: 'Pontiac', model: 'Solstice',
    profile_origin: 'bat_import', discovery_url: 'https://bringatrailer.com/listing/synthetic-fixture/' };
  const query = (table: string) => {
    const result = { data: table === 'vehicles' ? meta : table === 'vehicle_events' ? fixture.events : [], error: null, count: 0 };
    const chain: any = { then: (resolve: any) => Promise.resolve(result).then(resolve) };
    for (const key of ['select', 'eq', 'not', 'in', 'order', 'limit', 'is', 'or', 'gt', 'gte', 'lte', 'range', 'maybeSingle', 'single']) {
      chain[key] = (...args: any[]) => { fixture.requests.push({ table, key, args }); return chain; };
    }
    return chain;
  };
  return { supabase: { from: query, rpc: (name: string) => name === 'get_vehicle_sessions' ? Promise.resolve({ data: fixture.sessions, error: null }) : query('rpc'), auth: {
    getSession: async () => ({ data: { session: fixture.session } }),
    onAuthStateChange: (listener: (...args: any[]) => void) => {
      fixture.authEvent.mockImplementation(listener);
      return { data: { subscription: { unsubscribe() {} } } };
    },
  } } };
});
vi.mock('../../services/globalUploadStatusService', () => ({ globalUploadStatusService: {} }));
vi.mock('../../services/uploadQueueService', () => ({
  GalleryUploadQueue: class {
    controller = new AbortController();
    signal = this.controller.signal;
    ownerId: string;
    vehicleId: string;
    constructor(ownerId: string, vehicleId: string) {
      this.ownerId = ownerId;
      this.vehicleId = vehicleId;
    }
    pendingCount() { return fixture.count(this.ownerId, this.vehicleId); }
    addFiles(files: File[]) { return fixture.add(this.ownerId, files); }
    resume() { return fixture.resume(this.ownerId, this.signal); }
    close() { this.controller.abort(); }
  },
}));
vi.mock('../../services/imageDisplayPriority', () => ({ sortImagesByPriority: (rows: any[]) => rows }));
vi.mock('../../services/imageSetService', () => ({ ImageSetService: {} }));
vi.mock('../image/ImageLightbox', () => ({ default: ({ imageId, title, description, onNext, onPrev }: any) => <>
  <div data-testid="lightbox">{imageId}</div><span data-testid="lightbox-title">{title}</span><span data-testid="lightbox-date">{description}</span>
  <button data-testid="lightbox-next" onClick={onNext}>Next</button><button data-testid="lightbox-prev" onClick={onPrev}>Previous</button>
</> }));
vi.mock('../onboarding/OnboardingSlideshow', () => ({ OnboardingSlideshow: () => null }));

import ImageGallery from './ImageGallery';
import VehicleFindingsCard from '../../pages/vehicle-profile/VehicleFindingsCard';

let root: Root;
let container: HTMLDivElement;
const photos = (count = 399) => Array.from({ length: count }, (_, index) => ({
  id: '10000000-0000-4000-8000-' + String(index).padStart(12, '0'),
  image_url: 'https://bringatrailer.com/wp-content/uploads/' + (index % 2 ? '2026/09' : '2025/02') + '/' + (index < 29 ? '2006_pontiac_solstice' : 'DSC') + '_' + index + '.jpg',
  source: 'bat_import', position: index, created_at: '2026-09-30T12:00:00Z',
  is_primary: index === 0, category: 'general', is_sensitive: false, is_document: false,
  // No client "trusted" marker; only the canonical loader determines this path.
}));
const galleryPhotos = () => [...container.querySelectorAll('img[src*="bringatrailer.com/wp-content/uploads/"]')];

beforeEach(() => {
  vi.useFakeTimers();
  fixture.rows = photos();
  fixture.sessions = [];
  fixture.events = [];
  fixture.citedIds = [];
  fixture.fetch.mockReset().mockImplementation(async (_id, _select, options) => {
    options?.onLoadCoverage?.({ loaded: fixture.rows.length, total: fixture.rows.length });
    return fixture.rows;
  });
  fixture.session = null;
  fixture.authEvent.mockReset();
  fixture.count.mockReset().mockResolvedValue(0);
  fixture.add.mockReset().mockResolvedValue(undefined);
  fixture.resume.mockReset();
  fixture.requests = [];
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  vi.stubGlobal('IntersectionObserver', class {
    callback: any;
    constructor(callback: any) { this.callback = callback; }
    observe() { queueMicrotask(() => this.callback([{ isIntersecting: true }])); }
    disconnect() {}
    unobserve() {}
  });
  container = document.createElement('div');
  document.body.appendChild(container);
  root = createRoot(container);
});
afterEach(async () => {
  await act(async () => { root.unmount(); });
  container.remove();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

async function mount(props: Record<string, any> = {}) {
  await act(async () => {
    root.render(<ImageGallery vehicleId="vehicle-fixture" showUpload={false} galleryView="FULL" {...props} />);
  });
  // Exercise the real component's progressive loading and metadata effect.
  for (let i = 0; i < 20; i++) await act(async () => { await vi.advanceTimersByTimeAsync(500); });
}

// Each case renders 399 rows through 20 timer steps (about 0.6 s locally, near 5 s on loaded CI runners; one timed out on 2026-10-13).
describe('ImageGallery canonical database rows', { timeout: 20_000 }, () => {
  const lot = 'https://carsandbids.com/auctions/AbCd1234/1999-car';
  const auctionPhotos = () => photos(4).map((r, i) => ({
    ...r, source: 'external_import', is_primary: false, exif_source_url: lot,
    image_url: 'https://media.carsandbids.com/cdn-cgi/image/width=' + (i ? 2080 : 542) +
      ',quality=80/hash/photos/' + ['Key', 'Key', 'key', 'Key/edit/1'][i] + '.jpg?t=' + i,
  }));
  const renders = () => [...container.querySelectorAll('img[src*="media.carsandbids.com"]')];

  it.each(['GRID', 'SOURCE'])('defers offscreen photos, retries only the same source and opens the retained ID in %s', async galleryView => {
    fixture.rows = photos(4);
    await mount({ galleryView });
    const images = galleryPhotos();
    expect(images).toHaveLength(4);
    expect(images.map(image => image.getAttribute('loading'))).toEqual(Array(4).fill('lazy'));
    const first = images[0] as HTMLImageElement;
    const original = fixture.rows[0].image_url;
    expect(first.src).toBe(original + '?w=600');
    await act(async () => first.dispatchEvent(new Event('error')));
    expect(first.src).toBe(original);
    await act(async () => first.dispatchEvent(new Event('error')));
    expect(container.textContent).toContain('IMAGE UNAVAILABLE');
    expect(images[1].getAttribute('src')).toBe(fixture.rows[1].image_url + '?w=600');
    await act(async () => (images[1] as HTMLImageElement).click());
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows[1].id);
  });

  it('shows one full render per exact path for the same lot, keeps edits and case, reports one source link', async () => {
    fixture.rows = auctionPhotos();
    const onReadCount = vi.fn(), onAnalysisRead = vi.fn();
    await mount({ galleryView: 'GRID', onReadCount, onAnalysisRead });
    expect(onReadCount.mock.calls.at(-1)?.[0]).toMatchObject({ shown: 3, carsBidsUrl: lot });
    expect(onAnalysisRead.mock.calls.at(-1)?.[0].images).toHaveLength(3);
    expect(container.querySelector('[title="Source: External"]')).toBeNull();
    expect(renders()).toHaveLength(3);
    expect(renders().some(img => img.getAttribute('src')?.includes('542'))).toBe(false);
    await act(async () => renders()[0].dispatchEvent(new MouseEvent('click', { bubbles: true })));
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows[1].id);
  });

  it('keeps the original image by ID for an explicit evidence selection', async () => {
    fixture.rows = auctionPhotos();
    await mount({ galleryFilter: { imageIds: [fixture.rows[0].id] } });
    expect(renders()).toHaveLength(1);
    await act(async () => renders()[0].dispatchEvent(new MouseEvent('click', { bubbles: true })));
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows[0].id);
  });

  it('finds the thumbnail on its own date even when a wider copy arrived later', async () => {
    fixture.rows = auctionPhotos().slice(0, 2);
    fixture.rows[0].created_at = '2025-11-15T12:00:00Z';
    await mount({ galleryFilter: { dateRange: ['2025-11-15', '2025-11-15'] } });
    expect(renders()).toHaveLength(1);
    await act(async () => renders()[0].dispatchEvent(new MouseEvent('click', { bubbles: true })));
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows[0].id);
  });

  it('opens the exact thumbnail named in a session rather than losing it to another size', async () => {
    fixture.rows = auctionPhotos().slice(0, 2);
    fixture.sessions = [{ session_id: 'session', session_start: '2026-09-30T12:00:00Z', image_ids: [fixture.rows[0].id], image_count: 1 }];
    await mount({ galleryView: 'SESSIONS' });
    expect(renders()).toHaveLength(1);
    await act(async () => renders()[0].dispatchEvent(new MouseEvent('click', { bubbles: true })));
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows[0].id);
  });

  it('recognizes signed-out media without EXIF and keeps a classification on the render that was read', async () => {
    fixture.rows = auctionPhotos().slice(0, 2).map(row => ({ ...row, exif_source_url: undefined }));
    fixture.rows[0].ai_classification = { image_type: 'exterior' };
    const onReadCount = vi.fn(), onAnalysisRead = vi.fn();
    await mount({ galleryView: 'GRID', onReadCount, onAnalysisRead });
    expect(onReadCount.mock.calls.at(-1)?.[0]).toMatchObject({ shown: 1, carsBidsMedia: true, carsBidsUrl: undefined });
    expect(onAnalysisRead.mock.calls.at(-1)?.[0].images.map((row: any) => row.id)).toEqual([fixture.rows[0].id]);
    expect(renders()).toHaveLength(1);
  });

  it('keeps sightings at different auctions and declines a shared label', async () => {
    fixture.rows = auctionPhotos().slice(0, 2);
    fixture.rows[1].exif_source_url = lot.replace('AbCd', 'abcd');
    const onReadCount = vi.fn();
    await mount({ galleryView: 'GRID', onReadCount });
    expect(onReadCount.mock.calls.at(-1)?.[0].carsBidsUrl).toBeUndefined();
    expect(renders()).toHaveLength(2);
  });

  it('closes the old login immediately and discards a late upload response on the same vehicle', async () => {
    fixture.rows = photos(1);
    fixture.session = { user: { id: 'a' }, access_token: 'fixture-a' };
    fixture.count.mockImplementation(async id => id === 'a' ? 1 : 0);
    let finish!: (value: unknown) => void;
    fixture.resume.mockReturnValue(new Promise(resolve => { finish = resolve; }));
    await mount({ viewerKey: 'a', galleryView: 'GRID' });
    const resume = () => [...container.querySelectorAll('button')].find(button => /resume upload/i.test(button.textContent || ''));
    expect(resume()).toBeDefined();
    await act(async () => resume()!.click());
    const [ownerId, signal] = fixture.resume.mock.calls[0];
    expect(ownerId).toBe('a');
    expect(signal.aborted).toBe(false);
    fixture.session = { user: { id: 'b' }, access_token: 'fixture-b' };
    await act(async () => {
      fixture.authEvent('SIGNED_IN', fixture.session);
      expect(signal.aborted).toBe(true);
      root.render(<ImageGallery vehicleId="vehicle-fixture" viewerKey="b" showUpload={false} galleryView="GRID" />);
    });
    await act(async () => finish({ errors: ['private refusal'], notes: [], imageIds: [], duplicates: 0 }));
    expect(fixture.count).toHaveBeenLastCalledWith('b', 'vehicle-fixture');
    expect(resume()).toBeUndefined();
    expect(container.textContent).not.toMatch(/private refusal|upload failed|uploading images/i);
    expect(fixture.resume).toHaveBeenCalledOnce();
  });

  it('keeps the first photo recoverable in an empty gallery and reports a failed save', async () => {
    fixture.rows = [];
    fixture.session = { user: { id: 'a' }, access_token: 'fixture-a' };
    fixture.count.mockResolvedValue(1);
    fixture.add.mockRejectedValueOnce(new Error('quota'));
    await mount({ viewerKey: 'a' });
    const input = container.querySelector<HTMLInputElement>('input[type=file]')!;
    const selected = new File(['synthetic'], 'title.png', { type: 'image/png' });
    Object.defineProperty(input, 'files', { value: [selected] });
    await act(async () => { input.dispatchEvent(new Event('change', { bubbles: true })); });
    expect(fixture.add).toHaveBeenCalledWith('a', [selected]);
    expect(fixture.resume).not.toHaveBeenCalled();
    expect(container.textContent).toMatch(/not saved/i);
    expect(container.textContent).toMatch(/resume upload \(1 file\)/i);
  });

  it('does not delay gallery reads for a private count or show it after sign-out', async () => {
    fixture.rows = photos(1);
    fixture.session = { user: { id: 'a' }, access_token: 'fixture-a' };
    let finish!: (count: number) => void;
    fixture.count.mockReturnValue(new Promise(resolve => { finish = resolve; }));
    await mount({ viewerKey: 'a' });
    expect(galleryPhotos()).toHaveLength(1);
    await act(async () => { fixture.authEvent('SIGNED_OUT', null); finish(7); });
    expect(container.textContent).not.toMatch(/resume upload|7 files/i);
  });

  it('opens an analysis count into the same deduplicated photos and lightbox collection', async () => {
    fixture.rows = photos(4).map((row, index) => ({ ...row,
      ai_classification: index < 2 ? { image_type: 'vehicle_exterior' } : null,
      ai_byok_scene: index % 2 === 0 ? 'body_exterior' : null,
      ai_review_version: index === 0 ? 'reviewed_image_analysis_v1' : null,
      ai_review_observation: index === 0 ? '11111111-1111-4111-8111-111111111111' : null,
    }));
    fixture.rows.push({ ...fixture.rows[0], id: 'duplicate-url' });
    const reads = vi.fn();
    function Harness() {
      const [read, setRead] = React.useState<any>(null), [filter, setFilter] = React.useState<any>(null);
      const record = React.useCallback((value: any) => { reads(value); setRead(value); }, []);
      return <><VehicleFindingsCard vehicleId="vehicle-fixture" viewerKey="anonymous" read={read}
        onRetry={() => {}} onSelectImages={(imageIds, label) => setFilter({ imageIds, label })} />
        <ImageGallery vehicleId="vehicle-fixture" showUpload={false} galleryView="FULL"
          galleryFilter={filter} onAnalysisRead={record} /></>;
    }
    await act(async () => root.render(<Harness />));
    await act(async () => { await vi.advanceTimersByTimeAsync(500); });
    expect(reads.mock.calls.at(-1)?.[0].images).toHaveLength(4);
    const reviewed = container.querySelector<HTMLButtonElement>('[aria-label="Show 1 reviewed images"]')!;
    expect(reviewed.textContent).toBe('1 / 4');
    await act(async () => reviewed.click());
    expect(galleryPhotos().map(image => (image as HTMLImageElement).src)).toEqual([fixture.rows[0].image_url]);
    const count = container.querySelector<HTMLButtonElement>('[aria-label="Show 2 detailed observations images"]')!;
    expect(count.textContent).toBe('2 / 4');
    await act(async () => count.click());
    expect(galleryPhotos()).toHaveLength(2);
    expect(galleryPhotos().map(image => (image as HTMLImageElement).src)).toEqual([fixture.rows[0].image_url, fixture.rows[2].image_url]);
    await act(async () => galleryPhotos()[0].dispatchEvent(new MouseEvent('click', { bubbles: true })));
    expect(container.querySelector('[data-testid="lightbox-title"]')?.textContent).toBe('1 of 2');
    await act(async () => container.querySelector<HTMLButtonElement>('[data-testid="lightbox-next"]')!.click());
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows[2].id);
    // Filtering does not shrink the analysis denominator or issue a second source read.
    expect(count.textContent).toBe('2 / 4');
    expect(fixture.fetch).toHaveBeenCalledOnce();
  });

  it.each(['timeout', 'success'])('keeps photos usable during analysis and reports %s independently', async outcome => {
    const onAnalysisRead = vi.fn(), onReadCount = vi.fn();
    let finish!: () => void;
    fixture.fetch.mockImplementationOnce((_id, _select, options) => {
      options.onFirstPage({ rows: [...photos(3), photos(1)[0]], coverage: { loaded: 4, total: 1329 } });
      return new Promise((resolve, reject) => {
        finish = () => {
          if (outcome === 'timeout') return reject(new Error('reading timed out'));
          options.onLoadCoverage({ loaded: 5, total: 5 });
          resolve(photos(5).map(row => ({ ...row, ai_byok_scene: 'exterior' })));
        };
      });
    });
    if (outcome === 'timeout') fixture.fetch.mockRejectedValueOnce(new Error('reading timed out'));
    await mount({ onAnalysisRead, onReadCount });
    expect(galleryPhotos()).toHaveLength(3);
    expect(onAnalysisRead.mock.calls.at(-1)?.[0]).toMatchObject({ status: 'loading', images: [] });
    expect(onReadCount.mock.calls.at(-1)?.[0]).toMatchObject({ shown: 3, partial: true });
    await act(async () => { finish(); });
    const read = onAnalysisRead.mock.calls.at(-1)?.[0];
    if (outcome === 'timeout') {
      expect(container.querySelector('[role="alert"]')?.textContent).toContain('could not finish loading');
      expect(galleryPhotos()).toHaveLength(3);
      expect(read).toMatchObject({ status: 'error', images: [], readAt: null });
      await act(async () => galleryPhotos()[0].dispatchEvent(new MouseEvent('click', { bubbles: true })));
      expect(container.querySelector('[data-testid="lightbox-title"]')?.textContent).toBe('1 of 3');
      await act(async () => container.querySelector<HTMLButtonElement>('[data-testid="lightbox-next"]')!.click());
      expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(photos(3)[1].id);
    } else {
      expect(galleryPhotos()).toHaveLength(5);
      expect(read.status).toBe('ready');
      expect(read.images[0].ai_scan_metadata.byok_deep_analysis.scene_type).toBe('exterior');
      expect(onReadCount.mock.calls.at(-1)?.[0]).toMatchObject({ shown: 5, partial: false });
    }
    expect(fixture.fetch).toHaveBeenCalledTimes(outcome === 'timeout' ? 2 : 1);
  });

  it('reports source failures without reusing a prior successful analysis population', async () => {
    fixture.fetch.mockRejectedValue(new Error('source unavailable'));
    const onAnalysisRead = vi.fn(), onReadCount = vi.fn();
    await mount({ onAnalysisRead, onReadCount });
    expect(onAnalysisRead.mock.calls.at(-1)?.[0]).toMatchObject({ status: 'error', images: [], readAt: null });
    expect(onReadCount.mock.calls.at(-1)?.[0]).toMatchObject({ failed: true });
  });

  it('does not count URL-only fallback tiles as admitted image analysis', async () => {
    fixture.rows = [];
    const onAnalysisRead = vi.fn();
    await mount({ fallbackImageUrls: ['https://bringatrailer.com/wp-content/uploads/2026/09/fallback.jpg'], onAnalysisRead });
    expect(onAnalysisRead.mock.calls.at(-1)?.[0]).toMatchObject({ status: 'ready', images: [] });
  });

  it('keeps an empty exact-image filter empty', async () => {
    fixture.rows = photos(4); const onReadCount = vi.fn();
    await mount({ galleryFilter: { imageIds: [] }, onReadCount });
    expect(galleryPhotos()).toHaveLength(0);
    expect(onReadCount.mock.calls.at(-1)?.[0].shown).toBe(0);
  });
  it('keeps an exact cited engine image with no zone in the selected gallery', async () => {
    fixture.rows = photos(3);
    fixture.rows[1].vehicle_zone = 'mech_engine_bay';
    fixture.citedIds = [fixture.rows[0].id];
    const onReadCount = vi.fn();
    await mount({ galleryFilter: { field: 'engine_type', label: '455 V8' }, onReadCount });
    expect(galleryPhotos()).toHaveLength(2);
    expect(onReadCount.mock.calls.at(-1)?.[0].shown).toBe(2);
  });
  it('lets an explicit image-id selection define its population before a topic filter', async () => {
    fixture.rows = photos(3);
    const onReadCount = vi.fn();
    await mount({ galleryFilter: { field: 'engine_type', imageIds: [fixture.rows[0].id], label: 'Selected source' }, onReadCount });
    expect(galleryPhotos()).toHaveLength(1);
    expect(onReadCount.mock.calls.at(-1)?.[0].shown).toBe(1);
  });
  it.each([false, true])('groups the complete classified collection and opens a source beyond the thumbnail page (filtered=%s)', async (filtered) => {
    vi.stubGlobal('IntersectionObserver', class { observe() {} disconnect() {} unobserve() {} });
    fixture.rows = photos(120).map((photo, index) => ({ ...photo,
      category: index % 2 ? 'detail' : 'general',
      ai_classification: { image_type: index === 119 ? 'engine_bay' : 'vehicle_exterior' },
    }));
    const galleryFilter = filtered ? { category: 'detail' } : undefined;
    const eligible = fixture.rows.filter(row => !filtered || row.category === 'detail');
    await mount({ galleryView: 'ZONES', galleryFilter });
    const exterior = container.querySelector('[data-zone-section="exterior"]');
    const engine = container.querySelector('[data-zone-section="engine_bay"]');
    expect(exterior?.querySelectorAll('img')).toHaveLength(eligible.length - 1);
    expect(engine?.querySelectorAll('img')).toHaveLength(1);
    expect(container.querySelector('[data-zone-section="uncategorized"]')).toBeNull();
    expect(container.querySelector('[data-gallery-load-more]')).toBeNull();
    await act(async () => engine!.querySelector('[role="button"]')!.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })));
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows[119].id);
    expect(container.querySelector('[data-testid="lightbox-title"]')?.textContent).toBe(`${eligible.length} of ${eligible.length}`);
    await act(async () => container.querySelector('[data-testid="lightbox-next"]')!.dispatchEvent(new MouseEvent('click', { bubbles: true })));
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(eligible[0].id);
  });

  it('retains the selected part topic and its count across full-size and session views', async () => {
    fixture.rows = photos(4);
    fixture.rows[0].vehicle_zone = 'mech_drivetrain';
    fixture.rows[1].vehicle_zone = 'mech_engine_bay';
    fixture.rows[2].ai_byok_narrative = 'Transmission staged above the frame.';
    fixture.rows[3].vehicle_zone = 'ext_front';
    fixture.sessions = [{ session_id: 'session', session_start: '2026-09-30T12:00:00Z', image_ids: fixture.rows.map(row => row.id), image_count: 4 }];
    const galleryFilter = { field: 'transmission', label: '6L90' }, onReadCount = vi.fn();
    await mount({ galleryFilter, onReadCount });
    expect(galleryPhotos()).toHaveLength(2);
    expect(onReadCount).toHaveBeenLastCalledWith({ vehicleId: 'vehicle-fixture', filterKey: JSON.stringify(galleryFilter), shown: 2, partial: false });
    await act(async () => root.render(<ImageGallery vehicleId="vehicle-fixture" showUpload={false} galleryView="SESSIONS" galleryFilter={galleryFilter} onReadCount={onReadCount} />));
    await act(async () => { await vi.advanceTimersByTimeAsync(500); });
    expect(galleryPhotos()).toHaveLength(2);
    expect(container.textContent).toContain('2 matching photos');
    expect(onReadCount.mock.calls.at(-1)?.[0].shown).toBe(2);
  });
  it.each([false, true])('navigates the full filtered collection before thumbnail paging (filtered=%s)', async (filtered) => {
    vi.stubGlobal('IntersectionObserver', class { observe() {} disconnect() {} unobserve() {} });
    fixture.rows.forEach((row, index) => { row.category = index % 2 === 0 ? 'detail' : 'general'; });
    const galleryFilter = filtered ? { category: 'detail' } : undefined;
    const eligible = fixture.rows.filter(row => !filtered || row.category === 'detail');
    await mount({ galleryFilter });
    expect(galleryPhotos()).toHaveLength(50);
    await act(async () => { galleryPhotos()[0].dispatchEvent(new MouseEvent('click', { bubbles: true })); });
    expect(container.querySelector('[data-testid="lightbox-title"]')?.textContent).toBe(`1 of ${eligible.length}`);
    await act(async () => { container.querySelector('[data-testid="lightbox-prev"]')!.dispatchEvent(new MouseEvent('click', { bubbles: true })); });
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(eligible.at(-1)!.id);
    expect(container.querySelector('[data-testid="lightbox-title"]')?.textContent).toBe(`${eligible.length} of ${eligible.length}`);
    await act(async () => { galleryPhotos()[49].dispatchEvent(new MouseEvent('click', { bubbles: true })); });
    await act(async () => { container.querySelector('[data-testid="lightbox-next"]')!.dispatchEvent(new MouseEvent('click', { bubbles: true })); });
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(eligible[50].id);
    expect(container.querySelector('[data-testid="lightbox-title"]')?.textContent).toBe(`51 of ${eligible.length}`);
    expect(galleryPhotos()).toHaveLength(50);
    // Changing layout cannot replace the selected image with the same thumbnail index.
    await act(async () => { root.render(<ImageGallery vehicleId="vehicle-fixture" showUpload={false} galleryView="INFO" galleryFilter={galleryFilter} />); });
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(eligible[50].id);
  });

  it.each(['FULL', 'INFO'])('pages all399 in %s when its nested column scrolls, with the sentinel after the photos', async (galleryView) => {
    let finishImageRead!: (value: unknown) => void;
    fixture.fetch.mockReturnValueOnce(new Promise(resolve => { finishImageRead = resolve; }));
    container.style.overflowY = 'auto';
    container.style.height = '300px';
    const roots: (Element | Document | null)[] = [];
    // Unlike the old always-intersecting stub, this models the two conditions
    // required at the column bottom: the correct scroll root and a final sentinel.
    vi.stubGlobal('IntersectionObserver', class {
      target: Element | null = null;
      root: Element | Document | null;
      callback: IntersectionObserverCallback;
      constructor(callback: IntersectionObserverCallback, options?: IntersectionObserverInit) {
        this.callback = callback;
        this.root = options?.root ?? null;
        roots.push(this.root);
      }
      onScroll = () => {
        if (!this.target || this.root !== container || container.scrollTop <= 0) return;
        const lastPhoto = galleryPhotos().at(-1);
        const afterImages = !!lastPhoto && !!(lastPhoto.compareDocumentPosition(this.target) & Node.DOCUMENT_POSITION_FOLLOWING);
        this.callback([{ target: this.target, isIntersecting: afterImages } as IntersectionObserverEntry], this as unknown as IntersectionObserver);
      };
      observe(target: Element) { this.target = target; (this.root ?? window).addEventListener('scroll', this.onScroll); }
      disconnect() { (this.root ?? window).removeEventListener('scroll', this.onScroll); }
      unobserve() { this.disconnect(); }
    });
    await mount({ galleryView });
    // The observer must attach when the delayed image read removes the placeholder.
    // A signed-out gallery no longer reads a private queue as part of loading.
    expect(galleryPhotos()).toHaveLength(0);
    expect(fixture.count).not.toHaveBeenCalled();
    await act(async () => { finishImageRead(fixture.rows); });
    const firstCount = galleryPhotos().length;
    expect(firstCount).toBeGreaterThan(0);
    expect(firstCount).toBeLessThan(399);
    expect(roots.length).toBeGreaterThan(0);
    expect(roots.every(scrollRoot => scrollRoot === container)).toBe(true);
    expect(container.querySelectorAll('[data-gallery-load-more]')).toHaveLength(1);
    await act(async () => { window.dispatchEvent(new Event('scroll')); await vi.advanceTimersByTimeAsync(500); });
    expect(galleryPhotos()).toHaveLength(firstCount);
    for (let i = 0; i < 20 && galleryPhotos().length < 399; i++) {
      const before = galleryPhotos().length;
      await act(async () => {
        container.scrollTop = before * 100;
        container.dispatchEvent(new Event('scroll'));
        await vi.advanceTimersByTimeAsync(500);
      });
      expect(galleryPhotos().length).toBeGreaterThan(before);
    }
    expect(galleryPhotos()).toHaveLength(399);
    expect(container.querySelectorAll('[data-gallery-load-more]')).toHaveLength(0);
    const last = galleryPhotos().at(-1)!;
    await act(async () => { last.dispatchEvent(new MouseEvent('click', { bubbles: true })); });
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows.at(-1)!.id);
  });

  it('keeps all399 admitted photos through filename/date heuristics and progressive navigation', async () => {
    await mount();
    expect(fixture.fetch).toHaveBeenCalledWith('vehicle-fixture', expect.any(String), expect.objectContaining({ includeMismatchFilter: true }));
    const rendered = galleryPhotos();
    expect(rendered).toHaveLength(399);
    expect(new Set(rendered.map(img => img.getAttribute('src'))).size).toBe(399);
    expect(rendered.filter(img => img.getAttribute('src')?.includes('/DSC_'))).toHaveLength(370);
    // Last image opens with its real database ID, rather than a synthetic URL row.
    await act(async () => { rendered.at(-1)!.dispatchEvent(new MouseEvent('click', { bubbles: true })); });
    expect(container.querySelector('[data-testid="lightbox"]')?.textContent).toBe(fixture.rows.at(-1)!.id);
  });

  // One mount per case: two mounts in one case ran past the 5 s budget on a slow runner (2026-10-13).
  it('says how many of the admitted photos loaded when the fetch left rows behind', async () => {
    fixture.fetch.mockImplementation(async (_vehicleId: string, _select: string, options: { onLoadCoverage?: (c: { loaded: number; total: number }) => void }) => {
      options?.onLoadCoverage?.({ loaded: 399, total: 1445 });
      return fixture.rows;
    });
    await mount();
    expect(container.textContent).toContain('399 of 1,445');
    expect(container.querySelector('[title*="399 of 1,445 admitted images loaded"]')).not.toBeNull();
  });

  it('keeps the plain count when every admitted photo loaded', async () => {
    fixture.fetch.mockImplementation(async (_vehicleId: string, _select: string, options: { onLoadCoverage?: (c: { loaded: number; total: number }) => void }) => {
      options?.onLoadCoverage?.({ loaded: 399, total: 399 });
      return fixture.rows;
    });
    await mount();
    expect(container.textContent).not.toContain(' of 399');
    expect(container.textContent).toMatch(/399 (photos|images)/);
  });

  it('keeps legacy URL fallback filtering separate from canonical admission', async () => {
    fixture.rows = [];
    await mount({ fallbackImageUrls: [
      'file:///private/photo.jpg',
      'https://bringatrailer.com/wp-content/uploads/2026/09/nav-logo.jpg',
      ...Array.from({ length: 3 }, (_, i) => 'https://bringatrailer.com/wp-content/uploads/2026/09/2006_pontiac_solstice_' + i + '.jpg'),
      'https://bringatrailer.com/wp-content/uploads/2026/09/unrelated.jpg',
    ] });
    const rendered = galleryPhotos();
    expect(rendered).toHaveLength(3);
    expect(rendered.every(img => img.getAttribute('src')?.includes('2006_pontiac_solstice'))).toBe(true);
  });

  it('joins the reads already out when the fallback arrives mid-load, and asks again after the load', async () => {
    const sent = (table: string, column: string) => fixture.requests.filter(r => r.table === table && r.key === 'eq' && r.args[0] === column).length;
    const counts = () => [sent('vehicles', 'id'), sent('vehicle_images', 'is_duplicate')];
    const gallery = (url: string) => root.render(<ImageGallery vehicleId="vehicle-fixture" showUpload={false} galleryView="FULL" fallbackImageUrls={[url]} />);
    const finish: Array<(rows: any[]) => void> = [];
    fixture.fetch.mockImplementation(() => new Promise(resolve => { finish.push(resolve); }));
    act(() => gallery('https://example.test/1.jpg'));
    act(() => gallery('https://example.test/2.jpg')); // the car read is still out
    await act(async () => { await vi.advanceTimersByTimeAsync(500); });
    await act(async () => gallery('https://example.test/3.jpg')); // the photo and duplicate reads are still out
    expect(counts()).toEqual([1, 1]);
    await act(async () => { finish.forEach(resolve => resolve(photos(3))); await vi.advanceTimersByTimeAsync(500); });
    expect(galleryPhotos()).toHaveLength(3);
    await act(async () => gallery('https://example.test/4.jpg'));
    expect(counts()).toEqual([1, 2]);
  });

  it('reads the BaT lots once, and accepts a car with several', async () => {
    fixture.events = [1, 2].map(n => ({ source_url: `https://bringatrailer.com/listing/lot-${n}/`, started_at: null, ended_at: `2026-0${n}-08T00:00:00Z`, sold_at: null, metadata: {} }));
    await mount();
    const events = fixture.requests.filter(r => r.table === 'vehicle_events');
    expect(events.filter(r => r.key === 'select')).toHaveLength(1);
    expect(events.filter(r => r.key === 'maybeSingle')).toEqual([]); // 406 when the car has two
  });

  it('dates listing photos from the only lot', async () => {
    fixture.events = [{ source_url: 'https://bringatrailer.com/listing/lot/', started_at: null, ended_at: '2026-03-15T12:00:00Z', sold_at: null, metadata: {} }];
    fixture.rows = photos(3);
    await mount();
    await act(async () => (galleryPhotos()[0] as HTMLImageElement).click());
    expect(container.querySelector('[data-testid="lightbox-date"]')?.textContent).toMatch(/^Mar [78], 2026$/); // seven days before the close
  });

  it('asks a second time when the photo read fails, without showing an error', async () => {
    fixture.fetch.mockRejectedValueOnce(new Error('timed out'));
    fixture.rows = photos(3);
    await mount();
    expect(fixture.fetch).toHaveBeenCalledTimes(2);
    expect(container.textContent).not.toContain('Failed to load');
    expect(galleryPhotos()).toHaveLength(3);
  });

  it('offers another try after two failures, and that try can succeed', async () => {
    fixture.fetch.mockRejectedValueOnce(new Error('timed out')).mockRejectedValueOnce(new Error('timed out'));
    fixture.rows = photos(3);
    await mount();
    expect(fixture.fetch).toHaveBeenCalledTimes(2);
    expect(container.querySelector('[role="alert"]')?.textContent).toContain('Failed to load vehicle images');
    await act(async () => { container.querySelector<HTMLButtonElement>('[role="alert"] button')!.click(); await vi.advanceTimersByTimeAsync(500); });
    expect(container.querySelector('[role="alert"]')).toBeNull();
    expect(galleryPhotos()).toHaveLength(3);
  });
});
