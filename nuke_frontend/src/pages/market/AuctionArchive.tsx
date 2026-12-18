import { lazy, Suspense, useEffect, useLayoutEffect, useRef, useState, type PointerEvent } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useLocation } from 'react-router-dom';
import { ArrowRight, ArrowUpRight, Bookmark, Check, ChevronLeft, ChevronRight, Pause, Play } from 'lucide-react';
import edition from 'virtual:discovery-archive';
import { PrefetchLink } from '../../components/PrefetchLink';
import { MakeIdentity } from '../../components/common/MakeIdentity';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { usePageTitle } from '../../hooks/usePageTitle';
import type { ArchiveLot, ArchiveStory } from './auctionArchiveStudy';
import { archivePath, matchesArchive, reference, useNotebook, type Page, type Reference } from './findNotebook';
import { keyFor, money } from './homeFinds';
import { useFindsHistory, useRecordStep } from './useFinds';
import './AuctionArchive.css';

const FieldNote = lazy(() => import('./FieldNote'));
const day = (iso: string) => new Date(iso).toLocaleDateString('en-US', { dateStyle: 'medium', timeZone: 'UTC' });
const hammer = (lot: ArchiveLot) => lot.bids[lot.bids.length - 1];
const record = (lot: ArchiveLot) => [day(lot.end), lot.bids.length + ' bids', money(hammer(lot)) + ' winning bid'].join(' · ');
const jump = (lot: ArchiveLot) => hammer(lot) - lot.bids[lot.bids.length - 2];

function headline({ lot, earlier, angle }: ArchiveStory) {
  if (earlier) {
    const extra = lot.bids.length - earlier.bids.length;
    return extra + (extra === 1 ? ' more bid. ' : ' more bids. ') + money(hammer(earlier) - hammer(lot)) + ' less.';
  }
  if (angle === 'finish') return 'Five raises in ' + lot.gaps.slice(-5).reduce((a, b) => a + b, 0) + ' seconds.';
  if (angle === 'raise') return 'A ' + money(jump(lot)) + ' final jump.';
  if (angle === 'entry') return money(hammer(lot)) + ' won the bidding.';
  return lot.bids.length + ' bids for a project.';
}

function context({ lot, earlier, angle }: ArchiveStory) {
  // The study establishes both opening bids. It has no evidence of delivery
  // or a reason for the second auction. Leave that question with the source.
  if (earlier) return <>The same car drew opening bids of {money(earlier.bids[0])} and {money(lot.bids[0])}. What happened after the first auction?{' '}
    <a href={lot.sourceUrl} target="_blank" rel="noreferrer">Read the second listing<ArrowUpRight size={16} /></a></>;
  if (angle === 'finish') return 'The final six bids took it from ' + money(lot.bids[lot.bids.length - 6]) + ' to ' + money(hammer(lot)) + '.';
  if (angle === 'raise') return 'The penultimate bid was ' + money(lot.bids[lot.bids.length - 2]) + '. The last bidder went to ' + money(hammer(lot)) + '.';
  return 'Bidding opened at ' + money(lot.bids[0]) + ' and closed at ' + money(hammer(lot)) + '.';
}

function Bars({ lot, position, max }: { lot: ArchiveLot; position: number; max: number }) {
  return <svg className="df-bid-bars" viewBox={'0 0 ' + lot.bids.length * 10 + ' 100'}
    preserveAspectRatio="none" aria-hidden="true">
    {lot.bids.map((amount, i) => <rect key={i} x={i * 10} y={100 - amount / max * 100}
      width={8.6} height={amount / max * 100} rx=".6" ry="1.5"
      className={i === position ? 'is-here' : i < position ? 'is-past' : undefined} />)}
  </svg>;
}

