import { useQueryClient } from '@tanstack/react-query';
import { memo, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import MarketNote from './MarketNote';
import type { NoteLine } from './noteDocument';
import { MarketRecordList, MarketRecordPreview } from './MarketRecordList';
import { buckets, comparisonBasis, freshInspection, inspectionUrl, pairedBucket, type Inspection, type RecordView } from './paceSelection';
import type { MarketRange, PacePoint, PaceSeries, Venue } from './MarketLine';
import { ChangedMarket, offsetDay, useMarketRecords, type MemberRequest } from './marketRecords';
import './MarketInspection.css';

type Props = {
  brand: string | null; familyKey: string | null; scopeLabel: string; selected: Inspection;
  data: PaceSeries; range: MarketRange; venue: Venue | null; points: PacePoint[];
  onChange: (selection: Inspection) => void; onRefresh: () => void;
};

const date = (d: string, year = false) => new Date(d + 'T00:00:00Z').toLocaleDateString('en-US',
  { month: 'short', day: 'numeric', ...(year ? { year: 'numeric' } : {}), timeZone: 'UTC' });
const percent = (earlier: number, latest: number) =>
  (latest > earlier ? '+' : '') + (100 * (latest / earlier - 1)).toFixed(2) + '%';
const label = (n: number) => n.toLocaleString('en-US');
const amount = (n: number, cash: boolean) => (cash ? '$' : '') + label(n);
const short = (h: string) => h === 'Bring a Trailer' ? 'BaT' : h;
const interval = (end: string, days: number) => days === 1 ? date(end, true)
  : date(offsetDay(end, 1 - days), offsetDay(end, 1 - days).slice(0, 4) !== end.slice(0, 4)) + ' – ' + date(end, true);

function CopyView({ path }: { path: string }) {
  const [copied, setCopied] = useState<'copied' | 'manual' | null>(null);
  const href = new URL(path, window.location.origin).href;
  return <>
    <button type="button" title="Copy a link that rechecks this selection when opened" onClick={async () => {
      try { await navigator.clipboard.writeText(href); setCopied('copied'); }
      catch { setCopied('manual'); }
    }}>{copied === 'copied' ? 'Link copied' : 'Copy view'}</button>
    {copied === 'manual' && <input aria-label="View link" value={href} readOnly onFocus={e => e.currentTarget.select()} />}
  </>;
}

function MarketInspection({ data, range, brand, familyKey, scopeLabel, venue, selected, points, onChange, onRefresh }: Props) {
  const { pin, house, exclude, measure } = selected;
  const r = data.ranges[range]!;
  const day = pin?.day ?? r.end;
  const options = useMemo(() => buckets(data, venue, range, day), [data, venue, range, day]);
  const current = pin ? options.find(o => o.view === pin.view)
    : options.find(o => o.view === 'day' && 'n' in o.bucket.expected && o.bucket.expected.n > 0) ??
      options.find(o => o.view === 'window') ?? options[0];
  const panel = useRef<HTMLElement>(null);
  const expanded = !!pin;
  useLayoutEffect(() => {
    if (!expanded || window.innerWidth > 720) return;
    // Keep the first prices clear of the mobile navigation. Don't recenter
    // while stepping through points, scrubbing or returning deep into a list.
    const top = panel.current?.closest('.market-line')?.getBoundingClientRect().top;
    const inset = window.innerWidth < 360 ? 48 : 88;
    if (top != null && top > inset) window.scrollBy({ top: top - inset, behavior: 'instant' });
  }, [expanded]);
  const [ready, setReady] = useState(false);
  useEffect(() => {
    // Defer one small preview until the chart and map have had a chance to paint.
    const timer = setTimeout(() => setReady(true), 350);
    return () => clearTimeout(timer);
  }, []);
  const request: MemberRequest | null = current && data.asOf && data.lastSettled && (pin || ready)
    ? { ...current.bucket, brand, familyKey, asOf: data.asOf, lastSettled: data.lastSettled,
        house, exclude, houses: data.houses } : null;
  const client = useQueryClient();
  const query = useMarketRecords(request);
  const first = query.data?.pages[0];
  const basis = pin ? comparisonBasis(options, pin.view, day, data, venue, range) : undefined;
  const comparisonChanged = !!selected.basis && selected.basis !== basis;
  const opposite = useMemo(() => pairedBucket(data, venue, range, pin, options), [data, venue, range, pin, options]);
  // Share the normal first page with the opposite tab. A price-preserving
  // substitution must still invalidate a link, on either side of the change.
  const otherRequest = request && opposite && !comparisonChanged ? { ...request, ...opposite } : null;
  const other = useMarketRecords(otherRequest);
  const peer = other.data?.pages[0]?.revision;
  const changed = comparisonChanged || query.error instanceof ChangedMarket || other.error instanceof ChangedMarket ||
    (selected.peer && (!otherRequest || (peer && peer !== selected.peer))) ||
    (first && selected.check && selected.check !== first.revision);
  const rows = useMemo(() => query.data?.pages.flatMap(page => page.rows) ?? [], [query.data]);
  const choose = (view: RecordView, anchor = day) => onChange({ ...freshInspection(selected), pin: { day: anchor, view } });
  const close = () => onChange({ ...freshInspection(selected), pin: null });
  const cash = measure === 'usd';
  const step = points.findIndex(p => p.day === day);
  const canStep = (i: number) => points[i] && buckets(data, venue, range, points[i].day).some(x => x.view === pin?.view);
  const end = venue ? venue.ranges[range] : r;
  const earlier = cash ? end?.usd30Start : end?.n30Start;
  const recent = cash ? end?.usd30End : end?.n30End;
  const combinedEarlier = cash ? r.usd30Start : r.n30Start;
  const combinedRecent = cash ? r.usd30End : r.n30End;
  const atEnds = day === r.end || day === r.start;
  const canRemove = range !== 'all' && range !== '5y' && data.venues.length > 1 && data.venues.every(v =>
    v.ranges[range]?.usd30Start != null && v.ranges[range]?.usd30End != null);
  const candidate = house ?? r.sample?.byHouse[0]?.house ?? data.houses[0];
  const share = first && (!otherRequest || peer) && !changed && !other.isError && !query.isError
    ? inspectionUrl(brand, familyKey, range, { ...selected, check: first.revision, basis, peer }) : '';
  const dayIn = options.find(o => o.view === 'day')?.bucket.expected;
  const dayOut = options.find(o => o.view === 'out')?.bucket.expected;
  const net = dayIn && dayOut && 'n' in dayIn && 'n' in dayOut ?
    cash ? dayIn.usd - dayOut.usd : dayIn.n - dayOut.n : null;

  const netText = net == null ? null : net === 0 ? 'Unchanged' :
    (net < 0 ? 'Down ' : 'Up ') + amount(Math.abs(net), cash) + (cash ? '' : Math.abs(net) === 1 ? ' record' : ' records');
  if (!current) return pin ? <div className="market-inspect" role="status">
    These records are outside the measured period. <button type="button" onClick={close}>Clear selection</button>
  </div> : null;
  const { through, days } = current.bucket;
  const description = { day: 'Entered', out: 'Left the window', window: '30 days', week: '7 days' };
  const pct = earlier != null && earlier > 0 && recent != null && end?.enough &&
    (cash ? end.changeUsd : end.changeN) != null ? percent(earlier, recent) : null;
  const combinedPct = exclude && r.enough && combinedEarlier != null && combinedEarlier > 0 && combinedRecent != null &&
    (cash ? r.changeUsd : r.changeN) != null ? percent(combinedEarlier, combinedRecent) : null;
  const movement = netText ? '30-day ' + (cash ? 'total' : 'count') + ' · ' +
    netText.toLowerCase() + ' since ' + date(offsetDay(day, -1)) : undefined;
  const change = pin?.view === 'window' && opposite && pct ?
    [(cash ? 'Recorded dollars' : 'Priced records'), combinedPct && 'Combined ' + combinedPct,
      (venue?.house ?? 'Combined') + ' ' + pct].filter(Boolean).join(' · ')
    : pin?.view === 'day' || pin?.view === 'out' ? movement : undefined;
  const comparison: NoteLine[] = [];
  if (pin && otherRequest && peer && other.data) {
    const paired = other.data.pages[0];
    const label = pin.view === 'day' ? description.out : pin.view === 'out' ? description.day :
      otherRequest.through === r.start ? 'Earlier 30 days' : 'Latest 30 days';
    comparison.push({ label, dates: interval(otherRequest.through, otherRequest.days), n: paired.n, usd: paired.usd });
    if (pin.view === 'window' && exclude && r.n30Start != null && r.usd30Start != null &&
        r.n30End != null && r.usd30End != null) {
      comparison.push(
        { label: 'Combined · earlier', dates: interval(r.start, 30), n: r.n30Start, usd: r.usd30Start },
        { label: 'Combined · latest', dates: interval(r.end, 30), n: r.n30End, usd: r.usd30End },
      );
    }
  }
  const button = (o: typeof current) => {
    const { expected, through } = o.bucket;
    const value = 'n' in expected ? amount(cash ? expected.usd : expected.n, cash) : null;
    const when = date(through, through.slice(0, 4) !== day.slice(0, 4));
    return <button key={o.view} type="button" className="market-inspect__choice"
      aria-pressed={pin ? pin.view === o.view : undefined}
      aria-label={description[o.view] + ' · ' + interval(through, o.bucket.days) + (value ? ' · ' + value + (cash ? '' : ' records') : '')}
      onClick={() => choose(o.view)}>
      <small>{o.view === 'window' || o.view === 'week' ? description[o.view] : when}</small>
      <strong>{value ?? 'View'}{o.view === 'day' ? ' in' : o.view === 'out' ? ' out' : ''}</strong>
    </button>;
  };
  const preview = 'n' in current.bucket.expected ? current.bucket.expected.n : null;
  const exactDay = days === 1;
  return <section ref={panel} className="market-inspect" aria-label="Explore chart records">
    {!pin ? <div className="market-inspect__strip">
      <button type="button" className="market-inspect__open" onClick={() => choose(current.view)}>
        {!query.isError && (first ? <MarketRecordPreview rows={rows} /> :
          <span className="market-record-preview" aria-hidden="true">
            {Array.from({ length: Math.min(preview ?? 7, 7) }, (_, i) =>
              <span className="market-record__photo" key={i} />)}
          </span>)}
        <span><small>{exactDay ? date(through, true) : interval(through, days)}</small>
          <strong>Explore {preview !== null && label(preview)} {preview === 1 ? 'record' : 'records'} ›</strong>
          {exactDay && dayOut && 'n' in dayOut && netText && !cash &&
            <small className="market-inspect__movement">{label(dayOut.n)} left · {netText.toLowerCase()}</small>}
        </span>
      </button>
      {options.filter(o => o !== current && o.view !== 'week').map(o => button(o))}
      {netText && <span className="market-inspect__delta">{netText} since {date(offsetDay(day, -1))}</span>}
    </div> : <>
      <div className="market-inspect__toolbar">
        <div className="market-inspect__controls">
          <button type="button" aria-label="Previous point" disabled={!canStep(step - 1)}
            onClick={() => choose(pin.view, points[step - 1].day)}>‹</button>
          <strong>{date(day, true)}</strong>
          <button type="button" aria-label="Next point" disabled={!canStep(step + 1)}
            onClick={() => choose(pin.view, points[step + 1].day)}>›</button>
        </div>
        {movement && <span className="market-inspect__net">{movement}</span>}
        {share && <CopyView key={share} path={share} />}
        <button type="button" className="market-inspect__close" onClick={close}>Close</button>
      </div>
      <div className="market-inspect__strip">{options.map(o => button(o))}
        {canRemove && candidate && <button type="button" aria-pressed={exclude}
          onClick={() => onChange({ ...freshInspection(selected), house: exclude ? null : candidate, exclude: !exclude })}>
          {exclude ? 'Restore ' : 'Without '}{short(candidate)}
        </button>}
      </div>
      {pin.view === 'window' && atEnds && range !== 'all' && earlier != null && recent != null && r.start !== r.end &&
        <div className="market-inspect__compare">
          <span>{venue?.house ?? 'Combined'} · 30 days ending</span>
          <button type="button" onClick={() => choose('window', r.start)}>{date(r.start, true)} · {amount(earlier, cash)}</button>
          <span>→</span>
          <button type="button" onClick={() => choose('window', r.end)}>{date(r.end, true)} · {amount(recent, cash)}</button>
          {pct && <strong>{pct}</strong>}
          {combinedPct && <span>Combined {combinedPct}</span>}
        </div>}
      <div className="market-inspect__summary">
        <strong>{scopeLabel} · {venue?.house ?? 'Measured auctions'}</strong>
        <span>{pin.view === 'out' ? 'Left the window' : pin.view === 'day' ? 'Entered' : 'Period'} · {interval(through, days)}</span>
      </div>
      {changed ? <div role="status">
        {comparisonChanged ? 'The dates or totals in this comparison changed.' : 'This set of records has changed.'}{' '}
        <button type="button" onClick={() => {
          onChange(freshInspection(selected));
          for (const q of [request, otherRequest]) {
            if (q) client.removeQueries({ queryKey: ['market-pace-members', q], exact: true });
          }
          onRefresh();
        }}>Read current records</button>
      </div> : query.isError && !query.isFetchNextPageError ? <div role="status">
        Records unavailable for this selection. <button type="button" onClick={() => void query.refetch()}>Retry records</button>
      </div> : other.isError ? <div role="status">
        Couldn’t verify the other period. <button type="button" onClick={() => void other.refetch()}>Retry comparison</button>
      </div> : first && (!selected.peer || peer) ? <>
        <div className="market-inspect__figures">
          <div className="market-inspect__caption" role="status">
            {label(first.n)} priced {first.n === 1 ? 'vehicle record' : 'vehicle records'} · {amount(first.usd, true)}
            {first.n > 0 && <span className="market-inspect__order"> · Highest amounts first</span>}
            {'paceN' in current.bucket.expected && ' · Checked against rounded pace'}
          </div>
          {share && data.asOf && <MarketNote key={share} rows={rows} evidence={{
            scope: scopeLabel + ' · ' + (venue?.house ?? 'Measured auctions'),
            selection: { label: description[pin.view], dates: interval(through, days), n: first.n, usd: first.usd },
            comparison, change, asOf: data.asOf, viewPath: share, rounded: 'paceN' in current.bucket.expected,
          }} />}
        </div>
        {query.isFetchNextPageError && <p role="status">Couldn’t load the next page. Try showing more records again.</p>}
        <MarketRecordList key={first.revision} rows={rows} hasMore={query.hasNextPage}
          loadingMore={query.isFetchingNextPage} onMore={() => { if (!query.isFetching) void query.fetchNextPage(); }} />
        <small className="market-inspect__caption">Current vehicle records can omit repeat sales. Photos are from the vehicle profiles.</small>
      </> : <div role="status" className="market-inspect__caption">Reading records…</div>}
    </>}
  </section>;
}
export default memo(MarketInspection);
