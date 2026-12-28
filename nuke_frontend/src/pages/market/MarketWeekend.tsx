import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { useSearchParams } from 'react-router-dom';
import { ArrowLeft, ArrowRight, ArrowUpRight, Check, ChevronDown, ChevronLeft, ChevronRight, Link2, Share } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { PrefetchLink } from '../../components/PrefetchLink';
import { MakeIdentity, VehicleIdentity } from '../../components/common/MakeIdentity';
import { OrgLogo } from '../../components/common/OrgLogo';
import { resolveSourceLogo } from '../../kit/sourceLogo';
import { sourceLogoInk } from './sourceLogoInk';
import { MarketWeekendPace } from './MarketWeekendPace';
import { Text } from '../../kit';
import {
  bidDelay, christmas, clock, comparisonGap, dateLabel, decodeWeekend, movement, inFilter, lotFilters, isWeek, latestSunday, previewBoard, houses, hasPosts, type House,
  lotName, lotNote, number, rangeLabel, shareReading, shift, through, throughHour, usd, type Lens, type Lot, type Period, type Side, type Story, type Total,
} from './weekendComparison';
import './MarketWeekend.css';

function Track({ value, maximum }: { value?: number | null; maximum: number }) {
  return <svg className="mw-track" viewBox="0 0 100 8" preserveAspectRatio="none" aria-hidden="true">
    {value != null && maximum > 0 && <rect x={0} y={0} height={8} width={100 * value / maximum} />}
  </svg>;
}

function Board({ story }: { story: Pick<Story,'board'|'source'> }) {
  const max = Math.max(0, ...story.board.map(p => p.lots ?? 0));
  const name = story.source === 'bat' ? 'BaT' : houses[story.source];
  return <section aria-label="Open lots on Nuke’s auction board" className="mw-board">
    <div className="mw-between">
      <Text role="measure" as="h2">Open lots on Nuke’s {name} board</Text>
      <Text role="entity">{movement(story.board[2].change) ?? '—'}</Text>
    </div>
    {story.board.map(point => <div key={point.day} className="mw-observation">
      <Text role="caption">{dateLabel(point.day)}</Text>
      <Track value={point.lots} maximum={max} />
      <Text role="measure" dense>{point.lots == null ? '—' : number(point.lots)}</Text>
    </div>)}
    <Text role="caption">Sunday at 10:15 AM Pacific · all tracked lots</Text>
    {story.board.some(p => p.lots == null) &&
      <Text role="caption">A dash means Nuke has no unique snapshot at that time.</Text>}
  </section>;
}

type Scalar = number | null | undefined;
type Measure = 'lots' | 'bids' | 'people' | 'activeShare' | 'sold' | 'volume';

function explainMeasure(which: Measure, row: Total) {
  if (which === 'lots') return 'Public vehicle auctions with a model year and a known close. A vehicle can appear in separate auctions.';
  if ('bids' in row) {
    if (which === 'people') return 'Each linked account counts once across the group. One bidder can bid on several vehicles.';
    if (which === 'activeShare') return number(row.active) + ' of ' + number(row.lots) + ' vehicles drew at least one recorded bid.';
    return number(row.bids) + ' distinct bids on ' + number(row.active) + ' vehicles. Nuke uses the time each bid was posted.';
  }
  return which === 'sold' ? number(row.sold) + ' sales out of ' + number(row.known) + ' known results. Later deals can count.'
    : (row.volume == null ? 'No confirmed USD amounts' : usd(row.volume) + ' in winning bids confirmed in USD') + ' for ' + number(row.priced) + ' of ' + number(row.sold) + (row.sold === 1 ? ' sale.' : ' sales.') + ' Fees excluded.';
}

const compactUSD = new Intl.NumberFormat('en-US',{style:'currency',currency:'USD',notation:'compact',maximumFractionDigits:1});

function showAuctions() {
  requestAnimationFrame(() => {
    const anchor = document.getElementById('weekend-auctions');
    anchor?.focus({preventScroll:true});
    anchor?.scrollIntoView?.({block:'start'});
  });
}

type MetricProps = { field: Measure; name: string; a: Scalar; b: Scalar; format?: 'percent' | 'usd' };

