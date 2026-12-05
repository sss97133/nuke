import { type ComponentProps, lazy, Suspense, useEffect, useMemo, useRef, useState } from 'react';
import { useLocation, useSearchParams } from 'react-router-dom';
import { PrefetchLink as Link } from '../PrefetchLink';
import { VehicleIdentity } from '../common/MakeIdentity';
import { platformName } from './oneMapService';
import { MapSaleTiming } from './MapSaleTiming';
import type { ListingSuggestions } from './listingSuggestions';
import { SaveVehicle } from './SaveVehicle';
import { useSavedVehiclesOnPage } from '../../hooks/useSavedVehiclesOnPage';
import {
  type CohortQuery,
  type ListingArea,
  type ListingCohort,
  listingPageSize,
  listingParams,
  listingQueryFromParams,
  type ListingVehicle,
  parseListingSearch,
  postedWindow,
  readListingCohort,
  states,
  withoutPlace,
} from './listingQuery';
import { useViewHistory } from '../../hooks/useViewHistory';
import { viewedMembers } from './listingQuery';
import StateOverview from './StateOverview';
import type { Camera } from './ListingCanvas';
import './map-listings.css';
const InteractiveCanvas = lazy(() => import('./ListingCanvas'));

function ListingCanvas(props: ComponentProps<typeof InteractiveCanvas>) {
  const [ready, setReady] = useState(false);
  // Let the controls paint and the cohort read start before importing the graphics bundle.
  useEffect(() => {
    let frame = requestAnimationFrame(() => {
      frame = requestAnimationFrame(() => setReady(true));
    });
    return () => cancelAnimationFrame(frame);
  }, []);
  return ready ? <InteractiveCanvas {...props} /> : null;
}

const num = (n: number) => n.toLocaleString('en-US');
const shortDate = (s: string | null) => s?.slice(0, 10);
function safeHttp(url: string | null): string | undefined {
  if (!url) return;
  try {
    const u = new URL(url);
    if (/^https?:$/.test(u.protocol)) return u.href;
  } catch { /* An unrecognized source stays text. */ }
}
function VehicleTile({ v, saved }: { v: ListingVehicle; saved?: boolean }) {
  const title = [v.year, v.make, v.model].filter(Boolean).join(' ') || 'Vehicle';
  const src = safeHttp(v.listing_url);
  const image = safeHttp(v.primary_image_url);
  const [failed, setFailed] = useState(false);
  const precision = [v.place_precision, v.place_basis].filter((s): s is string => !!s).map((s) =>
    s.replace(/_/g, ' ')
  ).join(' · ');
  return (
    <article className='lm-vehicle'>
      <Link to={'/vehicle/' + v.id} className='lm-photo' aria-label={'Open ' + title}>
        {image && !failed
          ? (
            <img
              src={image}
              alt={title}
              width='320'
              height='216'
              loading='lazy'
              decoding='async'
              onError={() => setFailed(true)}
            />
          )
          : <span>Photo unavailable</span>}
      </Link>
      <Link to={'/vehicle/' + v.id} className='lm-title' aria-label={title}>
        <VehicleIdentity make={v.make ?? ''} model={v.model ?? ''} year={v.year} compact scale='text' />
      </Link>
      <div className='lm-place' title={precision}>
        {[v.city, v.state || 'United States (state unrecorded)'].filter(Boolean).join(', ')}
        {v.place_precision && <small>· {v.place_precision.replace(/_/g, ' ')}</small>}
      </div>
      <div className='lm-clock'>
        {v.posted_at ? 'Posted ' + shortDate(v.posted_at) : 'Posting date unknown'}
        {!v.posted_at && v.observed_at ? ' · Observed ' + shortDate(v.observed_at) : ''}
      </div>
      {src
        ? <a className='lm-source' href={src} target='_blank' rel='noreferrer'>{platformName(v.source)} ↗</a>
        : <span className='lm-clock'>{platformName(v.source)}</span>}
      <SaveVehicle id={v.id} title={title} saved={saved} />
    </article>
  );
}
function restoreCamera(key: string): Camera | undefined {
  try {
    const data = JSON.parse(sessionStorage.getItem('map-listing-camera') ?? 'null');
    if (data?.key === key && [data.camera?.lng, data.camera?.lat, data.camera?.zoom].every(Number.isFinite)) {
      return data.camera;
    }
  } catch { /* Browser storage is optional. */ }
}
function SuggestedVehicles({ query, members }: { query: CohortQuery; members?: string[] }) {
  const [result, setResult] = useState<ListingSuggestions | null>();
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const favorites = useSavedVehiclesOnPage(result?.vehicles.map(v => v.id) ?? []);
  useEffect(() => {
    const ctl = new AbortController();
    import('./listingSuggestions')
      .then(({ readListingSuggestions }) => readListingSuggestions(query, ctl.signal, members))
      .then(value => { if (!ctl.signal.aborted) setResult(value); })
      .catch(() => { if (!ctl.signal.aborted) setFailed(true); });
    return () => ctl.abort();
  }, [query, members, attempt]);

  function retry() {
    setFailed(false);
    setAttempt(previous => previous + 1);
  }
  if (result === null) return null;
  return (
    <section className='lm-suggestions' aria-label='Suggested vehicles'>
      <h2>Suggested vehicles</h2>
      {failed && <p role='alert'>Suggestions could not load. <button onClick={retry}>Retry suggestions</button></p>}
      {!failed && !result && <p role='status'>Looking in other areas…</p>}
      {result && (
        <>
          <p>{result.scope} · Same vehicle and date filters</p>
          {favorites.isError && (
            <p role='alert'>Couldn’t read favorite status. <button onClick={() => favorites.refetch()}>Retry</button></p>
          )}
          <div className='lm-grid'>
            {result.vehicles.map(v => <VehicleTile key={v.id} v={v} saved={favorites.data?.includes(v.id)} />)}
          </div>
        </>
      )}
    </section>
  );
}

