import { Fragment, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Link } from 'react-router-dom';
import { VehicleIdentity } from '../../components/common/MakeIdentity';
import { Text } from '../../kit';
import { readAskBoard, type AskRow } from './useAskBoard';
import { sourceLink, sourceName } from './useCapturedListings';
import { listingAgeLabel, listingFacts, tidyName } from './listingLabels';
import { currentLead, rankFinds, subject } from './finds';
import { useFindsHistory, useNoteLook } from './useFinds';
import './MarketFinds.css';

const dollars = (value: number) => '$' + value.toLocaleString('en-US');
const age = (time: string, now: number) => {
  const minutes = Math.max(0, Math.floor((now - Date.parse(time)) / 60000));
  return minutes >= 60 ? Math.floor(minutes / 60) + 'h ago' : minutes ? minutes + 'm ago' : 'just now';
};

export default function MarketFinds({ feedGrid = false }: { feedGrid?: boolean }) {
  const history = useFindsHistory();
  if (!history.ready) return null;
  return <Picks key={history.key + String(history.privateEbay) + String(feedGrid)} history={history} feedGrid={feedGrid} />;
}

function Picks({ history, feedGrid }: { history: ReturnType<typeof useFindsHistory>; feedGrid: boolean }) {
  const { privateEbay, looks } = history;
  const note = useNoteLook();
  const [now, setNow] = useState(Date.now);
  const [failed, setFailed] = useState<Set<string>>(() => new Set());
  const [open, setOpen] = useState<{ id: string; slot: number } | null>(null);
  const strip = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    if (!open) return;
    // On rotation a three-column grid becomes a horizontal strip. Keep the
    // price explanation next to its selected card without moving the page.
    const element = strip.current;
    if (!element) return;
    const reveal = () => {
      const current = element.querySelector<HTMLElement>('button[aria-expanded=true]');
      if (!current || element.scrollWidth <= element.clientWidth) return;
      element.scrollLeft += current.getBoundingClientRect().left - element.getBoundingClientRect().left;
    };
    reveal();
    if (typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(reveal);
    observer.observe(element);
    return () => observer.disconnect();
  }, [open]);
  const query = useQuery({
    queryKey: ['live-ask-finds', history.key, privateEbay],
    queryFn: ({ signal }) => readAskBoard({ lowAsk: true, privateEbay, hours: 72,
      tier: null, sort: 'newest', band: false, point: null, radius: null }, 0, signal),
    staleTime: 120_000, refetchInterval: 300_000, retry: false,
  });
  useEffect(() => {
    const clock = window.setInterval(() => setNow(Date.now()), 30_000);
    return () => window.clearInterval(clock);
  }, []);
  const board = query.data;
  if (query.isPending) return <div className="market-finds market-finds--loading" aria-busy="true">
    <Text role="caption">Comparing recent asks…</Text>
  </div>;
  if (!board || query.isError) return privateEbay || looks.length ? (
    <section className="market-finds" aria-label="Market finds">
      <Text role="caption">{privateEbay ? 'Private eBay comparison unavailable.' : 'Recent comparisons unavailable.'}</Text>
      <button type="button" onClick={() => query.refetch()}><Text role="label">Retry</Text></button>
      {privateEbay && <button type="button" onClick={() => history.setPrivateEbay(false)}><Text role="label">All sellers</Text></button>}
      {!!looks.length && <button type="button" onClick={history.forget}><Text role="label">Reset picks</Text></button>}
    </section>
  ) : null;
  const at = Math.max(now, Date.now(), query.dataUpdatedAt, Date.parse(board.as_of) || 0);
  const pool = board.rows.filter(r => !failed.has(r.image ?? '') && currentLead(r, at) && sourceLink(r.source, r.url)
    && (!privateEbay || (r.source === 'ebay_motors' && r.seller_type === 'private seller')));
  const inspecting = pool.find(r => r.event_id === open?.id);
  // Feed can lead with two rows from the same confirmed response. Keep
  // both the inventory cursor and the Market overview independent of it.
  const places = feedGrid ? 6 : 3;
  const picks = rankFinds(pool.filter(r => !inspecting || r.vehicle_id !== inspecting.vehicle_id), looks, at, places - Number(!!inspecting))
    .map(({ row, reason }) => ({ row, reason }));
  // Keep the open example exactly where it was while the other slots
  // learn from it. Don't keep an expired listing alive for this.
  if (inspecting && open) picks.splice(open.slot, 0, { row: inspecting, reason: null });
  if (!picks.length && !looks.length && !privateEbay) return null;
  const listings = '/?tab=market&collection=listings&window=72' + (privateEbay ? '&seller=ebay-private' : '');
  return <section className={feedGrid ? 'market-finds market-finds--grid' : 'market-finds'} aria-label="Market finds">
    <div className="market-finds__heading">
      <Text role="label">Low asks</Text>
      <Text role="caption">{board.matching.toLocaleString()} of {board.population.asks.toLocaleString()} arrivals · 3 days</Text>
      <Link to={listings}><Text role="label">{privateEbay ? 'Private eBay ads' : 'Classifieds'} ›</Text></Link>
    </div>
    {!!picks.length && <div ref={strip} className="market-finds__strip">
      {picks.map(({ row, reason }, slot) => {
        const asks = row.position!.asked!, below = asks.at_or_below!;
        const label = [row.year, row.make, tidyName(row.model)].join(' ');
        const risk = listingFacts(row).title || (row.odometer && 'Odometer ' + row.odometer.replaceAll('_', ' '));
        const seller = row.seller_type === 'private seller' ? 'Private' : row.seller_type === 'dealer' ? 'Dealer' : null;
        const source = [seller, sourceName(row.source), missingAdDetails(row) && 'No ad details'].filter(Boolean).join(' · ');
        return <Fragment key={row.event_id}>
          <article className="market-find">
            <button type="button" aria-label={'Compare ' + label} aria-expanded={inspecting === row}
              onClick={() => {
                if (inspecting === row) { setOpen(null); return; }
                setOpen({ id: row.event_id, slot });
                note(subject(row));
              }}>
              <img src={row.image!} width={148} height={104} alt="" decoding="async" loading={slot < 3 ? 'eager' : 'lazy'} referrerPolicy="no-referrer"
                onError={() => setFailed(prev => new Set(prev).add(row.image!))} />
              <span className="market-find__copy">
                <VehicleIdentity year={row.year} make={row.make!} model={tidyName(row.model)}
                  vehicleId={row.vehicle_id} compact scale="text" />
                <Text role="measure">{dollars(row.asking_price!)}</Text>
                <Text role="caption">{below === 0 ? 'Lowest of ' + (asks.n + 1) : 'Below ' + (asks.n - below) + ' of ' + asks.n} asks</Text>
                <Text role="caption">{source}</Text>
                {(risk || reason) && <Text role="caption">{risk || reason}</Text>}
              </span>
            </button>
          </article>
          {feedGrid && inspecting === row && <Comparison row={row} now={at} />}
        </Fragment>;
      })}
    </div>}
    {!feedGrid && inspecting && <Comparison row={inspecting} now={at} />}
    {!picks.length && <Text role="caption">No more comparable asks in this selection.</Text>}
    {(privateEbay || looks.length > 0) && <div className="market-finds__history">
      {looks.length > 0 && <>
        <Text role="caption">Based on recent opens in this tab</Text>
        <button type="button" onClick={() => { setOpen(null); history.forget(); if (strip.current) strip.current.scrollLeft = 0; }}><Text role="label">Reset picks</Text></button>
      </>}
      {privateEbay && <button type="button" onClick={() => history.setPrivateEbay(false)}><Text role="label">All sellers</Text></button>}
    </div>}
  </section>;
}

