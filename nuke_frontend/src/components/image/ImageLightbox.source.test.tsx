// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

vi.mock('../../lib/supabase', () => ({ supabase: {
  channel: () => ({ on: () => ({ subscribe: () => ({}) }) }), removeChannel: vi.fn(),
  auth: { getSession: async () => ({ data: { session: null } }) },
} }));
vi.mock('../../hooks/useImageTags', () => ({ useImageTags: () => ({ tags: [], loading: false, createTag: vi.fn(), loadTags: vi.fn() }) }));
vi.mock('../../hooks/useImageAnalysis', () => ({ useImageAnalysis: () => ({ analyzing: false, analysisProgress: null, analyzeImage: vi.fn() }) }));
vi.mock('../../hooks/useAutoTagging', () => ({ useAutoTagging: () => ({ autoTagImage: vi.fn(), isTagging: false, progress: null }) }));
vi.mock('./ImageAIChat', () => ({ ImageAIChat: () => null }));
vi.mock('../common/FaviconIcon', () => ({ FaviconIcon: () => null }));
vi.mock('../parts/SpatialPartPopup', () => ({ default: () => null }));
vi.mock('./ManualAnnotationViewer', () => ({ ManualAnnotationViewer: () => null }));
vi.mock('../parts/ClickablePartModal', () => ({ ClickablePartModal: () => null }));
vi.mock('./AnnotoriousImageTagger', () => ({ AnnotoriousImageTagger: () => null }));
vi.mock('../../services/adminNotificationService', () => ({ AdminNotificationService: {} }));
vi.mock('react-hot-toast', () => ({ default: { error: vi.fn(), success: vi.fn() } }));

import ImageLightbox from './ImageLightbox';

let root: Root;
let host: HTMLDivElement;
const source = 'https://synthetic.supabase.co/storage/v1/object/public/photos/retained.HEIC';
const close = vi.fn();
const photo = () => document.querySelector('img[alt="Vehicle"]') as HTMLImageElement;
async function render(url = source, isOpen = true) {
  await act(async () => root.render(<ImageLightbox imageUrl={url} isOpen={isOpen} onClose={close} canEdit={false} />));
}

beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => {
  await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); vi.restoreAllMocks(); vi.unstubAllGlobals();
});

describe('lightbox retained source display', () => {
  it('mounts the full-frame browser rendition immediately without waiting for metadata', async () => {
    await render();
    const url = new URL(photo().src);
    expect(url.pathname).toBe('/storage/v1/render/image/public/photos/retained.HEIC');
    expect(Object.fromEntries(url.searchParams)).toEqual({ width: '1800', height: '1800', quality: '90', resize: 'contain', format: 'origin' });
    expect(photo().getAttribute('loading')).toBe('eager');
  });

  it('surfaces failure, retains the original source link, and retries with a fresh image node', async () => {
    await render(); const first = photo();
    await act(async () => first.dispatchEvent(new Event('error')));
    expect(document.querySelector('[role="alert"]')?.textContent).toContain('could not be loaded');
    expect(document.querySelector<HTMLAnchorElement>('[role="alert"] a')?.href).toBe(source);
    const retry = document.querySelector<HTMLButtonElement>('[role="alert"] button')!;
    await act(async () => retry.click());
    expect(photo()).not.toBe(first);
    expect(photo().src).toBe(first.src);
    expect(document.querySelector('[role="alert"]')).toBeNull();
    await act(async () => photo().dispatchEvent(new Event('load')));
    expect(document.querySelector('[role="alert"]')).toBeNull();
  });

  it('clears the old failure on navigation and keeps ordinary JPEG source URLs intact', async () => {
    await render(); const first = photo();
    await act(async () => first.dispatchEvent(new Event('error')));
    const next = 'https://images.example.test/next.jpg';
    await render(next);
    expect(photo()).not.toBe(first);
    expect(photo().src).toBe(next);
    expect(document.querySelector('[role="alert"]')).toBeNull();
    await render(next, false);
    expect(photo()).toBeNull();
  });

  it('offers a retry for a stalled request and clears the notice after a late successful load', async () => {
    vi.useFakeTimers();
    await render(); const first = photo();
    await act(async () => vi.advanceTimersByTime(14999));
    expect(document.querySelector('[role="alert"]')).toBeNull();
    await act(async () => vi.advanceTimersByTime(1));
    expect(document.querySelector('[role="alert"]')?.textContent).toContain('taking longer to load');
    expect(document.querySelector('[role="alert"]')?.textContent).not.toContain('could not be loaded');
    await act(async () => document.querySelector<HTMLButtonElement>('[role="alert"] button')!.click());
    expect(photo()).not.toBe(first);
    expect(document.querySelector('[role="alert"]')).toBeNull();
    await act(async () => vi.advanceTimersByTime(15000));
    expect(document.querySelector('[role="alert"]')?.textContent).toContain('taking longer to load');
    await act(async () => photo().dispatchEvent(new Event('load')));
    expect(document.querySelector('[role="alert"]')).toBeNull();
    await act(async () => vi.advanceTimersByTime(30000));
    expect(document.querySelector('[role="alert"]')).toBeNull();
  });

  it('cancels the prior image deadline on navigation and clears timers on unmount', async () => {
    vi.useFakeTimers();
    await render();
    await act(async () => vi.advanceTimersByTime(10000));
    await render('https://images.example.test/next.jpg');
    await act(async () => vi.advanceTimersByTime(5000));
    expect(document.querySelector('[role="alert"]')).toBeNull();
    await act(async () => root.render(null));
    expect(vi.getTimerCount()).toBe(0);
  });
});

