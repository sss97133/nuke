import { useCallback, useEffect, useLayoutEffect, useRef, useState, type MouseEvent, type ReactNode, type RefObject } from 'react';
import { useLocation, useNavigate, useNavigationType } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import { ArrowRight, ChevronLeft, ChevronRight } from 'lucide-react';
import { PrefetchLink } from '../../components/PrefetchLink';
import { usePageTitle } from '../../hooks/usePageTitle';
import { Text } from '../../kit';
import { Byline, Identity, NotebookView, Photo, Reader, Save, Terms, type Actions } from './FindReader';
import { clockLabel, nameOf, readsAccount, type Find, type Project } from './homeFinds';
import { useNotebook } from './findNotebook';
import { useDiscovery, useListingExcerpt, usePhotoSwipe, useProjects } from './useDiscovery';
import { useFindsHistory, useNoteLook, useRecordStep } from './useFinds';
import { reading, withinPair } from './discoveryGuide';
import { homeInquiry, shortAdQuote } from './projectRead';
import { DiscoveryReminder } from './DiscoveryReminder';
import type { Look } from './finds';
import { sourceName } from './useCapturedListings';
import { ArchivePreview, AuctionArchive } from './AuctionArchive';
import { MarketWeekendLink } from './MarketWeekendLink';
import { PhotoGlass } from './PhotoGlass';
import './Discover.css';
import { ProjectFinds, ProjectIntro, ProjectPreview } from './ProjectFinds';

function AgentQuestion({ item }: { item: Find }) {
  const [status, setStatus] = useState<'ready' | 'copied' | 'manual'>('ready');
  const prompt = 'Use Nuke Asset Advisor to look up vehicle ' + item.id + ' (' + nameOf(item) +
    '). Which comparable cars actually sold? Cite each date, price and source. Explain any gaps.';
  return <>
    <p>What have cars like this {nameOf(item)} sold for? Ask your agent for the dates, prices and sources.</p>
    <button className="df-link" type="button" aria-live="polite" onClick={async () => {
      try { await navigator.clipboard.writeText(prompt); setStatus('copied'); }
      catch { setStatus('manual'); }
    }}>{status === 'copied' ? 'Question copied' : 'Copy question'}</button>
    {status === 'manual' && <textarea readOnly aria-label="Agent question" value={prompt} rows={4} onFocus={e => e.currentTarget.select()} />}
  </>;
}

type StartTopic = 'Garage' | 'Publish' | 'Agents' | 'iPhone';

function StartHere({ guest, remember, item, open, topic, choose }: {
  topic: StartTopic; choose: (value: StartTopic) => void;
  guest: boolean; remember: () => void; item?: Find; open: Actions['open'];
}) {
  return <aside className="df-start" aria-label="Using Nuke">
    <div className="df-topics">
      {(['Garage', 'Publish', 'Agents', 'iPhone'] as const).map(label =>
        <button type="button" key={label} aria-pressed={topic === label} onClick={() => choose(label)}>{label}</button>)}
    </div>
    <div aria-live="polite">
      {topic === 'Garage' && <>
        <h2>Build your car’s history.</h2>
        <p>Start with one car. Add photos, receipts and repairs as you go.</p>
        <PrefetchLink className="df-primary" onClick={remember} to={guest ? '/signup?returnUrl=%2Fvehicle%2Fadd' : '/vehicle/add'}>
          {guest ? 'Create a profile' : 'Add a vehicle'} <ArrowRight size={17} />
        </PrefetchLink>
        {guest && <PrefetchLink className="df-link" onClick={remember} to="/login?returnUrl=%2Fvehicle%2Fadd">Sign in</PrefetchLink>}
      </>}
      {topic === 'Publish' && <>
        <h2>Share a build plan.</h2>
        <p>Choose your car, then write or import a build plan. Owners and restorers with access can publish it under Working concepts.</p>
        <PrefetchLink className="df-primary" onClick={remember} to="/?tab=garage&publish=concept">Choose a vehicle <ArrowRight size={17} /></PrefetchLink>
        {item && <div><button type="button" className="df-link" onClick={() => open(item, 'note')}>Draft a private note on this {item.make}</button></div>}
      </>}
      {topic === 'Agents' && <>
        <h2>Research with your agent.</h2>
        {item ? <AgentQuestion key={item.key} item={item} /> : <p>Look up public sales with Nuke’s read-only advisor.</p>}
        <PrefetchLink className="df-primary" onClick={remember} to="/mcp-advisor">Connect your agent <ArrowRight size={17} /></PrefetchLink>
        <div><PrefetchLink className="df-link" onClick={remember} to="/settings/connected-agents">Let an agent log work</PrefetchLink>
        <PrefetchLink className="df-link" onClick={remember} to="/settings/ai">Nuke chat · prepaid</PrefetchLink></div>
      </>}
      {topic === 'iPhone' && <>
        <h2>Nuke for iPhone</h2>
        <p>The TestFlight beta is invite-only. You can start on the web with a car and its photos.</p>
        <PrefetchLink className="df-primary" onClick={remember} to="/vehicle/add">Add a car on the web <ArrowRight size={17} /></PrefetchLink>
      </>}
    </div>
  </aside>;
}