function Metric({ field, name, a, b, format, pair, lens, inspect, choose, comparable }: MetricProps & {
  pair: { period: Period; row?: Total }[]; lens: Lens; inspect: string | null; comparable: boolean;
  choose: (period: Side, field: Measure | null, show: string | null) => void;
}) {
  const diff = pair[1].row?.changes?.[field];
  const change = a == null || b == null || (!comparable && field !== 'lots') ? null : movement(diff,format === 'percent');
  const show = (v: Scalar) => v == null ? '—' : format === 'usd' ? compactUSD.format(v)
    : format === 'percent' ? v.toFixed(1) + '%' : number(v);
  const selected = pair.find(({period}) => inspect === field + '-' + period.key);
  const subset = field === 'volume' ? 'priced' : field === 'sold' ? 'sold' :
    field === 'bids' || field === 'people' || field === 'activeShare' ? 'active' : null;
  return <div className="mw-metric">
    <Text role="label">{name}</Text>
    {pair.map(({period,row},i) => {
      const value = i ? a : b;
      const open = selected?.period === period;
      const filter = lotFilters(row, true).some(f => f.id === subset) ? subset : null;
      return <button key={period.key} type="button" className="mw-value" aria-expanded={open} disabled={value == null}
        aria-label={name + ' · ' + rangeLabel(period,lens) + ' · ' + (format === 'usd' && value != null ? usd(value) : show(value))}
        onClick={e => {
          const group = e.currentTarget.closest('.mw-metric');
          choose(period.key,open ? null : field,open ? null : filter);
          if (!open) requestAnimationFrame(() => group?.scrollIntoView?.({block:'nearest'}));
        }}>
        <Text role="measure" dense>{show(value)}</Text>
      </button>;
    })}
    <Text role="caption" title={change ? undefined : 'Change unavailable'}>{change ?? '—'}</Text>
    {selected?.row && <div className="mw-explanation">
      <Text role="body">{rangeLabel(selected.period,lens)} · {explainMeasure(field,selected.row)}</Text>
      <button type="button" onClick={showAuctions}><Text role="measure" dense>See auctions ↓</Text></button>
    </div>}
  </div>;
}

function LeadComparison({ story, periods, rows, hour, change, gap }: {
  story: Story; periods: Period[]; rows: (Total | undefined)[]; hour: number; change: Change; gap: string | null;
}) {
  const sales = story.view === 'sales';
  const [current,reference] = rows;
  const [now,before] = periods;
  const diff = reference?.changes;
  const open = (side: Side, selected: number) => {
    const group = rows.find(row => row?.key === side);
    const known = sales && group && 'unknown' in group && group.unknown > 0;
    change({side,lot:null,show:known ? 'known' : null,hour:selected === 48 ? null : String(selected)});
    showAuctions();
  };
  if (gap || !current || !reference) return <div className="mw-gap" role="status">
    <Text role="entity">No comparison</Text><Text role="body">{gap}</Text>
  </div>;
  if ('hours' in current && 'hours' in reference && current.hours && reference.hours) {
    return <MarketWeekendPace key={[story.source,story.sunday,current.make].join('/')}
      current={current.hours} reference={reference.hours} currentDate={now} referenceDate={before}
      currentLots={current.lots} referenceLots={reference.lots} hour={hour} delta={diff?.perLot} open={open}
      pin={n => change({hour:n === 48 ? null : String(n),lot:null})} />;
  }
  // Old cached bid reads have endpoints but no evidence for a curve.
  const values = [current,reference].map(t => 'sold' in t ? t.sellThrough! : t.perLot);
  const scale = sales ? 100 : Math.max(...values);
  const title = sales ? 'Share sold' : 'Bids per vehicle';
  const excluded = rows.flatMap((row,i) => row && 'unknown' in row && row.unknown
    ? [number(row.unknown) + (row.unknown === 1 ? ' unknown result' : ' unknown results') + ' from ' + rangeLabel(periods[i],'sales')] : []);
  const basis = excluded.length ? 'Excludes ' + excluded.join(' and ') + '.' : 'Of known outcomes by closing date, including later sales.';
  const delta = movement(sales ? diff?.sellThrough : diff?.perLot,sales);
  const format = (v: number) => sales ? v.toFixed(1) + '%' : v.toFixed(2);
  return <section className="mw-feature" aria-label={title}>
    <button className="mw-result" type="button" onClick={() => open(now.key,48)}
      aria-label={title + ' · ' + rangeLabel(now,story.view) + ' · ' + format(values[0])}>
      <Text role="figure">{format(values[0])}</Text>
      {delta && <Text role="measure" className="mw-delta">{delta}</Text>}
    </button>
    {periods.map((p,i) => {
      const row = i ? reference : current;
      const day = rangeLabel(p,story.view);
      const measured = format(values[i]);
      const basis = 'sold' in row ? number(row.sold) + ' of ' + number(row.known) :
        number(row.bids) + ' bids / ' + number(row.lots) + ' vehicles';
      return <button key={p.key} type="button" className="mw-observation"
        aria-label={'Show auctions for ' + day + ', ' + title + ' ' + measured + ', ' + basis} onClick={() => open(p.key,48)}>
        <Text role="label">{day}</Text>
        <Text role="caption">{basis}</Text>
        <Text role="measure" dense>{measured}</Text>
        <Track value={values[i]} maximum={scale} />
      </button>;
    })}
    <Text role="caption">{sales ? basis : '48 hours ending Sunday at 10:15 AM Pacific'}</Text>
  </section>;
}