describe('photo-first lightbox', () => {
  const panel = () => document.querySelector('[aria-label="Photo details"]');
  const details = () => document.querySelector<HTMLButtonElement>('button[aria-expanded]')!;
  const imported = {
    id: 'cab-photo', source: 'external_import', source_url: 'https://media.carsandbids.com/cdn-cgi/image/width=2080/h/photos/detail.jpg',
    created_at: '2026-12-13T16:00:00Z', taken_at: '2026-12-13T16:00:00Z',
  };

  it('opens a narrow viewer without the sidebar and keeps all detail tabs reachable', async () => {
    vi.stubGlobal('innerWidth', 390);
    await render();
    expect(panel()).toBeNull();
    expect(details().getAttribute('aria-expanded')).toBe('false');
    await act(async () => details().click());
    expect(details().getAttribute('aria-expanded')).toBe('true');
    expect(panel()?.textContent).toMatch(/INFO.*COMMENTS.*TAGS/);
    expect((panel() as HTMLElement).style.width).toBe('100%');
    expect(document.querySelector('[title="Minimize sidebar"]')).toBeNull();
    await act(async () => details().click());
    expect(panel()).toBeNull();
    await act(async () => details().click());
    await render(source, false);
    await render();
    expect(panel()).toBeNull();
  });

  async function inspectTags(record: object, imageId = imported.id) {
    vi.stubGlobal('innerWidth', 390);
    await act(async () => root.render(<ImageLightbox imageId={imageId} imageUrl={source} isOpen onClose={close} canEdit={false} imageRecord={record} />));
    if (!panel()) await act(async () => details().click());
    const tab = Array.from(panel()!.querySelectorAll('button')).find(b => b.textContent === 'TAGS');
    await act(async () => tab!.click());
    return panel()!.textContent;
  }

  it('retains existing observations and labeled cross-source evidence with no manual tags', async () => {
    const record = { ...imported, source: 'user_upload', ai_scan_metadata: {
      cross_source_provenance: ['user_upload', 'bat_listing', 'cars_and_bids'],
      tier_1_analysis: {
        angle: 'side_view', category: 'interior', condition_glance: 'good',
        components_visible: ['steering_wheel'], basic_observations: 'Black leather',
        image_quality: { overall_score: 9, focus: 'sharp', lighting: 'natural' },
      },
    } };
    const text = await inspectTags(record);
    expect(text).toContain('Source: User Upload');
    expect(text).toContain('Also found on: BaT Listing, Cars & Bids');
    expect(text).not.toContain('Original');
    expect(text).toMatch(/side view.*interior.*good.*steering wheel.*Black leather.*9\/10.*sharp.*natural/);
    const next = await inspectTags(record, 'another-photo');
    expect(next).not.toMatch(/Black leather|PROVENANCE/);
  });

  it('retains legacy appraisals, duplicate references and engine analysis on a phone', async () => {
    const text = await inspectTags({ ...imported, is_duplicate: true, duplicate_of: '12345678-aaaa',
      ai_scan_metadata: { appraiser: { angle: 'rear', description: 'Chrome trim' } },
      components: { engine_family: 'Inline six' },
    });
    expect(text).toMatch(/Duplicate of 12345678.*AI ANALYSIS.*rear.*Chrome trim.*Inline six/);
  });

  it('leaves the desktop sidebar open and distinguishes a Cars & Bids import from capture', async () => {
    vi.stubGlobal('innerWidth', 1440);
    await act(async () => root.render(<ImageLightbox imageUrl={source} isOpen onClose={close} canEdit={false} imageRecord={imported} />));
    expect((panel() as HTMLElement).style.width).toBe('256px');
    expect(panel()?.textContent).toContain('Cars & Bids');
    expect(panel()?.textContent).toContain('CapturedUnknown');
    expect(panel()?.textContent).toContain('ImportedDec');
    expect(panel()?.querySelector('a')?.href).toBe(imported.source_url);
    await act(async () => document.querySelector<HTMLButtonElement>('[title="Minimize sidebar"]')!.click());
    expect(panel()).toBeNull();
  });

  it('does not infer an auction source from lookalike domains or change unrelated capture dates', async () => {
    const other = { ...imported, source_url: 'https://media.carsandbids.com.example.test/photo' };
    await act(async () => root.render(<ImageLightbox imageUrl={source} isOpen onClose={close} canEdit={false} imageRecord={other} />));
    expect(panel()?.textContent).toContain('External');
    expect(panel()?.textContent).toContain('DateDec');
    expect(panel()?.textContent).not.toContain('Cars & Bids');
  });
});
