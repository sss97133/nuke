/**
 * The market map's color, gate and label rules (map design study, 2026-10-15: area says how big, color is one signed
 * measure centered on the right baseline, "too few" and "no data" never look like "no change", labels fit their tile
 * whole or stay silent).
 *
 * Color: a brand's or family's sales at the measured houses over the window against the window before, plainly
 * (sold / prior - 1), the same old -> new counts the tile and its card print (owner, 2026-12-03: a tile read ▼7% where its
 * own counts fell 0.8%). The move against the market ((1 + move) / (1 + market move) - 1) stays on the Move as `rel`
 * and is printed only on the card, labelled "vs market". Seven stops from -50% to +50%, clamped; past the clamp a tile
 * keeps the end color and its label prints the real value.
 * Gate: at least 20 measured sales in each year, measured sales at least half of the tile's sales, and the house
 * coverage unchanged (coverage_changed false: the sale series behind the counts were held at 80%+ in both windows);
 * else hatched, and labelled "not settled" when the only shortfall is a sale closed within 30 days whose lots are
 * still landing (not_settled).
 */
export interface MarketCounts {
  count: number;
  dated?: number | null;
  sold_12m?: number | null;
  sold_prior_12m?: number | null;
  /** The ungated window counts and the gate's verdict (market_coverage_changed over mv_family_market, 20261210153100):
   *  sold_12m / sold_prior_12m count only sale series the ledger held at 80%+ in both windows; when more than a quarter
   *  of either window's sales sit outside them, the move is not stated. */
  raw_sold_12m?: number | null;
  raw_sold_prior_12m?: number | null;
  coverage_changed?: boolean | null;
  /** The reason the move is left out is sales still landing (market_not_settled, 20261210203300): a sale closed within
   *  30 days whose lots and results are not all in. Stated as "not settled", and gone once they land. */
  not_settled?: boolean | null;
}

/** `houses`: the auction houses the move was measured at (treemap_populations().measured_houses, the houses held in
 *  full in both windows); the card and legend name them instead of a hard-coded list. */
export type Move =
  | { kind: 'move'; rel: number; raw: number; sold: number; prior: number; houses?: readonly string[] }
  | { kind: 'few'; sold: number; prior: number; why: 'count' | 'share' | 'coverage' | 'settling'; houses?: readonly string[]; rawSold?: number; rawPrior?: number }
  | { kind: 'none' };

/** The measured houses when the refresh receipt has not been read yet: the three that cleared the 90%-held test on
 *  2026-10-18 (migration 20261018120000_measured_houses_market_fold.sql). The receipt's list wins when present. */
export const DEFAULT_MEASURED_HOUSES: readonly string[] = ['Bring a Trailer', 'Mecum', 'Bonhams'];

/** The receipt's measured houses, or the default when the receipt is absent or empty. */
export function measuredHouses(fromReceipt?: readonly string[] | null): readonly string[] {
  const clean = (fromReceipt ?? []).filter((h): h is string => typeof h === 'string' && h.trim().length > 0);
  return clean.length ? clean : DEFAULT_MEASURED_HOUSES;
}

/** "Bring a Trailer, Mecum and Bonhams": the houses as one phrase. */
export function housesPhrase(houses: readonly string[]): string {
  const h = [...houses];
  if (h.length <= 1) return h[0] ?? '';
  return `${h.slice(0, -1).join(', ')} and ${h[h.length - 1]}`;
}

export interface Baseline { sold: number; prior: number; move: number }

export const GATE_MIN = 20;
export const STOPS = [-0.5, -1 / 3, -1 / 6, 0, 1 / 6, 1 / 3, 0.5] as const;

export function gateMinForHorizon(horizon = '1y'): number {
  switch (horizon) {
    case 'upcoming': return 4;
    case '1d': return 1;
    case '1w': return 2;
    case '1m': return 5;
    case '3m': return 10;
    case '6m': return 15;
    case '1y': return GATE_MIN;
    case '5y': return 30;
    default: return GATE_MIN;
  }
}

/** BaT's own move over the two years, summed over the tiles of one partition (the brands). */
export function batBaseline(nodes: readonly MarketCounts[] | null | undefined): Baseline | null {
  let sold = 0;
  let prior = 0;
  for (const n of nodes ?? []) {
    if (n.sold_12m == null || n.sold_prior_12m == null) continue;
    sold += n.sold_12m;
    prior += n.sold_prior_12m;
  }
  return prior > 0 ? { sold, prior, move: sold / prior - 1 } : null;
}