const dateString = (s: string) => s.slice(0, 10);
export default function MapListings() {
  const [params, setParams] = useSearchParams();
  const location = useLocation();
  const viewKey = location.key + location.search;
  const decoded = useMemo(() => {
    try {
      return { query: listingQueryFromParams(params), error: '' };
    } catch (e) {
      return { query: null, error: e instanceof Error ? e.message : 'Invalid map search.' };
    }
  }, [params]);
  const query = decoded.query;
  const { getHistory } = useViewHistory();
  const localMembers = useMemo(() => query?.p_viewed ? viewedMembers(query, getHistory()) : undefined, [query, getHistory]);
  const offset = Math.max(0, Number.parseInt(params.get('offset') ?? '', 10) || 0);
  const key = query && listingParams(query, offset).toString();
  const [receipt, setReceipt] = useState<{ key: string; data: ListingCohort } | null>(null);
  const [error, setError] = useState<{ key: string; message: string } | null>(null);
  const [attempt, setAttempt] = useState(0);
  const [search, setSearch] = useState('');
  const [searchError, setSearchError] = useState('');
  const [showFilters, setShowFilters] = useState(false);
  const [expanded, setExpanded] = useState(false);
  const [canvasPainted, setCanvasPainted] = useState(false);
  const data = key && receipt?.key === key ? receipt.data : null;
  const favorites = useSavedVehiclesOnPage(data?.vehicles.map(v => v.id) ?? []);
  const failure = decoded.error || (key && error?.key === key ? error.message : '');
  const queryRef = useRef(query);
  queryRef.current = query;
  const scroll = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const q = queryRef.current;
    if (!q || !key) return;
    const ctl = new AbortController();
    readListingCohort(q, offset, ctl.signal, localMembers ?? undefined, attempt > 0).then((data) => {
      if (!ctl.signal.aborted) {
        setReceipt({ key, data });
        setError(null);
      }
    })
      .catch((e) => {
        if (!ctl.signal.aborted) {
          setError({ key, message: e instanceof Error ? e.message : 'Map records are unavailable.' });
        }
      });
    return () => ctl.abort();
  }, [key, offset, attempt, localMembers]);
  const camera = useMemo(() => restoreCamera(viewKey), [viewKey]);
  const [lastCamera, setLastCamera] = useState<{ key: string; camera: Camera } | null>(null);
  const activityCamera = lastCamera?.key === viewKey ? lastCamera.camera : camera;
  useEffect(() => {
    if (!data || !scroll.current) return;
    try {
      const saved = JSON.parse(sessionStorage.getItem('map-listing-scroll') ?? 'null');
      scroll.current.scrollTop = saved?.key === viewKey ? saved.top : 0;
    } catch {
      scroll.current.scrollTop = 0;
    }
  }, [viewKey, data]);
  function apply(q: CohortQuery, page = 0) {
    setSearchError('');
    setSearch('');
    setShowFilters(false);
    setParams(listingParams(q, page));
  }
  function chooseArea(level: NonNullable<ListingCohort['area_level']>, area: ListingArea) {
    if (!query) return;
    const filters = withoutPlace(query);
    if (level === 'state') apply({ ...filters, p_state: area.key });
    if (level === 'county') apply({ ...filters, p_state: query.p_state, p_county: area.key });
    if (level === 'zip') apply({ ...filters, p_state: query.p_state, p_county: query.p_county, p_zip: area.key });
  }
  const q = query ?? {};
  const st = states.find((s) => s.code === q.p_state || s.name.toLowerCase() === q.p_state?.toLowerCase());
  const year = q.p_year_min === q.p_year_max
    ? q.p_year_min
    : [q.p_year_min, q.p_year_max].filter(Boolean).join('–');
  const place = q.p_zip
    ? 'ZIP ' + q.p_zip
    : q.p_city || (q.p_county ? 'County ' + q.p_county : st?.name ?? 'United States');
  const subset = q.p_county ? 'ZIP unrecorded' : q.p_state ? 'County unrecorded' : 'State unrecorded';
  function remove(...fields: (keyof CohortQuery)[]) {
    const next = { ...q };
    for (const f of fields) delete next[f];
    apply(next);
  }
  const activityParams = new URLSearchParams({ view: 'activity' });
  if (q.p_zip) activityParams.set('zip', q.p_zip);
  if (activityCamera) {
    activityParams.set('lng', String(activityCamera.lng));
    activityParams.set('lat', String(activityCamera.lat));
    activityParams.set('z', String(activityCamera.zoom));
  }
  return (
    <main className={expanded ? 'lm lm-expanded' : 'lm'} aria-label='Vehicle listing map'>
      <div className='lm-controls'>
        <form
          className='lm-find'
          onSubmit={(e) => {
            e.preventDefault();
            try {
              apply(parseListingSearch(search, q));
            } catch (err) {
              setSearchError((err as Error).message);
            }
          }}
        >
          <label htmlFor='listing-map-search'>Search map</label>
          <div>
            <input
              id='listing-map-search'
              autoComplete='off'
              type='search'
              placeholder='1975–76 GM trucks in Colorado'
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
            <button type='submit'>Search</button>
            <button type='button' aria-expanded={showFilters} onClick={() => setShowFilters(!showFilters)}>
              Filters
            </button>
          </div>
        </form>
        {searchError && <p role='alert'>{searchError}</p>}
        {showFilters && (
          <form
            className='lm-filters'
            key={key}
            onSubmit={(e) => {
              e.preventDefault();
              const f = new FormData(e.currentTarget);
              const state = String(f.get('state') || '');
              const next = state === q.p_state || (!state && !q.p_state)
                ? { ...q }
                : { ...withoutPlace(q), p_state: state || undefined };
              next.p_body = f.get('body') === 'truck' ? 'truck' : undefined;
              next.p_make = String(f.get('make') || '').trim() || undefined;
              next.p_year_min = Number(f.get('min')) || undefined;
              next.p_year_max = Number(f.get('max')) || undefined;
              if (next.p_year_min && next.p_year_max && next.p_year_min > next.p_year_max) {
                setSearchError('Enter the earlier model year first.');
                return;
              }
              const window = String(f.get('window'));
              if (window === 'last' || window === 'rolling') Object.assign(next, postedWindow(window));
              if (window === 'all') {
                delete next.p_posted_from;
                delete next.p_posted_before;
              }
              const viewed = String(f.get('viewed'));
              if (viewed === 'last' || viewed === 'rolling') {
                const dates = postedWindow(viewed);
                Object.assign(next, {
                  p_viewed: true,
                  p_viewed_from: dates.p_posted_from,
                  p_viewed_before: dates.p_posted_before,
                });
              } else if (viewed === 'all') {
                delete next.p_viewed;
                delete next.p_viewed_from;
                delete next.p_viewed_before;
              }
              apply(next);
            }}
          >
            <label>
              State<select name='state' defaultValue={st?.code ?? ''}>
                <option value=''>United States</option>
                {states.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
              </select>
            </label>
            <label>
              Body<select name='body' defaultValue={q.p_body ?? ''}>
                <option value=''>All vehicles</option>
                <option value='truck'>Trucks</option>
              </select>
            </label>
            <label>
              Make<input name='make' maxLength={100} defaultValue={q.p_make} placeholder='All makes' />
            </label>
            <label>
              Model years<span>
                <input
                  name='min'
                  aria-label='Earliest model year'
                  type='number'
                  min='1800'
                  max='2099'
                  defaultValue={q.p_year_min}
                  placeholder='From'
                />{' '}
                –{' '}
                <input
                  name='max'
                  aria-label='Latest model year'
                  type='number'
                  min='1800'
                  max='2099'
                  defaultValue={q.p_year_max}
                  placeholder='To'
                />
              </span>
            </label>
            <label>
              Posted<select name='window' defaultValue={q.p_posted_from || q.p_posted_before ? 'keep' : 'all'}>
                {(q.p_posted_from || q.p_posted_before) && <option value='keep'>Selected dates</option>}
                <option value='all'>Any date</option>
                <option value='last'>Last calendar week (UTC)</option>
                <option value='rolling'>Last 7 days (UTC)</option>
              </select>
            </label>
            <label>
              Viewed in this browser<select name='viewed' defaultValue={q.p_viewed ? 'keep' : 'all'}>
                {q.p_viewed && <option value='keep'>Selected history</option>}
                <option value='all'>Any vehicle</option>
                <option value='last'>Last calendar week (UTC)</option>
                <option value='rolling'>Last 7 days (UTC)</option>
              </select>
            </label>
            <button type='submit'>Apply</button>
          </form>
        )}
        <div className='lm-chips' aria-label='Applied filters'>
          {(q.p_state || q.p_zip || q.p_county) && (
            <button onClick={() => apply(withoutPlace(q))} aria-label='Return to United States'>
              United States ›
            </button>
          )}
          {q.p_state && (q.p_county || q.p_zip) && (
            <button onClick={() => apply({ ...withoutPlace(q), p_state: q.p_state })}>
              {st?.name ?? q.p_state} ›
            </button>
          )}
          <strong>{place}</strong>
          {!q.p_body && (
            <button aria-label='Show trucks' onClick={() => apply({ ...q, p_body: 'truck' })}>Trucks</button>
          )}
          {q.p_body && (
            <button aria-label='Remove trucks filter' onClick={() => remove('p_body')}>
              Trucks ×
            </button>
          )}
          {q.p_make && (
            <button aria-label='Remove make filter' onClick={() => remove('p_make')}>
              {q.p_make === 'GM' ? 'Chevrolet + GMC' : q.p_make} ×
            </button>
          )}
          {year && (
            <button aria-label='Remove model years' onClick={() => remove('p_year_min', 'p_year_max')}>
              {year} ×
            </button>
          )}
          {(q.p_posted_from || q.p_posted_before) && (
            <button
              aria-label='Remove posting dates'
              onClick={() => remove('p_posted_from', 'p_posted_before')}
            >
              Posted {q.p_posted_from && dateString(q.p_posted_from)} –{' '}
              {q.p_posted_before && dateString(new Date(new Date(q.p_posted_before).getTime() - 1).toISOString())}
              {' '}
              UTC ×
            </button>
          )}
          {q.p_viewed && (
            <button
              aria-label='Remove viewing dates'
              onClick={() => remove('p_viewed', 'p_viewed_from', 'p_viewed_before')}
            >
              Viewed in this browser{q.p_viewed_from && q.p_viewed_before
                ? ' ' + dateString(q.p_viewed_from) + ' – ' +
                  dateString(new Date(Date.parse(q.p_viewed_before) - 1).toISOString()) + ' UTC'
                : ''} ×
            </button>
          )}
          {q.p_coarse_only && <button onClick={() => remove('p_coarse_only')}>{subset} ×</button>}
        </div>
      </div>
      <div className='lm-map'>
        <Suspense fallback={null}>
          <ListingCanvas
            query={q}
            data={data}
            initialCamera={camera}
            onPainted={() => setCanvasPainted(true)}
            onArea={chooseArea}
            onCamera={(c) => {
              setLastCamera({ key: viewKey, camera: c });
              try {
                sessionStorage.setItem('map-listing-camera', JSON.stringify({ key: viewKey, camera: c }));
              } catch { /* Optional. */ }
            }}
          />
        </Suspense>
        {!canvasPainted && !q.p_state && !q.p_county && !q.p_zip && !q.p_city && !q.p_coarse_only && !camera &&
          (
            <StateOverview
              areas={data?.areas}
              onChoose={(area) => chooseArea('state', area)}
            />
          )}
      </div>
      <section
        className='lm-results'
        aria-label='Listing results'
        ref={scroll}
        onScroll={(e) => {
          try {
            sessionStorage.setItem(
              'map-listing-scroll',
              JSON.stringify({ key: viewKey, top: e.currentTarget.scrollTop }),
            );
          } catch { /* Optional. */ }
        }}
      >
        <button className='lm-sheet-size' aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>
          {expanded ? 'Expand map' : 'Expand results'}
        </button>
        <header>
          <h1>
            {data
              ? num(data.total) + (data.coverage_ready === false ? ' indexed ' : ' ') +
                (data.total === 1 ? 'vehicle' : 'vehicles')
              : 'Listing map'}
          </h1>
          <Link to="/map?view=favorites" state={{ listingMap: location.pathname + location.search }}>Favorites</Link>
          <Link to={'/map?' + activityParams} state={{ listingMap: location.pathname + location.search }}>
            Area activity ↗
          </Link>
        </header>
        <p className='lm-caption'>Where the recorded listings were posted from.</p>
        {favorites.isError && <p role="alert">Couldn’t read favorite status. <button onClick={() => favorites.refetch()}>Retry</button></p>}
        {data?.coverage_ready === false && (
          <p className='lm-caption' role='status'>
            The listing index is updating. Counts show the records indexed so far{data.as_of
              ? ' as of ' + new Date(data.as_of).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
              : ''}. <button onClick={() => setAttempt((n) => n + 1)}>Refresh</button>
          </p>
        )}
        {q.p_viewed && (
          <p className='lm-caption'>
            Viewed in this browser · {num(localMembers?.length ?? 0)}{' '}
            {localMembers?.length === 1 ? 'vehicle' : 'vehicles'} in its retained history for these dates (up to 500 visits).{' '}
            <button onClick={() => remove('p_viewed', 'p_viewed_from', 'p_viewed_before')}>
              Show all matching listings
            </button>
          </p>
        )}
        {query && !q.p_viewed && <MapSaleTiming query={q} />}
        {failure
          ? (
            <div role='alert'>
              {failure}{' '}
              <button
                onClick={() => {
                  setError(null);
                  setAttempt((n) => n + 1);
                }}
              >
                Retry
              </button>
            </div>
          )
          : !data
          ? <p role='status'>Loading matching records…</p>
          : (
            <>
              {data.area_level && (data.areas.length > 0 || data.coarse_count > 0) && (
                <details className='lm-areas' key={data.area_level + '-' + place} open={data.areas.length < 9}>
                  <summary>
                    Explore {data.area_level === 'state'
                      ? 'states'
                      : data.area_level === 'county'
                      ? 'counties'
                      : 'ZIP areas'} <span>{num(data.areas.length)}</span>
                  </summary>
                  <div>
                    {data.areas.map((a) => (
                      <button
                        key={a.key}
                        onClick={() => chooseArea(data.area_level!, a)}
                      >
                        {a.label} <b>{num(a.count)}</b>
                      </button>
                    ))}
                    {data.coarse_count > 0 && (
                      <button onClick={() => apply({ ...q, p_coarse_only: true })}>
                        {subset} <b>{num(data.coarse_count)}</b>
                      </button>
                    )}
                  </div>
                </details>
              )}
              {data.total === 0
                ? (
                  <div>
                    <p role='status'>
                      {data.coverage_ready === false
                        ? 'No matching listings indexed yet.'
                        : 'No recorded listings match these filters.'}
                    </p>
                    {data.coverage_ready && (st || q.p_county || q.p_city || q.p_zip) && (
                      st && (q.p_county || q.p_city || q.p_zip || q.p_coarse_only)
                        ? <button onClick={() => apply({ ...withoutPlace(q), p_state: st.code })}>Search all of {st.name}</button>
                        : <button onClick={() => apply(withoutPlace(q))}>Search nationwide</button>
                    )}
                    {data.coverage_ready && query && (st || q.p_county || q.p_city || q.p_zip || q.p_coarse_only)
                      && (!q.p_viewed || !!localMembers?.length) &&
                      <SuggestedVehicles key={key} query={query} members={localMembers} />}
                  </div>
                )
                : <div className='lm-grid' aria-label='Matching listings'>{data.vehicles.map((v) => <VehicleTile key={v.id} v={v} saved={favorites.data?.includes(v.id)} />)}</div>}
              {(offset > 0 || data.next_offset !== null) && (
                <nav className='lm-pages' aria-label='Result pages'>
                  <button
                    disabled={!offset}
                    onClick={() => apply(q, Math.max(0, offset - listingPageSize))}
                  >
                    Previous
                  </button>
                  <span>{num(offset + 1)}–{num(offset + data.vehicles.length)} of {num(data.total)}</span>
                  <button
                    disabled={data.next_offset === null}
                    onClick={() => data.next_offset !== null && apply(q, data.next_offset)}
                  >
                    Next
                  </button>
                </nav>
              )}
            </>
          )}
      </section>
    </main>
  );
}
