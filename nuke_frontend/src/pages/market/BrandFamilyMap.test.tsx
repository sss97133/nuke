// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock('../../lib/supabase', () => ({ supabase: { rpc: fixture.rpc } }));
import BrandFamilyMap, { familyMove, headerText, type MapRow } from './BrandFamilyMap';

const row = (brand: string, rank: number, brandUsd: number, key: string, family: string | null, usd: number, extra: Partial<MapRow> = {}): MapRow => ({
  brand, brand_usd: brandUsd, brand_rank: rank, family_key: key, family, usd, sold: 100, sold_any: 100, offered: 120,
  dated: 90, sold_12m: 60, sold_prior_12m: 40, usd_12m: 1, usd_prior_12m: 1, families: 3, ...extra,
});

let root: Root, container: HTMLDivElement;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.rpc.mockResolvedValue({ data: [
    row('Porsche', 1, 3000, 'f911', '911', 2000), row('Porsche', 1, 3000, 'fbox', 'Boxster', 600), row('Porsche', 1, 3000, 'more', null, 300),
    row('Porsche', 1, 3000, 'other', null, 100),
    row('Ferrari', 2, 2000, 'f360', '360', 1500), row('Ferrari', 2, 2000, 'other', null, 500),
  ], error: null });
  container = document.createElement('div'); document.body.append(container); root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); fixture.rpc.mockReset(); });

it('keeps the old family move for the title, and prints a header whole or not at all', () => {
  expect(familyMove({ sold: 100, dated: 90, sold_12m: 60, sold_prior_12m: 40 })).toBeCloseTo(0.5);
  expect(familyMove({ sold: 100, dated: 40, sold_12m: 60, sold_prior_12m: 40 })).toBeNull();
  const w = (t: string) => t.length * 0.7;
  expect(headerText('PACKARD', '$124M', 200)).toBe('PACKARD $124M');
  expect(headerText('PACKARD', '$124M', 80)).toBe('PACKARD');
  expect(headerText('DUESENBERG', '$166M', 40)).toBe('');
  void w;
});

it('frames each brand with its families inside; a family drills to it, a brand or "more" to the brand', async () => {
  const onPickBrand = vi.fn(), onPickFamily = vi.fn();
  await act(async () => root.render(<BrandFamilyMap width={1000} height={600} onPickBrand={onPickBrand} onPickFamily={onPickFamily} />));
  expect(fixture.rpc).toHaveBeenCalledWith('treemap_brand_family_map', { p_brands: 60, p_families: 12 });
  expect([...container.querySelectorAll('.brand-family-map__brand')].map((b) => b.getAttribute('aria-label'))).toEqual(['Porsche: $3K', 'Ferrari: $2K']);
  const tiles = [...container.querySelectorAll<HTMLButtonElement>('.brand-family-map .market-tile')];
  expect(tiles).toHaveLength(6);
  await act(async () => tiles.find((t) => t.title.startsWith('Porsche 911'))!.click());
  expect(onPickFamily).toHaveBeenCalledWith('Porsche', 'f911', '911', true);
  await act(async () => tiles.find((t) => t.title.startsWith('Porsche more families'))!.click());
  expect(onPickBrand).toHaveBeenCalledWith('Porsche', true);
  expect(tiles.find((t) => t.title.startsWith('Porsche 911'))!.title).toContain('sales ▲50% (40 → 60)');
  expect(tiles.find((t) => t.title.startsWith('Porsche more families'))!.className).toContain('market-tile--none');
  // 60 and 40 BaT sales clear the gate; without a baseline the move is the family's own.
  expect(tiles.find((t) => t.title.startsWith('Porsche 911'))!.className).toContain('market-tile--move');
  const header = container.querySelector<HTMLButtonElement>('.brand-family-map__brand')!;
  expect(header.getAttribute('aria-label')).toBe('Porsche: $3K');
  await act(async () => header.dispatchEvent(new MouseEvent('click', { detail: 1, bubbles: true })));
  expect(onPickBrand).toHaveBeenLastCalledWith('Porsche', false);
});