function countSummary(current?: Total, reference?: Total) {
  if (!current || !reference) return 'Recorded counts';
  const changes = reference.changes;
  const delta = (n: Scalar) => n == null ? '' : ' (' + movement(n) + ')';
  return 'bids' in current ? number(current.bids) + (current.bids === 1 ? ' bid' : ' bids') + delta(changes?.bids)
    + ' on ' + number(current.lots) + (current.lots === 1 ? ' vehicle' : ' vehicles') + delta(changes?.lots)
    : current.volume == null ? number(current.sold) + ' sold · No confirmed USD prices' : compactUSD.format(current.volume) + ' · USD confirmed for ' +
      number(current.priced) + ' of ' + number(current.sold) + (current.sold === 1 ? ' sale' : ' sales');
}

function Comparison({ left, right, story, periods, inspect, change, gap }: {
  left?: Total; right?: Total; story: Story; periods: Period[]; inspect: string | null; change: Change; gap: string | null;
}) {
  const lens = story.view;
  const a = left && 'bids' in left && hasPosts(story,left.key) && left.logged ? left : undefined;
  const b = right && 'bids' in right && hasPosts(story,right.key) && right.logged ? right : undefined;
  const u = left && 'sold' in left ? left : undefined;
  const v = right && 'sold' in right ? right : undefined;
  const fields: MetricProps[] = [{field:'lots',name:'Vehicles',a:left?.lots,b:right?.lots}];
  if (lens === 'bids') {
    fields.push({field:'bids',name:'Bids',a:a?.bids,b:b?.bids},
      {field:'people',name:'Bidder accounts',a:a?.people,b:b?.people});
    fields.push({field:'activeShare',name:'With bids',a:a?.activeShare,b:b?.activeShare,format:'percent'});
  } else {
    fields.push({field:'sold',name:'Sold',a:u?.sold,b:v?.sold},
      {field:'volume',name:'USD sales',a:u?.volume,b:v?.volume,format:'usd'});
  }
  const pair = periods.map((period,i) => ({period,row:i ? left : right}));
  // The supporting table is expanded on a wide screen. A linked measure always reopens it.
  const [expanded,setExpanded] = useState(() => !!inspect || !!gap || !!window.matchMedia?.('(min-width: 801px)').matches);
  return <details className="mw-counts" open={expanded} onToggle={e => setExpanded(e.currentTarget.open)}>
    <summary><Text role="measure" dense>{gap ? 'Recorded counts' : countSummary(right,left)}</Text><ChevronDown size={16} /></summary>
    <div className="mw-metric mw-metric-head">
      <Text role="caption">{lens === 'bids' ? '48 hours' : 'Closings'}</Text>
      {periods.map(p => <button key={p.key} type="button" className="mw-value" onClick={() => {
        change({side:p.key,lot:null});
        showAuctions();
      }}><Text role="label">{rangeLabel(p,lens)}</Text></button>)}
      <Text role="caption">Change</Text>
    </div>
    {fields.map(f => <Metric {...f} key={f.field} pair={pair} inspect={inspect} lens={lens} comparable={!gap}
      choose={(side,field,show) => change({side,show,lot:null,inspect:field ? field + '-' + side : null})} />)}
    {u && <Text role="caption">{rangeLabel(periods[1],lens)} · USD confirmed for {number(u.priced)} of {number(u.sold)} {u.sold === 1 ? 'sale' : 'sales'}.</Text>}
    {lens === 'bids' && <Text role="caption">Only linked bidder accounts count.</Text>}
    {(!left || !right) && <Text role="caption">A dash means no eligible records.</Text>}
  </details>;
}

