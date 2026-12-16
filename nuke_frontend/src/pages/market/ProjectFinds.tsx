import { lazy, Suspense, useEffect, useLayoutEffect, useState, type MouseEvent, type ReactNode } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { ArrowRight, ArrowUpRight, Check, ChevronRight, Columns2, SlidersHorizontal } from 'lucide-react';
import { PrefetchLink } from '../../components/PrefetchLink';
import { sellerRole } from './listingLabels';
import type { ProjectCoverage } from '../../lib/projectBoard';
import { Identity, Photo, Save, type Actions } from './FindReader';
import { comparisonQuestion, pairStep, projectFilters, projectNeed, projectNeeds, reading, type ProjectNeed, type Step } from './discoveryGuide';
import { useFindsHistory, useRecordStep } from './useFinds';
import type { Reference } from './findNotebook';
import { Sheet } from './FindSheet';
import { clockLabel, nameOf, profileFromKey, type Excerpt, type Project } from './homeFinds';
import { assessment, donorPair, filterProjects, homeInquiry, homeQuote, question, reason, reported, seller, studyPair } from './projectRead';
import { sourceName } from './useCapturedListings';
import type { useProjects } from './useDiscovery';
import './ProjectFinds.css';

const FieldNote = lazy(() => import('./FieldNote'));
const path = '/?tab=projects';
const pairKey = (items: Pick<Project, 'key'>[]) => items.map(p => p.key).join('~');
const place = (p: Project) => [[p.row.city, p.row.region].filter(Boolean).join(', '), sellerRole(p.row)].filter(Boolean).join(' · ');
type Query = ReturnType<typeof useProjects>;

function Judgment({ item: { review }, need, quote }: { item: Project; need?: ProjectNeed; quote?: string }) {
  const description = seller(review, need);
  const ad = description && <span className="df-seller">Seller · {description}</span>;
  return <span className="df-judgment">
    {need && ad}
    {quote && <span>“{quote}”</span>}
    <strong>Nuke · {assessment(review)}</strong>
    <span>{reason(review)}</span>
    {!need && ad}
  </span>;
}

export function ProjectIntro({ item, excerpt }: { item: Project; excerpt?: Excerpt | null }) {
  const inquiry = homeInquiry(item, useFindsHistory().progress?.step);
  return <>
    <h1 className="df-identity"><Identity item={item} /></h1>
    <div className="df-project-price"><strong>{item.headline}</strong> · {place(item)}</div>
    <Judgment item={item} need={inquiry?.need} quote={homeQuote(item, inquiry?.need, excerpt)} />
  </>;
}

function PreviewAd({ item: f }: { item: Project }) {
  return <>
    <span className="df-thumb"><Photo item={f} /></span>
    <span>
      <strong>{[f.headline, f.row.region, sellerRole(f.row)].filter(Boolean).join(' · ')}</strong>
      <span className="df-identity"><Identity item={f} /></span>
      <Judgment item={f} />
    </span>
  </>;
}