it('exposes the qualified family inspection on focus and hover without drilling', async () => {
  const onPickBrand = vi.fn(), onPickFamily = vi.fn();
  await act(async () => root.render(<BrandFamilyMap width={1000} height={600} onPickBrand={onPickBrand} onPickFamily={onPickFamily} />));
  const tile = container.querySelector<HTMLButtonElement>('[title^="Porsche 911"]')!;
  await act(async () => tile.focus());
  const card = document.querySelector('[role="tooltip"]');
  expect(card).not.toBeNull();
  expect(card?.querySelector('.market-card__head')?.textContent).toBe('Porsche 911');
  expect(tile.getAttribute('aria-label')).toBe('Porsche 911');
  expect(tile.getAttribute('aria-describedby')).toBe(card?.id);
  expect(card?.textContent).toContain('100 confirmed sales');
  expect(card?.textContent).toContain('40 → 60');
  expect(onPickFamily).not.toHaveBeenCalled();
  await act(async () => tile.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })));
  expect(document.querySelector('[role="tooltip"]')).toBeNull();
  await act(async () => tile.dispatchEvent(new MouseEvent('mousemove', { clientX: 125, clientY: 150, bubbles: true })));
  expect(document.querySelector('.market-card__head')?.textContent).toBe('Porsche 911');
  await act(async () => tile.blur());
  expect(document.querySelector('[role="tooltip"]')).toBeNull();
});

it('offers touch inspection before drilling and keeps grouped rows on their existing brand callback', async () => {
  vi.stubGlobal('matchMedia', vi.fn(() => ({ matches: true })));
  Object.defineProperty(HTMLDialogElement.prototype, 'showModal', { configurable: true, value() { this.open = true; } });
  Object.defineProperty(HTMLDialogElement.prototype, 'close', { configurable: true, value() { this.open = false; } });
  try {
    const onPickBrand = vi.fn(), onPickFamily = vi.fn();
    await act(async () => root.render(<BrandFamilyMap width={390} height={600} onPickBrand={onPickBrand} onPickFamily={onPickFamily} />));
    const tile = container.querySelector<HTMLButtonElement>('[title^="Porsche 911"]')!;
    await act(async () => tile.click());
    expect(onPickFamily).not.toHaveBeenCalled();
    expect(container.querySelector('dialog[open]')?.getAttribute('aria-label')).toBe('Porsche 911');
    await act(async () => container.querySelector<HTMLButtonElement>('.market-sheet__close')!.click());
    expect(container.querySelector('dialog')).toBeNull();
    await act(async () => tile.click());
    await act(async () => container.querySelector<HTMLButtonElement>('.market-sheet__open')!.click());
    expect(onPickFamily).toHaveBeenCalledWith('Porsche', 'f911', '911', true);
    // Ferrari is not where you are: the first tap flies to it (one step), the second inspects its tile.
    await act(async () => container.querySelector<HTMLButtonElement>('[title^="Ferrari other models"]')!.click());
    expect(container.querySelector('dialog')).toBeNull();
    await act(async () => container.querySelector<HTMLButtonElement>('[title^="Ferrari other models"]')!.click());
    expect(container.querySelector('dialog')?.getAttribute('aria-label')).toBe('Ferrari other models');
    expect(container.querySelector('dialog')?.textContent).toContain('no single-family comparison');
    expect(onPickBrand).not.toHaveBeenCalled();
    await act(async () => container.querySelector('dialog')!.dispatchEvent(new Event('cancel', { cancelable: true })));
    expect(container.querySelector('dialog')).toBeNull();
    await act(async () => container.querySelector<HTMLButtonElement>('[title^="Ferrari other models"]')!.click());
    await act(async () => container.querySelector<HTMLButtonElement>('.market-sheet__open')!.click());
    expect(onPickBrand).toHaveBeenCalledWith('Ferrari', true);
  } finally {
    delete (HTMLDialogElement.prototype as any).showModal;
    delete (HTMLDialogElement.prototype as any).close;
    vi.unstubAllGlobals();
  }
});

