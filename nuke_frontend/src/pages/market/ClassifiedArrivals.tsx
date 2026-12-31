import { type ReactNode, useEffect, useMemo, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { PrefetchLink } from '../../components/PrefetchLink';
import { Masthead, Text } from '../../kit';
import { sourceLink, sourceName } from './useCapturedListings';
import { ListingSummary, listingTerms } from './ListingSummary';
import './ClassifiedArrivals.css';
import { ASK_SORTS, ASK_TIERS, ASK_WINDOWS, type AskRow, type AskSort, type AskTier, TIER_NAMES, readAskBoard, useAskBoard } from './useAskBoard';
import { type PhotoFrame, photoList, useListingPhotos } from './useListingPhotos';
import { type PositionRead, headline, mileageComparison, placement, priceShare, spreadLine, venuePrices, years } from './askPosition';
import { type ListingRead, readLines, requestListingRead } from './analyzeListing';
import { arrivalsAfter, captureFreshness, freshness, listingAgeLabel, newestOf, tidyName } from './listingLabels';
export { ageOf, arrivalsAfter, captureFreshness, freshness, listedAt, listingAgeLabel, listingFacts, newestOf, tidyName } from './listingLabels';
import { subject } from './finds';
import { useFindsHistory, useNoteLook } from './useFinds';
import { useAdminAccess } from '../../hooks/useAdminAccess';
import { parseEraRange } from '../../lib/market/familyEras';

// The classified asks that came online, nationwide, with three lenses: near the viewer, the owner's band, and the
// asking-price tier. The point stays in memory (never in the URL); logged out there is none until the viewer shares it.
const RADII = [100, 250, 500] as const;
const WINDOW_NAMES: Record<number, string> = { 24: 'last 24 hours', 72: 'last 3 days', 168: 'last 7 days' };
const SORT_NAMES: Record<AskSort, string> = { newest: 'Newest first', nearest: 'Nearest first', band: 'Band first', price: 'Cheapest first', position: 'Lowest for its family' };
type Locating = 'off' | 'asking' | 'on' | 'refused' | 'unavailable';

// These paths are for admitted board ads. The generic capture reader also uses
// sourceLink to decide which unresolved captures to show. Keep that gate separate.
function boardSourceLink({ source, url, event_id, vehicle_id }: AskRow) {
  if (!event_id || !vehicle_id || typeof url !== 'string' || !url) return null;
  switch (source) {
    case 'classiccars':
      return /^https:\/\/(?:www\.)?classiccars\.com\/listings\/view\/\d+(?:\/[a-zA-Z0-9-]+)?\/?$/.test(url) ? url : null;
    case 'GR Auto Gallery':
      return /^https:\/\/www\.grautogallery\.com\/vehicles\/[a-z]{1,3}\d{3,5}(?:-[a-z0-9]+)?\/[a-z0-9-]+\/?$/.test(url) ? url : null;
    case 'www.gatewayclassiccars.com':
    case 'gatewayclassiccars':
      return /^https:\/\/www\.gatewayclassiccars\.com\/vehicles\/[a-z]{2,4}\/\d+\/[a-z0-9-]+\/?$/.test(url) ? url : null;
    default:
      return sourceLink(source, url);
  }
}

// The source as a small mark, not a word: the platform's own icon, kept in the repo, with its name for screen readers.
const SOURCE_MARKS: Record<string, string> = {
  craigslist: '/vendor/craigslist/favicon.ico', facebook_marketplace: '/vendor/facebook/favicon.ico', ksl: '/vendor/ksl/favicon.ico',
};
// The listing's photos on its card: the board's image first, the rest a swipe (phone) or an arrow (pointer) away, and
// how many there are. Owner, 2026-10-15, choosing between three cards: "based on one photo here… you're not pulling
// all the pictures". The photo still opens the record; a photo that fails to load drops out of the count.
function ListingPhotos({ frames, to, label }: { frames: PhotoFrame[]; to: string; label: string }) {
  const strip = useRef<HTMLDivElement>(null);
  const [at, setAt] = useState(0);
  const [failed, setFailed] = useState<ReadonlySet<string>>(() => new Set());
  const shown = frames.filter(frame => !failed.has(frame.src));
  const index = Math.max(0, Math.min(at, shown.length - 1));
  const kind = shown[index]?.kind;
  const origin = kind === 'vehicle' ? 'Vehicle photo' : kind === 'gallery' ? 'Vehicle gallery' : '';
  const count = shown.length > 1 ? `${index + 1} / ${shown.length}` : '';
  const step = (by: number) => { const el = strip.current; if (el) el.scrollBy({ left: by * el.clientWidth, behavior: 'smooth' }); };
  const onScroll = () => { const el = strip.current; if (el?.clientWidth) setAt(Math.round(el.scrollLeft / el.clientWidth)); };
  return <div className="market-ask__photos">
    <PrefetchLink to={to} className="market-ask__image" aria-label={label} tabIndex={-1}>
      {shown.length ? <div className="market-ask__strip" ref={strip} onScroll={onScroll}>
        {shown.map(({ src }) => <img key={src} src={src} width="240" height="160" loading="lazy" alt=""
          onError={() => setFailed(prev => new Set(prev).add(src))} />)}
      </div> : <span className="market-ask__blank" />}
    </PrefetchLink>
    {shown.length > 1 && <>
      <button type="button" className="market-ask__step market-ask__step--back" aria-label="Previous photo" disabled={index <= 0}
        onClick={() => step(-1)}><Text role="measure">‹</Text></button>
      <button type="button" className="market-ask__step market-ask__step--next" aria-label="Next photo" disabled={index >= shown.length - 1}
        onClick={() => step(1)}><Text role="measure">›</Text></button>
    </>}
    {(count || origin) && <Text role="caption" className="market-ask__count"
      aria-label={`${origin || 'Photo'} ${index + 1} of ${shown.length}`}>
      {[origin, count].filter(Boolean).join(' · ')}</Text>}
  </div>;
}
const count = (n: number | undefined) => (n ?? 0).toLocaleString('en-US');
const dollars = (v: number) => `$${Math.round(v).toLocaleString('en-US')}`;

// The ask on a price line: the middle half of the population it is placed by (p25 to p75), its median, and the ask.
function PriceStrip({ group, ask, p25, p50, p75 }: { group: string; ask: number; p25: number; p50: number | null; p75: number }) {
  const lo = Math.min(p25, ask), hi = Math.max(p75, ask);
  const pad = (hi - lo) * 0.08 || hi * 0.05 || 1;
  const x = (v: number) => ((v - lo + pad) / (hi - lo + 2 * pad)) * 100;
  return <svg className="market-ask__price" viewBox="0 0 100 10" preserveAspectRatio="none" role="img"
    aria-label={`${group}, ask ${dollars(ask)}, middle half ${dollars(p25)} to ${dollars(p75)}${p50 != null ? `, median ${dollars(p50)}` : ''}`}>
    <line x1="0" x2="100" y1="5" y2="5" className="market-ask__axis" />
    <rect x={x(p25)} y="2" width={Math.max(0.5, x(p75) - x(p25))} height="6" className="market-ask__band" />
    {p50 != null && <line x1={x(p50)} x2={x(p50)} y1="1" y2="9" className="market-ask__median" />}
    <line x1={x(ask)} x2={x(ask)} y1="0" y2="10" className="market-ask__at" />
  </svg>;
}

// The owner's Analyze control: a photo read of this one listing on request, shown on the card once it returns. Only an
// admin sees it; the route refuses everyone else and caps reads a day.
function AnalyzeControl({ vehicleId }: { vehicleId: string }) {
  const [state, setState] = useState<{ busy: boolean; read?: ListingRead; error?: string }>({ busy: false });
  const run = async () => {
    setState({ busy: true });
    try { setState({ busy: false, read: await requestListingRead(vehicleId) }); }
    catch (err) { setState({ busy: false, error: err instanceof Error ? err.message : String(err) }); }
  };
  if (state.read) return <div className="market-ask__read">{readLines(state.read).map(line => <Text key={line} role="caption" as="div">{line}</Text>)}</div>;
  return <div className="market-ask__read">
    <button type="button" className="market-control" aria-busy={state.busy} disabled={state.busy} onClick={() => void run()}
      title="Read this listing's photos for condition (admins; YONO first, otherwise your connected provider pays)">
      <Text role="label">{state.busy ? 'Reading photos…' : 'Analyze photos'}</Text></button>
    {state.error && <Text role="caption" as="div">{state.error}</Text>}
  </div>;
}

// The board's position and the seller's stated condition (classified_ask_board 20261015150000).
type PlacedRow = AskRow & { position?: PositionRead | null; condition?: string | null };

// mv_family_year_prices keeps unpriced outcomes in offered. The conflicts
// sit outside that denominator. Only dated prices contribute to the bounds.
function SaleSample({ position }: { position: PositionRead }) {
  const sold = position.sold;
  if (!sold || sold.offered == null || !Number.isSafeInteger(sold.offered) || sold.offered <= 0 ||
    !Number.isSafeInteger(sold.n) || sold.n < 0 || sold.n > sold.offered) return null;
  const { offered, n, first_on: first, last_on: last, conflicts } = sold;
  const dates = first && last && first <= last && n > 0
    ? first === last ? first : `${first} – ${last}` : null;
  const recent = sold.recency;
  const through = sold.as_of?.slice(0, 10);
  const showAge = recent && through && /^\d{4}-\d{2}-\d{2}$/.test(through) &&
    Number.isSafeInteger(recent.dated) && Number.isSafeInteger(recent.days_730) &&
    recent.days_730 >= 0 && recent.days_730 <= recent.dated && recent.dated <= n && n > 0;
  const group = [years(sold), position.family].filter(Boolean).join(' ');
  return <details className="market-ask__sample">
    <summary><Text role="caption">{count(n)} of {count(offered)} {offered === 1 ? 'outcome' : 'outcomes'} priced</Text></summary>
    {group && <Text role="label" as="div">{group}</Text>}
    {dates && <Text role="caption" as="div">Known sale dates · {dates}</Text>}
    {showAge && <Text role="caption" as="div">
      {count(recent.days_730)} of {count(n)} priced in the 730 days through <time dateTime={through}>{through}</time>.
      {recent.dated < n && ` ${count(n - recent.dated)} undated.`}
    </Text>}
    {n < offered && <Text role="caption" as="div">{count(offered - n)} without a usable sale price, including any unsold lots.</Text>}
    {conflicts != null && Number.isSafeInteger(conflicts) && conflicts > 0 &&
      <Text role="caption" as="div">{count(conflicts)} more excluded for possible model mismatch.</Text>}
    <Text role="caption" as="div">Grouped by family and model year. Condition, trim and mileage can differ.</Text>
  </details>;
}

function AskPlacement({ ask, position }: { ask: number | null; position?: PositionRead | null }) {
  if (!position) return null;
  const head = headline(position);
  const miles = mileageComparison(position.sold, 'sales', position.family)
    ?? mileageComparison(position.asked, 'asks', position.family);
  // Keep the board's chosen comparison first. The other group has its own
  // denominator and can cover different years or land at the opposite end.
  const order: ('asks' | 'sales')[] = head?.basis === 'asks' ? ['asks', 'sales'] : ['sales', 'asks'];
  const groups = order.map(basis => {
    const s = basis === 'asks' ? position.asked : position.sold;
    const spread = spreadLine(s, basis);
    if (!s || !spread) return null;
    const leads = head?.basis === basis;
    const share = priceShare(s);
    const word = leads ? head.word : share != null ? placement(share) : null;
    const span = leads ? head.span : [years(s), position.family].filter(Boolean).join(' ');
    const group = [basis === 'asks' ? 'Asking prices' : 'Recorded sales', span].filter(Boolean).join(' · ');
    const venues = venuePrices(s);
    const more = venues.slice(3);
    return <div key={basis} className="market-ask__comparison" role="group" aria-label={group}>
      <Text role="label" as="div" className="market-ask__comparison-title">
        <span>{group}</span>
        {word && <span>{word}</span>}
      </Text>
      {leads && ask != null && s.p25 != null && s.p75 != null &&
        <PriceStrip group={group} ask={ask} p25={s.p25} p50={s.p50} p75={s.p75} />}
      <Text role="caption" as="div">{spread}</Text>
      {venues.length > 0 && <Text role="caption" as="div">{venues.slice(0, 3).join(' · ')}</Text>}
      {more.length > 0 && <details className="market-ask__venues">
        <summary><Text role="caption">{count(more.length)} more {more.length === 1 ? 'venue' : 'venues'}</Text></summary>
        <Text role="caption" as="div">{more.join(' · ')}</Text>
      </details>}
    </div>;
  });
  if (!miles && !groups.some(Boolean)) return null;
  return <details className="market-ask__position">
    <summary><Text role="label">Compare prices</Text></summary>
    {groups}
    {miles && <div className="market-ask__mileage" role="group" aria-label={miles.group}>
      <Text role="label" as="div" className="market-ask__mileage-title">{miles.group}</Text>
      <Text role="caption" as="div" className="market-ask__reading">{miles.reading}</Text>
      {miles.dates && <Text role="caption" as="div" className="market-ask__dates">
        <span>Mileage calculated <time dateTime={miles.dates.mileage}>{miles.dates.mileage}</time></span>
        <span>{miles.dates.priceLabel} prices calculated <time dateTime={miles.dates.prices}>{miles.dates.prices}</time></span>
      </Text>}
    </div>}
    <SaleSample position={position} />
  </details>;
}

export default function ClassifiedArrivals({ collection, sourcePicker }: { collection?: ReactNode; sourcePicker?: ReactNode }) {
  const [params, setParams] = useSearchParams();
  const set = (key: string, value: string | null) => {
    const next = new URLSearchParams(params);
    if (value === null) next.delete(key); else next.set(key, value);
    setParams(next, { replace: true });
  };
  const history = useFindsHistory();
  const note = useNoteLook();
  const privateEbay = params.has('seller') ? params.get('seller') === 'ebay-private' : history.privateEbay;
  const hours = ASK_WINDOWS.find(h => String(h) === params.get('window')) ?? 24;
  const tier = (ASK_TIERS as readonly string[]).includes(params.get('tier') ?? '') ? params.get('tier') as AskTier : null;
  const band = params.get('band') === '1';
  const near = params.get('near') === '1';
  const radius = RADII.find(r => String(r) === params.get('radius')) ?? null;
  const requestedSort = (ASK_SORTS as readonly string[]).includes(params.get('sort') ?? '') ? params.get('sort') as AskSort : null;

  const [point, setPoint] = useState<{ lat: number; lng: number } | null>(null);
  const [locating, setLocating] = useState<Locating>('off');
  useEffect(() => {
    if (!near) { setLocating('off'); return; }
    if (point) { setLocating('on'); return; }
    if (!('geolocation' in navigator)) { setLocating('unavailable'); return; }
    let live = true;
    setLocating('asking');
    navigator.geolocation.getCurrentPosition(
      position => { if (!live) return;
        setPoint({ lat: Math.round(position.coords.latitude * 100) / 100, lng: Math.round(position.coords.longitude * 100) / 100 });
        setLocating('on'); },
      () => { if (live) setLocating('refused'); },
      { maximumAge: 600_000, timeout: 15_000 },
    );
    return () => { live = false; };
  }, [near, point]);

  const located = near && point ? point : null;
  const sort: AskSort = requestedSort === 'nearest' && !located ? 'newest' : requestedSort ?? (located ? 'nearest' : 'newest');
  const scopeMake = params.get('make')?.trim() || null;
  const scopeFamily = params.get('family')?.trim() || null;
  const scopeFamilyName = params.get('family_name')?.trim() || null;
  const scopeModel = params.get('model')?.trim() || null;
  const yearText = params.get('year')?.trim() ?? '';
  const scopeYear = /^\d{4}$/.test(yearText) ? Number(yearText) : null;
  const scopeEra = params.get('era')?.trim() || null;
  // A global page can miss the whole family. Send the selection with
  // pagination, refresh and polling, including when a page has zero rows.
  const scope = useMemo(() => {
    if (!scopeMake || scopeMake.toLowerCase() === 'all') return null;
    const keyed = scopeFamily && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(scopeFamily);
    const era = parseEraRange(scopeEra);
    return {
      p_make: scopeMake, p_family_id: keyed ? scopeFamily : null,
      p_family_name: keyed ? null : scopeFamilyName || scopeFamily, p_model: scopeModel,
      p_year_min: scopeYear == null ? era?.yearStart ?? null : Math.max(scopeYear, era?.yearStart ?? scopeYear),
      p_year_max: scopeYear == null ? era?.yearEnd ?? null : Math.min(scopeYear, era?.yearEnd ?? scopeYear),
    };
  }, [scopeMake, scopeFamily, scopeFamilyName, scopeModel, scopeYear, scopeEra]);
  const askQuery = useMemo(() => ({ ...(scope && { scope }), privateEbay, hours, tier, band, sort, point: located, radius: located ? radius : null }),
    [scope, privateEbay, hours, tier, band, sort, located, radius]);
  const query = useAskBoard(askQuery, history.ready && (!near || locating !== 'asking'), history.key);
  const first = query.data?.pages[0];
  const population = first?.population;
  const rows = query.data?.pages.flatMap(page => page.rows) ?? [];
  const scopeLabel = scope && scopeMake
    ? [tidyName(scopeMake), scopeModel || scopeFamilyName || (scope.p_family_id ? 'Selected family' : scopeFamily), parseEraRange(scopeEra) && scopeEra ? scopeEra.replace('-', '–') : null, scopeYear != null && Number.isFinite(scopeYear) ? String(scopeYear) : null].filter(Boolean).join(' · ')
    : null;
  const clearMarketScope = () => {
    const next = new URLSearchParams(params);
    ['make', 'family', 'family_name', 'model', 'year', 'era'].forEach((k) => next.delete(k));
    setParams(next, { replace: true });
  };
  const { isAdmin } = useAdminAccess();
  const pageIds = useMemo(() => (query.data?.pages ?? []).map(page => page.rows.map(row => row.vehicle_id)), [query.data]);
  const { photos, retry: retryPhotos } = useListingPhotos(pageIds, history.key);

  // Refresh in place: the control sits top right, shows that it is reading, then says what arrived. The list keeps the
  // reader's place (the newest arrive above it), unlike a pull that jumps. Every two minutes, while the tab is shown,
  // a newest-first read of the same lenses counts what landed since this read; the control then offers "N new".
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => { const id = window.setInterval(() => setNow(Date.now()), 30_000); return () => window.clearInterval(id); }, []);
  const shownNewest = newestOf(first);
  const [polled, setPolled] = useState<{ newest: string | null; waiting: number } | null>(null);
  const [pollFailed, setPollFailed] = useState(false);
  useEffect(() => {
    setPolled(null);
    setPollFailed(false);
    if (!shownNewest) return;
    let active = true;
    const id = window.setInterval(() => {
      if (document.hidden) return;
      readAskBoard({ ...askQuery, sort: 'newest' }, 0)
        .then(board => { if (active) { setPolled({ newest: newestOf(board), waiting: arrivalsAfter(board.rows, shownNewest) }); setPollFailed(false); } })
        .catch(() => { if (active) setPollFailed(true); });
    }, 120_000);
    return () => { active = false; window.clearInterval(id); };
  }, [askQuery, shownNewest]);
  const [arrived, setArrived] = useState<number | null>(null);
  const shownAt = useRef<string | null>(null);
  const refresh = async () => {
    setArrived(null);
    shownAt.current = shownNewest;
    const result = await query.refetch();
    if (result.isError) return;
    setPollFailed(false); setPolled(null);
    setArrived(arrivalsAfter(result.data?.pages[0]?.rows ?? [], shownAt.current)); setNow(Date.now());
    window.setTimeout(() => setArrived(null), 6_000);
  };
  const capturedAt = (first as (typeof first & { newest_seen_at?: string | null }) | undefined)?.newest_seen_at ?? null;
  const control = query.isFetching ? '↻ reading…'
    : query.isError || pollFailed ? '↻ retry'
    : !first ? '↻ reading…'
    : polled?.waiting ? `↻ ${count(polled.waiting)}${polled.waiting >= 60 ? '+' : ''} new`
    : `↻ ${captureFreshness(capturedAt, Math.max(now, Date.now())) ?? freshness(first.as_of, Math.max(now, Date.now()))}`;

  return <section aria-label="Classified arrivals" className="market-explorer">
    <Masthead result={<>
      <button type="button" className="market-control" aria-busy={query.isFetching} onClick={() => void refresh()}
        title={pollFailed ? 'Latest check failed. Select to retry.'
          : scope && capturedAt ? 'Time since the newest matching arrival was first recorded. Select to read again.'
          : capturedAt ? 'Live within 20 minutes of a first sighting. The arrival window uses first sightings. Select to read the newest.'
          : 'Read the newest listings; the read clock does not establish source capture freshness.'}>
        <Text role="label">{control}</Text>
      </button>
      {arrived !== null && <Text role="caption" as="div">{arrived > 0 ? `${count(arrived)} new` : 'nothing new yet'}</Text>}
    </>}>
      <Text role="entity" as="h1">Classifieds</Text>
    </Masthead>
    <div className="k-section k-strip market-scope" role="group" aria-label="Market view">
      <div role="group" aria-label="Market view" className="market-scope__views">{collection}</div>
      {scopeLabel && (
        <div role="group" aria-label="Active vehicle scope" className="market-scope__views">
          <button
            type="button"
            className="market-control"
            aria-pressed={true}
            onClick={clearMarketScope}
            title={`Clear ${scopeLabel} scope`}
          >
            <Text role="label">{scopeLabel} ×</Text>
          </button>
        </div>
      )}
    </div>
    {(scope || privateEbay) && first && <Text role="caption" as="p" className="k-section" aria-live="polite">
      {count(first.matching)} matching · {count(first.population.asks)} total arrivals in the {WINDOW_NAMES[hours]} by first sighting. Asking prices only. Availability unverified.
    </Text>}
    <details className="k-section market-filters">
      <summary><Text role="label">Filters · {WINDOW_NAMES[hours]}{privateEbay ? ' · eBay private sellers' : ''}{tier ? ' · ' + TIER_NAMES[tier] : ''}{near ? ' · Near me' : ''}{band ? ' · My band' : ''}</Text></summary>
    <div className="k-section k-strip market-scope" role="group" aria-label="Listing seller">
      <button type="button" className="market-control" aria-pressed={privateEbay}
        onClick={() => {
          history.setPrivateEbay(!privateEbay);
          set('seller', privateEbay ? null : 'ebay-private');
        }}>
        <Text role="label">eBay private sellers only{privateEbay ? ' ×' : ''}</Text>
      </button>
      {privateEbay && <Text role="caption">Declared on this eBay ad. Dealer and unknown sellers excluded.</Text>}
    </div>

    <div className="k-section k-strip market-scope" role="group" aria-label="Arrivals scope">
      {sourcePicker}
      <label className="market-scope__cohort"><Text role="label">First captured</Text><select className="market-control k-body" value={hours}
        onChange={event => set('window', event.target.value === '24' ? null : event.target.value)}>
        {ASK_WINDOWS.map(h => <option key={h} value={h}>{WINDOW_NAMES[h]}</option>)}
      </select></label>
      <div role="group" aria-label="Lenses" className="market-scope__views">
        <button type="button" className="market-control" aria-pressed={near} onClick={() => set('near', near ? null : '1')}>
          <Text role="label">Near me</Text></button>
        <button type="button" className="market-control" aria-pressed={band} onClick={() => set('band', band ? null : '1')}
          title={`Taste score ${first?.band_min_taste ?? 60} or more (compute_taste_score)`}>
          <Text role="label">My band</Text></button>
      </div>
      {near && <label className="market-scope__cohort"><Text role="label">Within</Text><select className="market-control k-body" value={radius ?? ''}
        disabled={!located} onChange={event => set('radius', event.target.value || null)}>
        <option value="">any distance</option>{RADII.map(r => <option key={r} value={r}>{r} miles</option>)}
      </select></label>}
      <label className="market-scope__cohort"><Text role="label">Order</Text><select className="market-control k-body" value={sort}
        onChange={event => set('sort', event.target.value)}>
        {ASK_SORTS.filter(s => s !== 'nearest' || located).map(s => <option key={s} value={s}>{SORT_NAMES[s]}</option>)}
      </select></label>
      <Text role="caption" className="market-scope__note">{near && locating === 'asking' ? 'Asking the browser for your location…'
        : near && locating === 'refused' ? 'Location not shared; showing the whole country.'
        : near && locating === 'unavailable' ? 'This browser has no location; showing the whole country.'
        : 'US classified asks in dollars. Availability and source coverage are unverified.'}</Text>
    </div>
    {population && <div className="k-section k-strip market-scope" role="group" aria-label="Price tiers">
      <div role="group" aria-label="Tier" className="market-scope__views">
        {scope && <Text role="caption">Across all arrivals</Text>}
        {ASK_TIERS.map(t => <button key={t} type="button" className="market-control" aria-pressed={tier === t}
          onClick={() => set('tier', tier === t ? null : t)}>
          <Text role="label">{TIER_NAMES[t]} · {count(population.by_tier[t])}</Text></button>)}
      </div>
      <details><summary>Source coverage</summary><Text role="caption" className="market-scope__note">
        {count(population.priced)} of {count(population.asks)} priced ({count(population.by_tier.unpriced)} without a price) · {count(population.with_point)} with a recorded place · {count(population.in_band)} in the band (taste {first?.band_min_taste ?? 60}+) · {Object.entries(population.by_source).map(([s, n]) => `${sourceName(s)} ${count(n)}`).join(', ') || 'no source'}
      </Text></details>
    </div>}
    </details>
    {query.isPending && <p role="status" className="k-body">Reading arrivals…</p>}
    {query.isError && <p role="status" className="k-body">Arrivals could not be read. <button type="button" className="market-control" onClick={() => void query.refetch()}><Text role="label">Retry</Text></button></p>}
    {retryPhotos && <p role="status" className="k-body">Some photos could not be read. <button type="button" className="market-control" onClick={retryPhotos}><Text role="label">Retry photos</Text></button></p>}
    {first && !rows.length && <p role="status" className="k-body">{located && population?.with_point === 0
      ? 'No ask in this window has a recorded place yet.' : 'No ask in this window matches these lenses.'}</p>}
    {rows.length > 0 && <div className="market-asks" role="list" aria-label="Classifieds">{rows.map(row => {
      const href = boardSourceLink(row);
      const identity = [row.year, tidyName(row.make), tidyName(row.model)].filter(Boolean).join(' ');
      const frames = photoList(row.image, photos.get(row.vehicle_id), row.url, row.vehicle_photo);
      const terms = listingTerms(row);
      const seen = listingAgeLabel(row, now);
      const mark = SOURCE_MARKS[row.source];
      const place = [row.city, row.region].filter(Boolean).join(', ');
      return <article key={row.event_id} role="listitem" className="market-ask"
        onClickCapture={e => {
          const action = (e.target as Element).closest('a,summary,.market-ask__step');
          if (action && !(action.tagName === 'SUMMARY' && action.parentElement?.hasAttribute('open'))) {
            note(subject(row));
          }
        }}>
        <ListingPhotos frames={frames} to={`/vehicle/${row.vehicle_id}`} label={identity || 'Vehicle identity unrecorded'} />
        <div className="market-ask__identity">
          <PrefetchLink className="market-ask__summary" to={`/vehicle/${row.vehicle_id}`}>
            <ListingSummary row={row} now={now} />
          </PrefetchLink>
          {terms && <Text role="body" as="div">{terms}</Text>}
          <Text role="body" as="div">{place}{row.distance_mi != null ? `${place ? ' · ' : ''}${row.distance_mi.toLocaleString('en-US')} mi away` : ''}</Text>
          <Text role="body" as="div" className="market-ask__seen">
            {mark && <img className="market-ask__mark" src={mark} width={22} height={22} alt="" />}
            {href ? (
              <a href={href} target="_blank" rel="noopener noreferrer" aria-label={`${sourceName(row.source)} listing, ${seen}`}>
                <span>{sourceName(row.source)}</span> · {seen}
              </a>
            ) : `${sourceName(row.source)} · ${seen}`}
            {(row.seller_type === 'private seller' || row.seller_type === 'dealer') && <span> · {row.seller_type === 'private seller' ? 'Private seller' : 'Dealer'}</span>}
          </Text>
          <AskPlacement ask={row.asking_price == null ? null : Number(row.asking_price)} position={(row as PlacedRow).position} />
          {isAdmin && <details><summary>Photo tools</summary><AnalyzeControl vehicleId={row.vehicle_id} /></details>}
        </div>
      </article>;
    })}</div>}
    {query.hasNextPage && <button type="button" className="market-control" disabled={query.isFetchingNextPage} onClick={() => void query.fetchNextPage()}>
      <Text role="label">{query.isFetchingNextPage ? 'Reading more…' : `Load more (${count(rows.length)} of ${count(first?.matching)})`}</Text></button>}
  </section>;
}