export function ProjectPreview({ items, loading, retain, remember }: {
  items: Project[]; loading: boolean; retain: (keys: string) => void; remember: () => void;
}) {
  const record = useRecordStep();
  const follow = (step: Step) => (event: MouseEvent) => {
    if (event.defaultPrevented || event.button || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    remember();
    record(step);
  };
  const donor = items.find(f => f.review.call === 'donor');
  const build = items.find(f => f.review.call === 'project');
  const pair = studyPair(items);
  const chosen = pair?.items ?? [...new Set([donor, build, ...items].filter((f): f is Project => !!f))].slice(0, 2);
  const two = chosen.length === 2 && chosen[0].id !== chosen[1].id && chosen[0].url !== chosen[1].url;
  const keys = two ? pairKey(chosen) : '';
  useLayoutEffect(() => { if (keys) retain(keys); }, [keys, retain]);
  return <section className="df-project-preview" aria-label="Parts cars and projects">
    <h2><PrefetchLink to={path} onClick={remember}>Parts cars &amp; projects <ChevronRight /></PrefetchLink></h2>
    <div className="df-project-picks">
      {chosen.map(f => <PrefetchLink to={path + '&find=' + f.key} key={f.key} onClick={follow(reading(f, false, new URLSearchParams()))}>
        <PreviewAd item={f} />
      </PrefetchLink>)}
      {!chosen.length && loading && <div role="status" aria-label="Loading parts cars"><span className="df-thumb" /></div>}
    </div>
    <div className="df-project-links">
      {two && <PrefetchLink className="df-link" to={path + '&pair=' + keys}
        state={{ compareFromGrid: true }} onClick={follow(pairStep(chosen, new URLSearchParams()))}>
        <Columns2 /> {pair?.label ?? 'Compare these two'}</PrefetchLink>}
      <PrefetchLink className="df-link" to={path} onClick={remember}>Browse the US <ArrowRight /></PrefetchLink>
      <PrefetchLink className="df-link" to={path + '&view=donor'} onClick={follow({ kind: 'browse', filters: 'view=donor' })}>Nuke’s donor picks <ArrowRight /></PrefetchLink>
      <PrefetchLink className="df-link" to={path + '&seller=only'} onClick={follow({ kind: 'browse', filters: 'seller=only' })}>Seller says parts only <ArrowRight /></PrefetchLink>
    </div>
  </section>;
}

function Coverage({ sample: s, asOf, current }: { sample: ProjectCoverage; asOf: number; current: number }) {
  const regions = s.regions === 51 ? 'all 50 states and DC' : s.regions + ' US regions';
  const date = new Date(asOf).toLocaleString('en-US', { dateStyle: 'medium', timeStyle: 'short' });
  return <details className="df-evidence">
    <summary aria-label="How Nuke chose these cars">US sample · First seen in the last 72 hours</summary>
    <p>As of {date}, Nuke had {s.priced.toLocaleString('en-US')} priced ads first seen in the last 72 hours.
      We sampled {s.sampled} across {regions}. This covers a slice of the market.</p>
    <p>In each state and DC we take up to six of the lowest asking prices and up to ten unusually low asks
      in the bottom tenth for comparable vehicles. We count each vehicle once and skip asks below $100 and common placeholder prices.</p>
    {s.added != null && <p>We also checked up to 160 of the newest low asks from the classifieds.
      After removing overlaps, those added {s.added} to the sample and {s.added_matching} to the results.</p>}
    <p>{s.with_photo} passed the photo and listing checks. We linked {s.with_account} to a public ad,
      found relevant language in {s.with_signal} and assessed {s.assessed}. {s.matching} still matched the recorded price and status.
      {current < s.matching && ' Showing ' + current + ' from the first ' + Math.min(200, s.matching) + ' after checking links and dates.'}</p>
    <p>{Object.entries(s.by_source).map(([id, n]) => sourceName(id) + ' ' + n).join(' · ')}</p>
    <p>{s.by_call.donor} donor candidates · {s.by_call.project} project candidates · {s.by_call.open} unclear</p>
    <p>We show asking prices in US dollars. This feed gives us amounts without currency codes.
      Confirm the currency in the original ad.</p>
    <p>We look for usable components on donor cars and a specific repair on projects.
      A running engine helps either case. A lower ask breaks ties, then a more recent sighting.
      A seller’s label alone leaves the call open. This first pass can miss context. Check the original before deciding.</p>
  </details>;
}

const views = [['', 'All'], ['donor', 'Donors'], ['project', 'Projects'], ['open', 'Unclear']] as const;

function Comparison({ pair, close, actions, write, donors, need }: {
  pair: Project[]; close: () => void; actions: Actions; write: (sources: Reference[]) => void;
  need?: ProjectNeed;
  donors: ReturnType<typeof donorPair>;
}) {
  const saved = pair.filter(item => actions.book.pages.some(p => p.key === item.key)).length;
  const start = () => {
    const sources = actions.book.collect(pair);
    if (sources) write(sources);
  };
  const row = (label: string, value: (item: Project) => ReactNode) =>
    <div className="df-side-row"><h3>{label}</h3>{pair.map(p => <div key={p.key}>{value(p)}</div>)}</div>;
  return <Sheet title="Compare listings" close={close} changed={pairKey(pair)}>
    <div className="df-sheet-text df-pair">
      <h2>{need?.group ?? donors?.question ?? studyPair(pair)?.question ?? 'Side by side'}</h2>
      {donors?.reason && <p className="df-donor-order">{donors.reason}</p>}
      <div className="df-side-row df-pair-cars">{pair.map(p => <div key={p.key}>
        <button type="button" className="df-read" onClick={() => actions.open(p)} aria-label={'Read ' + nameOf(p)}>
          <span className="df-thumb"><Photo item={p} priority /></span>
          <span className="df-identity"><Identity item={p} /></span>
          <span className="df-pair-price">{p.headline}</span><span>{place(p)}</span>
        </button>
        <Save item={p} book={actions.book} label />
      </div>)}</div>
      {row('Nuke’s take', p => <><strong>{assessment(p.review)}</strong>{reason(p.review)}</>)}
      {pair.some(p => seller(p.review)) && row('Seller’s description', p => seller(p.review) || 'No label found')}
      {row('Reported in the ad', p => reported(p.review) || 'Condition unclear')}
      {row('Next question', p => question(p.review, need, 'comparison'))}
      {row('Sources', p => <>
        <a className="df-link" href={p.url} rel="noreferrer noopener" target="_blank">{sourceName(p.source)} <ArrowUpRight /></a>
        <span>{clockLabel(p, actions.now)}</span>
        <button type="button" className="df-link" onClick={() => actions.open(p)}>Read ad <ArrowRight /></button>
      </>)}
      <div className="df-write-pair">
        <button type="button" className="df-primary" onClick={start}>
          {saved === 2 ? 'Write about both' : saved ? 'Save the other and write' : 'Save both and write'} <ArrowRight size={17} />
        </button>
        <small>{saved ? 'Uses the versions already saved in this browser. Check dates before sharing.'
          : 'Keeps both ads in your notebook in this browser. Nothing is published.'}</small>
      </div>
      {actions.book.error && <p role="alert">{actions.book.error}</p>}
    </div>
  </Sheet>;
}

function VehicleHistory({ to, children }: { to: string; children: ReactNode }) {
  return <PrefetchLink to={to}>
    {children}<span>Vehicle history <ArrowRight size={16} /></span>
  </PrefetchLink>;
}

// The sample can change while the vehicle record remains available.
// Only use remembered names for the exact pair and filters. A shared
// link has no such context, so identify missing sides by position.
function IncompletePair({ keys, pair, returning, open, close }: {
  keys: string[]; pair: Project[]; returning: Extract<Step, { kind: 'compare' }> | null;
  open: Actions['open']; close: () => void;
}) {
  const profiles = keys.map(key => key.startsWith('ask.') ? profileFromKey(key) ?? '' : '');
  const dismiss = <button type="button" className="df-link" onClick={event => {
    if (event.detail === 0) {
      event.currentTarget.closest('.df-projects')?.querySelector<HTMLButtonElement>('.df-calls [aria-pressed=true]')?.focus();
    }
    close();
  }}>Dismiss</button>;
  if (keys.length !== 2 || !profiles[0] || !profiles[1] || profiles[0] === profiles[1] || pair.length > 1) {
    return <p role="status">Both listings need to be current to compare. {dismiss}</p>;
  }
  return <div className="df-missing-pair" role="status">
    <div><h2>{returning ? comparisonQuestion(returning.filters) : 'Compare listings'}</h2>{dismiss}</div>
    {keys.map((key, index) => {
      const current = pair.find(item => item.key === key);
      const car = current ?? returning?.cars[index];
      const name = car ? nameOf(car) : index ? 'Second vehicle' : 'First vehicle';
      const label = <span><strong>{name}</strong>
        <small>{current ? 'In this sample' : 'Outside this sample · Availability unknown'}</small>
      </span>;
      return current ? <button type="button" key={key} onClick={() => open(current)}>
        {label}<span>Read ad <ArrowRight size={16} /></span>
      </button> : <VehicleHistory key={key} to={profiles[index]}>{label}</VehicleHistory>;
    })}
  </div>;
}

export function ProjectFinds({ query, recent, actions, remember }: {
  query: Query; recent: Project[]; actions: Actions; remember: () => void;
}) {
  const record = useRecordStep();
  const { result, isFetching, refetch } = query;
  const items = result?.items ?? [];
  const navigate = useNavigate();
  const location = useLocation();
  const params = new URLSearchParams(location.search);
  const [picked, pick] = useState('');
  const [writing, setWriting] = useState<Reference[] | null>(null);
  const [more, expand] = useState(false);
  const added = Number(params.has('need')) + Number(params.has('order'));
  const selected = items.find(f => f.key === picked);
  const comparing = params.get('pair');
  // A slow check should not obscure the question that brought someone
  // back. Use the names only for this exact pair, order and scope. No
  // prices, seller claims or judgments come from history.
  const step = useFindsHistory().progress?.step;
  const returning = step?.kind === 'compare' && !params.has('find') && pairKey(step.cars) === comparing &&
    step.filters === projectFilters(params) ? step : null;
  const keys = comparing?.split('~', 3) ?? [];
  // A few matching ads are already on this device. They cannot supply
  // nationwide counts, rankings or replacements for a linked pair.
  const available = !result && !comparing && !params.has('find')
    ? filterProjects(recent, params).shown.slice(0, 2) : [];
  const pair = keys.length === 2 ? keys.flatMap(key => items.find(f => f.key === key) ?? []) : [];
  const complete = pair.length === 2 && pair[0].id !== pair[1].id && pair[0].url !== pair[1].url;
  // A shared comparison can be the first page. Keep the space behind
  // the sheet, but only fetch the two photos the visitor came to see.
  // Once the list has been shown, leave its existing photos in place.
  const [enteredOnPair, setEnteredOnPair] = useState(!!comparing);
  const deferOtherPhotos = enteredOnPair && complete;
  useEffect(() => {
    if (enteredOnPair && result && !complete) setEnteredOnPair(false);
  }, [enteredOnPair, result, complete]);
  const { matches, shown, choice } = filterProjects(items, params);
  const need = projectNeed(params);
  const donors = choice === 'donor' ? donorPair(shown, params.get('order') === 'price') : null;
  const idea = !selected && !comparing && (donors ?? studyPair(shown));
  const filter = (key: string, value: string) => {
    if (value) params.set(key, value);
    else params.delete(key);
    if (key !== 'pair') {
      // A new search replaces an interrupted comparison as well as its reminder.
      params.delete('pair');
      record({ kind: 'browse', filters: projectFilters(params) });
    }
    navigate('?' + params, { replace: true, preventScrollReset: true });
  };
  const openPair = (both: Project[]) => {
    remember();
    record(pairStep(both, params));
    params.set('pair', pairKey(both));
    navigate('?' + params, { state: { compareFromGrid: true, discoveryEntry: location.state?.discoveryEntry ?? location.key },
      preventScrollReset: true });
    pick('');
  };
  const compare = (item: Project) => {
    if (!selected || selected.key === item.key) pick(selected ? '' : item.key);
    else openPair([selected, item]);
  };
  const close = () => {
    if (!complete) record({ kind: 'browse', filters: projectFilters(params) });
    if (location.state?.compareFromGrid) navigate(-1);
    else filter('pair', '');
  };
  return <section className="df-projects">
    <header>
      <h1>Parts cars &amp; projects</h1>
      {result ? <Coverage sample={result.coverage} asOf={result.asOf} current={items.length} /> :
        <p>US sample · First seen in the last 72 hours</p>}
    </header>
    {/* Filtering is local. Keep the controls mounted while the one sample arrives or retries. */}
    {(result || (!comparing && !params.has('find'))) &&
      <div className="df-project-tools">
        <div className="df-calls" role="group" aria-label="Nuke’s take">
          {views.map(([key, title]) => <button key={key} type="button" aria-pressed={choice === key}
            onClick={() => filter('view', key)}>{title}{' '}
            <span aria-hidden={!result}>{result ? (key ? matches.filter(f => f.review.call === key).length : matches.length) : '\u00a0'}</span>
          </button>)}
        </div>
        <div className="df-options">
          <label className="df-seller-filter">Seller says<select value={params.get('seller') ?? ''} onChange={e => filter('seller', e.target.value)}>
            <option value="">All ads</option><option value="only">Parts only</option>
            <option value="parts">Mentions parts</option><option value="project">Project or special</option>
          </select></label>
          <button type="button" className="df-link df-more" aria-expanded={more} aria-controls="df-extra"
            onClick={() => expand(!more)}><SlidersHorizontal /> Filters{added > 0 && ' (' + added + ')'}</button>
          <div id="df-extra" className={more ? 'is-expanded' : ''}>
          <label>Looking for<select value={params.get('need') ?? ''} onChange={e => filter('need', e.target.value)}>
            <option value="">Anything</option>
            {projectNeeds.map(need => <option key={need.value} value={need.value}>{need.label}</option>)}
          </select></label>
          <label>Sort by<select value={params.get('order') ?? ''} onChange={e => filter('order', e.target.value)}>
            <option value="">Nuke’s picks</option><option value="price">Lowest ask</option>
          </select></label>
          </div>
        </div>
      </div>}
    {!result ? <>
      <div className={available.length ? 'df-project-status' : 'df-empty'} role="status">
        {returning ? <>
          <h2>{comparisonQuestion(returning.filters)}</h2>
          <p>{isFetching ? 'Checking both ads…' : 'We couldn’t check both ads.'}</p>
          <div className="df-missing-pair">
            {returning.cars.map(car => {
              const to = profileFromKey(car.key);
              return to && <VehicleHistory key={car.key} to={to}>
                <span><strong>{nameOf(car)}</strong></span>
              </VehicleHistory>;
            })}
          </div>
        </> : <h2>{isFetching ? 'Checking recent ads…' : 'The latest US sample is unavailable.'}</h2>}
        <div className="df-check-actions">
          {!isFetching && <button className="df-link" type="button" onClick={() => void refetch()}>Try again</button>}
          <PrefetchLink to="/?tab=notebook" className="df-link">Open notebook <ArrowRight /></PrefetchLink>
        </div>
      </div>
      {available.length > 0 && <section className="df-recent-ads" aria-label="From Discover">
        <h2>From Discover</h2>
        <p>Up to two matching ads from this visit. US ranking {isFetching ? 'pending' : 'unavailable'}.</p>
        <div className="df-project-picks">
          {available.map(f => <button key={f.key} type="button" onClick={() => actions.open(f)}>
            <PreviewAd item={f} />
          </button>)}
        </div>
      </section>}
    </> : <>
      {idea && <button className="df-link df-study" type="button" onClick={() => openPair(idea.items)}>
        <Columns2 /> {idea.label} <ArrowRight /></button>}
      {selected && <div className="df-choosing" role="status">
        <span><strong>{nameOf(selected)}</strong> · Choose another car to compare</span>
        <button type="button" className="df-link" onClick={() => pick('')}>Cancel</button>
      </div>}
      {comparing && !complete &&
        <IncompletePair keys={keys} pair={pair} returning={returning} open={actions.open} close={close} />}
      {!shown.length && <div className="df-empty" role="status">
        <h2>{items.length ? 'No matches in this sample.' : 'No current leads in this sample.'}</h2>
        {items.length > 0 && <button className="df-link" type="button" onClick={() => { record(null); navigate(path, { replace: true }); }}>Show all leads</button>}
      </div>}
      <div className="df-project-grid">
        {shown.map((f, index) => <article key={f.key} className="df-card">
          <button type="button" className="df-read" onClick={() => actions.open(f)}>
            <span className="df-thumb">
              {(!deferOtherPhotos || pair.includes(f)) && <Photo item={f} priority={index < 3} />}
            </span>
            <span className="df-card-headline">{f.headline}</span>
            <span className="df-identity"><Identity item={f} /></span>
            <span className="df-info">{place(f)} · {sourceName(f.source)} · {clockLabel(f, actions.now)}</span>
            <Judgment item={f} need={need} />
          </button>
          <Save item={f} book={actions.book} />
          <button className="df-link df-compare" type="button" aria-pressed={selected?.key === f.key}
            aria-label={'Compare ' + nameOf(f)} onClick={() => compare(f)}>
            {selected?.key === f.key ? <><Check /> Selected</> : <><Columns2 /> Compare</>}
          </button>
        </article>)}
      </div>
      {complete && !params.has('find') && !writing &&
        <Comparison pair={pair} close={close} actions={actions} write={setWriting} need={need}
          donors={donors && pairKey(donors.items) === comparing ? donors : null} />}
    </>}
    {writing && <Suspense fallback={<p role="status">Opening field note…</p>}>
      <FieldNote book={actions.book} initial={writing} question={comparisonQuestion(projectFilters(params))}
        close={() => setWriting(null)} />
    </Suspense>}
  </section>;
}