/** `allVenues`: the tile is sized by all venues' sales (`count`, the confirmed sales at every house), so the measured
 *  houses' move stands for it only when they hold at least half of them (`dated`); sized by the measured houses' own
 *  12 months, the tile is theirs and that test does not apply. `houses` names the measured houses on the result so the
 *  card can say where the move was measured; a brand sold mostly elsewhere never takes their move as its own. */
export function relativeMove(n: MarketCounts, base: Baseline | null, allVenues = false, gateMin = GATE_MIN, houses?: readonly string[]): Move {
  const at = houses?.length ? { houses } : {};
  // Hatched, not blank, when the counts left after the gate are none: the raw sales exist, their coverage moved.
  if (n.coverage_changed && (n.raw_sold_12m ?? 0) + (n.raw_sold_prior_12m ?? 0) > 0) {
    return { kind: 'few', sold: n.sold_12m ?? 0, prior: n.sold_prior_12m ?? 0, why: n.not_settled ? 'settling' : 'coverage',
      rawSold: n.raw_sold_12m ?? 0, rawPrior: n.raw_sold_prior_12m ?? 0, ...at };
  }
  if (n.sold_12m == null || n.sold_prior_12m == null || n.sold_12m + n.sold_prior_12m === 0) return { kind: 'none' };
  const sold = n.sold_12m;
  const prior = n.sold_prior_12m;
  if (sold < gateMin || prior < gateMin) return { kind: 'few', sold, prior, why: 'count', ...at };
  if (allVenues && gateMin >= GATE_MIN && (!n.dated || n.dated < 0.5 * n.count)) return { kind: 'few', sold, prior, why: 'share', ...at };
  const raw = sold / prior - 1;
  return { kind: 'move', raw, rel: base ? (1 + raw) / (1 + base.move) - 1 : raw, sold, prior, ...at };
}

/** The fill for a move: a CSS color between the two stops around it (tokens --map-1 .. --map-7). */
export function moveFill(rel: number): string {
  const v = Math.max(STOPS[0], Math.min(STOPS[STOPS.length - 1], rel));
  for (let i = 0; i < STOPS.length - 1; i++) {
    const a = STOPS[i];
    const b = STOPS[i + 1];
    if (v > b) continue;
    const t = (v - a) / (b - a);
    if (t <= 0.001) return `var(--map-${i + 1})`;
    if (t >= 0.999) return `var(--map-${i + 2})`;
    return `color-mix(in oklch, var(--map-${i + 1}) ${Math.round((1 - t) * 100)}%, var(--map-${i + 2}))`;
  }
  return `var(--map-${STOPS.length})`;
}

export const pct = (v: number) => (Math.round(v * 100) === 0 ? '0%' : `${v > 0 ? '▲' : '▼'}${Math.abs(Math.round(v * 100))}%`);

const FEW_TEXT = { count: 'too few sales', share: 'mostly unmeasured houses', coverage: 'coverage changed', settling: 'not settled' } as const;
const FEW_SHORT = { count: 'few sales', share: 'unmeasured', coverage: 'coverage', settling: 'settling' } as const;

/** What a tile says about its move: the plain change of its own counts, why it is too few to say (in words), or nothing. */
export function moveText(m: Move): string {
  if (m.kind === 'move') return pct(m.raw);
  if (m.kind === 'few') return FEW_TEXT[m.why];
  return '';
}

/** The same words for a tile too narrow for them: the percentage, or the reason in two words. */
export function moveTextShort(m: Move): string {
  if (m.kind === 'move') return pct(m.raw);
  if (m.kind === 'few') return FEW_SHORT[m.why];
  return '';
}

/** Short names a tile may print when the full name does not fit (the study's curated column; to move into
 *  canonical_makes). A name with no short form is left out instead. */
export const SHORT_NAMES: Record<string, string> = {
  'Mercedes-Benz': 'Mercedes', 'Aston Martin': 'Aston', 'Alfa Romeo': 'Alfa', 'Rolls-Royce': 'Rolls',
  Volkswagen: 'VW', 'Austin-Healey': 'Healey', Oldsmobile: 'Olds', Chevrolet: 'Chevy', Lamborghini: 'Lambo',
};

export type TileClass = 'XL' | 'L' | 'M' | 'S';
export function tileClass(w: number, h: number): TileClass {
  const short = Math.min(w, h);
  const area = w * h;
  if (short >= 110 && area >= 30_000) return 'XL';
  if (short >= 60 && area >= 9_000) return 'L';
  if (short >= 34 && area >= 2_500) return 'M';
  return 'S';
}

/** The smallest name size each class may use; a name that fits only smaller is left out, never cut. */
export const NAME_MIN: Record<TileClass, number> = { XL: 16, L: 13, M: 11, S: Infinity };

