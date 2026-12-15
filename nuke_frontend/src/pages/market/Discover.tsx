import { Fragment, useEffect, useLayoutEffect, useRef, useState, type RefObject } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import { ArrowRight, ChevronLeft, ChevronRight } from 'lucide-react';
import { PrefetchLink } from '../../components/PrefetchLink';
import { usePageTitle } from '../../hooks/usePageTitle';
import { Text } from '../../kit';
import { Byline, Identity, NotebookView, Photo, Reader, Save, Terms, type Actions } from './FindReader';
import { clockLabel, nameOf, type Find } from './homeFinds';
import { useNotebook } from './findNotebook';
import { useDiscovery, useListingExcerpt, usePhotoSwipe } from './useDiscovery';
import { useFindsHistory, useNoteLook } from './useFinds';
import type { Look } from './finds';
import { sourceName } from './useCapturedListings';
import { ArchivePreview, AuctionArchive } from './AuctionArchive';
import './Discover.css';

function Feature({ items, actions, picked, select }: {
  items: Find[]; actions: Actions; picked: string; select: (key: string) => void;
}) {
  const { open, book, now } = actions;
  const position = Math.max(0, items.findIndex(x => x.key === picked));
  const move = (offset: number) => select(items[(position + offset + items.length) % items.length].key);
  const swipe = usePhotoSwipe(move);
  const item = items[position];
  const detail = useListingExcerpt(item, now)?.detail;
  return <section className="df-feature" aria-label="Featured stories">
    <button className="df-feature-photo" type="button" onClick={() => open(item)} aria-label={'Read about ' + nameOf(item)}
      {...swipe}>
      <Photo key={item.key} item={item} large priority />
    </button>
    <div className="df-feature-copy">
      <div aria-live="polite" aria-atomic="true">
        <Byline key={item.key} item={item} now={now} />
        <h1>{item.headline}</h1>
        <div className="df-identity"><Identity item={item} /></div>
        {item.kind === 'ask' && <div className="df-info"><Terms item={item} /></div>}
        {(item.kind === 'auction' || detail) && <p className="df-intro">{detail && '“' + detail + '”'}</p>}
      </div>
      <div className="df-feature-foot">
        <div className="df-actions">
          <button type="button" className="df-primary" onClick={() => open(item)}>
            {item.kind === 'ask' ? 'View listing' : 'Read story'} <ArrowRight size={18} />
          </button>
          <Save item={item} book={book} />
        </div>
        {items.length > 1 && <div className="df-controls">
          <button type="button" onClick={() => move(-1)} aria-label="Previous story"><ChevronLeft /></button>
          <span>{position + 1} / {items.length}</span>
          <button type="button" onClick={() => move(1)} aria-label="Next story"><ChevronRight /></button>
        </div>}
      </div>
    </div>
  </section>;
}

function useNearViewport(ref: RefObject<HTMLElement | null>) {
  const [visible, setVisible] = useState(false);
  useEffect(() => {
    if (!ref.current || typeof IntersectionObserver === 'undefined') return;
    const observer = new IntersectionObserver(([entry]) => {
      if (entry.isIntersecting) {
        setVisible(true);
        observer.disconnect();
      }
    }, { rootMargin: '320px 0px' });
    observer.observe(ref.current);
    return () => observer.disconnect();
  }, [ref]);
  return visible;
}

function Snippet({ item, now }: { item: Find; now: number }) {
  const ref = useRef<HTMLSpanElement>(null);
  const visible = useNearViewport(ref);
  const detail = useListingExcerpt(item, now, visible)?.detail;
  return <span ref={ref} className={detail ? 'df-snippet' : undefined}>{detail && '“' + detail + '”'}</span>;
}

