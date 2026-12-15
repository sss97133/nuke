import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { ArrowRight, ArrowUpRight, Bookmark, Check, ChevronLeft, ChevronRight, Pause, Play } from 'lucide-react';
import edition from 'virtual:discovery-archive';
import { PrefetchLink } from '../../components/PrefetchLink';
import { MakeIdentity } from '../../components/common/MakeIdentity';
import { usePageTitle } from '../../hooks/usePageTitle';
import type { ArchiveLot, ArchiveStory } from './auctionArchiveStudy';
import { archivePath, useNotebook, type Page } from './findNotebook';
import { keyFor, money } from './homeFinds';
import './AuctionArchive.css';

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
  // The outcome columns cannot tell us whether the purchase completed.
  // This account belongs only to the linked BaT relisting, in its prose.
  if (earlier?.id === '5d3946cc-00fd-4c55-bfba-907cf58563e8' && lot.id === '02f5373c-a9e2-4f64-9c2a-5a70eecae5ed' &&
    earlier.sourceUrl.endsWith('/2011-land-rover-range-rover-27') && lot.sourceUrl.endsWith('/2011-land-rover-range-rover-27-2')) {
    return <>The <a href={lot.sourceUrl} target="_blank" rel="noreferrer">second listing</a> says the first deal fell through over an air conditioning problem. It was repaired before the next auction.</>;
  }
  if (earlier) return 'Two auctions for the same vehicle record. The later one drew more bids and closed lower.';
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

export function ArchivePreview({ onOpen }: { onOpen: () => void }) {
  const story = edition.stories[0];
  if (!story) return null;
  const { lot, earlier } = story;
  const scale = earlier ? Math.max(hammer(earlier), hammer(lot)) : hammer(lot);
  return <PrefetchLink className="df-archive-preview" to={archivePath(lot.id)} onClick={onOpen}>
    <div>
      <span className="df-archive-label">From the auction archive</span>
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
      <small>Bring a Trailer · One bar per bid</small>
    </div>
  </PrefetchLink>;
}

function gap(seconds: number) {
  if (seconds < 60) return seconds + ' sec';
  if (seconds < 3600) return Math.floor(seconds / 60) + ' min ' + seconds % 60 + ' sec';
  return (seconds / 3600).toLocaleString('en-US', { maximumFractionDigits: 1 }) + ' hr';
}

function Playback({ lot, started }: { lot: ArchiveLot; started: boolean }) {
  const end = lot.bids.length - 1;
  const [position, setPosition] = useState(started ? 0 : end);
  const [playing, setPlaying] = useState(started);
  const panel = useRef<HTMLElement>(null);
  useLayoutEffect(() => {
    if (started && panel.current && panel.current.getBoundingClientRect().bottom > window.innerHeight) {
      panel.current.scrollIntoView({ block: 'center', behavior: 'instant' });
    }
  }, [started]);
  const select = (i: number) => { setPlaying(false); setPosition(i); };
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
    <span>{position === end ? 'Winning bid' : position === 0 ? 'Opening bid' : label}</span>
    <strong>{money(lot.bids[position])}</strong>
    <p>{position > 0 ? '+' + money(lot.bids[position] - lot.bids[position - 1]) +
      ' · ' + gap(lot.gaps[position - 1]) + ' after the previous bid' : 'First recorded bid'}</p>
    <div className="df-playback-foot">
      <div className="df-controls">
        <button type="button" aria-label="Previous bid" disabled={position === 0} onClick={() => select(position - 1)}><ChevronLeft /></button>
        <button type="button" aria-label={playing ? 'Pause' : 'Play bids'} onClick={() => {
          if (position === end) setPosition(0);
          setPlaying(!playing);
        }}>{playing ? <Pause /> : <Play />}</button>
        <button type="button" aria-label="Next bid" disabled={position === end} onClick={() => select(position + 1)}><ChevronRight /></button>
      </div>
      <span>{label}</span>
    </div>
    <Bars lot={lot} max={hammer(lot)} position={position} />
    <input type="range" min={0} max={end} value={position} onChange={event => select(Number(event.target.value))}
      aria-label="Bid position" aria-valuetext={label + ', ' + money(lot.bids[position])} />
    <small>One step per bid · USD</small>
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

function Study({ story, viewer }: { story: ArchiveStory; viewer: string }) {
  const { lot, earlier } = story;
  const [play, pick] = useState({ lot, run: 0 });
  const book = useNotebook(viewer);
  const saved = book.pages.some(p => p.key === keyFor(lot.vehicleId, lot.sourceUrl));
  return <div className="df-study">
    <div className="df-study-text">
      <h1>{headline(story)}</h1>
      <h2>{lot.title}</h2>
      <p>{context(story)}</p>
      {(earlier ? [earlier, lot] : [lot]).map(l => <div className="df-lot-row" key={l.id}>
        {earlier ? <button type="button" onClick={() => pick({ lot: l, run: play.run + 1 })} aria-pressed={l === play.lot} aria-label={'Replay ' + record(l)}>
          <Play size={16} /><span>{day(l.end)}</span><strong>{money(hammer(l))}</strong><span>{l.bids.length} bids</span>
        </button> : <span>{record(l)}</span>}
        <a href={l.sourceUrl} target="_blank" rel="noreferrer" aria-label={'Original auction on ' + day(l.end)}>BaT <ArrowUpRight size={15} /></a>
      </div>)}
      <small>Winning bids alone don’t establish completed purchases.</small>
      <div className="df-actions">
        {saved ? <PrefetchLink className="df-secondary" to="/?tab=notebook"><Check size={18} />In notebook</PrefetchLink> :
          <button type="button" className="df-primary" onClick={() => book.save(savePage(story))}>
            <Bookmark size={18} />{earlier ? 'Save both sources' : 'Save source'}
          </button>}
        <PrefetchLink className="df-link" to={'/vehicle/' + lot.vehicleId}>Vehicle history <ArrowRight /></PrefetchLink>
      </div>
      {book.error && <p role="alert">{book.error}</p>}
    </div>
    <Playback key={play.run} lot={play.lot} started={play.run > 0} />
  </div>;
}

export function AuctionArchive({ selected, viewer }: { selected: string | null; viewer: string }) {
  const index = selected === null ? 0 : edition.stories.findIndex(s => s.lot.id === selected);
  const story = edition.stories[index];
  usePageTitle(story ? story.lot.title + ' · Auction archive' : 'Auction archive');
  useLayoutEffect(() => { window.scrollTo(0, 0); }, [index]);
  return <div className="discover-width df df-archive">
    <nav aria-label="Auction archive">
      <PrefetchLink to="/" className="df-link"><ChevronLeft />Discover</PrefetchLink>
      <span>Auction archive</span>
      <PrefetchLink to="/?tab=notebook" className="df-link"><Bookmark />Notebook</PrefetchLink>
    </nav>
    {story ? <>
      <Study key={story.lot.id} story={story} viewer={viewer} />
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