function Method({ story, left, right }: { story: Story; left?: Total; right?: Total }) {
  return <details className="mw-method">
    <summary><Text role="label">How Nuke counted</Text><ChevronDown size={16}/></summary>
    <Text role="body" as="p">Nuke records public {houses[story.source]} vehicle auctions. The fraction of all auctions covered is unknown.
      These comparisons require a model year and a dated close. They exclude withdrawals, ambiguous listings, parts, memorabilia and ticket lots.</Text>
    {story.view === 'bids' ? <>
      <Text role="body" as="p">Open lots include everything on Nuke’s board. Bids per vehicle uses auctions already tracked on Friday,
        closing Monday–Thursday. Every eligible vehicle counts, even with no recorded bids.</Text>
      <Text role="body" as="p">Nuke counts distinct bids by posting time. A log can include earlier bids.
        Linked accounts count once across vehicles. One account may represent several people.</Text>
      {[right,left].map(row => row && 'logged' in row && <Text role="body" as="p" key={row.key}>
        {rangeLabel(story.periods.find(p => p.key === row.key)!,'bids')} · Bid logs for {number(row.logged)} of {number(row.lots)} vehicles.
        {' '}{number(row.late)} {row.late === 1 ? 'bid reached' : 'bids reached'} Nuke after the cutoff.
        {row.unidentified > 0 && ' Some posts have no linked account.'}
      </Text>)}
    </> : <>
      <Text role="body" as="p">The share sold uses sales and confirmed reserve misses. Unknown results stay out of both counts.
        Later deals can count as sold. Percentage point changes use the unrounded shares.</Text>
      <Text role="body" as="p">A timed close uses Pacific time. Nuke keeps date-only records on their reported day.
        Sales totals include winning bids in confirmed USD. They exclude fees, standing bids and other currencies.</Text>
    </>}
    <Text role="caption">Nuke records read {clock(story.asOf,true)} Pacific.</Text>
  </details>;
}

function BidLine({ ticks, cutoff }: { ticks: number[]; cutoff: number }) {
  return <svg className="mw-line" viewBox="0 0 200 18" preserveAspectRatio="none" aria-hidden="true">
    <line x1="0" x2="200" y1="9" y2="9" />
    {ticks.map((t, i) => <rect key={i} x={198*(1-(cutoff-t)/172800)} y="1" width="2" height="16" />)}
  </svg>;
}

function Auction({ lot, cut, open, onToggle, hasWindow }: {
  lot: Lot; cut: number; open: boolean; onToggle: () => void; hasWindow: boolean;
}) {
  const reading = hasWindow ? lotNote(lot) : 'No timed data this weekend';
  const [failed,setFailed] = useState(false);
  const photo = !failed && lot.image && optimizeImageUrl(lot.image, 'small');
  return <button type="button" className="mw-lot" id={'mw-' + lot.event}
    onClick={onToggle} aria-expanded={open} aria-label={lotName(lot) + ', ' + reading}>
    {photo ? <img loading="lazy" decoding="async" src={photo} alt="" referrerPolicy="no-referrer"
      width={300} height={200} onError={() => setFailed(true)} /> : <Text role="caption" className="mw-photo">Photo unavailable</Text>}
    <span className={'mw-car' + ('outcome' in lot ? ' mw-sale' : '')}>
      <Text role="measure" dense><VehicleIdentity make={lot.make ?? ''} model={lot.model ?? ''} year={lot.year}
        vehicleId={lot.vehicle} scale="text" compact /></Text>
      <Text role="body">{reading}</Text>
    </span>
    {hasWindow && 'ticks' in lot && lot.ticks.length > 0 && <BidLine ticks={lot.ticks} cutoff={cut} />}
  </button>;
}

function Details({ lot, cut, hasWindow, hour }: { lot: Lot; cut: number; hasWindow: boolean; hour: number }) {
  const label = lot.url.startsWith('https://bringatrailer.com/') ? 'BaT' : 'Cars & Bids';
  return <div className="mw-detail">
    <Text role="caption">{label} · {lot.closeDay
      ? 'Recorded close · ' + dateLabel(lot.closeDay,true)
      : 'Close ' + clock(lot.ends,true) + ' Pacific'}</Text>
    {'ticks' in lot ? <>
      {hour === 48 && hasWindow && lot.logged && <Text role="body">{number(lot.people)} bidder {lot.people === 1 ? 'account' : 'accounts'}</Text>}
      {lot.ticks.length ? <Text role="body">First bid in window {clock(lot.ticks[0])}.
        {lot.ticks.length > 1 && ' Last bid ' + clock(lot.ticks[lot.ticks.length-1]) + '.'}</Text> : <>
        {lot.before && <Text role="body">Earlier bid · {clock(lot.before)}</Text>}
        {lot.after && <Text role="body">The next bid came {bidDelay(lot.after - cut)} after the cutoff.</Text>}
      </>}
      {hour === 48 && lot.late > 0 && <Text role="caption">Recorded after cutoff · {lot.late}</Text>}
    </> : lot.usd == null && lot.outcome === 'sold' ? <Text role="body">No confirmed USD price.</Text> : null}
    <div className="mw-between">
      <PrefetchLink to={'/vehicle/' + lot.vehicle}><Text role="measure" dense>Open vehicle in Nuke</Text><ArrowRight size={16} /></PrefetchLink>
      <a href={lot.url} rel="noreferrer" target="_blank">
        <Text role="label">Original {label} auction</Text><ArrowUpRight size={15} />
      </a>
    </div>
  </div>;
}