function Shelf({ title, items, actions, positions }: {
  title: string; items: Find[]; actions: Actions; positions: Record<string, number>;
}) {
  const rail = useRef<HTMLDivElement>(null);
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
        const excerpt = item.kind === 'ask' ? item.source === 'craigslist' && !!item.row.observation_id : item.themes.includes('project');
        const hook = item.kind === 'ask' || item.years || item.themes.includes('miles') ? item.headline : null;
        return <article key={item.key} className="df-card">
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

type Visit = { interests: Look[]; openingAds: string[]; story: string; top: number; offsets: Record<string, number>; archiveFirst: boolean };

function FrontPage({ viewer }: { viewer: string }) {
  const navigate = useNavigate();
  const location = useLocation();
  const params = new URLSearchParams(location.search);
  const notebook = params.get('tab') === 'notebook';
  const key = params.get('find') ?? '';
  const depth = location.state?.discoveryDepth || 0;
  const entry = location.state?.discoveryEntry ?? location.key;
  const client = useQueryClient();
  const visitKey = ['discover', viewer, 'visit', entry];
  // ViewerWorkspace owns this cache. Preserve what the person was viewing
  // when Back returns from a profile, without persisting a second history.
  const [visit] = useState(() => client.getQueryData<Visit>(visitKey));
  const [story, setStory] = useState(visit?.story || '');
  const [offsets] = useState({ ...visit?.offsets });
  const noteLook = useNoteLook();
  const book = useNotebook(viewer);
  const { board, classifieds, lead, sections, all, now, retry, interests, openingAds, reset } = useDiscovery(viewer, visit);
  const [archiveFirst, setArchiveFirst] = useState(!!visit?.archiveFirst);
  const loading = board.isLoading || classifieds.isLoading;
  // Give the current boards the first slot. Once a reader can see the
  // archive, append any late arrivals below it without taking it away.
  useEffect(() => {
    if (archiveFirst || notebook || lead.length) return;
    if (!loading) { setArchiveFirst(true); return; }
    const timer = window.setTimeout(() => setArchiveFirst(true), 2000);
    return () => clearTimeout(timer);
  }, [archiveFirst, lead.length, loading, notebook]);
  const current = all.find(x => x.key === key);
  usePageTitle(current ? nameOf(current) : notebook ? 'Notebook' : 'Discover');
  const pageTop = useRef({ home: notebook ? 0 : visit?.top ?? 0, book: notebook ? visit?.top ?? 0 : 0 });
  useLayoutEffect(() => {
    const page = notebook ? 'book' : 'home';
    const saved = pageTop.current;
    window.scrollTo(0, saved[page]);
    return () => { saved[page] = window.scrollY; };
  }, [notebook]);
  const waiting = key.startsWith('ask.') ? classifieds.isLoading : board.isLoading;
  const remember = () => {
    client.setQueryData<Visit>(visitKey, { interests, openingAds, story, top: window.scrollY, offsets: { ...offsets }, archiveFirst });
  };
  const open = (item: Find) => {
    if (!key) remember();
    noteLook({ ...item, family: item.kind === 'ask' ? item.row.position?.family_id : null });
    params.set('find', item.key);
    const direct = !!key && depth === 0;
    navigate('?' + params, { state: { discoveryDepth: direct ? 0 : depth + 1, discoveryEntry: entry },
      replace: direct, preventScrollReset: true });
  };
  const close = () => {
    if (depth > 0) navigate(-depth);
    else {
      params.delete('find');
      navigate({ search: params.toString() }, { replace: true, preventScrollReset: true });
    }
  };
  const actions = { open, book, now };

  return <div className="discover-width df">
    {book.error && !key && <p role="alert">{book.error}</p>}
    <div className="df-stream">
      {!notebook && archiveFirst && <ArchivePreview onOpen={remember} />}
      {notebook ? <NotebookView all={all} actions={actions} guest={viewer.endsWith(':guest')} reset={reset} /> :
        lead.length ? <>
          {archiveFirst && <h2 aria-live="polite">Latest listings</h2>}
          <Feature items={lead} actions={actions} picked={story} select={setStory} />
          {classifieds.isLoading && <ShelfSpace />}
          {sections.map((s, i) => <Fragment key={s.theme}>
            <Shelf title={s.title} items={s.items} actions={actions} positions={offsets} />
            {!archiveFirst && i === Math.min(1, sections.length - 1) && <ArchivePreview onOpen={remember} />}
          </Fragment>)}
          {(board.isError || classifieds.isError) && <div className="df-retry">
            {board.isError && classifieds.isError ? 'Listings couldn’t refresh.' :
              (board.isError ? 'Auction stories' : 'Classifieds') + ' couldn’t load.'}
            <button type="button" onClick={retry}>Try again</button>
          </div>}
        </> : archiveFirst ? <NoStories loading={loading}
          unavailable={board.isError || classifieds.isError || board.isPaused || classifieds.isPaused} retry={retry} /> : <>
          <div className="df-placeholder" role="status" aria-label="Loading stories"><div /><div /></div>
          <ShelfSpace />
        </>}
    </div>
    <footer className="df-footer">
      <PrefetchLink to="/?tab=archive" onClick={remember}>Auction archive</PrefetchLink>
      <PrefetchLink to="/?tab=market">Market</PrefetchLink>
      <PrefetchLink to="/map">Map</PrefetchLink>
      <PrefetchLink to="/?tab=feed">Feed</PrefetchLink>
      <PrefetchLink to="/?tab=notebook">Notebook</PrefetchLink>
      <Text role="caption">Nuke</Text>
    </footer>
    {key && <Reader item={current} findKey={key} waiting={waiting} actions={actions} all={all}
      close={close} back={depth > 1 ? () => navigate(-1) : undefined} />}
  </div>;
}

export default function Discover() {
  const { key } = useFindsHistory();
  const params = new URLSearchParams(useLocation().search);
  if (!key) return null;
  return params.get('tab') === 'archive' ?
    <AuctionArchive key={key} viewer={key} selected={params.get('lot')} /> :
    <FrontPage key={key} viewer={key} />;
}
