import { useNoteLook } from './useFinds';
import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { usePageTitle } from '../../hooks/usePageTitle';
import { Masthead, Text } from '../../kit';
import { timeLeft, useSecondClock } from '../../hooks/useSecondClock';
import MarketInventoryMap from './MarketInventoryMap';
import { mapLens, mapValue, matchesMapLens, recordedModel, taxonomyByListing, type InventoryMapLens, type InventoryMapGroup, type MapDimension } from './inventoryMap';
import AuctionEvidence from './AuctionEvidence';
import { BAT_HOUSE, BID_BUCKETS, currentBidDistribution, fxNote, fxSourceName, houseName, listingKey, lotBidBucket, moneyIn, NO_MAKE, useMarketPulse, useInventoryTaxonomy, useSameHourReadings, usdBid, type BidBucket, type BidCurve, type HouseStatus, type LiveAuction } from './useMarketPulse';
import { HouseMark, HouseMarket, shareOnBasis, Spark, totalSeries, useHouseShare } from './HouseShare';
import RecordedSalesComparison, { MarketScopeControls, type MarketSalesLens } from './RecordedSalesComparison';
import { MakeLogo, VehicleIdentity } from '../../components/common/MakeIdentity';
import { displayMake, selectRowFacts, useMarketRowDetails, useMarketRowSpecs, vehicleIdentity, type LotInspection, type MarketRowDetails } from './useMarketRowDetails';
import { trackFor, trackSentence, useFinishEstimates, useFinishTrackRecord, type FinishEstimate } from './useFinishEstimates';
import { ringBids, startBidChime } from './bidChime';
import { matchesEraRange } from '../../lib/market/familyEras';
import { matchesFamilyScope } from './scopeMatch';
import { SaleTable, useOpenSale, type SaleScope } from './AuctionCalendar';
import { daysUntil, useAuctionCalendar } from './useAuctionCalendar';
export { matchesFamilyScope } from './scopeMatch';

// The homepage: the live collector-car market as Nuke sees it right now.
// Activity figures count the rows market_pulse_live() returns; rows open their canonical records.
// Owner review, 2026-10-15 (docs/market/MARKET_MEASUREMENT_UI_CONTRACT.md, "The live auction board"): each datum once,
// in its most efficient place. The live total is the page's one figure, placed against the same hour in earlier
// weeks and opened into what it is made of; hot/cold tags, bidder depth and the edge strips left the page (their
// last implementation is in git history before this commit; heatOf stays exported for the phone's shared fixture).

const HOUR = 3_600_000;
const DAY = 24 * HOUR;

type Window = 'all' | '1h' | '24h' | 'new' | 'nr';
type Sort = 'ending' | 'bid' | 'newest';

// Filters over the open lots, each with its count; one that would show nothing is not offered.
const WINDOWS: { id: Window; label: string }[] = [
  { id: 'all', label: 'Live lots' },
  { id: 'nr', label: 'No reserve' },
  { id: '1h', label: 'Ending in 1 h' },
  { id: '24h', label: 'Ending in 24 h' },
  { id: 'new', label: 'New in 24 h' },
];

// Current auctions appear in close order unless the viewer chooses another sort.
const SORTS: { id: Sort; label: string }[] = [
  { id: 'ending', label: 'Ending first' },
  { id: 'bid', label: 'Highest bid' },
  { id: 'newest', label: 'Newest' },
];

// Dollar figures: the headline, the bid ranges, the sort and the map add bids in US dollars (Bring a Trailer runs in
// USD; Collecting Cars lists EUR, GBP, AUD, NZD and USD). A foreign bid is shown in its own currency and added at the
// published rate of the board's read date (fx_usd_rate); a currency with no published rate is listed, not added.
function bidNumber(n: number | null | undefined, compact = false): string {
  if (n == null) return '—';
  if (compact && Math.abs(n) >= 1_000_000) return `$${(n / 1_000_000).toFixed(1)}M`;
  if (compact && Math.abs(n) >= 10_000) return `$${Math.round(n / 1_000)}K`;
  return `$${Math.round(n).toLocaleString('en-US')}`;
}

const left = timeLeft;

// In the viewer's own time zone.
function clock(ms: number): string {
  return new Date(ms).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit', timeZoneName: 'short' });
}

// This is the successful browser read clock. A vehicle-row write by any process cannot establish source freshness.
export function boardFreshness(readAt: number | null | undefined, now: number): string {
  if (readAt == null || !Number.isFinite(readAt) || readAt <= 0 || readAt > now) return 'refresh';
  const m = Math.floor((now - readAt) / 60_000);
  return m < 1 ? 'read just now' : `read ${m < 60 ? `${m} min` : m < 1440 ? `${Math.floor(m / 60)} h` : `${Math.floor(m / 1440)} d`} ago`;
}

function title(a: LiveAuction): string {
  return vehicleIdentity(a);
}

// The board in close order is read in time sections: the lots ending within the hour, later today, tomorrow, this week,
// then later (in the viewer's own time zone). The section says when; a row then needs only its closing clock, and a
// ticking countdown is kept for the last hour, where the action is.
export type CloseGroup = 'hour' | 'today' | 'tomorrow' | 'week' | 'later';
export const CLOSE_GROUPS: { id: CloseGroup; label: string }[] = [
  { id: 'hour', label: 'Ending within the hour' },
  { id: 'today', label: 'Later today' },
  { id: 'tomorrow', label: 'Tomorrow' },
  { id: 'week', label: 'This week' },
  { id: 'later', label: 'Later' },
];
function localDay(ms: number): number {
  const d = new Date(ms);
  return Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / DAY;
}
export function closeGroup(endsAt: number, now: number): CloseGroup {
  if (endsAt - now < HOUR) return 'hour';
  const days = localDay(endsAt) - localDay(now);
  return days <= 0 ? 'today' : days === 1 ? 'tomorrow' : endsAt - now < 7 * DAY ? 'week' : 'later';
}
function closesAt(endsAt: number, group: CloseGroup): string {
  const time = new Date(endsAt).toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
  if (group === 'week') return `${new Date(endsAt).toLocaleDateString(undefined, { weekday: 'short' })} ${time}`;
  if (group === 'later') return new Date(endsAt).toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  return time;
}

// A lot with under two seconds left is no longer shown as live: the leftover "0m 01s" clock
// and a board that only drops ended lots once a minute would otherwise keep ticking them.
const LIVE_REMAINING_MS = 2_000;
export function lotHasThumbnail(url: string | null | undefined): boolean {
  return typeof url === 'string' && url.trim().length > 0;
}
export function lotStillLive(endsAt: number, now: number): boolean {
  return endsAt - now >= LIVE_REMAINING_MS;
}

// Every countdown ticks by the second on the page's one shared clock (useSecondClock).
// "left" is only paired with a remaining-time figure, never with "Ended".
function Countdown({ endsAt, strong }: { endsAt: number; strong?: boolean }) {
  const now = useSecondClock();
  const remaining = endsAt - now;
  const live = lotStillLive(endsAt, now);
  return (
    <span className="market-lot-ends">
      <Text role="measure" dense className={strong || remaining < HOUR ? 'market-countdown market-countdown--soon' : 'market-countdown'}>
        {live ? left(remaining) : 'Ended'}
      </Text>
      {live && <Text role="label">left</Text>}
    </span>
  );
}

// ---- The building block (docs/schematics/homepage.md): one number placed in its own history ----------------
// Each earlier week at this weekday and hour is a tick; now is the block; the sentence ranks now among them,
// counted, never labelled. The page scans every series that has such a history and shows only those at an edge.

function pctChange(now: number, before: number): number | null {
  return before > 0 ? ((now - before) / before) * 100 : null;
}

function signed(pct: number): string {
  return `${pct >= 0 ? '+' : ''}${pct.toFixed(1)}%`;
}

function rankOf(value: number, readings: { v: number }[]): { below: number; above: number; n: number; text: string | null } {
  const n = readings.length;
  const below = readings.filter((r) => value > r.v).length;
  const above = readings.filter((r) => value < r.v).length;
  const text = n === 0 ? null
    : below === 0 && above === 0 ? `level with all ${n}`
    : below === n ? `higher than all ${n}`
    : above === n ? `lower than all ${n}`
    : below >= above ? `higher than ${below} of ${n}` : `lower than ${above} of ${n}`;
  return { below, above, n, text };
}

function count(n: number): string {
  return Math.round(n).toLocaleString('en-US');
}

const lotsWord = (n: number) => `${count(n)} lot${n === 1 ? '' : 's'}`;
const listOf = (xs: string[]) => xs.length < 2 ? xs.join('') : `${xs.slice(0, -1).join(', ')} and ${xs[xs.length - 1]}`;

/** What the dollar figures do with bids in another currency: which were converted, at whose rates of which date, and
 *  which were left out for want of a published rate. Currencies are listed by lots, most first. */
export function foreignNote(foreign: LiveAuction[]): string[] {
  const byLots = (m: Map<string, number>) => [...m.entries()].sort((x, y) => y[1] - x[1] || x[0].localeCompare(y[0])).map(([c]) => c);
  const groups = new Map<string, { lots: number; currencies: Map<string, number> }>();
  const missing = new Map<string, number>();
  for (const a of foreign) {
    if (!a.fx || a.fx.currency !== a.currency) { missing.set(a.currency, (missing.get(a.currency) ?? 0) + 1); continue; }
    const key = `${fxSourceName(a.fx)} of ${a.fx.rateDate}`;
    const g = groups.get(key) ?? { lots: 0, currencies: new Map() };
    g.lots += 1; g.currencies.set(a.currency, (g.currencies.get(a.currency) ?? 0) + 1);
    groups.set(key, g);
  }
  const converted = [...groups.entries()].sort((x, y) => y[1].lots - x[1].lots)
    .map(([key, g]) => `${lotsWord(g.lots)} bid in ${listOf(byLots(g.currencies))} added in dollars at the ${key}`);
  const unpriced = missing.size
    ? [`${lotsWord([...missing.values()].reduce((s, n) => s + n, 0))} bid in ${listOf(byLots(missing))} listed but not added: no published rate`] : [];
  return [...converted, ...unpriced];
}