function ArchiveLead({ story, cover, onOpen }: { story: ArchiveStory; cover: ArchiveLot; onOpen: () => void }) {
  const { lot, earlier } = story;
  const [failed, setFailed] = useState(false);
  const small = optimizeImageUrl(cover.photo?.url, 'medium');
  const large = optimizeImageUrl(cover.photo?.url, 'large');
  return <PrefetchLink className="df-archive-preview df-archive-lead" to={archivePath(lot.id)} onClick={onOpen}>
    <figure>
      <div className="df-lot-photo">
        <div aria-hidden="true"><MakeIdentity make={cover.make} />
          <strong>{money(hammer(cover))}</strong>Winning bid · {day(cover.end)}
        </div>
        {!failed && small && large && <img className="df-photo" data-image-id={cover.photo?.id} width={600} height={400}
          alt={cover.title + ' in the ' + day(cover.end) + ' listing'} loading="eager" decoding="async"
          referrerPolicy="no-referrer" {...{ fetchpriority: 'high' }}
          sizes="(max-width: 850px) 92vw, (max-width: 1360px) 54vw, 735px"
          srcSet={small + ' 600w, ' + large + ' 1200w'} src={small} onError={() => setFailed(true)} />}
      </div>
      <figcaption>Bring a Trailer · {day(cover.end)} listing</figcaption>
    </figure>
    <div>
      <span className="df-archive-label">Auction archive{earlier && ' · Same car, two auctions'}</span>
      <h2>{headline(story)}</h2>
      <p>{lot.title}</p>
      <div className="df-winning-bids">
        <span>Winning bids</span>
        {(earlier ? [earlier, lot] : [lot]).map(l => <div key={l.id}>
          <time dateTime={l.end}>{day(l.end)}</time><span>{l.bids.length} bids</span><strong>{money(hammer(l))}</strong>
        </div>)}
      </div>
      <span className="df-primary">Replay the bids <ArrowRight size={18} /></span>
    </div>
  </PrefetchLink>;
}

export function ArchivePreview({ onOpen, opening = false }: { onOpen: () => void; opening?: boolean }) {
  const story = edition.stories[0];
  if (!story) return null;
  const { lot, earlier } = story;
  const cover = earlier?.photo ? earlier : lot.photo ? lot : null;
  if (opening && cover) return <ArchiveLead story={story} cover={cover} onOpen={onOpen} />;
  const scale = earlier ? Math.max(hammer(earlier), hammer(lot)) : hammer(lot);
  return <PrefetchLink className="df-archive-preview df-replay-card" to={archivePath(lot.id)} onClick={onOpen}>
    <div>
      <span className="df-archive-label">Bring a Trailer · {earlier ? 'Same car, two auctions' : 'Auction archive'}</span>
      <h2>{headline(story)}</h2>
      <p>{lot.title}</p>
      <span className="df-link">Replay the bids <ArrowRight /></span>
    </div>
    <div className="df-mini-auctions">
      {(earlier ? [earlier, lot] : [lot]).map(l => <div key={l.id}>
        <div><time dateTime={l.end}>{day(l.end)}</time><strong>{money(hammer(l))}</strong></div>
        <Bars lot={l} max={scale} position={l.bids.length - 1} />
        <div><span>{l.bids.length} bids</span><span>Winning bid</span></div>
      </div>)}
      <small>One bar per bid · USD</small>
    </div>
  </PrefetchLink>;
}

function gap(seconds: number) {
  if (seconds < 60) return seconds + ' sec';
  if (seconds < 3600) return Math.floor(seconds / 60) + ' min ' + seconds % 60 + ' sec';
  return (seconds / 3600).toLocaleString('en-US', { maximumFractionDigits: 1 }) + ' hr';
}