it('keeps the selected window and count gate on family inspection', async () => {
  await act(async () => root.render(<BrandFamilyMap width={1000} height={600} onPickBrand={vi.fn()} onPickFamily={vi.fn()}
    basis="bat12" gateMin={20} windowLabel="last 3 months against the 3 before" familyMoves={{
      'Porsche|f911': { sold_12m: 8, sold_prior_12m: 40, usd_12m: 2000, usd_prior_12m: 4000 },
    }} />));
  const tile = container.querySelector<HTMLButtonElement>('[title^="Porsche 911"]')!;
  await act(async () => tile.focus());
  expect(document.querySelector('[role="tooltip"]')?.textContent).toContain('last 3 months against the 3 before');
  expect(document.querySelector('[role="tooltip"]')?.textContent).toContain('40 → 8 measured sales; the color needs 20 in each window');
  expect(tile.className).toContain('market-tile--few');
});

it('uses shared brand artwork without changing header geometry or dropping failed-image names', async () => {
  await act(async () => root.render(<BrandFamilyMap width={1000} height={600} onPickBrand={vi.fn()} onPickFamily={vi.fn()} />));
  const header = container.querySelector<HTMLButtonElement>('.brand-family-map__brand')!;
  expect(header.querySelector('.make-identity')?.getAttribute('data-inverse')).toBe('true');
  expect(header.querySelector('img')?.getAttribute('src')).toBe('/stacks/makes/porsche-wordmark.svg');
  const dimensions = [header.style.left, header.style.top, header.style.width, header.style.height];
  expect(header.style.height).toBe('16px');
  expect(header.querySelector('.brand-family-map__dollars')?.textContent).toBe('$3K');
  await act(async () => header.querySelector('img')!.dispatchEvent(new Event('error')));
  expect(header.querySelector('.make-identity strong')?.textContent).toBe('Porsche');
  expect(header.getAttribute('aria-label')).toBe('Porsche: $3K');
  expect([header.style.left, header.style.top, header.style.width, header.style.height]).toEqual(dimensions);
  expect(header.querySelector('.brand-family-map__dollars')?.textContent).toBe('$3K');
});

it('keeps unknown brand names and fitted dollars whole, with complete identity when a header cannot fit', async () => {
  vi.resetModules();
  const { default: UnknownBrandMap } = await import('./BrandFamilyMap');
  fixture.rpc.mockResolvedValue({ data: [row('Nimbus Co', 1, 124e6, 'n1', 'One', 124e6), row('Zed', 2, 124e6, 'z1', 'One', 124e6)], error: null });
  await act(async () => root.render(<UnknownBrandMap width={1000} height={600} onPickBrand={vi.fn()} onPickFamily={vi.fn()} />));
  const header = () => container.querySelector<HTMLButtonElement>('.brand-family-map__brand')!;
  expect(header().querySelector('.make-identity strong')?.textContent).toBe('Nimbus Co');
  expect(header().querySelector('img')).toBeNull();
  expect(header().querySelector('.brand-family-map__dollars')?.textContent).toBe('$124M');
  await act(async () => root.render(<UnknownBrandMap width={100} height={600} onPickBrand={vi.fn()} onPickFamily={vi.fn()} />));
  expect(header().querySelector('.make-identity strong')?.textContent).toBe('Nimbus Co');
  expect(header().querySelector('.brand-family-map__dollars')).toBeNull();
  await act(async () => root.render(<UnknownBrandMap width={130} height={100} onPickBrand={vi.fn()} onPickFamily={vi.fn()} />));
  // No room for the name: no band is drawn (no blank header), and its families take the cell's whole height.
  expect(header().style.visibility).toBe('hidden');
  expect(header().getAttribute('aria-label')).toBe('Nimbus Co: $124M');
  const fam = container.querySelector<HTMLElement>('button.market-tile[aria-label^="Nimbus Co"]')!;
  expect(parseFloat(fam.style.top)).toBeLessThan(3);
});