/** A headline number as a ticker reads it: one signed change against the same moment a week ago and the line it moved
 *  along, ending now. `base` is the week-ago level (the dotted line). `house` is set when the comparison counts one house
 *  while the figure counts several; its mark stands beside the change. `says` is the hover: what was compared, from where. */
export interface Ticker { pct: number | null; approx: boolean; series: { t: number; v: number }[]; base: number | null; house: string | null; says: string }

// A headline number: what it counts, the figure, its change on last week and its line. The map of what it is made of is
// one press away; the hover says where every number comes from.
function Figure({ value, label, open, onToggle, ticker, title }: {
  value: string; label: string; open: boolean; onToggle: () => void; ticker: Ticker | null; title?: string;
}) {
  const up = ticker?.pct == null ? null : ticker.pct >= 0;
  return <div className="market-figure__item">
    <button type="button" className="market-figure__value" aria-expanded={open} aria-controls="market-composition" onClick={onToggle}
      title={[title, ticker?.says].filter(Boolean).join(' ')}
      aria-label={`${value} ${label.toLowerCase()}${ticker?.pct != null ? `, ${signed(ticker.pct)} vs last week${ticker.house ? ` on ${houseName(ticker.house, true)}` : ''}` : ''}`}>
      <Text role="label">{label} <span aria-hidden="true">{open ? '▴' : '▾'}</span></Text>
      <Text role="figure">{value}</Text>
      {ticker?.pct != null && <span className={`market-figure__chg ${up ? 'is-up' : 'is-down'}`}>
        <span className="market-figure__pct">{up ? '▲' : '▼'} {ticker.approx ? '≈' : ''}{Math.abs(ticker.pct).toFixed(1)}%</span>
        {ticker.house && <HouseMark house={ticker.house} height={12} />}
        <Text role="label">vs last week</Text>
      </span>}
      {ticker && ticker.series.length > 1 && <Spark className="market-figure__chart" series={ticker.series} up={up} base={ticker.base} />}
    </button>
  </div>;
}

interface BoardChange { auction: LiveAuction; before: number | null; after: number | null; kind: 'bid' | 'entered' | 'left' }
interface BoardSample { at: number; bids: number; lots: number; changes: BoardChange[] }

// A browser-observed path of the headline, not reconstructed bid-event history. Keep exact episode keys and
// separate membership changes from bid changes: a closing lot can lower the total without a bid falling.
function useBoardHistory(auctions: LiveAuction[], scope: string, enabled: boolean) {
  const previous = useRef<{ scope: string; rows: LiveAuction[] } | null>(null);
  const [history, setHistory] = useState<{ scope: string; samples: BoardSample[] }>({ scope, samples: [] });
  useEffect(() => {
    if (!enabled) return;
    const prior = previous.current?.scope === scope ? previous.current.rows : null;
    const keyOf = (a: LiveAuction) => listingKey(a) ?? `${a.id}:${a.listingUrl ?? 'unrecorded'}`;
    const before = new Map(prior?.map(a => [keyOf(a), a] as const));
    const after = new Set(auctions.map(keyOf));
    const changes: BoardChange[] = [];
    if (prior) {
      for (const a of auctions) {
        const b = before.get(keyOf(a));
        if (!b) changes.push({ auction: a, before: null, after: a.currentBid, kind: 'entered' });
        else if (b.currency === a.currency && a.currency !== 'XXX' && b.currentBid !== a.currentBid) changes.push({ auction: a, before: b.currentBid, after: a.currentBid, kind: 'bid' });
      }
      for (const a of prior) if (!after.has(keyOf(a))) changes.push({ auction: a, before: a.currentBid, after: null, kind: 'left' });
    }
    previous.current = { scope, rows: auctions };
    const sample = { at: Date.now(), bids: auctions.reduce((sum, a) => sum + (usdBid(a) ?? 0), 0), lots: auctions.length, changes };
    setHistory(h => ({ scope, samples: [...(h.scope === scope ? h.samples : []), sample].slice(-180) }));
  }, [auctions, scope, enabled]);
  return history.scope === scope ? history.samples : [];
}

function BoardHistory({ samples, measure }: { samples: BoardSample[]; measure: 'bids' | 'lots' }) {
  const [selectedAt, setSelectedAt] = useState<number | null>(null);
  const [lot, setLot] = useState<{ auction: LiveAuction; at: number } | null>(null);
  if (!samples.length) return null;
  const value = (s: BoardSample) => measure === 'bids' ? s.bids : s.lots;
  const fmt = measure === 'bids' ? bidNumber : count;
  const selected = samples.find(s => s.at === selectedAt) ?? [...samples].reverse().find(s => s.changes.some(c => measure === 'bids' || c.kind !== 'bid')) ?? samples[samples.length - 1];
  const index = samples.indexOf(selected), prev = samples[index - 1];
  const lo = Math.min(...samples.map(value)), hi = Math.max(...samples.map(value));
  const x = (s: BoardSample) => 8 + (s.at - samples[0].at) / Math.max(1, samples[samples.length - 1].at - samples[0].at) * 624;
  const y = (s: BoardSample) => hi === lo ? 60 : 108 - (value(s) - lo) / (hi - lo) * 96;
  const path = samples.map((s, i) => `${i ? `H ${x(s)} V` : `M ${x(s)}`} ${y(s)}`).join(' ');
  const changes = measure === 'lots' ? selected.changes.filter(c => c.kind !== 'bid') : selected.changes;
  const delta = prev ? value(selected) - value(prev) : null;
  return <section className="market-history" aria-label={measure === 'bids' ? 'Bid total movement' : 'Open lot movement'}>
    <div className="market-history__head">
      <Text role="label">This visit · {measure === 'bids' ? 'standing bids, USD' : 'open lots'}</Text>
      <button type="button" className="market-control" onClick={() => { setSelectedAt(null); setLot(null); }} aria-pressed={selectedAt == null}><Text role="label">Latest change</Text></button>
    </div>
    <svg className="market-history__chart" viewBox="0 0 640 120" preserveAspectRatio="none" role="img" aria-label={`${fmt(lo)} to ${fmt(hi)} since ${clock(samples[0].at)}. Choose an observation below to inspect its changes.`}
      onClick={e => { const rect = e.currentTarget.getBoundingClientRect(); const atX = (e.clientX - rect.left) / rect.width * 640;
        setSelectedAt(samples.reduce((best, s) => Math.abs(x(s) - atX) < Math.abs(x(best) - atX) ? s : best).at); setLot(null); }}>
      <path d={path} fill="none" stroke="currentColor" strokeWidth="2" />
      <circle cx={x(selected)} cy={y(selected)} r="4" fill="currentColor" />
    </svg>
    <div className="market-history__head"><Text role="caption">{fmt(lo)}–{fmt(hi)}</Text><Text role="caption">{clock(samples[0].at)} → {clock(samples[samples.length - 1].at)}</Text></div>
    <label className="market-history__head"><Text role="label">Observation</Text>
      <select className="market-control" aria-label="Inspect market observation" value={index} onChange={e => { setSelectedAt(samples[Number(e.target.value)].at); setLot(null); }}>
        {samples.map((s, i) => <option key={i} value={i}>{new Date(s.at).toLocaleTimeString()} · {fmt(value(s))}</option>)}
      </select>
    </label>
    {delta != null && <Text role="measure" as="div">{delta >= 0 ? '+' : '−'}{fmt(Math.abs(delta))} since previous observation</Text>}
    <Text role="caption" as="p">History starts when you open this page. Updates can combine bids. Lots entering or leaving also change the total; leaving does not establish a sale.</Text>
    {changes.length > 0 ? <div className="market-history__changes">
      {changes.map((c, i) => <button type="button" className="market-history__change" key={i} disabled={!listingKey(c.auction)} onClick={() => setLot({ auction: c.auction, at: selected.at })}>
        <Text role="body">{title(c.auction)}</Text>
        <Text role="measure">{c.kind === 'entered' ? 'Entered board' : c.kind === 'left' ? 'Left board' : c.before == null ? 'Bid now recorded' : c.after == null ? 'Bid now unrecorded' : `${c.after >= c.before ? '+' : '−'}${bidNumber(Math.abs(c.after - c.before))}`}</Text>
        {measure === 'bids' && <Text role="caption">{c.kind === 'bid' ? `${bidNumber(c.before)} → ${bidNumber(c.after)}` : bidNumber(c.kind === 'entered' ? c.after : c.before)}</Text>}
      </button>)}
    </div> : <Text role="body" as="p">{prev ? 'No change in this observation.' : 'Starting observation. New changes will appear here as the board updates.'}</Text>}
    {lot && lot.at === selected.at && <AuctionEvidence key={`${lot.auction.id}:${lot.auction.listingUrl}`} vehicleId={lot.auction.id} sourceUrl={lot.auction.listingUrl} endsAt={lot.auction.endsAt} compact onClose={() => setLot(null)} />}
  </section>;
}

// ---- Hot / cold: the bid against where comparable sales usually sit at this point in the auction --------------
// heat = current bid / (band middle x the share of the final price comparable cars are usually bid to with
// this much time left). The band is the lot's expected-price range from comparable BaT sales on its model
// page, weighted toward its own version (scripts/market/live-bands.mjs, model version 31); the curve is
// measured on 36,700 sales (migration 20260927230000). Past 120 h the curve rests on thin, early data, so no verdict.
export interface Heat { ratio: number; state: 'hot' | 'cold' | 'in line'; typicalNow: number; share: number; hoursLeft: number }
/** The verdict's three numbers, stated once. The phone's LiveBoard.swift carries the same three; the fixture test
 *  (heat-fixture.contract.test.ts) binds both to one file. */
export const HEAT_THRESHOLDS = { hot: 1.25, cold: 0.8, maxHours: 120 } as const;
const HEAT_MAX_H = HEAT_THRESHOLDS.maxHours;
const HOT = HEAT_THRESHOLDS.hot;
const COLD = HEAT_THRESHOLDS.cold;

