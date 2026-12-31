import { lazy, Suspense, useEffect, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { DiscoveryReminder } from './DiscoveryReminder';
import { projectNeed } from './discoveryGuide';
import { Sheet } from './FindSheet';
import { PhotoGlass } from './PhotoGlass';
import { ArrowRight, ArrowUpRight, Bookmark, Check, ChevronLeft, ChevronRight, Copy, FilePenLine, Plus } from 'lucide-react';
import { PrefetchLink } from '../../components/PrefetchLink';
import { VehicleIdentity } from '../../components/common/MakeIdentity';
import { Text } from '../../kit';
import { optimizeImageUrl } from '../../lib/imageOptimizer';
import { buildMarketScopeUrl } from '../../lib/search/marketScopeResolver';
import { ageOf, fullAskCount, listingCautions, sellerRole, tidyName } from './listingLabels';
import { askComparison, listingTerms } from './ListingSummary';
import { archivePath, citation, cues, noteUrl, readingList, reference, type Notebook, type Page } from './findNotebook';
import { askUnit, assessment, homeInquiry, otherModelCalls, question, reason, reported, seller } from './projectRead';
import { useFindsHistory } from './useFinds';
import { clockLabel, hour, money, nameOf, related, sourcePaths, type Excerpt, type Find } from './homeFinds';
import { sourceLogoInk } from './sourceLogoInk';
import { sourceName } from './useCapturedListings';
import { useAdPhotos, useListingExcerpt, usePhotoSwipe } from './useDiscovery';
import type { AskPosition, AskPricePopulation } from './useAskBoard';

export type Actions = { open: (f: Find, follow?: 'source' | 'note') => void; book: Notebook; now: number };
const time = (ms: number) => new Date(ms).toLocaleString('en-US', { dateStyle: 'medium', timeStyle: 'short' });
const FieldNote = lazy(() => import('./FieldNote'));

const away = { target: '_blank', rel: 'noreferrer noopener' } as const;

const storySizes = '(max-width: 850px) 90vw, 735px';
const storySources = (photo: string, large: string) => optimizeImageUrl(photo, 'medium') + ' 600w, ' + large + ' 1200w';

export function Photo({ item, large = false, priority = false, preview = false, nextStory }: {
  item: Find; large?: boolean; priority?: boolean; preview?: boolean; nextStory?: Find;
}) {
  const [failed, setFailed] = useState('');
  const [portrait, setPortrait] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const small = item.source === 'craigslist' ? item.photo.replace(/_1200x900\.jpg$/, '_600x450.jpg') : item.photo;
  const preferred = !large ? optimizeImageUrl(small, 'medium') || small : optimizeImageUrl(item.photo, 'large') || item.photo;
  const fallback = preferred === item.photo ? small : item.photo;
  const src = failed === preferred ? fallback : preferred;
  const responsive = large && !failed && item.kind === 'auction';
  const image = useRef<HTMLImageElement>(null);
  const next = responsive && nextStory?.kind === 'auction' ? nextStory.photo : undefined;
  useEffect(() => {
    // Let the current cover finish. Prepare at most one resized photo
    // from the same auction host while the visitor stays on the story.
    if (!loaded || !next || next === item.photo || !item.photo.startsWith('https://bringatrailer.com/') ||
        !next.startsWith('https://bringatrailer.com/')) return;
    const timer = window.setTimeout(() => {
      const { connection } = navigator as Navigator & { connection?: { saveData?: boolean; effectiveType?: string } };
      if (document.hidden || connection?.saveData || (connection?.effectiveType && connection.effectiveType !== '4g')
          || window.matchMedia?.('(prefers-reduced-data: reduce)').matches) return;
      const rect = image.current?.getBoundingClientRect();
      if (!rect?.width || !rect.height || rect.bottom <= 0 || rect.top >= window.innerHeight || document.querySelector('dialog[open]')) return;
      const url = optimizeImageUrl(next, 'large');
      if (!url) return;
      const cover = new Image();
      cover.referrerPolicy = 'no-referrer';
      cover.fetchPriority = 'low';
      cover.decoding = 'async';
      cover.sizes = storySizes;
      cover.srcset = storySources(next, url);
      cover.src = url;
    }, 500);
    return () => clearTimeout(timer);
  }, [loaded, next, item.photo]);
  if (failed === fallback) return <span className="df-no-photo">{item.year}<small>Photo unavailable</small></span>;
  // React 18 sets attributes in order. Chromium can start a request as
  // soon as it sees the URL on a warm visit, before loading="lazy" is set.
  return <>
    {preview && !loaded && !failed && small !== item.photo &&
      <img className="df-preview" alt="" referrerPolicy="no-referrer" src={small} onError={() => setLoaded(true)} />}
    <img ref={image} className={'df-photo' + (portrait ? ' df-portrait' : '')} width={large ? 1200 : 600}
    height={large ? 800 : 400} alt={nameOf(item)} loading={priority ? 'eager' : 'lazy'}
    {...(priority && large && { fetchpriority: 'high' })} decoding="async" referrerPolicy="no-referrer"
    sizes={responsive ? storySizes : undefined}
    srcSet={responsive ? storySources(item.photo, preferred) : undefined}
    src={src}
    onLoad={e => { setLoaded(true); setPortrait(e.currentTarget.naturalWidth < e.currentTarget.naturalHeight); }}
    onError={() => setFailed(src)} />
  </>;
}

function Gallery({ item }: { item: Find }) {
  const { photos, loading } = useAdPhotos(item);
  const [picked, setPicked] = useState('');
  const index = Math.max(0, photos.indexOf(picked));
  const more = photos.length > 1;
  const move = (by: number) => setPicked(photos[(index + by + photos.length) % photos.length]);
  const swipe = usePhotoSwipe(move);
  const next = photos[index + 1];
  useEffect(() => {
    if (!next) return;
    const image = new Image();
    image.referrerPolicy = 'no-referrer';
    image.src = next;
  }, [next]);
  if (!photos.length) return <div className="df-cover df-gallery" role="status" aria-label="Listing photos">
    <span className="df-no-photo"><small>{loading ? 'Loading photos…' : 'No eligible photos available'}</small></span>
  </div>;
  return <div className={'df-cover' + (more ? ' df-gallery' : '')}
    {...swipe}>
    <Photo key={photos[index]} item={{ ...item, photo: photos[index] }} large priority preview={photos[index] === item.photo} />
    {more && <div className="df-controls df-glass">
      <button type="button" onClick={() => move(-1)} aria-label="Previous photo"><ChevronLeft /></button>
      <span aria-live="polite">{index + 1} / {photos.length}</span>
      <button type="button" onClick={() => move(1)} aria-label="Next photo"><ChevronRight /></button>
      <PhotoGlass key={photos[index]} />
    </div>}
  </div>;
}

export function Identity({ item }: { item: Find }) {
  return <VehicleIdentity year={item.year} make={item.make} model={item.model} compact scale="text" vehicleId={item.id} />;
}

export function Byline({ item, now }: { item: Find; now: number }) {
  const [failed, setFailed] = useState(false);
  const name = sourceName(item.source);
  const src = '/source-logos/' + item.source + '.png';
  return <div className="df-byline">
    <a href={item.url} {...away} aria-label={'Original listing on ' + name} title={'Open on ' + name}>
      {failed ? name : <img alt={name} src={src} className={'df-mark-' + sourceLogoInk(src)}
        width={item.source === 'bat' ? 41 : item.source === 'ebay_motors' ? 44 : 24} height={24} onError={() => setFailed(true)} />}
      <ArrowUpRight size={14} />
    </a>
    <span>{clockLabel(item, now)}</span>
  </div>;
}

export function Terms({ item }: { item: Find }) {
  if (item.kind !== 'ask') return null;
  const { row } = item;
  const condition = listingCautions(row);
  return <>
    <span className="df-location">{[[row.city, row.region].filter(Boolean).join(', '), sellerRole(row)].filter(Boolean).join(' · ')}</span>
    {condition && <span className="df-condition">{condition}</span>}
    {item.review && <span className="df-brief">
      <strong>Nuke · {assessment(item.review)}</strong>
      {reported(item.review) && <span>Ad reports · {reported(item.review)}</span>}
      {seller(item.review) && <span>Seller · {seller(item.review)}</span>}
    </span>}
  </>;
}

export function Save({ item, book, label }: { item: Find; book: Notebook; label?: boolean }) {
  const page = book.pages.find(p => p.key === item.key);
  const action = page ? 'Saved' : 'Save';
  return <button type="button" className={'df-save' + (label ? '' : ' df-glass') + (page ? ' is-saved' : '')} aria-pressed={!!page}
    aria-label={(page ? 'Remove from notebook' : 'Save to notebook') + ' — ' + nameOf(item)}
    title={page ? 'Remove from notebook' : 'Save to notebook'}
    onClick={() => {
      if (!page) book.keep(item);
      else if (!page.note || window.confirm('Remove this car and your note from the notebook?')) book.remove(page);
    }}>
    {!label && <PhotoGlass key={item.key} />}
    <Bookmark size={20} fill={page ? 'currentColor' : 'none'} />{label && <span>{action}</span>}
  </button>;
}

function Note({ item, book, account }: { item: Find; book: Notebook; account: Excerpt | null }) {
  const page = book.pages.find(p => p.key === item.key);
  const [draft, setDraft] = useState(page?.note ?? '');
  const [saved, setSaved] = useState(false);
  const params = new URLSearchParams(useLocation().search);
  const { progress } = useFindsHistory();
  const need = params.get('tab') === 'projects' ? projectNeed(params)
    : !params.has('tab') ? homeInquiry(item, progress?.step)?.need : undefined;
  const prompt = item.kind === 'ask' && item.review ? question(item.review, need)
    : account?.ownershipQuestion ? 'What’s the earliest dated record that could confirm the purchase?'
    : item.themes.includes('project') ? 'What has already been done, and what work is left?'
    : item.themes.some(t => ['held', 'original', 'family'].includes(t)) ? 'Which dates can I confirm, and what record is missing?'
    : item.themes.includes('miles') ? 'What dated record would help verify the mileage?' : null;
  return <div className="df-note">
    <label htmlFor="find-note">Research note</label>
    {prompt && !draft && <div className="df-question">
      <p>{prompt}</p>
      <button type="button" className="df-link" onClick={() => {
        setDraft(prompt);
        setSaved(false);
        document.getElementById('find-note')?.focus();
      }}>Use this question</button>
    </div>}
    <textarea id="find-note" rows={3} value={draft} maxLength={5000} onChange={e => { setDraft(e.target.value); setSaved(false); }}
      placeholder="What’s worth coming back to?" />
    <div className="df-note-controls">
      <button type="button" disabled={draft === (page?.note ?? '')} className="df-secondary"
        onClick={() => setSaved(book.keep(item, draft))}>
        {saved && page ? <><Check size={16} />Saved</> : 'Save note'}
      </button>
      <span>Only in this browser</span>
    </div>
  </div>;
}

function ResearchLinks({ item, account }: { item: Find; account: Excerpt | null }) {
  const [copied, setCopied] = useState<'copied' | 'manual' | null>(null);
  const text = citation(item, account);
  return <>
    <div className="df-research">
      <PrefetchLink className="df-link" to={'/vehicle/' + item.id}>Vehicle history <ArrowRight /></PrefetchLink>
      <button className="df-link" type="button" aria-live="polite" onClick={async () => {
        try { await navigator.clipboard.writeText(text); setCopied('copied'); }
        catch { setCopied('manual'); }
      }}>
        {copied === 'copied' ? <>Copied <Check /></> : <>Copy citation <Copy /></>}
      </button>
    </div>
    {copied === 'manual' && <textarea aria-label="Listing citation" readOnly rows={5} value={text}
      onFocus={e => e.currentTarget.select()} />}
  </>;
}

function Sources({ sample, total = sample.n }: { sample: AskPricePopulation; total?: number }) {
  const sources = Object.entries(sample.by_source ?? {}).sort((a,b) => b[1] - a[1]);
  if (!sources.length || sources.reduce((sum, [, count]) => sum + count, 0) !== total) return null;
  return <div className="df-sources">{sources.map(([name, count]) => name + ' (' + count + ')').join(' · ')}</div>;
}

// The median includes prices with no sale date. Only the dated subset
// contributes to the date range and the recent sales count.
function SaleDates({ sold }: { sold: NonNullable<AskPosition['sold']> }) {
  const { first_on: first, last_on: last, n, recency } = sold;
  const through = sold.as_of.slice(0, 10);
  const valid = recency && Number.isSafeInteger(recency.dated) && Number.isSafeInteger(recency.days_730)
    && recency.days_730 >= 0 && recency.days_730 <= recency.dated && recency.dated <= n;
  const dates = first && last && first <= last && last <= through && (!valid || recency.dated > 0);
  return <>
    {dates && <p>Known sale dates · {first === last ? first : first + ' – ' + last}</p>}
    {valid && <p>{recency.dated} dated{recency.dated < n && ' · ' + (n - recency.dated) + ' undated'}
      <br />{recency.days_730} in the 730 days through {through}.</p>}
  </>;
}

function AskEvidence({ item, now, evidence, reviewPending }: {
  item: Extract<Find, { kind: 'ask' }>; now: number; evidence: Excerpt | null | undefined; reviewPending: boolean;
}) {
  const { row } = item;
  const comparison = reviewPending || evidence === undefined ? null : askComparison(row, now);
  const unconfirmed = !evidence && item.source !== 'craigslist';
  const terms = listingTerms(row);
  const { family, family_id: familyId, asked, sold } = row.position ?? {};
  const total = asked && fullAskCount(asked.n, asked.by_source);
  const excludesOne = asked && total === asked.n + 1;
  const market = familyId && family && buildMarketScopeUrl({ make: item.make, family: familyId, family_name: family });
  const review = item.review;
  return <>
    <div className="df-place">{[[row.city, row.region].filter(Boolean).join(', '), sellerRole(row)].filter(Boolean).join(' · ')}</div>
    {terms && <p>{terms}</p>}
    {item.source === 'craigslist' && !row.observation_id && <p>Only the search result is linked. Check the original ad for condition and terms.</p>}
    {unconfirmed && evidence === null && <p>Check the original ad for condition and terms.</p>}
    {review && <div className="df-assessment">
      <strong>Nuke’s take · {assessment(review)}</strong>
      <p>{reason(review)}</p>
      {seller(review) && <p>Seller · {seller(review)}</p>}
      {reported(review) && <p>Ad reports · {reported(review)}</p>}
      <small>Based on the ad. No independent inspection. {askUnit}</small>
    </div>}
    {comparison && market && asked && <div className="df-comparison">
      {!unconfirmed && !review && <>
        <Text role="label">{excludesOne ? 'Asking prices' : 'Other asking prices'} for the {row.year} {family}</Text>
        <Text role="entity" as="p">{comparison}</Text>
        <Text role="body">This ask is below {asked.n - asked.at_or_below!} of {asked.n} others. Condition and equipment vary.</Text>
      </>}
      <details className="df-evidence">
        <summary>See price evidence</summary>
        <strong>{excludesOne ? 'Full asking price sample' : 'Other classified ads'}</strong>
        {excludesOne && <p>The median and source counts cover {total} ads. The price comparison leaves this ad out and uses {asked.n} others.</p>}
        {review && <p>These are model-year asking prices. Condition, included parts and repair needs can differ.</p>}
        {(unconfirmed || review) && <p>{row.year} {family} · {comparison}</p>}
        {review && !unconfirmed && <p>{asked.n - asked.at_or_below!} of {asked.n} other ads asked more.</p>}
        <p>Middle half from {money(asked.p25!)} to {money(asked.p75!)}. The sample covers the 365 days through {time(Date.parse(asked.as_of))}.</p>
        <Sources sample={asked} total={total ?? asked.n} />
        {sold && sold.n >= 10 && sold.p50 && sold.as_of === asked.as_of && <>
          <strong>Recorded sales</strong>
          <p>{money(sold.p50)} median across {sold.n} sales.</p>
          <SaleDates sold={sold} />
          <Sources sample={sold} />
        </>}
        <PrefetchLink className="df-link" to={market}>Explore the {family} market <ArrowRight /></PrefetchLink>
      </details>
    </div>}
  </>;
}

function RelatedAds({ title, items, open, contrast = false }: {
  title: string; items: Find[]; open: Actions['open']; contrast?: boolean;
}) {
  if (!items.length) return null;
  return <section className="df-related" aria-label={title}>
    <h3>{title}</h3>
    {items.map(f => <button type="button" key={f.key} onClick={() => open(f)}>
      <span className="df-thumb"><Photo item={f} /></span>
      <span><Identity item={f} />
        <small>{f.headline}{contrast && f.kind === 'ask' && f.row.region && ' · ' + f.row.region}</small>
        {contrast && f.kind === 'ask' && f.review && <small>Nuke · {assessment(f.review)}</small>}
      </span>
      <ArrowRight size={20} />
    </button>)}
  </section>;
}

export function Reader({ item: current, findKey, waiting, retry, actions, close, back, all, reviewPending = false, follow, inspected }: {
  item?: Find; findKey: string; waiting: boolean; retry?: () => void; actions: Actions; close: () => void; back?: () => void;
  all: Find[]; reviewPending?: boolean; follow?: string; inspected: (item: Find) => void;
}) {
  const { book, open, now } = actions;
  const evidence = useListingExcerpt(current, now);
  const account = evidence ?? null;
  // A refresh can remove a listing while someone is writing. Leave that
  // editor mounted with its original receipt, but retire the live terms.
  const [last, setLast] = useState(current);
  useEffect(() => { if (current) setLast(current); }, [current]);
  const item = current || (last?.key === findKey ? last : undefined);
  const saved = book.pages.find(p => p.key === findKey);
  const source = useRef<HTMLDetailsElement>(null);
  const subject = useRef<HTMLHeadingElement>(null);
  const checking = follow === 'source';
  const writing = follow === 'note';
  const itemKey = item?.key;
  useEffect(() => {
    if (!itemKey || (!checking && !writing)) return;
    if (checking && source.current) source.current.open = true;
    // Land on the car and the question, not the capture metadata or a
    // blank keyboard. A late excerpt can then fill in under the title.
    subject.current?.focus({ preventScroll: true });
    subject.current?.scrollIntoView?.({ block: 'start', behavior: 'instant' });
  }, [checking, writing, itemKey]);
  const review = current?.kind === 'ask' ? current.review : undefined;
  const { profile, record, listing } = sourcePaths(findKey, current ?
    account?.observation ?? (current.kind === 'ask' && review ? current.row.observation_id ?? undefined : undefined) : saved?.receipt?.observation);
  const alternatives = current ? otherModelCalls(current, all) : [];
  const next = item && related(item, alternatives.length
    ? all.filter(f => !alternatives.some(p => p.id === f.id || p.url === f.url ||
        (f.kind === 'ask' && p.row.observation_id === f.row.observation_id))) : all);
  const seen = item && ageOf(new Date(item.observed).toISOString(), now);
  return <Sheet title={item ? nameOf(item) : 'Listing'} changed={findKey} close={close} back={back}>
    {!item ? <div className="df-sheet-text">
      <h2 aria-live="polite">{waiting ? 'Opening listing…' :
        saved?.title || (retry ? 'We couldn’t load this listing' : 'No current match')}</h2>
      {!waiting && <>
        {retry ? <>
          {saved && <p role="status">We couldn’t load this listing.</p>}
          <div className="df-actions"><button type="button" className="df-primary" onClick={retry}>Try again</button></div>
        </> : <p>This listing is outside the current selection. Its availability is unknown.</p>}
        {profile && <PrefetchLink to={profile} className="df-link">Open vehicle history <ArrowRight /></PrefetchLink>}
        {listing && !saved?.receipt?.noListing && <PrefetchLink to={listing} className="df-link">Preserved listing text <ArrowRight /></PrefetchLink>}
        {record && <PrefetchLink to={record} className="df-link">Saved observation <ArrowRight /></PrefetchLink>}
        {saved && <a href={saved.url} {...away} className="df-link">Original listing <ArrowUpRight /></a>}
      </>}
    </div> : <div key={item.key}>
      <Gallery item={item} />
      <div className="df-sheet-text">
        {current && <Byline item={item} now={now} />}
        <h2 ref={subject} tabIndex={-1} className="df-subject"><Identity item={item} /></h2>
        {checking && item.kind === 'auction' ? <div className="df-proof">
          <small>Listing title</small>
          <blockquote>“{item.title}”</blockquote>
          {account?.text && <>
            <small>From the description</small>
            <blockquote>“{account.detail || account.text}”</blockquote>
          </>}
          {account?.ownershipQuestion && <p><strong>Nuke asks</strong> · {account.ownershipQuestion}</p>}
        </div> : current && <div className="df-dek">{item.kind === 'auction' && account?.ownershipQuestion
          ? 'The title says ' + item.years + (item.years === 1 ? ' year. ' : ' years. ') + account.ownershipQuestion
          : item.headline}</div>}
        {writing && <Note item={item} book={book} account={account} />}
        {account?.text && !(checking && item.kind === 'auction') && <figure className="df-excerpt">
          <blockquote>“{account.text}”</blockquote>
          <figcaption>{item.kind === 'ask' ? 'Seller on ' : ''}{sourceName(item.source)} · {account.captured
            ? 'Captured ' + time(Date.parse(account.captured)) : 'Recorded ' + time(Date.parse(account.recorded))}</figcaption>
        </figure>}
        {!current ? <p role="status">This listing left the current selection. Its availability is unknown. You can still save your note.</p>
        : item.kind === 'ask' ? <AskEvidence item={item} now={now} evidence={evidence} reviewPending={reviewPending} /> : <>
          <div className="df-sale">{item.bid ? <strong>{money(item.bid)} bid</strong> : null}
            {item.noReserve && <span>No reserve</span>}<span>Scheduled close {time(item.end)}</span>
          </div>
        </>}
        <div className="df-provenance">
          {item.kind === 'auction' ? 'Auction board' : 'Listing observed'} {seen === 'now' ? 'just now' : seen + ' ago'}.
          {' '}Check the original for updates.
        </div>
        <div className="df-actions">
          <a href={item.url} onClick={() => inspected(item)} className="df-primary" {...away}>Original listing <ArrowUpRight size={17} /></a>
          <Save item={item} book={book} label />
        </div>
        {book.error && <p role="alert">{book.error}</p>}
        <ResearchLinks item={item} account={account} />
        <details className="df-evidence" ref={source}>
          <summary onClick={() => { if (!source.current?.open) inspected(item); }}>
            {checking ? 'How Nuke recorded this' : item.kind === 'auction' ? 'Listing title and source' : 'Listing source'}
          </summary>
          {item.kind === 'auction' && !checking && <p>“{item.title}”</p>}
          {checking && item.kind === 'auction' && account?.detail && account.text !== account.detail &&
            <p>“{account.text}”</p>}
          <p>{sourceName(item.source)} · {item.kind === 'auction' ? 'Board updated' : 'Listing observed'} {time(item.observed)}</p>
          <a href={item.url} {...away}>{item.url}</a>
          {review && <p>{review.matched_by === 'pointer' ? 'Observation linked by the listing.' :
            'Only matching Marketplace ad within five minutes of the listing check.'}</p>}
          {review && !account && <>
            <p>Ad recorded {time(Date.parse(review.recorded_at))}. Received {time(Date.parse(review.ingested_at))}.
              {' '}Capture time and completeness unknown. Seller claims remain unverified.</p>
            <p>Extraction method {review.method}</p>
            <p>The observation shows selected fields. Check the original ad for the seller’s words.</p>
            {record && <PrefetchLink className="df-link" to={record}>Inspect the observation <ArrowRight /></PrefetchLink>}
          </>}
          {account && <>
            <p>{account.text ? 'Excerpt' : 'Listing'} recorded {time(Date.parse(account.recorded))}. Received {time(Date.parse(account.ingested))}.
              {' '}Capture time {account.captured ? time(Date.parse(account.captured)) : 'unknown'}.</p>
            <p>Original event time and completeness unknown. Seller claims remain unverified.</p>
            <p>Extraction method {account.method ?? 'unknown'} · Extractor self-score {account.confidence ?? 'unknown'}</p>
            {listing && <PrefetchLink to={listing} className="df-link">Preserved listing text <ArrowRight /></PrefetchLink>}
            {record && <PrefetchLink className="df-link" to={record}>
              Inspect the observation <ArrowRight />
            </PrefetchLink>}
          </>}
        </details>
        {!writing && <Note item={item} book={book} account={account} />}
        <RelatedAds title="Same model, different calls" items={alternatives} open={open} contrast />
        {next && <RelatedAds title={next.title} items={next.items} open={open} />}
      </div>
    </div>}
  </Sheet>;
}

function EditPage({ page, book, close }: { page?: Page; book: Notebook; close: () => void }) {
  const [title, setTitle] = useState(page?.title || '');
  const [url, setUrl] = useState(page?.url || '');
  const [note, setNote] = useState(page?.note || '');
  const [warning, setWarning] = useState('');
  const heading = page ? 'Edit note' : 'Keep a lead';
  const hints = cues(note);
  return <Sheet title={heading} changed={page?.key ?? 'new'} close={close}>
    <form className="df-sheet-text df-editor" autoComplete="off" onSubmit={e => {
      e.preventDefault();
      if (url.trim() && !noteUrl(url.trim())) return setWarning('Use an https link or leave the link blank.');
      const entry = { key: page?.key ?? 'note.' + crypto.randomUUID(), title: title.trim(), note: note.trim(),
        source: page?.source, url: url.trim(), receipt: page?.receipt, savedAt: Date.now() };
      if (entry.title && book.save(entry)) close();
    }}>
      <h2>{heading}</h2>
      <p>Saved in this browser only. Leave out personal contact details.</p>
      <label>Title<input required disabled={!!page?.source} maxLength={150} value={title}
        placeholder="Car, question or idea" onChange={e => setTitle(e.target.value)} /></label>
      <label>Source link (optional)<input type="url" disabled={!!page?.source} value={url} placeholder="https://"
        onChange={e => { setUrl(e.target.value); setWarning(''); }} /></label>
      <label>Note<textarea rows={6} maxLength={5000} value={note} onChange={e => setNote(e.target.value)}
        placeholder="What caught your eye?" /></label>
      {hints.length > 0 && <p className="df-hints">From your note · {hints.join(' · ')}</p>}
      {(warning || book.error) && <p role="alert">{warning || book.error}</p>}
      <button type="submit" disabled={!title.trim()} className="df-primary">Save to notebook</button>
    </form>
  </Sheet>;
}

function download(pages: Page[]) {
  const file = new Blob([readingList(pages)], { type: 'text/plain;charset=utf-8' });
  const link = document.createElement('a');
  link.href = URL.createObjectURL(file);
  link.download = 'Nuke notebook.txt';
  link.click();
  window.setTimeout(() => URL.revokeObjectURL(link.href), 5000);
}

export function NotebookView({ actions: { book, open }, all, guest, reset }: {
  actions: Actions; all: Find[]; guest: boolean; reset: () => void;
}) {
  const history = useFindsHistory();
  const { state } = useLocation();
  const [resume] = useState(() => {
    const progress = history.progress;
    if (!progress || state?.follow !== 'saved' || state.at !== progress.at || progress.step.kind !== 'saved') return;
    const { page } = progress.step;
    return book.pages.find(p => p.key === page.key && p.savedAt === page.savedAt);
  });
  const [edit, setEdit] = useState<Page | 'new' | null>(() =>
    resume && !resume.references && !resume.note ? resume : null);
  const [field, setField] = useState<Page | 'new' | 'from-note' | null>(() =>
    resume?.references ? resume : resume?.note ? 'from-note' : null);
  const recent = history.looks.filter(l => Date.now() - l.at < 7 * 24 * hour && /^[\da-f-]{36}$/i.test(l.id)).slice(0, 6);
  return <div className="df-notebook">
    <div className="df-notebook-heading">
      <h1>Notebook</h1>
      <button type="button" className="df-primary" onClick={() => setEdit('new')}><Plus size={19} />Add a lead</button>
    </div>
    <p>{guest ? 'Saved in this browser. Anyone using it as a guest can see these notes.' : 'Saved for this account in this browser only.'}</p>
    <DiscoveryReminder pages={book.pages} all={all} notebook />
    {book.pages.some(p => !p.references) && <button type="button" className="df-link df-write"
      onClick={() => setField('new')}><FilePenLine size={17} />Make a field note</button>}
    {!book.pages.length && <div className="df-empty">
      <Bookmark size={36} />
      <h2>Keep a car or start with a clue.</h2>
      <p>Use the bookmark on a car, or add a lead from a post, a conversation or a listing.</p>
      <PrefetchLink className="df-link" to="/">Discover cars <ArrowRight /></PrefetchLink>
    </div>}
    {book.pages.map(page => {
      const current = all.find(f => f.key === page.key);
      const hints = !page.source && !page.references ? cues(page.note) : [];
      const { profile, record, listing } = sourcePaths(page.key, page.receipt?.observation);
      const archive = page.receipt?.archive;
      return <article className="df-page" key={page.key}>
        {current && <button className="df-thumb" type="button" onClick={() => open(current)}><Photo item={current} /></button>}
        <div>
          <Text role="caption">Saved {time(page.savedAt)}</Text>
          <h2>{current ? <button type="button" onClick={() => open(current)}><Identity item={current} /></button> : page.title}</h2>
          {page.references && <p className="df-hints">Field note · {page.references.length} {page.references.length === 1 ? 'source' : 'sources'}</p>}
          {page.receipt && <p className="df-hints">{page.receipt.text} · Observed {time(page.receipt.observed)}</p>}
          {hints.length > 0 && <p className="df-hints">From your note · {hints.join(' · ')}</p>}
          {page.note && <p className="df-copy">{page.note}</p>}
          <div className="df-page-links">
            {archive && <PrefetchLink to={archivePath(archive.id)}>Replay bids</PrefetchLink>}
            {current ? <button type="button" onClick={() => open(current)}>Read</button>
              : profile && <PrefetchLink to={profile}>Vehicle history</PrefetchLink>}
            {listing && !page.receipt?.noListing && <PrefetchLink to={listing}>Listing text</PrefetchLink>}
            {record && <PrefetchLink to={record}>Observation</PrefetchLink>}
            {archive?.earlier && <a href={archive.earlier} {...away}>Earlier auction <ArrowUpRight size={15} /></a>}
            {page.url && <a href={page.url} {...away}>{archive?.earlier ? 'Later auction' : page.source ? sourceName(page.source) : 'Source'} <ArrowUpRight size={15} /></a>}
            {page.references ? <button type="button" onClick={() => setField(page)}>Open field note</button> :
              <button type="button" onClick={() => setEdit(page)}>Edit note</button>}
            <button type="button" onClick={() => { if (window.confirm('Remove this entry from the notebook?')) book.remove(page); }}>Remove</button>
          </div>
        </div>
      </article>;
    })}
    {book.pages.length > 0 && <button className="df-secondary" type="button" onClick={() => download(book.pages)}>
      Download notes and sources
    </button>}
    <section className="df-recent">
      <div className="df-heading">
        <h2>{recent.length ? 'Recently viewed' : 'This tab'}</h2>
        {(history.looks.length > 0 || history.progress) && <button type="button" onClick={() => { history.forget(); reset(); }}>Clear history</button>}
      </div>
      <p>{history.paused ? 'History and reminders are paused. Saved notes stay in this browser.' :
        'Opens in this tab help choose future finds. Your last step gives you a way back. Pausing clears this history and keeps your notes.'}</p>
      <button type="button" onClick={() => { history.pause(!history.paused); reset(); }}>
        {history.paused ? 'Resume history' : 'Pause history'}
      </button>
      {recent.map(look => {
        const f = all.find(x => x.id === look.id);
        return <PrefetchLink key={look.id} to={'/vehicle/' + look.id}>
          {f ? <Identity item={f} /> : <VehicleIdentity year={look.year} make={tidyName(look.make)} model={tidyName(look.model)} compact scale="text" />}
          <ArrowRight size={18} />
        </PrefetchLink>;
      })}
    </section>
    {field && <Suspense fallback={<div role="status">Opening field note…</div>}>
      <FieldNote page={typeof field === 'string' ? undefined : field}
        initial={field === 'from-note' && resume ? [reference(resume)] : undefined} book={book} close={() => setField(null)} />
    </Suspense>}
    {edit && <EditPage page={edit === 'new' ? undefined : edit} book={book} close={() => setEdit(null)} />}
  </div>;
}