it('reads every GM family before grouping and drills Truck through the complete umbrella key', async () => {
  vi.resetModules();
  const { default: GmMap } = await import('./BrandFamilyMap');
  const full = [row('Chevrolet', 1, 1000, 'corvette', 'Corvette', 600),
    row('Chevrolet', 1, 1000, 'pickup', 'Pickup', 100), row('Chevrolet', 1, 1000, 'c10', 'C10', 200),
    row('Chevrolet', 1, 1000, 'colorado', 'Colorado', 50), row('Chevrolet', 1, 1000, 'other', null, 50)];
  fixture.rpc.mockImplementation(async (name: string) => ({ data: name === 'treemap_brand_families' ? full : [
    full[0], full[1], full[2], row('Chevrolet', 1, 1000, 'more', null, 50), full[4],
  ], error: null }));
  const pick = vi.fn();
  await act(async () => root.render(<GmMap width={1000} height={600} onPickBrand={vi.fn()} onPickFamily={pick}
    familyMoves={{
      'Chevrolet|pickup': { sold_12m: 10, sold_prior_12m: 20, usd_12m: 100, usd_prior_12m: 200 },
      'Chevrolet|c10': { sold_12m: 30, sold_prior_12m: 40, usd_12m: 300, usd_prior_12m: 400 },
      'Chevrolet|colorado': { sold_12m: 50, sold_prior_12m: 60, usd_12m: 500, usd_prior_12m: 600 },
    }} />));
  expect(fixture.rpc).toHaveBeenCalledWith('treemap_brand_families', { p_brand: 'Chevrolet' });
  const truck = container.querySelector<HTMLButtonElement>('[aria-label="Chevrolet Truck"]')!;
  expect(truck).not.toBeNull();
  expect(container.querySelector('[aria-label="Chevrolet C10"]')).toBeNull();
  expect(container.querySelector('[aria-label="Chevrolet more families"]')).toBeNull();
  await act(async () => truck.focus());
  expect(document.querySelector('[role="tooltip"]')?.textContent).toContain('120 → 90');
  expect(document.querySelector('[role="tooltip"]')?.textContent).toContain('300 confirmed sales');
  await act(async () => truck.click());
  expect(pick).toHaveBeenCalledWith('Chevrolet', 'pickup', 'Truck', true);
});

it('names the measured houses from the refresh receipt on each family card, not a list in code', async () => {
  await act(async () => root.render(<BrandFamilyMap width={1000} height={600} onPickBrand={vi.fn()} onPickFamily={vi.fn()}
    houses={['Bring a Trailer', 'Mecum', 'Bonhams', 'Cars & Bids']} />));
  const tile = container.querySelector<HTMLButtonElement>('[title^="Porsche 911"]')!;
  await act(async () => tile.focus());
  expect(document.querySelector('[role="tooltip"]')?.textContent).toContain('measured at Bring a Trailer, Mecum, Bonhams and Cars & Bids');
});