type Change = (edits: Record<string, string | null>) => void;
function Auctions({ lots, period, lens, total, selected, change, hasWindow, filter, hour }: {
  lots: Lot[]; period: Period; lens: Lens; total?: Total; selected: string | null; change: Change; hasWindow: boolean;
  filter: string | null; hour: number;
}) {
  const options = hour === 48 ? lotFilters(total,hasWindow) : [];
  const scope = options.find(o => o.id === filter)?.id ?? null;
  const rows = hour < 48 ? lots.map(l => through(l,period.cut,hour)).filter(l => inFilter(l,'active')) :
    scope ? lots.filter(l => inFilter(l,scope)) : lots;
  const chosen = options.find(o => o.id === scope);
  const point = total && 'hours' in total && total.hours?.[hour];
  const index = rows.findIndex(lot => lot.event === selected);
  const [limit, setLimit] = useState(16);
  const visible = Math.max(limit, index+1);
  const first = useRef(selected);
  useEffect(() => {
    if (!first.current || index < 0) return;
    const target = document.getElementById('mw-' + first.current);
    if (target) {
      target.scrollIntoView?.({ block: 'center' });
      target.focus({ preventScroll: true });
      first.current = null;
    }
  }, [index]);
  return <section className="mw-auctions" aria-label="Supporting auctions">
    <div id="weekend-auctions" className="mw-anchor mw-between" tabIndex={-1}>
      <Text role="measure" as="h2">{lens === 'bids' ? 'Bidding' : 'Closings'} · {rangeLabel(period,lens)}</Text>
      {options.length > 0 && <label className="mw-select">
        <Text role="label">{chosen?.label ?? 'All'} · {number(rows.length)}</Text><ChevronDown size={16}/>
        <select aria-label="Filter auctions" value={scope ?? ''} onChange={e => change({show:e.target.value || null,lot:null})}>
          <option value="">All · {number(lots.length)}</option>
          {options.map(o => <option key={o.id} value={o.id}>{o.label} · {number(o.count)}</option>)}
        </select>
      </label>}
    </div>
    {hour < 48 && point ? <div className="mw-between mw-through">
      <Text role="body">{number(point[0])} {point[0] === 1 ? 'bid' : 'bids'} through {clock(period.cut - (48-hour)*3600)} Pacific</Text>
      <button type="button" onClick={() => change({hour:null,lot:null})}><Text role="label">All 48 hours</Text></button>
    </div> : total && <Text role="caption">{'active' in total
      ? hasWindow && total.logged ? number(total.active) + ' of ' + number(total.lots) + ' vehicles drew recorded bids. Each mark is one bid, from Friday to Sunday.'
        : 'No timed bid records for this selection.'
      : number(total.sold) + ' sold · ' + number(total.unsold) + ' unsold · ' + number(total.unknown) + ' unknown'}</Text>}
    {!rows.length && <Text role="body">{hour < 48 ? 'No recorded bids by this hour.' : 'No eligible auctions for this selection.'}</Text>}
    {selected && index === -1 && <Text role="body" as="p">The linked auction isn’t in this selection.</Text>}
    {rows.slice(0,visible).map(lot => <div key={lot.event} className="mw-row">
      <Auction lot={lot} cut={period.cut} hasWindow={hasWindow} open={lot.event === selected}
        onToggle={() => change({lot: selected === lot.event ? null : lot.event})} />
      {selected === lot.event && <Details lot={lot} cut={period.cut} hasWindow={hasWindow} hour={hour} />}
    </div>)}
    {rows.length > visible && <button className="mw-control" type="button" onClick={() => setLimit(visible+32)}>
      <Text role="measure" dense>More auctions · {visible} of {rows.length}</Text>
    </button>}
  </section>;
}