let ctx: CanvasRenderingContext2D | null | undefined;
/** Width of `text` in bold Arial at 1 px (uppercase, as the tiles print names). Canvas where available, else an
 *  average uppercase glyph width. */
export function textWidth(text: string): number {
  if (ctx === undefined) {
    try { ctx = typeof document !== 'undefined' ? document.createElement('canvas').getContext('2d') : null; } catch { ctx = null; }
  }
  if (ctx) {
    ctx.font = 'bold 100px Arial, sans-serif';
    return ctx.measureText(text.toUpperCase()).width / 100;
  }
  return text.length * 0.72;
}

/** The name's size in a tile: whole on one line, growing with the tile (0.17 of the square root of its area, at most
 *  28 px) but never under its class minimum; null when the name only fits under that minimum. */
/** The name a tile prints and its size: the full name if it fits, else its short name, else nothing. */
export function tileName(name: string, w: number, h: number, measure: (t: string) => number = textWidth): { text: string; size: number } | null {
  for (const text of [name, SHORT_NAMES[name]]) {
    if (!text) continue;
    const size = fitName(text, w, h, measure);
    if (size != null) return { text, size };
  }
  return null;
}

export function fitName(name: string, w: number, h: number, measure: (t: string) => number = textWidth): number | null {
  const cls = tileClass(w, h);
  if (cls === 'S') return null;
  const width = measure(name);
  if (!(width > 0)) return null;
  const grow = Math.max(NAME_MIN[cls], Math.min(28, 0.17 * Math.sqrt(w * h)));
  const size = Math.floor(Math.min(grow, (w - 12) / width));
  return size >= NAME_MIN[cls] ? size : null;
}

/** A callout's sales floor, as a multiple of the color's gate (20 at 12 months, 5 at one month): the callouts name
 *  only tiles with at least this many sales in both windows, and print the floor. It is the only filter besides the
 *  tile's own gate, so a callout never names a move the map hides or skips one it shows (owner, 2026-12-03: "Biggest
 *  drop Volkswagen ▼13%" beside a Nissan tile at ▼36%, picked by an unprinted dollar-share test). Measured on the
 *  2026-12-03 09:10 brand read: at 100 the 12-month gain is Ferrari 678 -> 1,065 and the drop Nissan 478 -> 324; at 20
 *  they were BSA 23 -> 88 and Austin 54 -> 34. */
export const CALLOUT_MIN_SALES_FACTOR = 5;
export function calloutFloor(gateMin = GATE_MIN): number {
  return CALLOUT_MIN_SALES_FACTOR * gateMin;
}

/** The map's counted callouts (annotation layer, map design study): the largest gain, the largest drop and the tile
 *  with the most window dollars, each by the plain change its tile prints (`raw`), each with its counts. `moveOf` is the
 *  tile's own move (the same call the tile makes), so a hatched tile never wins. A gain is above zero and a drop below
 *  it; with none, that callout is left out. */
export interface Callout { kind: 'gain' | 'loss' | 'largest'; name: string; change: number; sold: number; prior: number }
export function callouts<T extends MarketCounts & { name: string; usd_12m?: number | null }>(
  nodes: readonly T[],
  moveOf: (n: T) => Move,
  gateMin = GATE_MIN,
): Callout[] {
  const floor = calloutFloor(gateMin);
  const moved = nodes.map((n) => ({ n, m: moveOf(n) }))
    .filter((x): x is { n: T; m: Extract<Move, { kind: 'move' }> } => x.m.kind === 'move' && x.m.sold >= floor && x.m.prior >= floor);
  const shown = (v: number) => Math.round(v * 100);
  const out: Callout[] = [];
  const gain = moved.filter(({ m }) => shown(m.raw) > 0).sort((a, b) => b.m.raw - a.m.raw)[0];
  const loss = moved.filter(({ m }) => shown(m.raw) < 0).sort((a, b) => a.m.raw - b.m.raw)[0];
  const largest = [...moved].sort((a, b) => (b.n.usd_12m ?? 0) - (a.n.usd_12m ?? 0))[0];
  if (gain) out.push({ kind: 'gain', name: gain.n.name, change: gain.m.raw, sold: gain.m.sold, prior: gain.m.prior });
  if (loss) out.push({ kind: 'loss', name: loss.n.name, change: loss.m.raw, sold: loss.m.sold, prior: loss.m.prior });
  if (largest && largest.n.name !== gain?.n.name && largest.n.name !== loss?.n.name) {
    out.push({ kind: 'largest', name: largest.n.name, change: largest.m.raw, sold: largest.m.sold, prior: largest.m.prior });
  }
  return out;
}