describe('the zoom canvas', () => {
  // Six makes, so the whole market names none of them (fixture names, not market data).
  const six = ['Alpha', 'Bravo', 'Charlie', 'Delta', 'Echo', 'Foxtrot'].flatMap((b, i) => {
    const total = 6000 - i * 800;
    return [row(b, i + 1, total, `${b}-a`, `${b} A`, total * 0.6), row(b, i + 1, total, `${b}-b`, `${b} B`, total * 0.3), row(b, i + 1, total, 'more', null, total * 0.1)];
  });
  beforeEach(() => {
    vi.resetModules();
    fixture.rpc.mockResolvedValue({ data: six, error: null });
    // Reduced motion: every flight lands in one step, so the test reads the resting camera.
    vi.stubGlobal('matchMedia', vi.fn((q: string) => ({ matches: q.includes('reduced-motion') })));
  });
  afterEach(() => vi.unstubAllGlobals());
  const load = async (props: Partial<React.ComponentProps<typeof BrandFamilyMap>> = {}) => {
    const { default: Map } = await import('./BrandFamilyMap');
    const calls = { brand: vi.fn(), family: vi.fn(), focus: vi.fn() };
    const render = (more: Partial<React.ComponentProps<typeof BrandFamilyMap>> = {}) => act(async () => root.render(<Map width={1000} height={600}
      onPickBrand={calls.brand} onPickFamily={calls.family} onFocusChange={calls.focus} {...props} {...more} />));
    await render();
    return { calls, render };
  };
  const tile = (name: string) => container.querySelector<HTMLButtonElement>(`button.market-tile[aria-label="${name}"]`)!;
  const box = (el: HTMLElement) => [el.style.left, el.style.top, el.style.width, el.style.height].map((v) => parseFloat(v));

  it('a click goes one step deeper: the make fills the map, then the family opens', async () => {
    const { calls } = await load();
    const before = box(tile('Delta Delta A'));
    const headBefore = box(container.querySelector<HTMLButtonElement>('.brand-family-map__brand[aria-label^="Delta:"]')!);
    await act(async () => tile('Delta Delta A').dispatchEvent(new MouseEvent('click', { detail: 1, bubbles: true })));
    expect(calls.family).not.toHaveBeenCalled();
    expect(calls.focus).toHaveBeenLastCalledWith('Delta', 'click');
    const after = box(tile('Delta Delta A'));
    expect(after[2]).toBeGreaterThan(before[2] * 1.5);
    // The make now fills the map: its header grew and sits whole on screen.
    const head = container.querySelector<HTMLButtonElement>('.brand-family-map__brand[aria-label^="Delta:"]')!;
    const [hx, hy, hw] = box(head);
    expect(hw).toBeGreaterThan(headBefore[2] * 1.5);
    expect(hx >= 0 && hy >= 0 && hx + hw <= 1000).toBe(true);
    await act(async () => tile('Delta Delta A').dispatchEvent(new MouseEvent('click', { detail: 1, bubbles: true })));
    expect(calls.family).toHaveBeenCalledWith('Delta', 'Delta-a', 'Delta A', false);
    // The header of the make you are in opens the make whole; Escape steps back out to the market.
    await act(async () => head.dispatchEvent(new MouseEvent('click', { detail: 1, bubbles: true })));
    expect(calls.brand).toHaveBeenCalledWith('Delta', false);
    await act(async () => head.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })));
    expect(calls.focus).toHaveBeenLastCalledWith(null, 'click');
    expect(box(tile('Delta Delta A'))).toEqual(before);
  });

  it('flies to the make the page names (a deep link, Back, a crumb) without reporting it back', async () => {
    const { calls, render } = await load({ focusMake: 'echo' });
    const echo = () => box(container.querySelector<HTMLButtonElement>('.brand-family-map__brand[aria-label^="Echo:"]')!)[2];
    const zoomed = echo();
    await render({ focusMake: null });
    expect(echo()).toBeLessThan(zoomed / 1.5);
    await render({ focusMake: 'Echo' });
    expect(echo()).toBe(zoomed);
    expect(calls.focus).not.toHaveBeenCalled();
  });

  it('leaves a plain wheel to the page at the whole market, zooms on a pinch (ctrl-wheel), then pans until the edge', async () => {
    const { calls } = await load();
    const map = container.querySelector<HTMLDivElement>('.brand-family-map')!;
    const wheel = (init: WheelEventInit) => { const e = new WheelEvent('wheel', { bubbles: true, cancelable: true, clientX: 500, clientY: 300, ...init }); map.dispatchEvent(e); return e; };
    expect(wheel({ deltaY: 120 }).defaultPrevented).toBe(false);
    const before = box(tile('Alpha Alpha A'));
    let pinch!: WheelEvent;
    await act(async () => { pinch = wheel({ deltaY: -50, ctrlKey: true }); await new Promise((r) => setTimeout(r, 260)); });
    expect(pinch.defaultPrevented).toBe(true);
    expect(box(tile('Alpha Alpha A'))[2]).toBeGreaterThan(before[2] * 1.3);
    expect(map.classList.contains('is-zoomed')).toBe(true);
    // Zoomed in, the wheel pans the map; pushed past the top edge it goes back to the page.
    expect(wheel({ deltaY: 60 }).defaultPrevented).toBe(true);
    for (let i = 0; i < 40; i += 1) wheel({ deltaY: -200 });
    expect(wheel({ deltaY: -200 }).defaultPrevented).toBe(false);
    void calls;
  });
});