function Controls({ lens, against, change }: { lens: Lens; against: 'prior' | 'year'; change: Change }) {
  return <div className="mw-navigation">
    <div className="mw-columns" role="group" aria-label="Compare">
      {(['bids','sales'] as const).map(m => <button type="button" key={m} aria-pressed={m === lens}
        className="mw-control" onClick={() => change({measure:m, lot:null, side:null, compare:null})}>
        <Text role="label">{m === 'bids' ? 'Bidding' : 'Sales'}</Text>
      </button>)}
    </div>
    {lens === 'sales' && <label className="mw-select">
      <Text role="label">{against === 'prior' ? 'Prior week' : 'Year earlier'}</Text><ChevronDown size={16}/>
      <select aria-label="Compare sales with" value={against} onChange={e => change({compare:e.target.value,side:null,lot:null})}>
        <option value="prior">Prior week</option><option value="year">Year earlier</option>
      </select>
    </label>}
  </div>;
}

function resolveReading(story: Story, params: URLSearchParams, against: 'prior' | 'year') {
  const make = params.get('brand') || null;
  const side: Side = params.get('side') === against ? against : 'current';
  const total = (key: Side) => story.totals.find(t => t.make === make && t.key === key);
  const left = total(against), right = total('current');
  const gap = comparisonGap(story,left,right);
  const hour = !gap && left && right && 'hours' in left && 'hours' in right && left.hours && right.hours
    ? throughHour(params.get('hour')) : 48;
  const get = (key: Side) => story.periods.find(p => p.key === key)!;
  return {make,side,total,left,right,gap,hour,get};
}

function Reading({ story, params, change, against }: { story: Story; params: URLSearchParams; change: Change; against: 'prior' | 'year' }) {
  const {make,side,total,left,right,gap,hour,get} = resolveReading(story,params,against);
  const sales = story.view === 'sales';
  const makes = [...new Set(story.totals.map(t => t.make).filter((x): x is string => !!x))].sort();
  const periods = [get('current'),get(against)];
  const [first,,last] = story.board;
  return <>
    <div className={hour === 48 ? 'mw-layout' : 'mw-layout mw-pinned'}>
      <div className="mw-reading">
        <header className="mw-between">
          <Text role="measure" as="h1">{sales ? 'Share sold' : 'Bids per vehicle'}</Text>
          <label className="mw-select">
            <Text role="label">{make && makes.includes(make) ? <MakeIdentity make={make} compact /> : make || 'All makes'}</Text>
            <ChevronDown size={16}/>
            <select aria-label="Choose make" value={make ?? ''} onChange={e => change({brand:e.target.value || null,side:null,lot:null})}>
              <option value="">All makes</option>
              {make && !makes.includes(make) && <option value={make} disabled>{make}</option>}
              {makes.map(m => <option key={m} value={m}>{m}</option>)}
            </select>
          </label>
        </header>
        <LeadComparison story={story} periods={periods} rows={[right,left]} hour={hour} change={change} gap={gap} />
        {!sales && !gap && <Text role="caption">Vehicles closing Monday–Thursday</Text>}
        <Controls lens={story.view} against={against} change={change}/>
      </div>
      <div className="mw-comparison">
        {hour === 48 && <Comparison left={left} right={right} story={story} periods={periods} gap={gap}
          inspect={params.get('inspect')} change={change} />}
        {!sales && !make && story.board.some(p => p.lots != null) && <details className="mw-inventory">
          <summary>
            <Text role="measure" dense>Open lots · 2 weeks</Text>
            {first.lots != null && last.lots != null && <Text role="caption">{number(first.lots)} → {number(last.lots)}</Text>}
            <Text role="measure" dense>{movement(last.change) ?? '—'}</Text><ChevronDown size={16}/>
          </summary>
          <Board story={story}/>
        </details>}
        <Method story={story} left={left} right={right} />
      </div>
      <Auctions hasWindow={hasPosts(story,side)} filter={params.get('show')} hour={hour}
        key={[story.source,story.sunday,story.view,side,make,params.get('show'),hour].join('/')}
        lots={story.lots.filter(l => l.key === side && (!make || l.make === make))}
        period={get(side)} lens={story.view} total={total(side)} selected={params.get('lot')} change={change} />
    </div>
  </>;
}

