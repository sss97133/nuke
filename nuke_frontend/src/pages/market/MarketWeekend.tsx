import { useEffect, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { useSearchParams } from 'react-router-dom';
import { ArrowLeft, ArrowRight, ArrowUpRight, Check, ChevronLeft, ChevronRight, Link2, Share } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { PrefetchLink } from '../../components/PrefetchLink';
import { VehicleIdentity } from '../../components/common/MakeIdentity';
import { Text } from '../../kit';
import {
  bidDelay, christmas, clock, dateLabel, decodeWeekend, movement, intro, inFilter, lotFilters, isWeek, latestSunday, previewBoard, houses, hasPosts, type House,
  lotName, lotNote, number, periodLabel, shift, usd, type Lens, type Lot, type Period, type Side, type Story, type Total,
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
type Measure = 'lots' | 'bids' | 'people' | 'perLot' | 'activeShare' | 'sold' | 'volume';

function explainMeasure(which: Measure, row: Total) {
  if (which === 'lots') return 'Public vehicle auctions with a model year and a known close. A vehicle can appear in separate auctions.';
  if ('bids' in row) {
    if (which === 'people') return 'Each linked account counts once across the group. One bidder can bid on several vehicles.';
    if (which === 'activeShare') return number(row.active) + ' of ' + number(row.lots) + ' vehicles drew at least one recorded bid.';
    if (which === 'perLot') return number(row.bids) + ' recorded bids divided by all ' + number(row.lots) + ' eligible vehicles, including those with no recorded bids.';
    return number(row.bids) + ' distinct bids on ' + number(row.active) + ' vehicles. Nuke uses the time each bid was posted.';
  }
  return which === 'sold' ? number(row.sold) + ' sales out of ' + number(row.known) + ' known results. Later deals can count.'
    : 'Winning bids in confirmed USD for ' + number(row.priced) + ' of ' + number(row.sold) + ' sales. Fees excluded.';
}

type MetricProps = { field: Measure; name: string; a: Scalar; b: Scalar; format?: 'ratio' | 'percent' | 'usd' };

function Metric({ field, name, a, b, format, pair, lens, inspect, choose }: MetricProps & {
  pair: { period: Period; row?: Total }[]; lens: Lens; inspect: string | null;
  choose: (period: Side, field: Measure | null, show: string | null) => void;
}) {
  const scale = format === 'percent' ? 100 : Math.max(a ?? 0, b ?? 0);
  const diff = pair[0].row?.changes?.[field];
  const change = a == null || b == null ? null : movement(diff,format === 'percent');
  const show = (v: Scalar) => v == null ? '—' : format === 'ratio' ? v.toFixed(2) : format === 'usd' ? usd(v)
    : format === 'percent' ? v.toFixed(1) + '%' : number(v);
  const selected = pair.find(({period}) => inspect === field + '-' + period.key);
  const subset = field === 'volume' ? 'priced' : field === 'sold' ? 'sold' :
    field === 'bids' || field === 'people' || field === 'activeShare' ? 'active' : null;
  return <div className="mw-metric">
    <div className="mw-between"><Text role="label">{name}</Text><Text role="label">{change}</Text></div>
    <div className="mw-columns">
      {pair.map(({period,row},i) => {
        const value = i ? b : a;
        const open = selected?.period === period;
        const filter = lotFilters(row, true).some(f => f.id === subset) ? subset : null;
        return <button key={period.key} type="button" className="mw-value" aria-expanded={open} disabled={value == null}
          aria-label={name + ' · ' + periodLabel(period,lens) + ' · ' + show(value)}
          onClick={e => {
            const group = e.currentTarget.closest('.mw-metric');
            choose(period.key,open ? null : field,open ? null : filter);
            if (!open) requestAnimationFrame(() => group?.scrollIntoView?.({block:'nearest'}));
          }}>
          <Text role="measure">{show(value)}</Text><Track value={value} maximum={scale} />
        </button>;
      })}
    </div>
    {selected?.row && <div className="mw-explanation">
      <Text role="body">{periodLabel(selected.period,lens)} · {explainMeasure(field,selected.row)}</Text>
      <button type="button" onClick={() => {
        const anchor = document.getElementById('weekend-auctions');
        anchor?.focus({preventScroll:true});
        anchor?.scrollIntoView({block:'start'});
      }}>
        <Text role="measure" dense>See auctions ↓</Text>
      </button>
    </div>}
  </div>;
}

function LeadComparison({ story, periods, rows, side, select }: {
  story: Story; periods: Period[]; rows: (Total | undefined)[]; side: Side; select: (side: Side) => void;
}) {
  const sales = story.view === 'sales';
  const values = rows.map(t => t && ('sold' in t ? t.sellThrough :
    hasPosts(story,t.key) && t.logged ? t.perLot : null));
  const scale = sales ? 100 : Math.max(...values.map(v => v ?? 0));
  const diff = rows[0]?.changes;
  const title = sales ? 'Share sold' : 'Bids per vehicle';
  const excluded = rows.flatMap((row,i) => row && 'unknown' in row && row.unknown
    ? [number(row.unknown) + (row.unknown === 1 ? ' unknown result' : ' unknown results') + ' from ' + periodLabel(periods[i],'sales')] : []);
  const basis = excluded.length ? 'Excludes ' + excluded.join(' and ') + '.' : 'Of vehicles with a recorded outcome.';
  return <section className="mw-board mw-feature" aria-label={title}>
    <div className="mw-between">
      <Text role="measure" as="h2">{title}</Text>
      <Text role="measure">{movement(sales ? diff?.sellThrough : diff?.perLot,sales) ?? '—'}</Text>
    </div>
    {periods.map((p,i) => {
      const n = values[i], day = periodLabel(p,story.view);
      const measured = n == null ? '—' : sales ? n.toFixed(1) + '%' : n.toFixed(2);
      return <button key={p.key} type="button" className="mw-observation" aria-pressed={p.key === side}
        aria-label={'Show auctions for ' + day + ', ' + title + ' ' + measured} onClick={() => select(p.key)}>
        <Text role="label">{day}</Text>
        <Track value={n} maximum={scale} />
        <Text role="measure" dense>{measured}</Text>
      </button>;
    })}
    <Text role="caption">{sales ? basis : '48 hours per weekend · Monday–Thursday closings.'} Choose a date to see its auctions.</Text>
  </section>;
}

function Comparison({ left, right, story, periods, inspect, change }: {
  left?: Total; right?: Total; story: Story; periods: Period[]; inspect: string | null; change: Change;
}) {
  const lens = story.view;
  const a = left && 'bids' in left && hasPosts(story,left.key) && left.logged ? left : undefined;
  const b = right && 'bids' in right && hasPosts(story,right.key) && right.logged ? right : undefined;
  const u = left && 'sold' in left ? left : undefined;
  const v = right && 'sold' in right ? right : undefined;
  const coverage = (t: typeof u) => t ? number(t.priced) + ' of ' + number(t.sold) : '—';
  const fields: MetricProps[] = [{field:'lots',name:'Vehicles',a:left?.lots,b:right?.lots}];
  if (lens === 'bids') {
    fields.push({field:'bids',name:'Bids',a:a?.bids,b:b?.bids},
      {field:'people',name:'Bidder accounts',a:a?.people,b:b?.people});
    if (!left?.make && !right?.make) fields.push({field:'perLot',name:'Bids per vehicle',a:a?.perLot,b:b?.perLot,format:'ratio'});
    fields.push({field:'activeShare',name:'Share with a recorded bid',a:a?.activeShare,b:b?.activeShare,format:'percent'});
  } else {
    fields.push({field:'sold',name:'Sold',a:u?.sold,b:v?.sold},
      {field:'volume',name:'USD sales',a:u?.volume,b:v?.volume,format:'usd'});
  }
  const pair = periods.map((period,i) => ({period,row:i ? right : left}));
  return <>
    <Text role="caption">Choose a value to see how it was counted and which auctions contributed.</Text>
    {fields.map(f => <Metric {...f} key={f.field} pair={pair} inspect={inspect} lens={lens}
      choose={(side,field,show) => change({side,show,lot:null,inspect:field ? field + '-' + side : null})} />)}
    {lens === 'sales' && <Text role="caption">USD amounts confirmed for {coverage(u)} and {coverage(v)} sales, respectively.</Text>}
    {(!left || !right) && <Text role="body">A dash means no eligible records. Try another make or week.</Text>}
  </>;
}

function Method({ story, left, right }: { story: Story; left?: Total; right?: Total }) {
  return <details className="mw-method">
    <summary><Text role="label">How Nuke counted</Text></summary>
    <Text role="body" as="p">Public {houses[story.source]} vehicles with a model year and a dated auction.
      Nuke excludes withdrawals, ambiguous listings and recognized parts, memorabilia and ticket lots. Coverage varies by week.</Text>
    <Text role="body" as="p">Nuke uses Pacific time for timed closes. At midnight UTC, Nuke keeps the recorded date unless the listing confirms a closing time.</Text>
    {story.view === 'bids' ? <>
      <Text role="body" as="p">The board counts all tracked lots, including non-vehicles.
        The bid comparison includes only vehicles already recorded when the 48 hours began, including those without a bid during that window.</Text>
      <Text role="body" as="p">Nuke counts distinct bid posts by posting time. An account bidding on multiple vehicles counts once.
        Only linked accounts count. An account may represent more than one person.</Text>
      {left && right && 'late' in left && 'late' in right && <Text role="body" as="p">
        Nuke found bid history around the cutoff for {left.logged} of {left.lots} and {right.logged} of {right.lots} vehicles.
        A log can include bids outside the 48 hours.
        {' '}{number(left.late)} and {number(right.late)} bids were recorded after the cutoff.
        Their posting times put them in the comparison.
        {left.unidentified + right.unidentified > 0 && ' Some bid posts have no linked account. Account counts are lower bounds.'}
      </Text>}
    </> : <Text role="body" as="p">Share sold compares sales with sales plus confirmed reserve misses.
      Incomplete results stay unknown. Dollar totals use winning bids recorded in USD.
      Foreign and unconfirmed currencies are omitted. No fees or standing bids are added.</Text>}
    <Text role="caption">Nuke records read {clock(story.asOf,true)} Pacific.</Text>
  </details>;
}

function BidLine({ ticks, cutoff }: { ticks: number[]; cutoff: number }) {
  return <svg className="mw-line" viewBox="0 0 200 18" preserveAspectRatio="none" aria-hidden="true">
    <line x1="0" x2="200" y1="9" y2="9" />
    {ticks.map((t, i) => <rect key={i} x={198*(1-(cutoff-t)/172800)} y="1" width="2" height="16" />)}
  </svg>;
}

function Auction({ lot, cut, tile, open, onToggle, hasWindow }: {
  lot: Lot; cut: number; tile: boolean; open: boolean; onToggle: () => void; hasWindow: boolean;
}) {
  const reading = hasWindow ? lotNote(lot) : 'No timed data this weekend';
  const [failed,setFailed] = useState(false);
  const photo = !failed && lot.image && optimizeImageUrl(lot.image, tile ? 'medium' : 'small');
  return <button type="button" className={tile ? 'mw-lot mw-tile' : 'mw-lot'} id={'mw-' + lot.event}
    onClick={onToggle} aria-expanded={open} aria-label={lotName(lot) + ', ' + reading}>
    {photo && <img loading="lazy" decoding="async" src={photo} alt="" width={300} height={200} onError={() => setFailed(true)} />}
    <span className="mw-car">
      <Text role="measure" dense><VehicleIdentity make={lot.make ?? ''} model={lot.model ?? ''} year={lot.year}
        vehicleId={lot.vehicle} scale="text" compact /></Text>
      <Text role="body">{reading}</Text>
    </span>
    {hasWindow && 'ticks' in lot && <BidLine ticks={lot.ticks} cutoff={cut} />}
  </button>;
}

function Details({ lot, cut, hasWindow }: { lot: Lot; cut: number; hasWindow: boolean }) {
  const label = lot.url.startsWith('https://bringatrailer.com/') ? 'BaT' : 'Cars & Bids';
  return <div className="mw-detail">
    <Text role="measure" as="h3">{lotName(lot)}</Text>
    <Text role="caption">{label} · {lot.closeDay
      ? 'Recorded close · ' + dateLabel(lot.closeDay,true)
      : 'Close ' + clock(lot.ends,true) + ' Pacific'}</Text>
    {'ticks' in lot ? <>
      <Text role="body">{hasWindow ? lotNote(lot) : 'No timed data this weekend'}{hasWindow && lot.logged && <> · {number(lot.people)} bidder {lot.people === 1 ? 'account' : 'accounts'}</>}</Text>
      {lot.ticks.length ? <Text role="body">First bid in window {clock(lot.ticks[0])}.
        {lot.ticks.length > 1 && ' Last bid ' + clock(lot.ticks[lot.ticks.length-1]) + '.'}</Text> : <>
        {lot.before && <Text role="body">Earlier bid · {clock(lot.before)}</Text>}
        {lot.after && <Text role="body">The next bid came {bidDelay(lot.after - cut)} after the cutoff.</Text>}
      </>}
      {lot.late > 0 && <Text role="caption">Recorded after cutoff · {lot.late}</Text>}
    </> : <Text role="body">{lotNote(lot)}</Text>}
    <div className="mw-between">
      <PrefetchLink to={'/vehicle/' + lot.vehicle}><Text role="measure" dense>Open vehicle in Nuke</Text><ArrowRight size={16} /></PrefetchLink>
      <a href={lot.url} rel="noreferrer" target="_blank">
        <Text role="label">Original {label} auction</Text><ArrowUpRight size={15} />
      </a>
    </div>
  </div>;
}

type Change = (edits: Record<string, string | null>) => void;
function Auctions({ lots, period, lens, total, selected, change, hasWindow, filter }: {
  lots: Lot[]; period: Period; lens: Lens; total?: Total; selected: string | null; change: Change; hasWindow: boolean; filter: string | null;
}) {
  const options = lotFilters(total,hasWindow);
  const scope = options.find(o => o.id === filter)?.id ?? null;
  const rows = scope ? lots.filter(l => inFilter(l,scope)) : lots;
  const index = rows.findIndex(lot => lot.event === selected);
  const [limit, setLimit] = useState(16);
  const visible = Math.max(limit, index+1);
  const first = useRef(selected);
  useEffect(() => {
    if (!first.current || index < 0) return;
    const target = document.getElementById('mw-' + first.current);
    if (target) {
      target.scrollIntoView({ block: 'center' });
      target.focus({ preventScroll: true });
      first.current = null;
    }
  }, [index]);
  // Keep the contributing list nonempty when just two lots have bids or a USD price.
  const cards = lots.length >= 3 && !!lots[0].image && !!lots[1].image &&
    lots.slice(0,3).every(l => 'ticks' in l ? l.ticks.length > 0 : l.usd != null);
  const start = cards && rows[0] === lots[0] ? 2 : 0;
  const render = (lot: Lot, tile: boolean) => <Auction key={lot.event} lot={lot} tile={tile} cut={period.cut}
    hasWindow={hasWindow} open={lot.event === selected} onToggle={() => change({show: tile && !start ? null : scope,lot: selected === lot.event ? null : lot.event})} />;
  const leaders = total && 'pairBids' in total ? total.pairBids : null;
  return <section className="mw-auctions" aria-label="Supporting auctions">
    {cards && <div className="mw-opening">
      <Text role="label">{lens === 'bids' ? 'Most bids' : 'Highest confirmed USD sales'} · {periodLabel(period,lens)}</Text>
      <div className="mw-columns">{lots.slice(0,2).map(l => render(l,true))}</div>
      {total && 'bids' in total && leaders != null && leaders > 0 && <Text role="body">
        These two drew {number(leaders)} of {number(total.bids)} bids{total.make ? ' on ' + total.make + ' vehicles' : ''}.
      </Text>}
      {index >= 0 && index < start && <Details lot={lots[index]} cut={period.cut} hasWindow={hasWindow} />}
    </div>}
    <div className="mw-rest">
    <div id="weekend-auctions" className="mw-anchor" tabIndex={-1}>
      <Text role="entity" as="h2">Auctions · {periodLabel(period, lens)}</Text>
    </div>
    {total ? <>
      <Text role="body">{'active' in total
        ? hasWindow && total.logged ? number(total.active) + ' of ' + number(total.lots) + ' vehicles drew recorded bids. Each mark is one bid, from Friday to Sunday.'
          : 'Nuke recorded no timed bids in this window. These are the eligible vehicles.'
        : number(total.sold) + ' sold · ' + number(total.unsold) + ' unsold · ' + number(total.unknown) + ' unknown'}</Text>
      <Text role="caption">{start > 0 ? 'The first two are pictured above. ' : ''}Select a vehicle for its record.</Text>
    </> : <Text role="body">No eligible auctions for this selection.</Text>}
    {selected && index === -1 && <Text role="body" as="p">The linked auction isn’t in this selection.</Text>}
    {options.length > 0 && <div className="mw-makes" role="group" aria-label="Filter auctions">
      {[{id:null, label:'All', count:lots.length},...options].map(option =>
        <button key={option.id ?? 'all'} className="mw-control" type="button" aria-pressed={option.id === scope}
          onClick={() => change({show:option.id,lot:null})}>
          <Text role="label">{option.label} · {number(option.count)}</Text>
        </button>)}
    </div>}
    {rows.slice(start,visible).map(lot => <div key={lot.event} className="mw-row">
      {render(lot,false)}
      {selected === lot.event && <Details lot={lot} cut={period.cut} hasWindow={hasWindow} />}
    </div>)}
    {rows.length > visible && <button className="mw-control" type="button" onClick={() => setLimit(visible+32)}>
      <Text role="measure" dense>More auctions · {visible} of {rows.length}</Text>
    </button>}
    </div>
  </section>;
}

function Reading({ story, params, change, against }: { story: Story; params: URLSearchParams; change: Change; against: 'prior' | 'year' }) {
  const make = params.get('brand') || null;
  const sales = story.view === 'sales';
  const side: Side = params.get('side') === against ? against : 'current';
  const makes = [...new Set(story.totals.map(t => t.make).filter((x): x is string => !!x))].sort();
  const total = (key: Side) => story.totals.find(t => t.make === make && t.key === key);
  const left = total(against), right = total('current');
  const [title, summary] = intro(story,left,right);
  const get = (key: Side) => story.periods.find(p => p.key === key)!;
  const choose = (brand: string | null) => change({ brand, side: null, lot: null });
  const featured = ['Ferrari','Porsche'].filter(m => makes.includes(m));
  return <>
    <div className="mw-makes" role="group" aria-label="Vehicle make">
      {[null, ...featured].map(m => <button key={m || 'all'} className="mw-control" type="button"
        aria-pressed={m === make} onClick={() => choose(m)}><Text role="label">{m ?? 'All makes'}</Text></button>)}
      <label className="mw-select">
        <Text role="label">{make && !featured.includes(make) ? make : 'More'} ▾</Text>
        <select aria-label="Choose make" value={make ?? ''} onChange={e => choose(e.target.value || null)}>
          <option value="">All makes</option>
          {makes.map(m => <option key={m} value={m}>{m}</option>)}
        </select>
      </label>
    </div>
    <div className="mw-layout">
      <div className="mw-reading">
        <header className="mw-lead">
          <Text role="figure" as="h1" aria-live="polite">{title}</Text>
          {summary && <Text role="body" as="p">{summary}</Text>}
          {!sales && !make ? <Board story={story} /> :
            <LeadComparison story={story} periods={[get(against),get('current')]} rows={[left,right]} side={side}
              select={key => change({side:key,lot:null})} />}
        </header>
        <div className="mw-comparison">
        <Text role="body" as="p">{sales
          ? 'By recorded closing date. Later deals can count as sold.'
          : make ? 'Both windows end Sunday at 10:15 AM Pacific.'
            : '48 hours ending Sunday at 10:15 AM Pacific. Vehicles due to close Monday through Thursday.'}</Text>
        <div className="mw-columns" role="group" aria-label="Show auctions from">
          {[get(against),get('current')].map(p => <button type="button" key={p.key} className="mw-control"
            aria-pressed={side===p.key} onClick={() => change({side:p.key,lot:null})}>
            <Text role="measure" dense>{periodLabel(p,story.view)}</Text>{side===p.key && <Check size={16}/>}
          </button>)}
        </div>
        <Comparison left={left} right={right} story={story} periods={[get(against),get('current')]}
          inspect={params.get('inspect')} change={change} />
        {!sales && !make && left && right && hasPosts(story,'current') && hasPosts(story,'prior') && <div className="mw-explanation">
          <Text role="body">Two weekends can’t establish a seasonal pattern. See how sales compared on the same dates last year.</Text>
          <button type="button" onClick={e => {
            const start = e.currentTarget.closest('article');
            change({measure:'sales',compare:'year',side:null,lot:null});
            start?.focus({preventScroll:true});
            start?.scrollIntoView?.({block:'start'});
          }}><Text role="measure" dense>Compare sales a year apart</Text><ArrowRight size={16}/></button>
        </div>}
        <Method story={story} left={left} right={right} />
        </div>
      </div>
      <Auctions hasWindow={hasPosts(story,side)} filter={params.get('show')} key={[story.source,story.sunday,story.view,side,make,params.get('show')].join('/')} lots={story.lots.filter(l => l.key === side && (!make || l.make === make))}
        period={get(side)} lens={story.view} total={total(side)} selected={params.get('lot')} change={change} />
    </div>
  </>;
}

// Share the reader's selection, with no tracking parameters or account details.
function selection(story: Story, params: URLSearchParams, against: 'prior' | 'year') {
  const link = new URL('/',window.location.origin);
  link.search = new URLSearchParams({tab:'market',view:'weekend',week:story.sunday,measure:story.view}).toString();
  const make = story.totals.find(t => t.make === params.get('brand'))?.make ?? null;
  const side = params.get('side') === against ? against : 'current';
  const total = (key: Side) => story.totals.find(t => t.make === make && t.key === key);
  const timed = hasPosts(story,side);
  const filter = lotFilters(total(side),timed).find(f => f.id === params.get('show'))?.id ?? null;
  const lot = story.lots.find(l => l.key === side && l.event === params.get('lot') &&
    (!make || make === l.make) && inFilter(l,filter));
  const inspect = params.get('inspect');
  if (story.source !== 'bat') link.searchParams.set('house',story.source);
  if (make) link.searchParams.set('brand',make);
  if (against === 'year') link.searchParams.set('compare',against);
  if (side !== 'current') link.searchParams.set('side',side);
  if (filter) link.searchParams.set('show',filter);
  if (lot) link.searchParams.set('lot',lot.event);
  if (inspect?.endsWith('-' + side) && /^(lots|people|activeShare|perLot|bids|sold|volume)-(prior|year|current)$/.test(inspect)) {
    link.searchParams.set('inspect',inspect);
  }
  const title = [make,houses[story.source],dateLabel(story.sunday,true),'Nuke'].filter(Boolean).join(' · ');
  const [headline,summary] = intro(story,total(against),total('current'));
  const context = make && !headline.startsWith(make + ' ') ? make + ' · ' : '';
  const period = story.periods.find(p => p.key === side)!;
  const text = lot
    ? [lotName(lot),periodLabel(period,story.view),timed ? lotNote(lot) : 'No timed data this weekend'].join(' · ')
    : context + headline + (summary ? ' ' + summary : '');
  return {title,text,url:link.href};
}

export default function MarketWeekend() {
  const [params,setParams] = useSearchParams();
  const sunday = params.get('week') ?? christmas;
  const source: House = params.get('house') === 'cars_and_bids' ? 'cars_and_bids' : 'bat';
  const lens: Lens = params.get('measure') === 'sales' ? 'sales' : 'bids';
  const against = lens === 'sales' && params.get('compare') === 'year' ? 'year' : 'prior';
  const requestView = lens === 'sales' ? 'sales_' + against : 'bids';
  const latest = latestSunday(new Date());
  const valid = isWeek(sunday) && sunday <= latest;
  const [copy,setCopy] = useState<'copied'|'select'|null>(null);
  const {data,isError,refetch} = useQuery({
    queryKey: ['market_weekend_read',sunday,source,requestView],
    queryFn: async ({signal}) => {
      const {data, error} = await supabase.rpc('market_weekend_read', {p_sunday:sunday, p_source:source, p_view:requestView}).abortSignal(signal);
      if (error) throw error;
      return decodeWeekend(data,sunday,lens,source,against);
    },
    enabled: valid, staleTime: 120_000, retry: 1, refetchOnWindowFocus: false,
  });
  const preview = useQuery({
    queryKey: ['market_weekend_read',sunday,source,'board'],
    queryFn: async ({signal}) => {
      const {data,error} = await supabase.rpc('market_weekend_read',{p_sunday:sunday,p_source:source,p_view:'board'}).abortSignal(signal);
      if (error) throw error;
      return previewBoard(data,sunday,source);
    },
    enabled: valid && !data && lens === 'bids' && !params.get('brand'), retry: false, staleTime: 120_000,
  });
  const change: Change = (edits) => {
    const next = new URLSearchParams(params);
    if (!('inspect' in edits) && (!('lot' in edits) || edits.lot == null || 'side' in edits)) next.delete('inspect');
    if (!('show' in edits) && Object.keys(edits).some(k => k !== 'lot')) next.delete('show');
    for (const [key,value] of Object.entries(edits)) {
      if (value == null) next.delete(key);
      else next.set(key,value);
    }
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
    <div className="mw-between mw-tools">
      <PrefetchLink to="/?tab=market"><ArrowLeft size={16}/><Text role="label">Market</Text></PrefetchLink>
      <label className="mw-select">
        <Text role="measure" as="strong">{houses[source]} ▾</Text>
        <select aria-label="Auction house" value={source} onChange={e => change({house:e.target.value,brand:null,lot:null,side:null})}>
          {Object.entries(houses).map(([key,name]) => <option key={key} value={key}>{name}</option>)}
        </select>
      </label>
      <button type="button" className={copy==='copied' ? 'mw-control copied' : 'mw-control'} onClick={share}
        disabled={!valid || !data} aria-label={action}>
        {sheet ? <Share size={16}/> : <Link2 size={16}/>}<Text role="label">{action}</Text>
      </button>
    </div>
    {copy === 'select' && data && <input readOnly aria-label="Comparison link" value={selection(data,params,against).url} onFocus={e => e.currentTarget.select()} />}
    <div className="mw-navigation">
      <div className="mw-dates">
        <button type="button" aria-label="Previous weekend" disabled={!valid || sunday<'2000-01-09'} onClick={() => week(shift(sunday,-7))}><ChevronLeft size={18}/></button>
        <Text role="measure">{valid ? dateLabel(sunday,true) : 'Unknown weekend'}</Text>
        <button type="button" aria-label="Next weekend" disabled={!valid || sunday>=latest} onClick={() => week(shift(sunday,7))}><ChevronRight size={18}/></button>
        {sunday !== latest || sunday !== christmas ? <button type="button" className="mw-control" onClick={() => week(sunday===christmas ? latest : christmas)}>
          <Text role="label">{sunday===christmas ? 'Latest' : 'Christmas'}</Text>
        </button> : null}
      </div>
      <div className="mw-columns" role="group" aria-label="Compare">
        {(['bids','sales'] as const).map(m => <button type="button" key={m} aria-pressed={m === lens}
          className="mw-control" onClick={() => change({measure:m, lot:null, side:null, compare:null})}>
          <Text role="label">{m === 'bids' ? 'Bidding' : 'Sales'}</Text>
        </button>)}
      </div>
    </div>
    {valid && lens === 'sales' && <div className="mw-columns" role="group" aria-label="Compare sales with">
      {(['prior','year'] as const).map(k => <button type="button" className="mw-control" key={k}
        aria-pressed={against===k} onClick={() => change({compare:k,side:null,lot:null})}>
        <Text role="label">{k === 'prior' ? 'Prior week' : 'Year earlier'}</Text></button>)}
    </div>}
    {!valid ? <Text role="body" as="p">Choose a completed Sunday.</Text> :
      data ? <Reading story={data} params={params} change={change} against={against}/> :
        <>
        {lens === 'bids' && !params.get('brand') && preview.data && <Board story={{board:preview.data,source}} />}
        {isError ? <div role="alert" className="mw-between">
          <Text role="body">The weekend records didn’t load.</Text>
          <button type="button" className="mw-control" onClick={() => refetch()}><Text role="label">Try again</Text></button>
        </div> : <div role="status"><Text role="body">Reading the two weeks…</Text></div>}
        </>}
  </article>;
}
