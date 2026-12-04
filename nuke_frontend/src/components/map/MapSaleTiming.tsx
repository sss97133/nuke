import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { supabase } from '../../lib/supabase';

type Metric = 'listings' | 'sold_share' | 'hammer' | 'days';
type Filters = Record<string, string | number | boolean | null | undefined>;
type Bucket = { bucket: number; listings: number; sold: number; known: number; priced: number; timed: number;
  sold_share: number | null; hammer: number | null; days: number | null };
type RecordRow = { id: string; title: string; source: string; listing_url: string; posted_at: string | null;
  group_day: string | null; outcome: string | null; hammer_usd: number | null; days_to_sale: number | null };
type Response = { status: 'ready'; buckets: Bucket[]; sources: string[]; records: RecordRow[]; snapshot: string;
  next_offset: number | null; total: number; as_of?: string | null } | { status: 'narrow_search' | 'changed' | 'indexing' };

const metrics: Record<Metric, string> = {
  listings: 'Listings', sold_share: 'Share sold', hammer: 'Median hammer (USD)', days: 'Median days to sale',
};
const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const usd = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', maximumFractionDigits: 0 });
const number = new Intl.NumberFormat(undefined, { maximumFractionDigits: 1 });
const utcDateTime = new Intl.DateTimeFormat('en-US', {
  year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit',
  timeZone: 'UTC', timeZoneName: 'short', hourCycle: 'h23',
});

function support(row: Bucket, metric: Metric) {
  return { listings: row.listings, sold_share: row.known, hammer: row.priced, days: row.timed }[metric];
}

function format(value: number | null, metric: Metric) {
  if (value == null) return '—';
  if (metric === 'sold_share') return number.format(value) + '%';
  if (metric === 'hammer') return usd.format(value);
  return number.format(value);
}