// Share the reader's selection, with no tracking parameters or account details.
function selection(story: Story, params: URLSearchParams, against: 'prior' | 'year') {
  const link = new URL('/',window.location.origin);
  link.search = new URLSearchParams({tab:'market',view:'weekend',week:story.sunday,measure:story.view}).toString();
  const {make,side,total,left,right,hour,get} = resolveReading(story,params,against);
  const timed = hasPosts(story,side);
  const filter = hour === 48 ? lotFilters(total(side),timed).find(f => f.id === params.get('show'))?.id ?? null : null;
  const period = get(side);
  const match = story.lots.find(l => l.key === side && l.event === params.get('lot') &&
    (!make || make === l.make) && inFilter(l,filter));
  const candidate = match && through(match,period.cut,hour);
  const lot = candidate && (hour === 48 || inFilter(candidate,'active')) ? candidate : null;
  if (hour < 48) link.searchParams.set('hour',String(hour));
  const inspect = params.get('inspect');
  if (story.source !== 'bat') link.searchParams.set('house',story.source);
  if (make) link.searchParams.set('brand',make);
  if (against === 'year') link.searchParams.set('compare',against);
  if (side !== 'current') link.searchParams.set('side',side);
  if (filter) link.searchParams.set('show',filter);
  if (lot) link.searchParams.set('lot',lot.event);
  if (hour === 48 && inspect?.endsWith('-' + side) && /^(lots|people|activeShare|bids|sold|volume)-(prior|year|current)$/.test(inspect)) {
    link.searchParams.set('inspect',inspect);
  }
  const title = [make,houses[story.source],dateLabel(story.sunday,true),'Nuke'].filter(Boolean).join(' · ');
  const selected = total(side);
  const point = selected && 'hours' in selected && selected.hours?.[hour];
  const stamp = hour < 48 ? 'Through ' + clock(period.cut - (48-hour)*3600) + ' Pacific' : rangeLabel(period,story.view);
  const text = lot ? [lotName(lot),stamp,timed ? lotNote(lot) : 'No timed data this weekend'].join(' · ')
    : hour < 48 && point ? stamp + ' · ' + number(point[0]) + (point[0] === 1 ? ' recorded bid' : ' recorded bids')
    : [make,shareReading(story,left,right)].filter(Boolean).join(' · ');
  return {title,text,url:link.href};
}