function curveAt(curve: BidCurve, tier: string, hours: number): number | null {
  const pts = curve[tier];
  if (!pts || pts.length === 0) return null;
  const h = Math.max(pts[pts.length - 1][0], Math.min(pts[0][0], hours));
  for (let i = 0; i < pts.length - 1; i++) {
    const [h1, v1] = pts[i];
    const [h2, v2] = pts[i + 1];
    if (h <= h1 && h >= h2) return v1 + ((v2 - v1) * (h1 - h)) / (h1 - h2);
  }
  return pts[pts.length - 1][1];
}

export function heatOf(a: LiveAuction, curve: BidCurve | null, now: number): Heat | null {
  if (!curve || !a.band || !a.currentBid || a.currentBid <= 0) return null;
  const hoursLeft = (a.endsAt - now) / HOUR;
  if (hoursLeft <= 0 || hoursLeft > HEAT_MAX_H) return null;
  const share = curveAt(curve, a.band.tier, hoursLeft);
  if (!share) return null;
  const typicalNow = a.band.p50 * share;
  const ratio = a.currentBid / typicalNow;
  return { ratio, state: ratio >= HOT ? 'hot' : ratio <= COLD ? 'cold' : 'in line', typicalNow, share, hoursLeft };
}

function Thumb({ src, onError }: { src: string; onError: () => void }) {
  return <img className="market-thumb" src={src} alt="" width={168} height={112} loading="lazy" decoding="async" onError={onError} />;
}

// This is a row-write-age warning only. vehicles.updated_at can change for any
// writer; it cannot verify source freshness or tell when a bid happened.
const STALE_MS = 45 * 60_000;

function BidCell({ auction, risen, stale }: { auction: LiveAuction; risen: boolean; stale: boolean }) {
  return (
    <Text role="measure"
      title={`${fxNote(auction) ? `${fxNote(auction)}. ` : ''}Recorded current bid. Record updated ${clock(auction.updatedAt)} by a writer; source read time is unavailable.${stale ? ' Recent record writes are behind.' : ''}`}
      className={`market-bid${risen ? ' market-bid--risen' : stale ? ' market-bid--stale' : ''}`}
    >
      {moneyIn(auction.currentBid, auction.currency)}
    </Text>
  );
}

// A row reads its specifications once the viewer reaches it, never for every row on the page at once.
function useSeen<T extends HTMLElement>(): [React.RefObject<T | null>, boolean] {
  const ref = useRef<T>(null);
  const [seen, setSeen] = useState(false);
  useEffect(() => {
    const node = ref.current;
    if (!node || seen) return;
    if (typeof IntersectionObserver === 'undefined') { setSeen(true); return; }
    const io = new IntersectionObserver((entries) => {
      if (entries.some((e) => e.isIntersecting)) { setSeen(true); io.disconnect(); }
    }, { rootMargin: '200px 0px' });
    io.observe(node);
    return () => io.disconnect();
  }, [seen]);
  return [ref, seen];
}

// Where the lot should finish, in one line: the estimate and its 80% range; the measured confidence on hover.
// How far the bid has to run to the likely finish: "+15% to go", "at likely", or past it.
export function finishGap(bid: number | null | undefined, e: Pick<FinishEstimate, 'estimate'>): string | null {
  if (!bid || bid <= 0) return null;
  const g = e.estimate / bid - 1;
  if (g >= 0.005) return `+${Math.round(g * 100)}% to go`;
  if (g <= -0.005) return `${Math.abs(Math.round(g * 100))}% past likely`;
  return 'at likely';
}

// The finish under the bid: the likely number and how far there is to go, then a bar: the range eight in ten such lots
// finished inside (shaded), the likely finish (tick) and where the bid stands now (bar), so a lot that must still run
// reads at a glance. Hover says how often estimates made this far from the close finished inside their range.
export function FinishLine({ e, bid, endsAt }: { e: FinishEstimate; bid?: number | null; endsAt?: number | null }) {
  const track = trackFor(useFinishTrackRecord().data, e, endsAt);
  const gap = finishGap(bid, e);
  const now = bid && bid > 0 ? bid : null;
  const lo = Math.min(e.low, now ?? e.low), hi = Math.max(e.high, now ?? e.high);
  const pad = (hi - lo) * 0.06 || hi * 0.05 || 1;
  const x = (v: number) => ((v - lo + pad) / (hi - lo + 2 * pad)) * 100;
  return <div className="market-lot-finish" title={[e.sentence, track && trackSentence(track)].filter(Boolean).join(' ') || undefined}>
    <Text role="caption" as="div">likely <strong>{bidNumber(e.estimate, true)}</strong>{gap ? ` · ${gap}` : ''} · {bidNumber(e.low, true)}–{bidNumber(e.high, true)}</Text>
    <svg className="market-lot-finish__bar" viewBox="0 0 100 8" preserveAspectRatio="none" role="img"
      aria-label={`likely ${bidNumber(e.estimate, true)}, range ${bidNumber(e.low, true)} to ${bidNumber(e.high, true)}${now ? `, bid ${bidNumber(now, true)}` : ''}`}>
      <rect x={x(e.low)} y="1.5" width={Math.max(0.5, x(e.high) - x(e.low))} height="5" className="market-lot-finish__band" />
      <line x1={x(e.estimate)} x2={x(e.estimate)} y1="0" y2="8" className="market-lot-finish__likely" />
      {now != null && <line x1={x(now)} x2={x(now)} y1="0" y2="8" className="market-lot-finish__bid" />}
    </svg>
  </div>;
}

// The board's scope as a row's title reads it: pressing the year, make or model already in scope widens it again.
export type RowScope = { make: string | null; model: string | null; era: string | null };
export type RowDrill = 'year' | 'make' | 'model';
const yearEra = (year: number | null) => year == null ? null : `${year}-${year}`;
// A single-year scope reads as its year.
const eraLabel = (era: string) => /^(\d{4})-\1$/.test(era) ? era.slice(0, 4) : era.replace('-', '–');
function drillLabel(a: LiveAuction, field: string, scope: RowScope): string {
  const make = displayMake(a.make);
  if (field === 'year') return scope.era === yearEra(a.year) ? 'Show every year' : `Show ${a.year} lots`;
  if (field === 'make') return scope.make === a.make ? 'Show every make' : `Show ${make} lots`;
  return scope.model === recordedModel(a) ? `Show every ${make} model` : `Show ${make} ${recordedModel(a)} lots`;
}

function BoardRow({ a, risen, stale, detail, expanded, finish, showHouse, group, scope, onInspect, onDrill }: {
  a: LiveAuction; risen: boolean; stale: boolean; detail?: MarketRowDetails; expanded: boolean; finish?: FinishEstimate; showHouse: boolean;
  group: CloseGroup | null; scope: RowScope; onInspect: (a: LiveAuction, view: LotInspection) => void; onDrill: (a: LiveAuction, field: RowDrill) => void;
}) {
  const [rowRef, seen] = useSeen<HTMLDivElement>();
  const reached = (seen || expanded) && !!detail;
  const specs = useMarketRowSpecs(a.id, reached);
  const facts = selectRowFacts(specs.data ?? [], title(a));
  // One bid per lot: the board's (vehicles.high_bid, synced every 15 min), the same number the figures and the finish
  // estimate use. The listing event's recorded price and the bid rows can trail it by hours (2026-10-15: a GT2 RS read
  // $582,000 on the board at 03:15Z while its event said $467,000 from 23:02Z).
  const bidReading = a;
  // A row says what the photo cannot: the car and one line with the house, when it closes and no reserve; on the right,
  // the answer: the bid and where it should finish. Inside a time section the row gives its closing clock; the last
  // hour (and a board in another order) ticks.
  const ticking = group == null || group === 'hour';
  // The title's year, make and model each re-scope the board in place (the shared VehicleIdentity); the rest of the row
  // opens the lot. The title is set as text scale: a make or model with vector period lettering for its year shows that
  // lettering at the title's cap height, inline; photographed badges (headline art) and unknown matches stay text.
  const drillable = a.make !== NO_MAKE && !!a.model?.trim();
  const now = useSecondClock(ticking);
  const [thumbFailed, setThumbFailed] = useState(false);
  const live = lotStillLive(a.endsAt, now);
  const openFromRow = (e: React.MouseEvent) => {
    if ((e.target as Element).closest('button, a') || window.getSelection()?.toString()) return;
    onInspect(a, 'auction');
  };
  // A visible row always has a thumbnail. Ended leftover clocks and failed photos drop off
  // the board unless this is the lot the visitor already has open.
  if ((!lotHasThumbnail(a.imageUrl) || thumbFailed || (ticking && !live)) && !expanded) return null;
  return (
    <div ref={rowRef} className="market-lot-row" data-vehicle-id={a.id} data-expanded={expanded} onClick={openFromRow}>
      <button type="button" className="market-lot-image" onClick={() => onInspect(a, 'auction')}
        aria-label={`Inspect ${title(a)}`} aria-expanded={expanded} aria-controls={expanded ? `lot-inspection-${a.id}` : undefined}>
        {lotHasThumbnail(a.imageUrl) && !thumbFailed
          ? <Thumb src={a.imageUrl!} onError={() => setThumbFailed(true)} />
          : <div className="market-thumb" />}
      </button>
      <div className="market-lot-identity">
        <div className="market-lot-name"><Text role="entity">{drillable
          ? <VehicleIdentity compact scale="text" year={a.year} make={displayMake(a.make)} model={a.model!.trim()}
            onExplore={field => onDrill(a, field as RowDrill)} exploreLabel={field => drillLabel(a, field, scope)} />
          : title(a)}</Text></div>
        <div className="market-lot-facts">
          {facts.map(f => <Text role="body" key={f.field} title={`${f.label}: ${f.value}${f.conflict ? ' · reports differ' : ''}`}>{f.value}</Text>)}
        </div>
        <div className="market-lot-close">
          {showHouse && <span className="market-lot-house"><HouseMark house={a.house} height={28} /></span>}
          {ticking
            ? <Countdown endsAt={a.endsAt} />
            : <span className="market-lot-ends" title={`Closes ${new Date(a.endsAt).toLocaleString()}`}><Text role="label">ends</Text> <Text role="measure" dense className="market-countdown">{closesAt(a.endsAt, group)}</Text></span>}
          {a.noReserve && <Text role="label" className="market-no-reserve">No reserve</Text>}
        </div>
      </div>
      <button type="button" className="market-lot-metrics" onClick={() => onInspect(a, 'auction')}
        aria-label={`Inspect auction for ${title(a)}`} aria-expanded={expanded}>
        <BidCell auction={bidReading} risen={risen} stale={stale} />
        {/* The track record grades BaT lots only (the lot grader keys BaT lot slugs); another house's estimate shows none. */}
        {finish && <FinishLine e={finish} bid={a.currentBid} endsAt={a.house === BAT_HOUSE ? a.endsAt : null} />}
      </button>
    </div>
  );
}