function Feature({ items, actions, picked, select, children }: {
  items: Find[]; actions: Actions; picked: string; select: (key: string) => void; children: (item: Find) => ReactNode;
}) {
  const { open, book, now } = actions;
  // A keyboard-activated story button can turn into a source link while
  // its sheet is open. The browser cannot restore focus to a hidden button.
  const reading = new URLSearchParams(useLocation().search).has('find');
  const returnTo = useRef<HTMLButtonElement | null>(null);
  useLayoutEffect(() => {
    if (reading || !returnTo.current) return;
    const origin = returnTo.current;
    returnTo.current = null;
    origin.closest('.df-feature-copy')?.querySelector<HTMLElement>('.df-current-reminder a')?.focus({ preventScroll: true });
  }, [reading]);
  const position = Math.max(0, items.findIndex(x => x.key === picked));
  const move = (offset: number) => select(items[(position + offset + items.length) % items.length].key);
  const swipe = usePhotoSwipe(move);
  const item = items[position];
  const excerpt = useListingExcerpt(item, now);
  const detail = excerpt?.detail;
  return <section className="df-feature" aria-label="Featured stories">
    <div className="df-stage">
      <button className="df-feature-photo" type="button" onClick={() => open(item)} aria-label={'Read about ' + nameOf(item)}
        {...swipe}>
        <Photo key={item.key} item={item} large priority nextStory={reading ? undefined : items[position + 1]} />
      </button>
      {items.length > 1 && <div className="df-controls df-glass">
        <button type="button" onClick={() => move(-1)} aria-label="Previous story"><ChevronLeft /></button>
        <span aria-live="polite">{position + 1} / {items.length}</span>
        <button type="button" onClick={() => move(1)} aria-label="Next story"><ChevronRight /></button>
        <PhotoGlass key={item.key} />
      </div>}
      <Save item={item} book={book} />
    </div>
    <div className="df-feature-copy">
      <div aria-live="polite" aria-atomic="true">
        <Byline key={item.key} item={item} now={now} />
        {item.kind === 'ask' && item.review ? <ProjectIntro item={{ ...item, review: item.review }} excerpt={excerpt} /> : <>
          <h1>{item.headline}</h1>
          <div className="df-identity"><Identity item={item} /></div>
          {item.kind === 'ask' && <div className="df-info"><Terms item={item} /></div>}
          {(item.kind === 'auction' || detail) && <p className="df-intro">{detail && '“' + detail + '”'}</p>}
        </>}
      </div>
      <div className="df-feature-foot">
        <div className="df-actions">
          <button type="button" className="df-primary"
            onClick={event => {
              if (event.detail === 0) returnTo.current = event.currentTarget;
              open(item, item.kind === 'auction' && excerpt?.ownershipQuestion ? 'source' : undefined);
            }}>
            {item.kind === 'ask' ? 'View listing' : excerpt?.ownershipQuestion ? 'Check dates' : 'Read story'} <ArrowRight size={18} />
          </button>
        </div>
      </div>
      {children(item)}
    </div>
  </section>;
}