export default function MarketWeekend() {
  const [params,setParams] = useSearchParams();
  // A second control can fire while React Router is still committing the first one.
  const pending = useRef(params);
  useLayoutEffect(() => { pending.current = params; },[params]);
  const latest = latestSunday(new Date());
  const requested = params.get('week');
  const fallback = christmas <= latest ? christmas : latest;
  const sunday = requested && isWeek(requested) ? (requested <= latest ? requested : latest) : fallback;
  const [notice,setNotice] = useState('');
  useEffect(() => {
    if (requested === null || requested === sunday) return;
    const next = new URLSearchParams(params);
    next.set('week',sunday);
    setNotice('Date unavailable. Showing ' + dateLabel(sunday,true) + '.');
    setParams(next,{replace:true,preventScrollReset:true});
  },[params,requested,setParams,sunday]);
  const source: House = params.get('house') === 'cars_and_bids' ? 'cars_and_bids' : 'bat';
  const lens: Lens = params.get('measure') === 'sales' ? 'sales' : 'bids';
  const against = lens === 'sales' && params.get('compare') === 'year' ? 'year' : 'prior';
  const requestView = lens === 'sales' ? 'sales_' + against : 'bids';
  const logo = resolveSourceLogo(source);
  const weeks = [...new Set([sunday,fallback,...Array.from({length:16},(_,i) => shift(latest,-7*i))])].sort().reverse();
  const [copy,setCopy] = useState<'copied'|'select'|null>(null);
  const {data,isError,refetch,failureReason,failureCount} = useQuery({
    queryKey: ['market_weekend_read',sunday,source,requestView],
    queryFn: async ({signal}) => {
      const {data, error} = await supabase.rpc('market_weekend_read', {p_sunday:sunday, p_source:source, p_view:requestView}).abortSignal(signal);
      if (error) throw error;
      return decodeWeekend(data,sunday,lens,source,against);
    },
    staleTime: 120_000, retry: 1, refetchOnWindowFocus: false,
  });
  const timedOut = failureReason && typeof failureReason === 'object' && 'code' in failureReason &&
    failureReason.code === '57014' && /statement timeout/i.test(failureReason.message);
  const progress = !failureCount ? 'Reading the two weeks…'
    : timedOut ? 'The request timed out. Trying once more…' : 'Trying once more…';
  const preview = useQuery({
    queryKey: ['market_weekend_read',sunday,source,'board'],
    queryFn: async ({signal}) => {
      const {data,error} = await supabase.rpc('market_weekend_read',{p_sunday:sunday,p_source:source,p_view:'board'}).abortSignal(signal);
      if (error) throw error;
      return previewBoard(data,sunday,source);
    },
    enabled: !data && lens === 'bids' && !params.get('brand'), retry: false, staleTime: 120_000,
  });
  const change: Change = (edits) => {
    const next = new URLSearchParams(pending.current);
    if (!('inspect' in edits) && (!('lot' in edits) || edits.lot == null || 'side' in edits)) next.delete('inspect');
    if (!('hour' in edits) && Object.keys(edits).some(k => k !== 'lot')) next.delete('hour');
    if ('week' in edits) setNotice('');
    if (!('show' in edits) && Object.keys(edits).some(k => k !== 'lot')) next.delete('show');
    for (const [key,value] of Object.entries(edits)) {
      if (value == null) next.delete(key);
      else next.set(key,value);
    }
    pending.current = next;
    setParams(next,{replace:true,preventScrollReset:true});
    setCopy(null);
  };
  const week = (date: string) => change({week:date,side:null,lot:null});
  const sheet = typeof navigator.share === 'function' && window.matchMedia?.('(pointer: coarse)').matches;
  const action = copy === 'copied' ? 'Copied' : sheet ? 'Share' : 'Copy link';
  const share = async () => {
    if (!data) return;
    const message = selection(data,params,against);
    if (sheet) {
      try { await navigator.share(message); return; }
      catch (error) { if (error instanceof DOMException && error.name === 'AbortError') return; }
    }
    try { await navigator.clipboard.writeText(message.url); setCopy('copied'); }
    catch { setCopy('select'); }
  };
  return <article className="mw mw-anchor" tabIndex={-1} aria-label={houses[source] + " weekend comparison"}>
    <div className="mw-tools">
      <PrefetchLink to="/?tab=market" aria-label="Market"><ArrowLeft size={18}/><Text role="label">Market</Text></PrefetchLink>
      <label className="mw-select mw-venue">
        {logo && <span aria-hidden="true" data-ink={sourceLogoInk(logo)}>
          <OrgLogo logoUrl={logo} businessName={houses[source]} businessType="auction_house" variant="logo" size={26} maxWidth={44}/>
        </span>}
        <Text role="measure" dense>{houses[source]}</Text><ChevronDown size={16}/>
        <select aria-label="Auction house" value={source} onChange={e => change({house:e.target.value,brand:null,lot:null,side:null})}>
          {Object.entries(houses).map(([key,name]) => <option key={key} value={key}>{name}</option>)}
        </select>
      </label>
      <div className="mw-dates">
        <button type="button" aria-label="Previous weekend" disabled={sunday<'2000-01-09'} onClick={() => week(shift(sunday,-7))}><ChevronLeft size={18}/></button>
        <label className="mw-select">
          <Text role="measure" dense>{dateLabel(sunday,true)}</Text><ChevronDown size={16}/>
          <select aria-label="Weekend ending" value={sunday} onChange={e => week(e.target.value)}>
            {weeks.map(day => <option value={day} key={day}>{dateLabel(day,true)}{day === christmas ? ' · Christmas' : day === latest ? ' · Latest' : ''}</option>)}
          </select>
        </label>
        <button type="button" aria-label="Next weekend" disabled={sunday>=latest} onClick={() => week(shift(sunday,7))}><ChevronRight size={18}/></button>
      </div>
      <button type="button" className="mw-share" onClick={share}
        disabled={!data || !!(params.get('brand') && !data.totals.some(t => t.make === params.get('brand')))} aria-label={action}>
        {copy === 'copied' ? <Check size={18}/> : sheet ? <Share size={18}/> : <Link2 size={18}/>}<Text role="label">{action}</Text>
      </button>
    </div>
    {notice && <div role="status"><Text role="caption">{notice}</Text></div>}
    {copy === 'select' && data && <input readOnly aria-label="Comparison link" value={selection(data,params,against).url} onFocus={e => e.currentTarget.select()} />}
    {data ? <Reading story={data} params={params} change={change} against={against}/> :
      <div className="mw-loading">
        {lens === 'bids' && !params.get('brand') && preview.data && <Board story={{board:preview.data,source}} />}
        {isError ? <div role="alert" className="mw-between">
          <Text role="body">{timedOut ? 'The weekend records didn’t load in time.' : 'The weekend records didn’t load.'}</Text>
          <button type="button" className="mw-control" onClick={() => refetch()}><Text role="label">Try again</Text></button>
        </div> : <div role="status"><Text role="body">{progress}</Text></div>}
        <Controls lens={lens} against={against} change={change}/>
      </div>}
  </article>;
}