// The board is read a page at a time: PAGE lots, named in the URL (board=n), so a page is a link and the
// document never grows past one page. A shared link to a lot opens the page that holds it.
export const PAGE = 24;

function Board({ rows, risenIds, stale, showHouse, activityId, finishes, inspection, sections, scope, onInspect, onDrill, onInspectionChange, onClose }: {
  rows: LiveAuction[]; risenIds: Set<string>; stale: boolean; showHouse: boolean; activityId: string | null; finishes?: Map<string, FinishEstimate>;
  inspection: LotInspection; scope: RowScope; onInspect: (a: LiveAuction, view: LotInspection) => void; onDrill: (a: LiveAuction, field: RowDrill) => void;
  // In close order: the time section of each lot and the lots each section holds on the whole board, not only those loaded.
  sections: { now: number; counts: Record<CloseGroup, number> } | null;
  onInspectionChange: (view: LotInspection) => void; onClose: () => void;
}) {
  const details = useMarketRowDetails(rows);
  const arrival = useRef(activityId);
  useLayoutEffect(() => {
    // Arriving on a link to a lot puts that row at the top of the viewport.
    if (!arrival.current || arrival.current !== activityId) return;
    document.querySelector(`[data-vehicle-id="${activityId}"]`)?.scrollIntoView({ block: 'start' });
    arrival.current = null;
  }, [activityId]);
  return (
    <div className="market-board-rows">
      {rows.map((a, i) => {
        const detail = details.data?.get(a.id);
        const expanded = a.id === activityId;
        const group = sections ? closeGroup(a.endsAt, sections.now) : null;
        const opens = group != null && (i === 0 || closeGroup(rows[i - 1].endsAt, sections!.now) !== group);
        const heading = opens ? CLOSE_GROUPS.find(g => g.id === group)! : null;
        return (
          <div key={a.id}>
            {heading && <h2 className={`market-board-group market-board-group--${heading.id}`}>
              <Text role="label">{heading.label}</Text> <Text role="measure" dense>{sections!.counts[heading.id].toLocaleString('en-US')} {sections!.counts[heading.id] === 1 ? 'lot' : 'lots'}</Text>
            </h2>}
            <BoardRow a={a} risen={risenIds.has(a.id)} stale={stale} detail={detail} expanded={expanded} finish={a.currency === 'USD' ? finishes?.get(a.id) : undefined} showHouse={showHouse} group={group} scope={scope} onInspect={onInspect} onDrill={onDrill} />
            {expanded && <AuctionEvidence key={a.id} vehicleId={a.id} compact inspection={inspection} summary={detail}
              sourceUrl={a.listingUrl} endsAt={a.endsAt} onInspectionChange={onInspectionChange} onClose={onClose} />}
          </div>
        );
      })}
    </div>
  );
}

// The board in close order ends with the scheduled sales (owner plan, 2026-11-08), so every live auction surfaces in one
// place: the in-room sales on the auction calendar still to run, in date order, each opening its roster in place as the
// calendar does. The calendar reader counts a sale's lots, not its makes, so a make scope narrows the opened roster only.
function ScheduledSales({ now, scope }: { now: number; scope: SaleScope }) {
  const calendar = useAuctionCalendar();
  const [selected, choose] = useOpenSale();
  const sales = (calendar.data?.sales ?? [])
    .filter(s => daysUntil(s.ends_on, now) >= 0 && (s.lots > 0 || (s.lots_listed ?? 0) > 0))
    .sort((x, y) => x.starts_on.localeCompare(y.starts_on) || x.ends_on.localeCompare(y.ends_on));
  if (sales.length === 0) return null;
  return <section className="market-board-scheduled" aria-label="Scheduled sales">
    <h2 className="market-board-group market-board-group--scheduled">
      <Text role="label">Scheduled sales</Text> <Text role="measure" dense>{sales.length.toLocaleString('en-US')} {sales.length === 1 ? 'sale' : 'sales'}</Text>
    </h2>
    <SaleTable sales={sales} now={now} selected={selected} onChoose={choose} scope={scope} compact />
  </section>;
}

function inWindow(a: LiveAuction, w: Window, now: number): boolean {
  switch (w) {
    case '1h': return a.endsAt - now < HOUR;
    case '24h': return a.endsAt - now < DAY;
    case 'new': return now - a.listedAt < DAY;
    case 'nr': return a.noReserve;
    default: return true;
  }
}

export function matchesModelScope(a: LiveAuction, model: string | null): boolean {
  if (!model) return true;
  return recordedModel(a) === model || matchesFamilyScope(a, model);
}