function Playback({ lot, started, resume, remember, mark }: {
  lot: ArchiveLot; started: boolean; resume?: number; remember: (position: number) => void; mark: (position: number) => void;
}) {
  const end = lot.bids.length - 1;
  const [position, setPosition] = useState(started ? 0 : resume ?? end);
  const [playing, setPlaying] = useState(started);
  const panel = useRef<HTMLElement>(null);
  useLayoutEffect(() => {
    if (started && panel.current && panel.current.getBoundingClientRect().bottom > window.innerHeight) {
      panel.current.scrollIntoView({ block: 'center', behavior: 'instant' });
    }
  }, [started]);
  const select = (i: number, done = true) => { setPlaying(false); setPosition(i); if (done) mark(i); };
  // The bars and the keyboard-accessible slider operate on the very same
  // bid. Wait for a tap or deliberate horizontal motion so scrolling past
  // the chart doesn't change the selected bid.
  const drag = useRef<{ id: number; x: number; y: number } | null>(null);
  const scrub = (e: PointerEvent<HTMLDivElement>) => {
    const start = drag.current;
    if (!start || e.pointerId !== start.id) return;
    const dx = Math.abs(e.clientX - start.x);
    const dy = Math.abs(e.clientY - start.y);
    if (dy > 6 && dy > dx) { drag.current = null; return; }
    if (e.type === 'pointerup') drag.current = null;
    else if (dx < 5) return;
    const { left, width } = e.currentTarget.getBoundingClientRect();
    if (width > 0) select(Math.min(end, Math.max(0, Math.floor((e.clientX - left) * lot.bids.length / width))), e.type === 'pointerup');
  };
  useEffect(() => {
    if (!playing) return;
    const timer = window.setTimeout(() => {
      if (position + 1 >= end) setPlaying(false);
      setPosition(i => Math.min(i + 1, end));
    }, Math.max(180, Math.min(560, 9000 / end)));
    return () => clearTimeout(timer);
  }, [playing, position, end]);
  const label = 'Bid ' + (position + 1) + ' of ' + lot.bids.length;
  return <section ref={panel} className="df-playback" aria-label="Auction replay">
    <div className="df-playback-top">
      <MakeIdentity make={lot.make} />
      <time dateTime={lot.end}>{day(lot.end)}</time>
    </div>
    <span>{position === end ? 'Winning bid' : position === 0 ? 'Opening bid' : 'Bid amount'}</span>
    <strong>{money(lot.bids[position])}</strong>
    <p>{position > 0 ? '+' + money(lot.bids[position] - lot.bids[position - 1]) +
      ' · ' + gap(lot.gaps[position - 1]) + ' after the previous bid' : 'First recorded bid'}</p>
    <div className="df-playback-foot">
      <div className="df-controls">
        <button type="button" aria-label="Previous bid" disabled={position === 0} onClick={() => select(position - 1)}><ChevronLeft /></button>
        <button type="button" aria-label={playing ? 'Pause' : 'Play bids'} onClick={() => {
          mark(position === end ? 0 : position);
          if (position === end) setPosition(0);
          setPlaying(!playing);
        }}>{playing ? <Pause /> : <Play />}</button>
        <button type="button" aria-label="Next bid" disabled={position === end} onClick={() => select(position + 1)}><ChevronRight /></button>
      </div>
      <span>{label}</span>
    </div>
    <div className="df-scrub" onPointerDown={e => {
      if (!e.isPrimary || e.button !== 0) { drag.current = null; return; }
      e.currentTarget.setPointerCapture(e.pointerId);
      drag.current = { id: e.pointerId, x: e.clientX, y: e.clientY };
    }} onPointerMove={scrub} onPointerUp={scrub} onLostPointerCapture={() => { drag.current = null; }}>
      <Bars lot={lot} max={hammer(lot)} position={position} />
    </div>
    <input type="range" min={0} max={end} value={position} onChange={event => select(Number(event.target.value))}
      aria-label="Bid position" aria-valuetext={label + ', ' + money(lot.bids[position])} />
    <div className="df-playback-source">
      <small>One step per bid · USD</small>
      <PrefetchLink className="df-link" onClick={() => { setPlaying(false); mark(position); remember(position); }}
        to={'/stacks/order-book/' + lot.vehicleId + '?lot=' + lot.id + '&layer=log'}>
        Bid log <ArrowRight size={15} />
      </PrefetchLink>
    </div>
  </section>;
}

function savePage(story: ArchiveStory): Page {
  const { lot, earlier } = story;
  return { key: keyFor(lot.vehicleId, lot.sourceUrl), title: lot.title, note: '', source: 'bat',
    url: lot.sourceUrl, savedAt: Date.now(), receipt: {
      text: [headline(story), earlier && record(earlier), record(lot)].filter(Boolean).join(' · '),
      observed: Date.parse(edition.readAt), archive: { id: lot.id, earlier: earlier?.sourceUrl },
    } };
}

type Cursor = { id: string; position: number; top: number };

function Study({ story, viewer, cursor, remember }: {
  story: ArchiveStory; viewer: string; cursor?: Cursor; remember: (cursor: Cursor) => void;
}) {
  const { lot, earlier } = story;
  const follow = useRecordStep();
  const mark = (id: string, bid: number) => follow({ kind: 'replay', story: lot.id, lot: id, bid });
  const [play, pick] = useState({ lot: earlier && earlier.id === cursor?.id ? earlier : lot, run: 0 });
  const book = useNotebook(viewer);
  const saved = book.pages.find(p => p.key === keyFor(lot.vehicleId, lot.sourceUrl));
  const [writing, setWriting] = useState<Reference[] | null>(null);
  const matches = saved && matchesArchive(saved, story, edition.readAt);
  return <div className="df-study">
    <div className="df-study-text">
      <h1>{headline(story)}</h1>
      <h2>{lot.title}</h2>
      <p>{context(story)}</p>
      {(earlier ? [earlier, lot] : [lot]).map(l => <div className="df-lot-row" key={l.id}>
        {earlier ? <button type="button" onClick={() => { mark(l.id, 0); pick({ lot: l, run: play.run + 1 }); }} aria-pressed={l === play.lot} aria-label={'Replay ' + record(l)}>
          <Play size={16} /><span>{day(l.end)}</span><strong>{money(hammer(l))}</strong><span>{l.bids.length} bids</span>
        </button> : <span>{record(l)}</span>}
        <a href={l.sourceUrl} target="_blank" rel="noreferrer" aria-label={'Original auction on ' + day(l.end)}>BaT <ArrowUpRight size={15} /></a>
      </div>)}
      <small>Winning bids alone don’t establish completed purchases.</small>
      <div className="df-actions">
        {saved && matches && <button type="button" className="df-primary df-compose"
          onClick={() => setWriting([reference(saved)])}>Write with {earlier ? 'both auctions' : 'this auction'} <ArrowRight size={17} /></button>}
        {saved ? <PrefetchLink className="df-secondary" to="/?tab=notebook"><Check size={18} />In notebook</PrefetchLink> :
          <button type="button" className="df-primary" onClick={() => book.save(savePage(story))}>
            <Bookmark size={18} />{earlier ? 'Save both sources' : 'Save source'}
          </button>}
        <PrefetchLink className="df-link" to={'/vehicle/' + lot.vehicleId}>Vehicle history <ArrowRight /></PrefetchLink>
      </div>
      {saved && !matches && <small>Your notebook has a different record of this listing. Open it to review the saved evidence.</small>}
      {!saved && <small>Save the evidence to write a field note with citations in this browser.</small>}
      {writing && <Suspense fallback={<div role="status">Opening field note…</div>}>
        <FieldNote initial={writing} book={book} close={() => setWriting(null)} />
      </Suspense>}
      {book.error && <p role="alert">{book.error}</p>}
    </div>
    <Playback key={play.run} lot={play.lot} started={play.run > 0} resume={cursor?.position}
      mark={position => mark(play.lot.id, position)}
      remember={position => remember({ position, id: play.lot.id, top: window.scrollY })} />
  </div>;
}