it("prints each make's own move and its colour in the header, as the flat Makes map does", async () => {
  await act(async () => root.render(<BrandFamilyMap width={1000} height={600} onPickBrand={vi.fn()} onPickFamily={vi.fn()}
    makeMoves={{ Porsche: { kind: 'move', raw: 0.57, rel: 0.5, sold: 1065, prior: 678 } as never }} />));
  const header = container.querySelector<HTMLButtonElement>('.brand-family-map__brand[aria-label^="Porsche:"]')!;
  const chip = header.querySelector<HTMLElement>('.brand-family-map__move')!;
  expect(chip.textContent).toBe('▲57%');
  expect(chip.style.backgroundColor).not.toBe('');
  expect(header.title).toContain('sales ▲57% (678 → 1,065)');
  expect(header.querySelector('.brand-family-map__dollars')?.textContent).toBe('$3K');
  // A make without a move prints no chip.
  expect(container.querySelector('.brand-family-map__brand[aria-label^="Ferrari:"] .brand-family-map__move')).toBeNull();
});

it('hatches a family the gate leaves out, and says "not settled" when a sale is still landing its lots', async () => {
  fixture.rpc.mockResolvedValue({ data: [
    row('Porsche', 1, 3000, 'f911', '911', 2000, { raw_sold_12m: 90, raw_sold_prior_12m: 45, coverage_changed: true, not_settled: true }),
    row('Porsche', 1, 3000, 'fbox', 'Boxster', 600, { raw_sold_12m: 90, raw_sold_prior_12m: 45, coverage_changed: true, not_settled: false }),
    row('Ferrari', 2, 2000, 'f360', '360', 1500),
  ], error: null });
  vi.resetModules();
  const { default: GateMap } = await import('./BrandFamilyMap');
  await act(async () => root.render(<GateMap width={1000} height={600} onPickBrand={vi.fn()} onPickFamily={vi.fn()} />));
  const settling = container.querySelector<HTMLButtonElement>('[title^="Porsche 911"]')!;
  expect(settling.className).toContain('market-tile--few');
  await act(async () => settling.focus());
  expect(document.querySelector('[role="tooltip"]')?.textContent).toContain('not settled');
  await act(async () => settling.blur());
  const changed = container.querySelector<HTMLButtonElement>('[title^="Porsche Boxster"]')!;
  expect(changed.className).toContain('market-tile--few');
  await act(async () => changed.focus());
  expect(document.querySelector('[role="tooltip"]')?.textContent).toContain('coverage changed');
});

it('starts the complete truck reads with the map and shares that flight without adding absent makes', async () => {
  vi.resetModules();
  const { readBrandFamilyMap } = await import('./brandFamilyRead');
  let resolve!: (response: unknown) => void;
  fixture.rpc.mockImplementation((name: string) => name === 'treemap_brand_family_map'
    ? new Promise(done => { resolve = done; })
    : Promise.resolve({ data: [], error: null }));
  const pending = readBrandFamilyMap();
  expect(readBrandFamilyMap()).toBe(pending);
  expect(fixture.rpc).toHaveBeenCalledTimes(3);
  for (const brand of ['Chevrolet', 'GMC']) {
    expect(fixture.rpc).toHaveBeenCalledWith('treemap_brand_families', { p_brand: brand });
  }
  const only = row('Porsche', 1, 2000, 'f911', '911', 2000);
  resolve({ data: [only], error: null });
  expect(await pending).toEqual([only]);
});

it('forgets a partial map so a subsequent read recovers the complete truck family', async () => {
  vi.resetModules();
  const { readBrandFamilyMap } = await import('./brandFamilyRead');
  const truck = row('GMC', 1, 1000, 'sierra', 'Sierra', 1000);
  fixture.rpc.mockImplementation(async (name: string) => name === 'treemap_brand_family_map'
    ? { data: [truck], error: null } : { data: null, error: { message: 'unavailable' } });
  expect(await readBrandFamilyMap()).toBeNull();
  fixture.rpc.mockResolvedValue({ data: [truck], error: null });
  expect(await readBrandFamilyMap()).toEqual([{ ...truck, families: 1 }]);
});
