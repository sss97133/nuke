import { lazy, Suspense, useMemo } from 'react';
import { useInfiniteQuery, useQuery } from '@tanstack/react-query';
import { ChevronLeft, LayoutGrid, Map as MapIcon, ChevronDown } from 'lucide-react';
import { useSearchParams } from 'react-router-dom';
import { usePageTitle } from '../../../hooks/usePageTitle';
import { useSavedVehiclesOnPage } from '../../../hooks/useSavedVehiclesOnPage';
import { supabase } from '../../../lib/supabase';
import Link from '../../PrefetchLink';
import { SearchControls } from './SearchControls';
import { ListingCard } from './ListingCard';
import {
  type Criteria, type Preset, type Listing, criteria, validation, price, queryFor,
  presetSlug, asParams, admitted, distinctPages, runningCars, sources,
} from './criteria';
import './classified-search.css';

const ListingAtlas = lazy(() => import('./ListingAtlas'));

export default function ClassifiedSearch() {
  usePageTitle('Cars for sale');
  const saved = useQuery({
    queryKey: ['vehicle-saved-search',presetSlug],
    staleTime: 300000, retry: 1,
    queryFn: async ({signal}) => {
      const result = await supabase.from('vehicle_saved_searches')
        .select('price_min,price_max,sources,year_min,year_max,require_running,exclude_needs_work,query_text')
        .eq('slug',presetSlug).abortSignal(signal).single();
      const p = result.data as Preset | null;
      if (result.error || !p?.sources?.length || !p.sources.every(name => sources.includes(name))) throw Error('Preset unavailable');
      return p;
    },
  });
  return <main className="cb-search">
    <nav><Link to="/search"><ChevronLeft size={17} aria-hidden />Search</Link><span>Cars for sale</span></nav>
    {saved.isPending ? <p role="status">Opening the saved search…</p> : saved.isError
      ? <div className="cb-notice" role="alert">Couldn’t open this saved search. <button onClick={() => void saved.refetch()}>Try again</button></div>
      : <Results saved={saved.data}/>}
  </main>;
}

function Results({saved}: {saved: Preset}) {
  const [params, setParams] = useSearchParams();
  const map = params.get('view') === 'map';
  const c = criteria(params,saved);
  const error = validation(c);
  const set = (patch: Partial<Criteria>, showMap = map) => setParams(asParams({...c,...patch},showMap));
  const reset = criteria(new URL(runningCars, 'https://nuke.ag').searchParams,saved);
  const key = asParams(c,false).toString();
  const page = useInfiniteQuery({
    queryKey:['verified-classified-search',key],
    initialPageParam:{offset:0, asOf:0},
    enabled:!error, staleTime:60000, retry:0, refetchOnWindowFocus:false,
    queryFn: async ({signal,pageParam}) => {
      // Keep the posting window stable between pages. Refresh it on a fresh query.
      const asOf = pageParam.asOf || Date.now();
      const {data,error} = await supabase.rpc('search_vehicles_in_band',queryFor(c,pageParam.offset,asOf)).abortSignal(signal);
      if (error) throw Error(error.message);
      return { rows:admitted(data as Listing[],c), asOf };
    },
    getNextPageParam: ({rows,asOf},_pages,{offset}) => rows.length && rows[0].total_count > offset + rows.length
      ? { offset: offset + rows.length, asOf } : undefined,
  });
  const rows = useMemo(() => distinctPages(page.data?.pages.map(p => p.rows) ?? []),[page.data]);
  const total = Number(rows[0]?.total_count ?? 0);
  const favorites = useSavedVehiclesOnPage(rows.map(item => item.vehicle_id));
  const years = c.from && c.through ? (c.from === c.through ? c.from : c.from + '–' + c.through)
    : c.from ? 'From ' + c.from : c.through ? 'Through ' + c.through : 'All years';
  const tags = [c.words,c.state,years,c.condition === 'driving' ? 'Running and driving' : c.condition === 'running' ? 'Running' : 'Any condition',
    c.source !== 'both' && (c.source === 'craigslist' ? 'Craigslist' : 'Facebook'),
    c.days && (c.days === 1 ? 'Last 24 hours' : 'Last ' + c.days + ' days'),c.photos && 'With photos',!c.excludeWork && 'Repairs included'];
  return <>
    <div className="cb-header">
      <div><h1>{error ? 'Cars for sale' : c.min === c.max ? price(c.min) : price(c.min) + '–' + price(c.max)}</h1>
        <p>{tags.filter(Boolean).join(' · ')}</p>
      </div>
      <SearchControls current={c} reset={reset} onApply={x => set(x)}/>
    </div>
    <div className="cb-tools">
      <div className="cb-toggle" role="group" aria-label="Listing view">
        <button aria-pressed={!map} onClick={() => set({},false)}><LayoutGrid size={15} />Cars</button>
        <button aria-pressed={map} onClick={() => set({},true)}><MapIcon size={15} />Map</button>
      </div>
      <div className="cb-sort">
        <select aria-label="Sort listings" value={c.sort} onChange={e => set({sort:e.target.value as Criteria['sort']})}>
          <option value="rank">Top matches</option><option value="newest">Newest posted</option><option value="lowest">Lowest price</option>
        </select><ChevronDown size={16} aria-hidden/>
      </div>
    </div>
    {error ? <div role="alert" className="cb-notice">{error} <button onClick={() => set(reset)}>Reset filters</button></div>
      : page.isPending ? <div className="cb-loading" role="status">Checking prices and listing details…</div>
      : page.isError && !rows.length ? <div className="cb-notice" role="alert">Couldn’t verify these listings. <button onClick={() => void page.refetch()}>Retry</button></div>
      : !total ? <div className="cb-notice" role="status"><h2>No matching listings</h2>
          <p>Try a wider price range, more years or a different condition.</p>
          <button onClick={() => set(reset)}>Reset filters</button></div> : <>
        <details className="cb-count">
          <summary><strong aria-live="polite">{total.toLocaleString('en-US')} {total === 1 ? 'listing' : 'listings'}</strong>
            <span>How these qualify <ChevronDown size={14} /></span></summary>
          <p>Each asking price matches an active ad in Nuke’s latest records. The same ad counts once. One vehicle may have several ads.
            {c.condition !== 'any' && ' Quotes come from the recorded title or ad text. Confirm condition and availability with the seller.'}
            {c.excludeWork && ' The repair filter catches common phrases and can miss problems.'}</p>
          <p>Posted is the seller’s listing date when recorded. Seen is Nuke’s latest recorded sighting.
            {map && ' Map positions are approximate. Only loaded listings appear on the map.'}</p>
        </details>
        {map && <Suspense fallback={<p role="status">Opening the map…</p>}>
          <ListingAtlas rows={rows} total={total} state={c.state} onState={state => set({state})}/>
        </Suspense>}
        <div className="cb-grid">
          {rows.map((row,i) => <ListingCard key={row.listing_event_id} row={row} first={i===0}
            saved={favorites.data?.includes(row.vehicle_id)}/>)}
        </div>
        {page.isFetchNextPageError && <p role="alert">Couldn’t load the next set of listings.</p>}
        {page.hasNextPage && <button className="cb-more" disabled={page.isFetchingNextPage} onClick={() => void page.fetchNextPage()}>
          {page.isFetchingNextPage ? 'Checking listings…' : 'Load more · ' + rows.length + ' of ' + total}</button>}
      </>}
  </>;
}