// A search sighting can be the best lead. A link to its ad does not mean
// this result has the observation from reading that individual listing.
function missingAdDetails(row: AskRow) {
  return row.source === 'craigslist' && !row.observation_id;
}

function Comparison({ row, now }: { row: AskRow; now: number }) {
  const p = row.position!, asks = p.asked!, sold = p.sold!;
  const terms = [row.seller_type && 'Declared ' + row.seller_type, row.title_status && 'title ' + row.title_status,
    listingFacts(row).miles || (row.odometer && 'odometer ' + row.odometer.replaceAll('_', ' ')), row.condition, row.region]
    .filter(Boolean).join(' · ');
  return <div className="market-find__proof" aria-label="Asking price comparison" role="group">
    <div>
      <Text role="label">{row.year} {p.family} · {dollars(row.asking_price!)} asking</Text>
      <Text role="body" as="div">{asks.n} other asks · {dollars(asks.p50!)} median</Text>
      <Text role="body" as="div">{sold.n} recorded sales · {dollars(sold.p50!)} median</Text>
      {sold.recency && <Text role="caption">{sold.recency.days_730} sales in the last two years</Text>}
    </div>
    <div>
      {missingAdDetails(row) && <Text role="body" as="div">No ad details linked. Check Craigslist for damage, missing parts and payment terms.</Text>}
      {terms && <Text role="body" as="div">{terms}</Text>}
      <Text role="caption" as="div">Below the lower quarter of both samples. Trim, mileage and repairs can explain the gap.</Text>
      <Text role="caption" as="div">{listingAgeLabel(row, now)}</Text>
      <Text role="caption" as="div">Observed {age(row.witnessed_at!, now)} · availability unverified</Text>
    </div>
    <div className="market-find__links">
      <Link to={'/vehicle/' + row.vehicle_id}><Text role="label">Vehicle history</Text></Link>
      <a href={sourceLink(row.source, row.url)!} target="_blank" rel="noopener noreferrer"><Text role="label">{sourceName(row.source)} ↗</Text></a>
    </div>
  </div>;
}