export default function MarketPulse({ onUnavailable, collection }: { onUnavailable?: React.ReactNode; collection?: React.ReactNode }) {
  usePageTitle('Market');
  const noteLook = useNoteLook();
  const { data, isLoading, isError, risenIds, refetch, dataUpdatedAt, newBids } = useMarketPulse();
  const share = useHouseShare();
  // A bell for each bid as it lands, off until the viewer turns it on.
  const [sound, setSound] = useState(false);
  useEffect(() => (sound && newBids?.length ? ringBids(newBids) : undefined), [newBids, sound]);
  const finish = useFinishEstimates();
  const [params, setParams] = useSearchParams();
  const navigate = useNavigate();
  const boardRef = useRef<HTMLDivElement>(null);

  const makeParam = params.get('make')?.toUpperCase();
  const view = params.get('view') === 'sales' ? 'sales' : 'inventory';
  // Recorded sales never opens empty: without a chosen make it reads the largest open cohort.
  const liveForDefault = data?.auctions ?? [];
  const defaultMake = view === 'sales' && (!makeParam || makeParam === 'ALL') ? (() => {
    const counts = new Map<string, number>();
    for (const a of liveForDefault) if (a.make !== NO_MAKE) counts.set(a.make, (counts.get(a.make) ?? 0) + 1);
    return [...counts.entries()].sort((x, y) => y[1] - x[1] || x[0].localeCompare(y[0]))[0]?.[0] ?? null;
  })() : null;
  const make = makeParam === 'ALL' ? defaultMake : makeParam ?? defaultMake;
  const model = make ? params.get('model') : null;
  const familyName = make ? params.get('family_name')?.trim() || null : null;
  const era = params.get('era')?.trim() || null;
  const inventoryLens = mapLens(params, make);
  const lotParam = params.get('lot');
  const activityId = lotParam && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(lotParam) ? lotParam : null;
  const mapInspection = useRef<string | null>(null);
  useEffect(() => {
    if (!activityId || mapInspection.current !== activityId) return;
    const row = document.querySelector<HTMLButtonElement>(`[data-vehicle-id="${activityId}"] .market-lot-image`);
    row?.scrollIntoView({ block: 'center' });
    row?.focus({ preventScroll: true });
    mapInspection.current = null;
  }, [activityId]);
  const [pinnedAuction, setPinnedAuction] = useState<LiveAuction | null>(null);
  useEffect(() => {
    const current = data?.auctions.find(a => a.id === activityId);
    if (current) setPinnedAuction(current);
    else if (!activityId) setPinnedAuction(null);
  }, [activityId, data]);
  const inspection: LotInspection = params.get('inspect') === 'vehicle' ? 'vehicle' : params.get('inspect') === 'sources' ? 'sources' : 'auction';
  // The inline inspection reads BaT's listing evidence; another house's lot opens its Nuke record.
  const openActivity = (auction: LiveAuction, view: LotInspection) => {
    if (activityId !== auction.id) noteLook(auction);
    if (auction.house !== BAT_HOUSE) { navigate(`/vehicle/${auction.id}`); return; }
    const next = new URLSearchParams(params);
    if (activityId === auction.id && inspection === view) { next.delete('lot'); next.delete('inspect'); }
    else { setPinnedAuction(auction); next.set('lot', auction.id); next.set('inspect', view); next.delete('board'); }
    setParams(next, { preventScrollReset: true });
  };
  const setInspection = (view: LotInspection) => {
    const next = new URLSearchParams(params); next.set('inspect', view);
    setParams(next, { replace: true, preventScrollReset: true });
  };
  const closeActivity = () => {
    const active = activityId;
    const next = new URLSearchParams(params); next.delete('lot'); next.delete('inspect'); setParams(next, { preventScrollReset: true });
    if (active) requestAnimationFrame(() => (document.querySelector<HTMLButtonElement>(`[data-vehicle-id="${active}"] .market-lot-image`)
      ?? document.querySelector<HTMLButtonElement>('.market-lot-image'))?.focus({ preventScroll: true }));
  };
  const salesDay = params.get('day');
  const salesMetric = params.get('salesMetric') === 'recorded_sale_events' ? 'recorded_sale_events' : 'captured_sell_through';
  const salesOffset = Number(params.get('salesOffset') ?? 0);
  const salesSnapshot = params.get('salesSnapshot');
  const salesOutcome = params.get('salesOutcome');
  const salesLens: MarketSalesLens = {
    scopeKey: params.get('salesScope'), days: params.get('days') === '2' ? 2 : 7,
    ...([...params.keys()].some(key=>['family','family_name','model','year','era','facet'].includes(key)||key.startsWith('truck_')) ? {recordedFamily:{
      familyKey:params.get('family'),familyName:params.get('family_name'),model:params.get('model'),
      year:params.get('year'),era:params.get('era'),
      unsupportedFilters:[...params.keys()].filter(key=>(key==='facet'||key.startsWith('truck_'))&&Boolean(params.get(key))),
      conflictingScope:params.has('salesScope'),
    }} : {}),
    metric: salesMetric, weeksBack: ['1','2','3'].includes(params.get('weeksBack') ?? '') ? Number(params.get('weeksBack')) : 0,
    drill: salesDay && /^\d{4}-\d{2}-\d{2}$/.test(salesDay) && Number.isFinite(Date.parse(salesDay))
      ? { bucket: `${salesDay}T00:00:00Z`, series: params.get('series') === 'benchmark' ? 'benchmark' : 'selected',
        ...(Number.isInteger(salesOffset) && salesOffset > 0 && salesOffset <= 2000 ? { offset: salesOffset } : {}),
        ...(salesSnapshot && /^[0-9a-f]{32}$/.test(salesSnapshot) ? { snapshotHash: salesSnapshot } : {}),
        ...(['known_bidding_outcome','sold','no_sale','withdrawn','unresolved'].includes(salesOutcome ?? '')
          ? { outcome: salesOutcome as NonNullable<MarketSalesLens['drill']>['outcome'] } : {}) } : null,
    benchmark: (salesMetric === 'captured_sell_through' ? params.get('benchmark') !== '0' : params.get('benchmark') === '1') || params.get('series') === 'benchmark',
  };
  const houseParam = params.get('house');
  const win = (WINDOWS.some((w) => w.id === params.get('live')) ? params.get('live') : 'all') as Window;
  const sort = (SORTS.some((s) => s.id === params.get('sort')) ? params.get('sort') : 'ending') as Sort;
  const selectedBid = BID_BUCKETS.find(b => b.id === params.get('bidRange'))?.id ?? null;

  const setParam = (key: string, value: string | null) => {
    const next = new URLSearchParams(params);
    if (key === 'make' && value == null) next.set(key, 'all');
    else if (value == null) next.delete(key);
    else next.set(key, value);
    if (key === 'live' || key === 'house' || (key === 'make' && value != null) || key === 'bidRange') next.set('board', '1');
    else if (key !== 'board') next.delete('board');
    if (key === 'live' || key === 'make' || key === 'house') next.delete('bidRange');
    if (key === 'make') {
      next.delete('model');
      ['family', 'family_name', 'year', 'era', 'mapFocus', 'mapChild','axis','facet',
        ...[...next.keys()].filter(k=>k.startsWith('truck_'))].forEach(k => next.delete(k));
    }
    if (key === 'make') next.delete('mapBy');
    if (key === 'model') ['mapFocus', 'mapChild'].forEach(k => next.delete(k));
    if (key === 'view') next.delete('bidRange');
    if (key === 'view') ['mapFocus','mapChild'].forEach(k=>next.delete(k));
    if (key === 'view' && value === 'sales' && (!next.get('make') || next.get('make') === 'all') && largestMake) next.set('make', largestMake);
    if (['make','view','model','family','year','era'].includes(key)) ['day', 'series', 'salesScope', 'salesOffset', 'salesSnapshot', 'salesOutcome'].forEach(k => next.delete(k));
    next.delete('lot');
    setParams(next, { replace: key === 'live' || key === 'house' || key === 'bidRange' || key === 'sort', preventScrollReset: true });
  };
  const setCohort = (nextMake: string | null, scopeKey?: string | null) => {
    const next = new URLSearchParams(params);
    next.set('make', nextMake ?? 'all');
    ['model', 'family', 'family_name', 'year', 'era', 'bidRange', 'day', 'series', 'salesScope', 'salesOffset', 'salesSnapshot', 'salesOutcome', 'mapFocus', 'mapChild', 'board','axis','facet',
      ...[...next.keys()].filter(k=>k.startsWith('truck_'))].forEach(k => next.delete(k));
    if (scopeKey?.startsWith('subject:')||scopeKey?.startsWith('descriptive:')) next.set('salesScope', scopeKey);
    next.delete('lot');
    setParams(next);
  };
  // A row's year, make or model re-scopes the board in place; pressing the scope already shown widens it again. The
  // pressed row keeps its place on screen (drillAnchor) so the board changes shape around it.
  const drillAnchor = useRef<{ id: string; top: number } | null>(null);
  const drillRow = (a: LiveAuction, field: RowDrill) => {
    const next = new URLSearchParams(params);
    const lotModel = recordedModel(a);
    if (field === 'year') {
      const y = yearEra(a.year);
      if (y == null || era === y) next.delete('era'); else next.set('era', y);
    } else if (field === 'make' && make === a.make) {
      next.set('make', 'all');
      ['model', 'family', 'family_name', 'mapBy'].forEach(k => next.delete(k));
    } else if (field === 'model' && model === lotModel) {
      next.delete('model');
    } else {
      if (make !== a.make) ['mapBy', 'bidRange'].forEach(k => next.delete(k));
      next.set('make', a.make);
      ['model', 'family', 'family_name'].forEach(k => next.delete(k));
      if (field === 'model') next.set('model', lotModel);
    }
    ['lot', 'inspect', 'board', 'year', 'mapFocus', 'mapChild'].forEach(k => next.delete(k));
    const top = document.querySelector(`[data-vehicle-id="${a.id}"]`)?.getBoundingClientRect().top;
    drillAnchor.current = top == null ? null : { id: a.id, top };
    setParams(next, { preventScrollReset: true });
  };
  const setInventoryLens = (change: Partial<InventoryMapLens>) => {
    const next = new URLSearchParams(params);
    const keys = { group: 'mapBy', inside: 'mapInside', focus: 'mapFocus', child: 'mapChild' } as const;
    for (const key of Object.keys(change) as (keyof InventoryMapLens)[]) {
      const value = change[key];
      if (value == null) next.delete(keys[key]); else next.set(keys[key], value);
    }
    next.delete('lot'); next.delete('board'); setParams(next, { preventScrollReset: true });
  };
  const selectMapGroup = (dimension: MapDimension | 'lot', group: InventoryMapGroup, child = false) => {
    if (dimension === 'lot') { mapInspection.current = group.lots[0].id; openActivity(group.lots[0], 'auction'); return; }
    if (child) {
      setInventoryLens({ child: inventoryLens.child === group.key ? null : group.key,
        focus: mapValue(group.lots[0], inventoryLens.group, taxonomy) });
      return;
    }
    if (dimension === 'make') { setParam('make', group.key); return; }
    if (dimension === 'model' && make) { setParam('model', model === recordedModel(group.lots[0]) ? null : recordedModel(group.lots[0])); return; }
    setInventoryLens({ focus: inventoryLens.focus === group.key ? null : group.key, child: null });
  };
  const setSalesLens = (change: Partial<MarketSalesLens>) => {
    const next = new URLSearchParams(params);
    if(change.recordedFamily){
      const selected=change.recordedFamily;
      ['family','family_name','model','year','era','salesScope','day','series','salesOffset','salesSnapshot','salesOutcome'].forEach(k=>next.delete(k));
      // Choosing the family over a conflicting sales group does not authorize
      // dropping its configuration filters. Clear those only on that action.
      if(selected.unsupportedFilters?.length===0){
        ['axis','facet',...[...next.keys()].filter(k=>k.startsWith('truck_'))].forEach(k=>next.delete(k));
      }
      for(const [key,value] of Object.entries({family:selected.familyKey,family_name:selected.familyName,model:selected.model,year:selected.year,era:selected.era})){
        if(value!==null)next.set(key,value);
      }
    }
    if (change.days != null) next.set('days', String(change.days));
    if (change.metric != null) next.set('salesMetric', change.metric);
    if (change.weeksBack != null) { if (change.weeksBack) next.set('weeksBack', String(change.weeksBack)); else next.delete('weeksBack'); }
    if (change.benchmark != null) next.set('benchmark', change.benchmark ? '1' : '0');
    if ('drill' in change) {
      ['day','series','salesOffset','salesSnapshot','salesOutcome'].forEach(k=>next.delete(k));
      if (change.drill) {
        next.set('day', change.drill.bucket.slice(0, 10)); next.set('series', change.drill.series);
        if (change.drill.offset) next.set('salesOffset', String(change.drill.offset));
        if (change.drill.snapshotHash) next.set('salesSnapshot', change.drill.snapshotHash);
        if (change.drill.outcome) next.set('salesOutcome', change.drill.outcome);
      }
    }
    setParams(next);
  };

  // Figures and filters are evaluated against the clock once a minute; the countdowns tick on their own.
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const id = window.setInterval(() => setNow(Date.now()), 60_000);
    return () => window.clearInterval(id);
  }, []);

  const live = useMemo(() => (data?.auctions ?? []).filter((a) => a.endsAt > now && lotHasThumbnail(a.imageUrl)), [data, now]);
  const cohortAnyHouse = useMemo(() => live.filter(a => (make == null || a.make === make)
    && (model != null || matchesFamilyScope(a, familyName))
    && matchesEraRange(a.year, era)), [live, make, model, familyName, era]);
  // Houses with lots on the board, most lots first; a house is a filter only while it has lots here.
  const houseCounts = useMemo(() => {
    const counts = new Map<string, number>();
    for (const a of cohortAnyHouse) counts.set(a.house, (counts.get(a.house) ?? 0) + 1);
    return [...counts.entries()].sort((x, y) => y[1] - x[1] || x[0].localeCompare(y[0]));
  }, [cohortAnyHouse]);
  const boardHouses = useMemo(() => {
    const seen = new Map<string, number>();
    for (const a of live) seen.set(a.house, (seen.get(a.house) ?? 0) + 1);
    return [...seen.entries()].sort((x, y) => y[1] - x[1] || x[0].localeCompare(y[0])).map(([h]) => h);
  }, [live]);
  const partial = !!(data?.batFailed || data?.housesFailed);
  const missingHouse = houseParam && (houseParam === BAT_HOUSE ? data?.batFailed : data?.housesFailed) ? houseParam : null;
  const house = houseParam && boardHouses.includes(houseParam) ? houseParam : null;
  const cohort = useMemo(() => house == null ? cohortAnyHouse : cohortAnyHouse.filter(a => a.house === house), [cohortAnyHouse, house]);
  // A feed disappearing cannot establish that its lots left or that the market moved.
  const history = useBoardHistory(cohort, JSON.stringify([make, familyName, era, model != null, house]), !!data && !isLoading && !isError && !partial);
  const todayUtc = new Date(now).toISOString().slice(0, 10);
  const sameHour = useSameHourReadings(data?.sameHour?.hourUtc ?? '', todayUtc);
  // The headline adds dollar bids, foreign bids at the published rate.
  const cohortBids = useMemo(() => cohort.reduce((s, a) => s + (usdBid(a) ?? 0), 0), [cohort]);
  const foreignBids = useMemo(() => cohort.filter(a => a.currentBid != null && a.currency !== 'USD'), [cohort]);
  const fxNoteLine = useMemo(() => foreignNote(foreignBids), [foreignBids]);
  const batInScope = useMemo(() => cohort.filter(a => a.house === BAT_HOUSE), [cohort]);
  const baselineApplies = house == null || house === BAT_HOUSE;
  const mixedScope = house == null && cohort.some(a => a.house !== BAT_HOUSE);
  const batBids = useMemo(() => batInScope.reduce((s, a) => s + (usdBid(a) ?? 0), 0), [batInScope]);
  // The largest open cohort opens the recorded-sales view when no make is chosen, so the view never opens empty.
  const largestMake = useMemo(() => {
    const counts = new Map<string, number>();
    for (const a of live) if (a.make !== NO_MAKE) counts.set(a.make, (counts.get(a.make) ?? 0) + 1);
    return [...counts.entries()].sort((x, y) => y[1] - x[1] || x[0].localeCompare(y[0]))[0]?.[0] ?? null;
  }, [live]);
  const figures = useMemo(() => {
    const f: Record<Window, number> = { all: 0, '1h': 0, '24h': 0, new: 0, nr: 0 };
    for (const a of cohort) for (const w of WINDOWS) if (inWindow(a, w.id, now)) f[w.id] += 1;
    return f;
  }, [cohort, now]);
  const syncBehind = data?.syncedAt != null && now - data.syncedAt > STALE_MS;

  const scoped = useMemo(() => cohort.filter(a => inWindow(a, win, now)), [cohort, win, now]);
  const distribution = useMemo(() => currentBidDistribution(scoped), [scoped]);
  // The map shows the lots after the window and bid-range filters; a chosen make narrows it to that make's lots.
  const mappedInventory = useMemo(() => live.filter(a => inWindow(a, win, now)
    && (house == null || a.house === house)
    && (selectedBid == null || lotBidBucket(a) === selectedBid)), [live, win, now, selectedBid, house]);

  const mapAuctions = useMemo(() => mappedInventory.filter(a => (make == null || a.make === make)
    && (model != null || matchesFamilyScope(a, familyName))
    && matchesEraRange(a.year, era)
    && (inventoryLens.group === 'model' || matchesModelScope(a, model))), [mappedInventory, make, model, familyName, era, inventoryLens.group]);
  const needsTaxonomy = inventoryLens.group === 'type' || inventoryLens.group === 'body';
  const taxonomyQuery = useInventoryTaxonomy(mapAuctions, view === 'inventory' && needsTaxonomy);
  const taxonomy = useMemo(() => taxonomyByListing(taxonomyQuery.data), [taxonomyQuery.data]);
  const mapFilterPending = needsTaxonomy && !taxonomyQuery.isSuccess && inventoryLens.focus != null;

  const board = useMemo(() => {
    const rows = scoped.filter(a => (selectedBid == null || lotBidBucket(a) === selectedBid)
      && matchesModelScope(a, model)
      && matchesMapLens(a, inventoryLens, taxonomy));
    // Keep an inspected lot reachable while the board rolls past its deadline.
    if (pinnedAuction?.id === activityId && !rows.some(a => a.id === activityId)) rows.push(pinnedAuction);
    if (sort === 'bid') rows.sort((a, b) => (usdBid(b) ?? 0) - (usdBid(a) ?? 0));
    else if (sort === 'newest') rows.sort((a, b) => b.listedAt - a.listedAt);
    else rows.sort((a, b) => a.endsAt - b.endsAt);
    return rows;
  }, [scoped, selectedBid, sort, model, inventoryLens.group, inventoryLens.inside, inventoryLens.focus, inventoryLens.child, taxonomy, pinnedAuction, activityId]);

  // The board scrolls on: PAGE more lots load as the viewer nears the end. board=n in the URL says how many pages are
  // loaded, so a shared link reopens as deep; a link to a lot loads through the lot. A filter change starts at the top.
  const pages = Math.max(1, Math.ceil(board.length / PAGE));
  const boardParam = Number(params.get('board'));
  const selectedIndex = activityId ? board.findIndex(a => a.id === activityId) : -1;
  const page = Math.max(Number.isInteger(boardParam) && boardParam >= 1 ? Math.min(boardParam, pages) : 1,
    selectedIndex >= 0 ? Math.floor(selectedIndex / PAGE) + 1 : 1);
  const pageRows = useMemo(() => board.slice(0, page * PAGE), [board, page]);
  useLayoutEffect(() => {
    const anchor = drillAnchor.current;
    if (!anchor) return;
    const row = document.querySelector(`[data-vehicle-id="${anchor.id}"]`);
    if (row) { window.scrollBy(0, row.getBoundingClientRect().top - anchor.top); drillAnchor.current = null; return; }
    // A wider scope can put the pressed lot past the first page: load through it, then hold it in place.
    const i = board.findIndex(x => x.id === anchor.id);
    if (i < 0) { drillAnchor.current = null; return; }
    if (i < pageRows.length) return;
    const next = new URLSearchParams(params); next.set('board', String(Math.floor(i / PAGE) + 1));
    setParams(next, { replace: true, preventScrollReset: true });
  }, [board, pageRows]);
  const sections = useMemo(() => {
    if (sort !== 'ending') return null;
    const counts: Record<CloseGroup, number> = { hour: 0, today: 0, tomorrow: 0, week: 0, later: 0 };
    for (const a of board) counts[closeGroup(a.endsAt, now)] += 1;
    return { now, counts };
  }, [board, sort, now]);
  const loadMore = () => {
    if (page >= pages) return;
    const next = new URLSearchParams(params); next.set('board', String(page + 1));
    setParams(next, { replace: true, preventScrollReset: true });
  };
  const moreRef = useRef<HTMLDivElement>(null);
  const loadMoreRef = useRef(loadMore); loadMoreRef.current = loadMore;
  useEffect(() => {
    const node = moreRef.current;
    if (!node || typeof IntersectionObserver === 'undefined') return;
    const io = new IntersectionObserver((entries) => { if (entries.some(e => e.isIntersecting)) loadMoreRef.current(); }, { rootMargin: '600px 0px' });
    io.observe(node);
    return () => io.disconnect();
  }, [page, pages, isLoading, mapFilterPending]);


  // The page as a document. The venue is the entity. Its two figures read as tickers: the number, one change on the
  // same moment last week, and the line it moved along; each opens into what it is made of (the house watchlist, which
  // carries each house's own week on week, and the map). The clock says how far behind the last board read is.
  const bidded = batInScope.filter(a => a.currentBid != null).length;
  // Only what the visitor needs to read the headline at all stays visible: a house held off the board, or every other
  // house unread. The currency conversion is in the dollar figure's hover.
  const heldOff = (data?.houses ?? []).filter((h: HouseStatus) => !h.onBoard);
  const unavailableUSD = (a: LiveAuction) => a.currentBid != null && a.currentBid > 0 && usdBid(a) == null;
  const unconverted = cohort.filter(unavailableUSD).length;
  const boardNotes = [
    unconverted ? count(unconverted) + (unconverted === 1 ? ' high bid is' : ' high bids are') + ' missing from the dollar total.' : null,
    ...heldOff.map((h: HouseStatus) => `${houseName(h.house)}: ${count(h.lots)} lots held off, last read ${h.readAt ? new Date(h.readAt).toLocaleDateString('en-US', { month: 'short', day: 'numeric' }) : 'never'}`),
    data?.batFailed ? 'Bring a Trailer is unavailable. Totals cover the other houses shown.' : null,
    data?.housesFailed ? 'Other houses are unavailable. Totals cover Bring a Trailer only.' : null,
  ].filter((n): n is string => n != null);
  const day = (ms: number) => new Date(ms).toLocaleString('en-US', { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
  // Each figure's change, from the series that counts the same population:
  //  - the whole board, or one house: every house's own reading a week ago (live_board_share over live_board_snapshots,
  //    every 15 minutes since 2026-10-20), summed over the houses whose own series is a week old, in the unit both
  //    readings share (shareOnBasis: dollar-denominated bids until converted readings are a week old);
  //  - a make: BaT's hourly index (BAT-LIVE-BIDS) per make, the only series kept by make, so the BaT mark stands beside it.
  // A family, era or another house's make has no series and shows no change.
  const ticker = (measure: 'bids' | 'lots'): Ticker | null => {
    const fmt = (n: number) => measure === 'bids' ? bidNumber(n, true) : count(n);
    const unit = measure === 'bids' ? 'bids' : 'open lots';
    if (partial || familyName != null || era != null) return null;
    if (make == null) {
      if (!share.data && !share.isError) return null;
      const basis = shareOnBasis(share.data, now, measure);
      const week = basis.data?.weekAgo ?? {};
      const counted = (house ? [house] : boardHouses).filter(h => week[h]);
      if (measure === 'bids' && (counted.some(h => week[h].lotsUnconverted)
        || (basis.converted && live.some(a => counted.includes(a.house) && unavailableUSD(a))))) return null;
      if (counted.length) {
        const nowV = live.filter(a => counted.includes(a.house)).reduce((n, a) => n + (measure === 'bids' ? basis.bidOf(a) : 1), 0);
        const before = counted.reduce((n, h) => n + (measure === 'bids' ? week[h].bidUsd : week[h].lots), 0);
        const from = Math.min(...counted.map(h => week[h].at));
        const series = [...totalSeries((basis.data?.points ?? []).filter(p => p.at >= from && counted.includes(p.house)), measure), { t: now, v: nowV }];
        const missing = house ? [] : boardHouses.filter(h => !counted.includes(h));
        return { pct: pctChange(nowV, before), approx: false, series, base: before,
          house: !house && counted.length === 1 && boardHouses.length > 1 ? counted[0] : null,
          says: `Change: ${counted.map(h => houseName(h, true)).join(', ')} now (${fmt(nowV)}) against their own readings at ${day(from)} (${fmt(before)})`
            + `${measure === 'bids' ? `, ${basis.converted ? 'foreign bids converted at published rates' : 'bids recorded in dollars only, the unit week-old readings keep'}` : ''}.`
            + `${missing.length ? ` ${missing.map(h => houseName(h, true)).join(', ')}: no week of readings yet, not in the change.` : ''}`
            + ` Line: every 15-minute reading since (live_board_share); dotted, a week ago.` };
      }
      if (house && house !== BAT_HOUSE) return null;
    } else if (!baselineApplies) return null;
    // BaT's own index at this UTC hour on each earlier week, then now.
    if (measure === 'bids' && batInScope.some(unavailableUSD)) return null;
    const hour = data?.sameHour?.hourUtc;
    const pick = (r: { bids: number; n: number | null; byMake: Record<string, [number, number]> | null }) => make == null
      ? (measure === 'bids' ? r.bids : r.n)
      : r.byMake?.[make] ? Number(r.byMake[make][measure === 'bids' ? 0 : 1]) : null;
    const readings = !hour ? [] : (sameHour.data ?? []).flatMap(r => { const v = pick(r); return v == null ? [] : [{ t: Date.parse(`${r.day}T${hour}:00:00Z`), v }]; });
    const nowV = measure === 'bids' ? batBids : bidded;
    const before = data?.weekAgo ? pick(data.weekAgo) : null;
    if (!readings.length && before == null) return null;
    const rank = readings.length ? rankOf(nowV, readings).text : null;
    return { pct: before != null ? pctChange(nowV, before) : null, approx: before != null && data?.weekAgo?.source === 'archive', series: [...readings, { t: now, v: nowV }], base: before,
      house: mixedScope ? BAT_HOUSE : null,
      says: `Change: ${make ? `${displayMake(make)} on ` : ''}BaT ${unit}${measure === 'lots' ? ' with a bid' : ''} now (${fmt(nowV)})`
        + `${before != null ? ` against ${day(data!.weekAgo!.at)} (${fmt(before)}${data?.weekAgo?.source === 'archive' ? ', rebuilt from BaT bid history' : ''})` : ''}.`
        + `${rank && data?.sameHour ? ` Now ${rank} ${data.sameHour.weekdayUtc}s at this hour.` : ''}`
        + ` Line: BaT's hourly index (BAT-LIVE-BIDS) at ${hour ?? '—'}:00 UTC each week, then now${before != null ? '; dotted, a week ago' : ''}.` };
  };
  const mapMeasure: 'bids' | 'lots' | null = params.get('map') === 'lots' ? 'lots' : params.get('map') ? 'bids' : null;
  const [reading, setReading] = useState(false);
  const readAgain = async () => { setReading(true); try { await refetch(); } finally { setReading(false); } };
  const toggleMap = (measure: 'bids' | 'lots') => {
    const next = new URLSearchParams(params);
    if (mapMeasure === measure) next.delete('map'); else next.set('map', measure);
    setParams(next, { replace: true, preventScrollReset: true });
  };
  const masthead = (
    <Masthead result={view === 'inventory' ? <button type="button" className="market-control market-clock" aria-busy={reading}
      onClick={() => void readAgain()} title={dataUpdatedAt > 0 ? `Board fetched ${clock(dataUpdatedAt)}; source capture time is unavailable here. Select to read again.` : 'Read the board'}>
      <Text role="label">{reading || isLoading ? '↻ reading…' : isError ? '↻ retry' : `↻ ${boardFreshness(dataUpdatedAt, Math.max(now, Date.now()))}`}</Text>
    </button> : undefined}>
      {view === 'inventory' ? <span className="market-venue">
        {house && <img className="market-venue__mark" src={house === BAT_HOUSE ? '/vendor/bat/favicon.ico' : `/source-logos/${house}.png`} alt="" width={32} height={32} />}
        <Text role="entity" as="h1">{house ? houseName(house) : 'Live auctions'}{make ? ` · ${displayMake(make)}${familyName && !model ? ` · ${familyName}` : ''}` : ''}{era ? ` · ${eraLabel(era)}` : ''}</Text>
        {house ? <Text role="label">Live auctions</Text> : <span className="market-venue__marks" aria-label={boardHouses.map(h => houseName(h, true)).join(', ')}>{boardHouses.map(h => <HouseMark key={h} house={h} height={16} />)}</span>}
      </span> : <Text role="entity" as="h1">Recorded sales</Text>}
    </Masthead>
  );
  const figure = view === 'inventory' ? (
    <section className="k-section market-figure" aria-label="The live board in numbers">
      <Figure value={!data ? '…' : bidNumber(cohortBids, true)} label="Bid now" open={mapMeasure === 'bids'} onToggle={() => toggleMap('bids')}
        ticker={!data ? null : ticker('bids')}
        title={!data ? undefined : `${bidNumber(cohortBids)}: current bids in US dollars, added across ${make ? `${displayMake(make)} lots at ` : ''}${house ? houseName(house) : 'every house on the board'}${data?.source ? ` (${data.source})` : ''}.${fxNoteLine.length ? ` ${fxNoteLine.join('. ')}.` : ''}`} />
      <Figure value={!data ? '…' : count(cohort.length)} label="Open lots" open={mapMeasure === 'lots'} onToggle={() => toggleMap('lots')}
        ticker={!data ? null : ticker('lots')}
        title={!data ? undefined : `Open ${make ? `${displayMake(make)} ` : ''}lots on the board, ${house ? houseName(house) : 'every house'}.`} />
      {boardNotes.length > 0 && <Text role="caption" as="p" className="market-figure__note">
        {boardNotes.join(' · ')}
        {partial && !isError && <> <button type="button" className="market-control" disabled={reading} onClick={() => void readAgain()}>Retry live board</button></>}
      </Text>}
    </section>
  ) : null;
  // The market's other views as plain tab words: the one shown is underlined. The make is chosen from the rows and the
  // map; recorded sales keeps its scope select, where its comparison groupings live.
  const scope = (
    <nav className="market-navigation" aria-label="Market views">
      <div className="k-section k-strip market-scope market-scope--tabs" role="group" aria-label="Market scope">
        <MarketScopeControls make={make} scopeKey={salesLens.scopeKey} recordedFamily={salesLens.recordedFamily} view={view} makeSelect={view === 'sales'} onMakeChange={setCohort} onViewChange={v => setParam('view', v)}>{collection}</MarketScopeControls>
      </div>
    </nav>
  );

  if (!data && isError && view === 'inventory' && !activityId) return <>
    {masthead}
    {scope}
    <div role="status" className="market-status">Live bids could not be loaded. <button className="market-control" onClick={() => refetch()}><Text role="label">Retry live board</Text></button></div>
    {onUnavailable}
  </>;

  if (view === 'inventory' && (missingHouse || (partial && !live.length))) return <>
    {masthead}
    {activityId && <AuctionEvidence key={activityId} vehicleId={activityId} compact inspection={inspection} onInspectionChange={setInspection} onClose={closeActivity} />}
    {scope}
    <div role="status" className="market-status">
      {missingHouse ? houseName(missingHouse) + ' is unavailable.' : 'The available feeds have no open lots to display.'}
      {' '}<button type="button" className="market-control" disabled={reading} onClick={() => void readAgain()}>Retry live board</button>
      {missingHouse && live.length > 0 && <button type="button" className="market-control" onClick={() => setParam('house', null)}>Show available houses</button>}
    </div>
  </>;

  // Filters and sorts sit on the lots they change. A count is said only when it narrows the open lots.
  const filtered = house != null || make != null || familyName != null || model != null || era != null || win !== 'all' || selectedBid != null || inventoryLens.focus != null;
  const activeFilters = (house != null ? 1 : 0) + (win !== 'all' ? 1 : 0) + (selectedBid != null ? 1 : 0);
  return (
    <div className="market-explorer">
      {masthead}
      {figure}

      {activityId && (view !== 'inventory' || !pageRows.some(a => a.id === activityId)) &&
        <AuctionEvidence key={activityId} vehicleId={activityId} compact inspection={inspection} onInspectionChange={setInspection} onClose={closeActivity} />}

      {scope}

      {view === 'inventory' && mapMeasure && <section id="market-composition" className="market-map" aria-label={mapMeasure === 'bids' ? 'What the bids are made of' : 'What the open lots are'}>
        {!partial && (!data || (!share.data && !share.isError)
          ? <div className="market-stock__empty" role="status">
              {!data ? (isError ? 'Live auctions unavailable.' : 'Reading live auctions…') : 'Reading market history…'}
            </div>
          : <HouseMarket measure={mapMeasure} live={live} data={share.data} isError={share.isError} now={now} />)}
        {data && !partial && <BoardHistory key={`${make}:${familyName}:${era}:${mapMeasure}`} samples={history} measure={mapMeasure} />}
        {mapAuctions.length > 0 && <MarketInventoryMap auctions={mapAuctions} lens={inventoryLens} taxonomy={taxonomy} measure={mapMeasure}
          taxonomyLoading={taxonomyQuery.isLoading} taxonomyError={taxonomyQuery.isError} onRetryTaxonomy={() => { void taxonomyQuery.refetch(); }}
          risenIds={risenIds} selectedModel={model} onLensChange={setInventoryLens} onSelect={selectMapGroup} />}
      </section>}

      {view === 'inventory' && isError && data && <div role="status" className="market-status">Refresh failed. Showing the last fetched board. <button className="market-control" onClick={() => refetch()}><Text role="label">Retry</Text></button></div>}

      {view === 'sales' && <RecordedSalesComparison make={make} onMakeChange={setCohort} view={view} onViewChange={v => setParam('view', v)} lens={salesLens} onLensChange={setSalesLens} controls={false} />}

      {view === 'inventory' && <>
      {make && <nav aria-label="Inventory drill path" className="market-drill">
        <button type="button" className="market-control" onClick={() => setParam('make', null)}><Text role="label">All makes</Text></button>
        <span aria-hidden="true">→</span>
        <button type="button" className="market-control market-control--make" onClick={() => setParam('model', null)}><MakeLogo make={make} /><Text role="label">{displayMake(make)}</Text></button>
        {model && <><span aria-hidden="true">→</span><Text role="body">{model}</Text></>}
      </nav>}

      <div ref={boardRef} tabIndex={-1} className="market-board" aria-label="Live lots">
      <section className="market-board__frame">
        {/* Two controls and a bell: the order, and one panel holding every filter with its live count. */}
        <div className="market-board__head">
          <label className="market-board__sort"><Text role="label">Sort</Text>
            <select className="market-select" aria-label="Sort lots" value={sort} onChange={e => setParam('sort', e.target.value === 'ending' ? null : e.target.value)}>
              {SORTS.map(s => <option key={s.id} value={s.id}>{s.label}</option>)}
            </select>
          </label>
          <details className="market-filter">
            <summary><Text role="label">Filter</Text>{activeFilters > 0 && <Text role="measure" dense className="market-filter__count">{activeFilters}</Text>}</summary>
            <div className="market-filter__panel">
              {houseCounts.length > 1 && <div className="market-filter__group">
                <Text role="label" as="div" className="market-filter__title">Auction house</Text>
                <div role="group" aria-label="Auction house" className="market-options">
                  <button type="button" className="market-option" aria-pressed={house == null} onClick={() => setParam('house', null)}>
                    <Text role="body">All houses</Text> <Text role="measure" dense>{cohortAnyHouse.length.toLocaleString('en-US')}</Text>
                  </button>
                  {houseCounts.map(([h, n]) => (
                    <button key={h} type="button" className="market-option" aria-pressed={house === h} aria-label={`${houseName(h, true)}, ${n.toLocaleString('en-US')} lots`} onClick={() => setParam('house', house === h ? null : h)}>
                      <span className="market-option__name"><HouseMark house={h} height={14} /> <Text role="body">{houseName(h, true)}</Text></span> <Text role="measure" dense>{n.toLocaleString('en-US')}</Text>
                    </button>
                  ))}
                </div>
              </div>}
              <div className="market-filter__group">
                <Text role="label" as="div" className="market-filter__title">Show</Text>
                <div role="group" aria-label="Filter the lots" className="market-options">
                  {WINDOWS.filter((w) => w.id !== 'all' && (isLoading || win === w.id || figures[w.id] > 0)).map((w) => (
                    <button key={w.id} type="button" className={`market-option${w.id === 'nr' ? ' market-option--nr' : ''}`} aria-pressed={win === w.id}
                      title={w.id === 'new' ? 'First seen by Nuke in the last 24 h' : undefined}
                      onClick={() => setParam('live', win === w.id ? null : w.id)}>
                      <Text role="body">{w.label}</Text> <Text role="measure" dense>{isLoading ? '…' : figures[w.id].toLocaleString('en-US')}</Text>
                    </button>
                  ))}
                </div>
              </div>
              {!isLoading && <BidDistribution distribution={distribution} lots={scoped.length} selected={selectedBid} onSelect={b => setParam('bidRange', selectedBid === b ? null : b)} />}
            </div>
          </details>
          <button type="button" className="market-bell" aria-pressed={sound} aria-label={sound ? 'Bid sounds on' : 'Bid sounds off'}
            title="A short bell for each Bring a Trailer bid as it lands, about a minute after BaT records it; the other houses ring no bell"
            onClick={() => setSound(sound ? false : startBidChime())}>
            <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="M12 3a6 6 0 0 0-6 6v4l-2 3h16l-2-3V9a6 6 0 0 0-6-6Zm-2 15a2 2 0 0 0 4 0" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinejoin="round" />{!sound && <path d="M4 4l16 16" stroke="currentColor" strokeWidth="1.8" />}</svg>
          </button>
        </div>
        {filtered && !mapFilterPending && <div className="market-board__scope">
          <Text role="body"><strong>{board.filter(a => a.endsAt > now).length.toLocaleString('en-US')}</strong> of {live.length.toLocaleString('en-US')} live lots</Text>
          <Text role="caption">{[house ? houseName(house, true) : null, make ? displayMake(make) : null, model, era ? eraLabel(era) : null,
            win !== 'all' ? WINDOWS.find((w) => w.id === win)?.label : null,
            selectedBid ? BID_BUCKETS.find(b => b.id === selectedBid)?.label : null].filter(Boolean).join(' · ')}</Text>
        </div>}
        {mapFilterPending && <Text role="caption" as="div" className="market-board__scope">Reading classifications…</Text>}
        {!isLoading && !mapFilterPending && board.length === 0 && <div role="status" className="market-board__empty">{partial ? 'No matching lots in the available feeds.' : 'No open lots match these filters.'} <button type="button" className="market-control" onClick={() => {
          const next = new URLSearchParams(params);
          ['make', 'family', 'family_name', 'year', 'era', 'live', 'house', 'bidRange', 'mapFocus', 'mapChild'].forEach(k => next.delete(k));
          next.delete('model');
          next.set('make', 'all');
          setParams(next, { replace: true });
        }}><Text role="label">Clear market filters</Text></button></div>}
        {isLoading || mapFilterPending ? null : <Board rows={pageRows} risenIds={risenIds} stale={syncBehind} showHouse={boardHouses.length > 1}
          activityId={activityId} finishes={finish.data?.byId} inspection={inspection} sections={sections} scope={{ make, model, era }}
          onInspect={openActivity} onDrill={drillRow} onInspectionChange={setInspection} onClose={closeActivity} />}
        {!isLoading && !mapFilterPending && board.length > 0 && (
          <div ref={moreRef} className="market-board-more">
            {page < pages
              ? <button type="button" className="market-board-page" onClick={loadMore}><Text role="label">Loading more · {pageRows.length.toLocaleString('en-US')} of {board.length.toLocaleString('en-US')}</Text></button>
              : <Text role="caption">All {board.length.toLocaleString('en-US')} {board.length === 1 ? 'lot' : 'lots'} shown</Text>}
          </div>
        )}
        {/* After the last time section; a house, window or bid-range filter is a scope the scheduled sales are not in. */}
        {!isLoading && !mapFilterPending && sections && page >= pages && house == null && win === 'all' && selectedBid == null &&
          <ScheduledSales now={now} scope={{ make, familyName, model, era }} />}
        {!isLoading && <BoardNotes fetchedAt={dataUpdatedAt} />}
      </section>
      </div>
      </>}
    </div>
  );
}

// The current bids as a histogram: one column per dollar range, its height the lots in it, each column a filter. Lots
// with no bid or a bid in a currency with no published rate are not on the dollar axis; they are listed under it. A range with no lots
// is not offered.
function BidDistribution({ distribution, lots, selected, onSelect }: {
  distribution: ReturnType<typeof currentBidDistribution>; lots: number;
  selected: BidBucket | null; onSelect: (b: BidBucket) => void;
}) {
  const apart = (id: BidBucket) => id === 'unknown' || id === 'otherCurrency';
  const shown = BID_BUCKETS.filter(b => distribution.counts[b.id] > 0 || selected === b.id);
  const most = Math.max(1, ...shown.filter(b => !apart(b.id)).map(b => distribution.counts[b.id]));
  const column = (b: typeof BID_BUCKETS[number]) => {
    const n = distribution.counts[b.id];
    return (
      <button key={b.id} type="button" className={apart(b.id) ? 'market-option market-bucket--apart' : 'market-bucket'}
        aria-pressed={selected === b.id} aria-label={`${b.label}: ${n} of ${lots} lots`} onClick={() => onSelect(b.id)}>
        {apart(b.id)
          ? <><Text role="body">{b.label}</Text> <Text role="measure" dense>{n.toLocaleString('en-US')}</Text></>
          : <><Text role="measure" dense className="market-bucket__n">{n.toLocaleString('en-US')}</Text>
            <span aria-hidden="true" className="market-bucket__bar" style={{ height: `${Math.max(4, (n / most) * 100)}%` }} />
            <Text role="caption" className="market-bucket__label">{b.label}</Text></>}
      </button>
    );
  };
  return (
    <section aria-label="Current bid distribution" className="market-filter__group market-distribution"
      title={`${distribution.recorded.toLocaleString('en-US')} of ${lots.toLocaleString('en-US')} lots have a bid in US dollars, recorded or converted at a published rate`}>
      <Text role="label" as="div" className="market-filter__title">Current bid</Text>
      {lots === 0 && <Text role="caption">No open lots in this scope.</Text>}
      <div role="group" aria-label="Filter by current bid">
        <div className="market-histogram">{shown.filter(b => !apart(b.id)).map(column)}</div>
        <div className="market-options">{shown.filter(b => apart(b.id)).map(column)}</div>
      </div>
    </section>
  );
}

// How the board is counted, in three plain lines, closed until asked.
function BoardNotes({ fetchedAt }: { fetchedAt: number }) {
  return (
    <details className="market-notes">
      <summary><Text role="label">How this board is counted</Text></summary>
      <Text role="body" as="p">Every lot open now at Bring a Trailer, Collecting Cars and PCarMarket with its closing time still ahead.</Text>
      <Text role="body" as="p">Bids are current bids, not sale prices or values. A bid in euros, pounds or another currency is shown in its own currency; dollar totals, bid ranges and the highest-bid sort add it at the central-bank reference rate published for the board's read date (kept daily, never overwritten), and the bid's hover gives the rate, its publisher and its date. A currency with no published rate is listed but not added.</Text>
      <Text role="body" as="p">Board read {clock(fetchedAt)}. The houses are read on a schedule (BaT every minute, the others every five), so a bid can trail the house by a few minutes.</Text>
    </details>
  );
}