function useNearViewport(ref: RefObject<HTMLElement | null>, margin = '320px 0px') {
  const [visible, setVisible] = useState(false);
  useEffect(() => {
    if (!ref.current || typeof IntersectionObserver === 'undefined') return;
    const observer = new IntersectionObserver(([entry]) => {
      if (entry.isIntersecting) {
        setVisible(true);
        observer.disconnect();
      }
    }, { rootMargin: margin });
    observer.observe(ref.current);
    return () => observer.disconnect();
  }, [ref, margin]);
  return visible;
}

function Snippet({ item, now }: { item: Find; now: number }) {
  const ref = useRef<HTMLSpanElement>(null);
  const visible = useNearViewport(ref);
  const excerpt = useListingExcerpt(item, now, visible);
  const detail = shortAdQuote(item, excerpt) ?? excerpt?.detail;
  return <span ref={ref} className={detail ? 'df-snippet' : undefined}>{detail && '“' + detail + '”'}</span>;
}

// A new reminder above the shelf can move the car. Measure the actual
// card and wait for native scroll restoration on Back or Close. A direct
// save stays on this page so it only needs to wait for the next paint.
function useShelfPosition() {
  const reading = new URLSearchParams(useLocation().search).has('find');
  const pending = useRef<(() => void) | null>(null);
  useLayoutEffect(() => {
    if (reading || !pending.current) return;
    const frame = requestAnimationFrame(() => {
      pending.current?.();
      pending.current = null;
    });
    return () => cancelAnimationFrame(frame);
  }, [reading]);
  return (event: MouseEvent<HTMLElement>) => {
    const card = event.currentTarget;
    const top = card.getBoundingClientRect().top;
    const restore = () => {
      if (!card.isConnected) return;
      const delta = card.getBoundingClientRect().top - top;
      if (Math.abs(delta) >= 1) window.scrollBy({ top: delta, behavior: 'instant' });
    };
    if ((event.target as Element).closest('.df-save')) requestAnimationFrame(restore);
    else pending.current = restore;
  };
}