function Comparison({ filterJSON }: { filterJSON: string }) {
  const [clock, setClock] = useState('posted');
  const [grain, setGrain] = useState('weekday');
  const [metric, setMetric] = useState<Metric>('listings');
  const [source, setSource] = useState('');
  const [bucket, setBucket] = useState<number | null>(null);
  const [page, setPage] = useState({ offset: 0, snapshot: '' });
  const [retry, setRetry] = useState(0);
  const [reply, setReply] = useState<Response | null>(null);
  const [failed, setFailed] = useState(false);
  const names = grain === 'weekday' ? weekdays : months;

  function resetPage() { setPage({ offset: 0, snapshot: '' }); setReply(null); setFailed(false); }
  useEffect(() => {
    const controller = new AbortController();
    setFailed(false);
    setReply(null);
    void (async () => {
      try {
        const { data, error } = await supabase.rpc('map_sale_timing', {
          p_query: JSON.parse(filterJSON), p_grain: grain, p_clock: clock, p_source: source || null, p_metric: metric,
          p_bucket: bucket, p_offset: page.offset, p_snapshot: page.snapshot || null,
        }).abortSignal(controller.signal);
        if (controller.signal.aborted) return;
        if (error || !data) throw new Error('Sale timing unavailable');
        setReply(data as Response);
      } catch { if (!controller.signal.aborted) setFailed(true); }
    })();
    return () => controller.abort();
  }, [filterJSON, clock, grain, source, bucket, metric, page, retry]);

  const ready = reply?.status === 'ready' ? reply : null;
  const asOf = ready?.as_of && Number.isFinite(Date.parse(ready.as_of)) ? ready.as_of : null;
  const max = Math.max(1, ...(ready?.buckets.map(row => row[metric] ?? 0) ?? []));
  return <section aria-label="Sale timing comparison">
    <p>Compare dates in UTC. Share sold uses known sale and no-sale outcomes. Prices use recorded USD hammer amounts.</p>
    <div className="lm-timing-controls">
      <label>Date <select value={clock} onChange={e => { setClock(e.target.value); setBucket(null); resetPage(); }}>
        <option value="posted">Seller posted</option><option value="result">Reported close</option></select></label>
      <label>Group by <select value={grain} onChange={e => { setGrain(e.target.value); setBucket(null); resetPage(); }}>
        <option value="weekday">Weekday</option><option value="month">Month</option></select></label>
      <label>Measure <select value={metric} onChange={e => { setMetric(e.target.value as Metric); setBucket(null); resetPage(); }}>
        {Object.entries(metrics).map(([id, label]) => <option key={id} value={id}>{label}</option>)}</select></label>
      {((ready?.sources.length ?? 0) > 1 || source) && <label>Source <select value={source}
        onChange={e => { setSource(e.target.value); setBucket(null); resetPage(); }}>
        <option value="">All sources</option>{(ready?.sources ?? [source]).map(s => <option key={s}>{s}</option>)}</select></label>}
    </div>
    {failed && <p role="alert">Sale timing could not load. <button onClick={() => setRetry(r => r + 1)}>Retry</button></p>}
    {!failed && !reply && <p role="status">Reading outcomes…</p>}
    {reply?.status === 'narrow_search' && <p>Narrow the map by place, year or posting dates to compare up to 2,000 listings.</p>}
    {reply?.status === 'indexing' && <p>Listing coverage is updating. <button onClick={() => setRetry(r => r + 1)}>Refresh</button></p>}
    {reply?.status === 'changed' && <p>The matching records changed. <button onClick={resetPage}>Reload results</button></p>}
    {ready && <>
      <p>{ready.total.toLocaleString()} matching {ready.total === 1 ? 'listing' : 'listings'} · {metrics[metric]}<br />
        <small>{asOf ? <>Calculated <time dateTime={asOf}>{utcDateTime.format(new Date(asOf))}</time></> : 'Calculation time unrecorded'}</small>
      </p>
      {ready.total > 0 && <table className="lm-timing-table"><thead>
        <tr><th scope="col">{clock === 'posted' ? 'Posted' : 'Closed'}</th><th scope="col">{metrics[metric]}</th><th scope="col">Records</th></tr>
      </thead><tbody>{ready.buckets.map(row => {
        const value = row[metric], label = names[row.bucket - 1] || 'Date unknown', count = support(row, metric);
        return <tr key={row.bucket}><th scope="row">{label}</th>
          <td>{value != null && <meter aria-hidden="true" min={0} max={max} value={value} />}
            {format(value, metric)}</td>
          <td>{count > 0 ? <button aria-label={label + ', open ' + count + (count===1 ? ' record' : ' records')} onClick={() => { setBucket(row.bucket); resetPage(); }}>
            {count.toLocaleString()}</button> : '0'}</td></tr>;
      })}</tbody></table>}
      {bucket !== null && <div>
        <h4>{names[bucket - 1] || 'Date unknown'} · {metrics[metric]}</h4>
        {ready.records.map(row => <p key={row.id}>
          <Link to={'/vehicle/' + row.id}>{row.title || 'Vehicle record'}</Link><br />
          {row.group_day ?? 'Date unknown'} · {row.outcome ?? 'Outcome unknown'}
          {metric === 'hammer' && ' · ' + format(row.hammer_usd, metric)}
          {metric === 'days' && ' · ' + format(row.days_to_sale, metric) + ' days'}<br />
          {/^https?:\/\//i.test(row.listing_url) && <a href={row.listing_url} target="_blank" rel="noreferrer">Original listing · {row.source}</a>}
        </p>)}
        {page.offset > 0 && <button onClick={() => setPage({ offset: Math.max(0, page.offset - 20), snapshot: ready.snapshot })}>Previous</button>}
        {ready.next_offset !== null && <button onClick={() => setPage({ offset: ready.next_offset!, snapshot: ready.snapshot })}>Next records</button>}
      </div>}
    </>}
  </section>;
}

export function MapSaleTiming({ query }: { query: Filters }) {
  const [open, setOpen] = useState(false);
  const entries = Object.entries(query).filter(([k,v]) => v != null && !['p_limit','p_offset'].includes(k));
  const filterJSON = JSON.stringify(Object.fromEntries(entries.sort(([a],[b]) => a.localeCompare(b))));
  return <details onToggle={e => setOpen(e.currentTarget.open)}>
    <summary>Sale timing</summary>
    {open && <Comparison key={filterJSON} filterJSON={filterJSON} />}
  </details>;
}