export function AuctionArchive({ selected, viewer }: { selected: string | null; viewer: string }) {
  const index = selected === null ? 0 : edition.stories.findIndex(s => s.lot.id === selected);
  const story = edition.stories[index];
  // Back from the log owns its scroll and cursor. Only an explicit
  // reminder link can resume another visit. Never auto-play on return.
  const client = useQueryClient();
  const { state, key } = useLocation();
  const { progress } = useFindsHistory();
  const visit = ['discover', viewer, 'archive', key, selected];
  const [resume] = useState<Cursor | undefined>(() => {
    const step = progress?.step;
    if (state?.follow !== 'replay' || state.at !== progress?.at || step?.kind !== 'replay' ||
      step.story !== story?.lot.id) return;
    const episode = [story.lot, story.earlier].find(l => l?.id === step.lot);
    if (episode && step.bid < episode.bids.length) return { id: episode.id, position: step.bid, top: 0 };
  });
  const cursor = client.getQueryData<Cursor>(visit) ?? (state?.follow === 'replay' ? resume : undefined);
  usePageTitle(story ? story.lot.title + ' · Auction archive' : 'Auction archive');
  const archive = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    if (cursor && cursor === resume) {
      archive.current?.querySelector('.df-playback')?.scrollIntoView?.({ block: 'center', behavior: 'instant' });
    } else {
      window.scrollTo(0, cursor?.top ?? 0);
    }
  }, [index, cursor, resume]);
  return <div className="discover-width df df-archive" ref={archive}>
    <nav aria-label="Auction archive">
      <PrefetchLink to="/" className="df-link"><ChevronLeft />Discover</PrefetchLink>
      <span>Auction archive</span>
      <PrefetchLink to="/?tab=notebook" className="df-link"><Bookmark />Notebook</PrefetchLink>
    </nav>
    {story ? <>
      <Study key={story.lot.id} story={story} viewer={viewer} cursor={cursor}
        remember={position => client.setQueryData(visit, position)} />
      <h2>More from the archive</h2>
    </> : <h1>This auction is outside the current selection.</h1>}
    <div className="df-more-auctions">
      {edition.stories.filter(s => s !== story).map(s =>
        <PrefetchLink key={s.lot.id} to={archivePath(s.lot.id)}>
          <span>{s.lot.title}</span><strong>{headline(s)}</strong><ArrowRight size={19} />
        </PrefetchLink>)}
    </div>
    <details>
      <summary>How the replay works</summary>
      <p>The <a href="/stacks/bid-study-v1.json" target="_blank" rel="noreferrer">Nuke bid study</a> captured {edition.sample.toLocaleString('en-US')} complete
        Bring a Trailer auctions by {day(edition.readAt)}. It sampled auctions near quarter ends. These examples don’t represent the whole market.</p>
      <p>The bars follow bid order. Each height is the amount divided by the winning bid. The replay advances one bid at a time.
        The time between bids comes from the source records. Dates are in UTC.</p>
      {story && <p>Each sequence starts at the winning bid minus the sum of all raises. Applying the recorded percentage increases
        must reproduce the winning bid, total dollars bid and number of bids. The original auctions are linked above.</p>}
    </details>
  </div>;
}