function Shelf({ title, items, actions, positions }: {
  title: string; items: Find[]; actions: Actions; positions: Record<string, number>;
}) {
  const rail = useRef<HTMLDivElement>(null);
  const keepPosition = useShelfPosition();
  // Keep the text, controls and reserved space. Once a row approaches,
  // native lazy loading handles horizontal movement within it.
  const showPhotos = useNearViewport(rail) || typeof IntersectionObserver === 'undefined';
  const [edge, setEdge] = useState({ left: true, right: true });
  useLayoutEffect(() => {
    const el = rail.current!;
    if (positions[title]) el.scrollLeft = positions[title];
    const sync = () => {
      positions[title] = el.scrollLeft;
      setEdge({ left: el.scrollLeft < 2, right: el.scrollWidth - el.clientWidth - el.scrollLeft < 2 });
    };
    const resize = new ResizeObserver(sync);
    resize.observe(el);
    sync();
    el.addEventListener('scroll', sync, { passive: true });
    return () => { resize.disconnect(); el.removeEventListener('scroll', sync); };
  }, [items.length, positions, title]);
  const move = (dir: number) => {
    const el = rail.current!;
    el.scrollBy({ left: dir * el.clientWidth, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth' });
  };
  return <section className="df-shelf" aria-label={title}>
    <div className="df-heading">
      <h2>{title}</h2>
      {!(edge.left && edge.right) && <div className="df-controls">
        <button type="button" onClick={() => move(-1)} aria-label={'Previous in ' + title} disabled={edge.left}><ChevronLeft /></button>
        <button type="button" onClick={() => move(1)} aria-label={'Next in ' + title} disabled={edge.right}><ChevronRight /></button>
      </div>}
    </div>
    <div className="df-rail" ref={rail}>
      {items.map((item, index) => {
        const excerpt = item.kind === 'ask' ? readsAccount(item) : item.themes.includes('project');
        const hook = item.kind === 'ask' || item.years || item.themes.includes('miles') ? item.headline : null;
        return <article key={item.key} className="df-card" onClickCapture={keepPosition}>
        <button type="button" onClick={() => actions.open(item)} className="df-read">
          <span className="df-thumb">{showPhotos && <Photo item={item} priority={index < 4 && item.kind === 'ask'} />}</span>
          {hook && <span className="df-card-headline">{hook}</span>}
          <span className="df-identity"><Identity item={item} /></span>
          <span className="df-info">
            <Terms item={item} />
            {excerpt && <Snippet item={item} now={actions.now} />}
            <span className="df-time">{sourceName(item.source)} · {clockLabel(item, actions.now)}</span>
          </span>
        </button>
        <Save item={item} book={actions.book} />
      </article>;
      })}
    </div>
  </section>;
}

function ProjectShelf({ viewer, now, placed, held, retain, remember }: {
  viewer: string; now: number; placed: Find[]; held: Project[]; retain: (keys: string) => void; remember: () => void;
}) {
  const section = useRef<HTMLDivElement>(null);
  const near = useNearViewport(section, '0px');
  const query = useProjects(viewer, now, near);
  const items = query.result?.items.filter(f => !placed.some(p => p.id === f.id || p.url === f.url)) ?? [];
  return <div ref={section}><ProjectPreview items={held.length ? held : items} retain={retain} loading={(!near && typeof IntersectionObserver !== 'undefined') || query.isLoading} remember={remember} /></div>;
}

function ShelfSpace() {
  return <div className="df-shelf df-loading" role="status" aria-label="Loading listings">
    <div className="df-heading" />
    <div className="df-rail">
      {[1,2,3,4].map(n => <div key={n} className="df-thumb" />)}
    </div>
  </div>;
}

function NoStories({ loading, unavailable, retry }: {
  loading: boolean; unavailable: boolean; retry: () => void;
}) {
  return <div className="df-empty df-discovery-status">
    <h1 aria-live="polite">{loading ? 'Listings are taking longer than usual.' :
      unavailable ? 'We couldn’t load the latest listings.' : 'We couldn’t find a current listing.'}</h1>
    {!loading && <button type="button" className="df-link" onClick={retry}>Try again</button>}
    {loading || unavailable ?
      <PrefetchLink className="df-link" to="/?tab=notebook">Open notebook <ArrowRight /></PrefetchLink>
      : <PrefetchLink className="df-link" to="/search">Search cars <ArrowRight /></PrefetchLink>}
  </div>;
}

type Visit = { interests: Look[]; openingAds: string[]; firstAd?: string; story: string; projectKeys: string; top: number; offsets: Record<string, number>; archiveFirst: boolean };

function FrontPage({ viewer }: { viewer: string }) {
  const navigate = useNavigate();
  const location = useLocation();
  const params = new URLSearchParams(location.search);
  const notebook = params.get('tab') === 'notebook';
  const projects = params.get('tab') === 'projects';
  const key = params.get('find') ?? '';
  const depth = location.state?.discoveryDepth || 0;
  const entry = location.state?.discoveryEntry ?? location.key;
  // A shared URL starts on a car. Only the subsequent choices are history
  // entries we can pop without taking the visitor out of Discover.
  const linked = !!key && (!depth || !!location.state?.discoveryLink);
  const closingLink = useRef<string | null>(null);
  const dismissLink = useCallback(() => {
    const list = new URLSearchParams(location.search);
    list.delete('find');
    navigate({ search: list.toString() }, { replace: true, preventScrollReset: true });
  }, [location.search, navigate]);
  useLayoutEffect(() => {
    if (closingLink.current === null) return;
    const target = closingLink.current;
    closingLink.current = null;
    if (location.key === target) dismissLink();
  }, [location.key, dismissLink]);
  const client = useQueryClient();
  const visitKey = ['discover', viewer, 'visit', entry];
  // ViewerWorkspace owns this cache. Preserve what the person was viewing
  // when Back returns from a profile, without persisting a second history.
  const [visit] = useState(() => client.getQueryData<Visit>(visitKey));
  const [story, setStory] = useState(visit?.story || '');
  const [offsets] = useState({ ...visit?.offsets });
  const [projectKeys, retain] = useState(visit?.projectKeys ?? '');
  const { progress } = useFindsHistory();
  const noteLook = useNoteLook();
  const record = useRecordStep();
  const book = useNotebook(viewer);
  const { board, classifieds, lead, sections: shelves, all: home, now, retry, interests, openingAds, firstAd, reset, restart } = useDiscovery(viewer, visit, !projects);
  const directAd = linked && !notebook && key.startsWith('ask.') &&
    home.some(f => f.key === key && f.kind === 'ask' && f.row.reviewedAt == null);
  const research = useProjects(viewer, now, projects || directAd ||
    (notebook && book.pages.some(p => p.receipt?.project)));
  const sample = research.result?.items ?? [];
  // A visitor can open an ad from Discover while the US sample is pending.
  // Keep that reader on the same board if the other response arrives mid-note.
  const readingOffer = projects && !!key && !!location.state?.readFromDiscover && !!classifieds.data;
  const recent = projects && (!research.result || readingOffer)
    ? home.filter((f): f is Project => f.kind === 'ask' && !!f.review && f.row.reviewedAt != null)
    : [];
  const projectAds = readingOffer ? recent : sample;
  // A board can see a new price or observation before the other catches up.
  // Never attach an old assessment to a changed offer.
  const all: Find[] = projects ? projectAds : home.map(f => {
    if (f.kind !== 'ask' || f.row.reviewedAt != null) return f;
    const match = sample.find(p => p.key === f.key && p.url === f.url && p.observed === f.observed &&
      p.row.asking_price === f.row.asking_price && (!f.row.observation_id || f.row.observation_id === p.row.observation_id));
    return match ? { ...f, review: match.review, row: { ...f.row, observation_id: match.row.observation_id } } : f;
  });
  if (notebook) {
    for (const p of sample) if (!all.some(f => f.key === p.key)) all.push(p);
  }
  // A pair, search, bid or saved page already has a destination in this
  // tab. On reload make that available immediately. Keep its position
  // when the car photos arrive, even on a slow or interrupted visit.
  const [openingQuestion] = useState(() => !notebook && !projects && !key && !visit && !lead.length &&
    progress && !('car' in progress.step) ? progress : undefined);
  // Keep the visitor's choice when the archive replaces a slow opening.
  const [topic, choose] = useState<StartTopic>('Garage');
  const [archiveFirst, setArchiveFirst] = useState(!!visit?.archiveFirst);
  const leadWithQuestion = archiveFirst || (!!openingQuestion && progress === openingQuestion);
  const loading = board.isLoading || classifieds.isLoading;
  // Give the current boards the first slot. Once a reader can see the
  // archive, append any late arrivals below it without taking it away.
  useEffect(() => {
    if (archiveFirst || notebook || projects || lead.length) return;
    if (!loading) { setArchiveFirst(true); return; }
    const timer = window.setTimeout(() => setArchiveFirst(true), 2000);
    return () => clearTimeout(timer);
  }, [archiveFirst, lead.length, loading, notebook, projects]);
  const current = all.find(x => x.key === key);
  const resolved = current?.key;
  useEffect(() => {
    // Following a reminder only counts as a source check if we actually
    // resolved that listing. A stale link must not advance to writing.
    if (location.state?.follow !== 'source' || location.state.at !== progress?.at ||
        progress?.step.kind !== 'read' || progress.step.car.key !== resolved) return;
    record({ ...progress.step, kind: 'source' });
  }, [location.state, progress, record, resolved]);
  usePageTitle(current ? nameOf(current) : notebook ? 'Notebook' : projects ? 'Parts cars & projects' : 'Discover');
  const pageTop = useRef({ home: notebook || projects ? 0 : visit?.top ?? 0, book: notebook ? visit?.top ?? 0 : 0,
    projects: projects ? visit?.top ?? 0 : 0 });
  useLayoutEffect(() => {
    const page = notebook ? 'book' : projects ? 'projects' : 'home';
    const saved = pageTop.current;
    window.scrollTo(0, saved[page]);
    // The new tab can be shorter. Its DOM has already replaced the old
    // list by cleanup time, so scrollY may have been clamped.
    const save = () => { saved[page] = window.scrollY; };
    window.addEventListener('scroll', save, { passive: true });
    return () => window.removeEventListener('scroll', save);
  }, [notebook, projects]);
  // A deliberate trip home can start another story. Back and Close
  // always return to the same shelf, even after checking a source.
  const nav = useNavigationType();
  const fresh = nav === 'PUSH' && !location.search ? location.key : undefined;
  const arrived = useRef(fresh);
  useLayoutEffect(() => {
    if (!fresh || arrived.current === fresh) return;
    arrived.current = fresh;
    pageTop.current.home = 0;
    window.scrollTo(0, 0);
    setStory('');
    restart();
  }, [fresh, restart]);
  // A shared link can be the first visit. The sheet covers the board's
  // retry button, so let it retry just the read that could resolve the link.
  const fromSample = projects || (notebook && book.pages.some(p => p.key === key && p.receipt?.project));
  const lookup = fromSample ? research : key.startsWith('ask.') ? classifieds : board;
  const waiting = lookup.isFetching || (notebook && key.startsWith('ask.') && (classifieds.isLoading || research.isLoading));
  const retryListing = lookup.isError || (fromSample && !research.result)
    ? () => { void lookup.refetch({ cancelRefetch: false }); } : undefined;
  const remember = () => {
    pageTop.current[notebook ? 'book' : projects ? 'projects' : 'home'] = window.scrollY;
    client.setQueryData<Visit>(visitKey, { interests, openingAds, firstAd, story, projectKeys, top: window.scrollY, offsets: { ...offsets }, archiveFirst });
  };
  const step = (item: Find, source: boolean) => {
    if (projects && withinPair(params, item.key)) return;
    const project = projects || (notebook && !home.some(f => f.key === item.key));
    // Keep an inspected home listing on its original board. A second
    // sample may not include it, or may have different terms.
    const inquiry = source && !projects && !notebook && homeInquiry(item, progress?.step);
    if (inquiry) return { ...reading(item, true), filters: inquiry.filters, fromDiscover: true as const };
    return reading(item, source, project ? params : undefined);
  };
  const open = (item: Find, follow?: 'source' | 'note') => {
    if (!key) remember();
    noteLook({ ...item, family: item.kind === 'ask' ? item.row.position?.family_id : null }, step(item, follow === 'source'));
    params.set('find', item.key);
    const readFromDiscover = recent.some(f => f.key === item.key);
    navigate('?' + params, {
      state: { discoveryDepth: depth + 1, discoveryEntry: entry, discoveryLink: linked, readFromDiscover, follow },
      preventScrollReset: true,
    });
  };
  const close = () => {
    if (!depth) return dismissLink();
    // Close the entire chain. For a shared start, strip only its original
    // find parameter after the browser has returned to that exact entry.
    if (linked) closingLink.current = entry;
    navigate(-depth);
  };
  const actions = { open, book, now };
  const inspected = (item: Find) => {
    const next = step(item, true);
    if (next) record(next);
  };
  const reminder = (featured?: Find) => featured && leadWithQuestion ? null : <DiscoveryReminder pages={book.pages} all={all} remember={remember}
    featured={featured} stories={lead} />;

  // A late price response can contain the very cars already on screen
  // in the project row. Keep those picks in place through a comparison.
  // Resolve only current offers, never a saved copy of their terms.
  const held: Project[] = [];
  if (projectKeys) {
    for (const id of projectKeys.split('~')) {
      const match = sample.find(p => p.key === id);
      const latest = home.find(p => p.key === id);
      if (!match || lead.some(p => p.id === match.id || p.url === match.url) ||
        (latest?.kind === 'ask' && (latest.observed !== match.observed || latest.url !== match.url ||
          latest.row.asking_price !== match.row.asking_price ||
          (latest.row.observation_id && latest.row.observation_id !== match.row.observation_id)))) {
        held.length = 0;
        break;
      }
      held.push(match);
    }
  }
  const sections = !held.length ? shelves : shelves.map(s => ({ ...s,
    items: s.items.filter(f => !held.some(p => p.id === f.id || p.url === f.url)),
  })).filter(s => s.items.length);

  // A slow classified board already has a reserved slot. Keep the projects
  // below that same slot instead of moving them from one auction row to another.
  const first = classifieds.isLoading ? undefined : sections[0];
  const rest = first ? sections.slice(1) : sections;

  const start = <StartHere topic={topic} choose={choose} guest={viewer.endsWith(':guest')} remember={remember}
    item={lead.find(f => f.key === story) ?? lead[0]} open={open} />;
  return <div className="discover-width df">
    {book.error && !key && <p role="alert">{book.error}</p>}
    <div className="df-stream">
      {!notebook && !projects && leadWithQuestion && reminder()}
      {!notebook && !projects && archiveFirst && <>
        <ArchivePreview opening onOpen={remember} />
        <MarketWeekendLink onOpen={remember} />
      </>}
      {projects ? <ProjectFinds query={research} recent={recent} actions={actions} remember={remember} /> : notebook ? <NotebookView all={all} actions={actions} guest={viewer.endsWith(':guest')} reset={reset} /> :
        lead.length ? <>
          {archiveFirst && <h2 aria-live="polite">Latest listings</h2>}
          <div className="df-opening">
            <Feature items={lead} actions={actions} picked={story} select={setStory}>{reminder}</Feature>
            {start}
          </div>
          {!archiveFirst && <>
            <ArchivePreview onOpen={remember} />
            <MarketWeekendLink onOpen={remember} />
          </>}
          {classifieds.isLoading ? <ShelfSpace /> : first &&
            <Shelf key={first.theme} title={first.title} items={first.items} actions={actions} positions={offsets} />}
          <ProjectShelf viewer={viewer} now={now} held={held} retain={retain}
            placed={[...lead, ...sections.flatMap(row => row.items)]} remember={remember} />
          {rest.map(s => <Shelf key={s.theme} title={s.title} items={s.items} actions={actions} positions={offsets} />)}
          {(board.isError || classifieds.isError) && <div className="df-retry">
            {board.isError && classifieds.isError ? 'Listings couldn’t refresh.' :
              (board.isError ? 'Auction stories' : 'Classifieds') + ' couldn’t load.'}
            <button type="button" onClick={retry}>Try again</button>
          </div>}
        </> : archiveFirst ? <>{start}<NoStories loading={loading}
          unavailable={board.isError || classifieds.isError || board.isPaused || classifieds.isPaused} retry={retry} /></> : <>
          <div className="df-opening">
            <div className="df-placeholder" role="status" aria-label="Loading stories"><div /><div /></div>
            {start}
          </div>
          <ShelfSpace />
        </>}
    </div>
    <footer className="df-footer">
      {projects ? <PrefetchLink to="/">Discover</PrefetchLink> :
        <PrefetchLink to="/?tab=projects" onClick={remember}>Parts cars &amp; projects</PrefetchLink>}
      <PrefetchLink to="/?tab=archive" onClick={remember}>Auction archive</PrefetchLink>
      <PrefetchLink to="/?tab=market">Market</PrefetchLink>
      <PrefetchLink to="/map">Map</PrefetchLink>
      <PrefetchLink to="/?tab=feed">Feed</PrefetchLink>
      <PrefetchLink to="/?tab=notebook">Notebook</PrefetchLink>
      <Text role="caption">Nuke</Text>
    </footer>
    {key && <Reader item={current} findKey={key} waiting={waiting} retry={retryListing} actions={actions} all={all}
      follow={location.state?.follow} inspected={inspected}
      reviewPending={research.isLoading && !research.result && current?.kind === 'ask' && current.row.reviewedAt == null}
      close={close} back={depth > (linked ? 0 : 1) ? () => navigate(-1) : undefined} />}
  </div>;
}

export default function Discover() {
  const { key } = useFindsHistory();
  const location = useLocation();
  const params = new URLSearchParams(location.search);
  if (!key) return null;
  return params.get('tab') === 'archive' ?
    <AuctionArchive key={key + ':' + location.key} viewer={key} selected={params.get('lot')} /> :
    <FrontPage key={key} viewer={key} />;
}
