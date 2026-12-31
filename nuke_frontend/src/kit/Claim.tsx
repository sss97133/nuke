import React, { useRef, useState } from 'react';
import { HeaderPopover } from '../components/vehicle/HeaderPopover';
import type { Claim, Role } from './types';
import { Text } from './Text';
import { day, sourceEventDate } from './format';
import { resolveSourceLogo } from './sourceLogo';
import { formatRecordedBid } from '../utils/currency';

// Creating the lazy component has no side effects. Lists that need a source
// mark alone can leave this popover and its recording controls out of the bundle.
const AuctionRecording = /* @__PURE__ */ React.lazy(() => import('./AuctionRecording'));

const SOURCE_KIND_LABEL: Record<Claim['source']['kind'], string> = {
  listing: 'Listing',
  owner: 'Owner',
  image: 'Image',
  document: 'Document',
  agent: 'Agent',
  model: 'Model',
  legacy: 'Legacy record',
};

/** Treat a linked recording and a search for possible footage as different actions. */
function recordingLinks(rawUrl?: string | null, start?: number | null, end?: number | null) {
  const raw = typeof rawUrl === 'string' ? rawUrl.trim() : null;
  if (!raw) return null;
  let url: URL;
  try {
    url = new URL(/^[A-Za-z0-9_-]{11}$/.test(raw) ? `https://www.youtube.com/watch?v=${raw}` : raw);
  } catch { return null; }
  if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password) return null;
  const host = url.hostname.replace(/^(?:www|m)\./, '');
  if (!['youtube.com', 'youtube-nocookie.com', 'youtu.be'].includes(host)) {
    return { href: url.href, embed: null, at: start };
  }
  const id = host === 'youtu.be' ? url.pathname.slice(1)
    : url.pathname === '/watch' ? url.searchParams.get('v')
      : url.pathname.match(/^\/(?:embed|live|shorts)\/([A-Za-z0-9_-]{11})\/?$/)?.[1];
  if (!id || !/^[A-Za-z0-9_-]{11}$/.test(id)) return null;
  // Some recorded links carry the offset in the URL itself. Never replace
  // a conflicting offset with a clip of a different part of the auction.
  const offsets = [...url.searchParams.getAll('t'), ...url.searchParams.getAll('start')];
  if (url.hash.startsWith('#t=')) offsets.push(url.hash.slice(3));
  const supplied = offsets.map(value => {
    if (/^\d+$/.test(value)) return Number(value);
    const match = value && value.match(/^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$/);
    return match ? Number(match[1] ?? 0) * 3600 + Number(match[2] ?? 0) * 60 + Number(match[3] ?? 0) : NaN;
  });
  if (start != null) supplied.push(Math.floor(start));
  if (supplied.some(v => !Number.isSafeInteger(v) || v < 0 || v !== supplied[0])) return null;
  const at = supplied[0] ?? null;
  const params = new URLSearchParams({ autoplay: '1', rel: '0' });
  const watch = new URL('https://www.youtube.com/watch');
  watch.searchParams.set('v', id);
  if (at != null) {
    if (at > 0) params.set('start', String(at));
    watch.searchParams.set('t', `${at}s`);
  }
  if (end != null && Number.isFinite(end) && Math.floor(end) > (at ?? 0)) params.set('end', String(Math.floor(end)));
  return { href: watch.href, at, embed: `https://www.youtube.com/embed/${id}?${params}` };
}

function formatTimestamp(seconds?: number | null): string | null {
  if (seconds == null || !Number.isFinite(seconds) || seconds < 0) return null;
  const total = Math.floor(seconds);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  if (h > 0) return `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
  return `${m}:${String(s).padStart(2, '0')}`;
}

/** The evidence behind a claim: when it was observed, who said it, how far it is trusted, where to read it. */
export function SourceView({ claim, linkedRecordingOnly }: { claim: Claim; linkedRecordingOnly?: boolean }) {
  const [videoOpen, setVideoOpen] = useState(false);
  const play = useRef<HTMLButtonElement>(null);
  const closeVideo = () => { setVideoOpen(false); play.current?.focus(); };
  const url = claim.source.url && /^https?:\/\//i.test(claim.source.url) ? claim.source.url : null;
  const eventDate = sourceEventDate(claim.source);
  const vehicleDay = claim.priceEvent?.kind === 'sold' ? claim.priceEvent.on : null;
  const separateDays = eventDate !== undefined && (!eventDate || eventDate.on !== vehicleDay);
  const unconfirmed = eventDate?.precision === 'unrecorded';
  const saleLabel = separateDays ? 'Date on vehicle record' : unconfirmed ? 'Both records (UTC)' : 'Sale date';
  const sourceName = claim.source.label ?? SOURCE_KIND_LABEL[claim.source.kind];
  const logoUrl = claim.source.logoUrl ?? resolveSourceLogo(claim.source.label, url);
  const lotNumber = claim.source.lotNumber ?? claim.source.video?.lotNumber ?? null;
  const auctionName = claim.source.auctionName ?? claim.source.video?.auctionName ?? null;
  const lotLine = [lotNumber ? `Lot ${lotNumber}` : null, auctionName].filter(Boolean).join(' · ');
  const qualificationRows = [
    ['Claim basis', claim.qualification?.role],
    ['Factory configuration', claim.qualification?.factory_configuration_status],
    ['Current configuration', claim.qualification?.current_configuration_status],
  ].filter((row): row is [string, string] => typeof row[1] === 'string' && row[1].trim().length > 0);

  const reportedAgreement = claim.qualification?.role === 'reported_agreement';
  const highBid = claim.source.method === 'bid';
  const video = claim.source.video;
  const recording = recordingLinks(video?.url, video?.startSeconds, video?.endSeconds);
  const startLabel = formatTimestamp(recording?.at);
  const action = !startLabel ? 'Watch broadcast'
    : video?.lotPresentation ? 'Watch lot footage' : highBid ? 'Watch auction moment' : 'Watch sale moment';
  const showRecording = claim.source.method !== 'ask' && !reportedAgreement && recording;
  const search = url && typeof video?.searchQuery === 'string' && !showRecording && !linkedRecordingOnly && !reportedAgreement && claim.source.method === 'sold'
    ? video.searchQuery.trim() : null;

  return (
    <div className="k-claim__source">
      {separateDays && (
        <p>
          <Text role="label">{unconfirmed ? 'Event record (UTC)' : 'Sale event date (UTC)'}</Text>
          <Text role="body">{day(eventDate?.on)}</Text>
        </p>
      )}
      {(!separateDays || claim.priceEvent || claim.observed_at) && (
        <p>
          <Text role="label">{claim.priceEvent?.kind === 'bid' ? 'Bid date' : claim.priceEvent?.kind === 'sold' ? saleLabel : 'Observed'}</Text>
          <Text role="body">{day(claim.priceEvent?.on ?? claim.observed_at)}</Text>
        </p>
      )}
      {unconfirmed && <Text role="caption">Exact sale day unconfirmed.</Text>}
      {claim.source.reported && <>
        <p>
          <Text role="label">Sold for</Text>
          <Text role="body">{formatRecordedBid(claim.source.reported.amount, claim.source.reported.currency)}</Text>
        </p>
        <Text role="caption">Shown in dollars at the sale day’s exchange rate.</Text>
      </>}
      <p className="k-claim__source-row">
        <Text role="label">Source</Text>
        <span className="k-claim__source-identity">
          {logoUrl && <img className="k-claim__logo" src={logoUrl} alt={sourceName} />}
          <Text role="body">{sourceName}{!reportedAgreement && claim.source.method ? ` · ${claim.source.method}` : ''}</Text>
        </span>
      </p>
      {lotLine && (
        <p>
          <Text role="label">Auction</Text>
          <Text role="body">{lotLine}</Text>
        </p>
      )}
      <p>
        <Text role="label">Trust</Text>
        <Text role="body">{Math.round(Math.min(1, Math.max(0, claim.trust)) * 100)}%</Text>
      </p>
      {(qualificationRows.length > 0 || claim.qualification?.limitation) && (
        <section aria-label="What this establishes">
          <Text role="label">What this establishes</Text>
          {qualificationRows.map(([label, value]) => (
            <p key={label}>
              <Text role="label">{label}</Text>
              <Text role="body">{value.replace(/_/g, ' ').replace(/^./, letter => letter.toUpperCase())}</Text>
            </p>
          ))}
          {claim.qualification?.limitation && <Text role="body">{claim.qualification.limitation}</Text>}
        </section>
      )}
      {(url || showRecording || search) && (
        <div className="k-claim__actions">
          {showRecording && (
            <button
              type="button"
              ref={play} className="k-claim__play-btn"
              onClick={() => setVideoOpen(true)}
              aria-label={action}
            >
              <span className="k-claim__play-icon" aria-hidden="true">▶</span>
              <span>{action}{startLabel ? ` (${startLabel})` : ''}</span>
            </button>
          )}
          {url && (
            <a className="k-body k-claim__link" href={url} target="_blank" rel="noreferrer">
              {lotNumber ? `Open Lot ${lotNumber} ↗` : 'Open source ↗'}
            </a>
          )}
          {search && (
            <a className="k-body k-claim__link k-claim__search" href={`https://www.youtube.com/results?search_query=${encodeURIComponent(search)}`}
              target="_blank" rel="noreferrer">Search YouTube ↗</a>
          )}
        </div>
      )}
      {showRecording && videoOpen && typeof document !== 'undefined' && (
        <React.Suspense fallback={<a className="k-body k-claim__link" href={recording.href} target="_blank" rel="noreferrer">Open recording ↗</a>}>
          <AuctionRecording claim={claim} recording={recording} sourceName={sourceName} logoUrl={logoUrl}
            url={url} lotNumber={lotNumber} auctionName={auctionName} lotLine={lotLine}
            startLabel={startLabel} closeVideo={closeVideo} />
        </React.Suspense>
      )}
    </div>
  );
}

type ClaimViewProps = {
  claim: Claim;
  label?: string;
  role?: Role;
  format?: (value: Claim['value']) => string;
  /** A closed result without a recording should only offer the verified source. */
  linkedRecordingOnly?: boolean;
  /** Rendered under the source, for a drill the caller owns (a stack link, a note). */
  extra?: React.ReactNode;
};

/** A fact on the page. Its value is a button into its evidence; it cannot render without a source. */
export function ClaimView({ claim, label, role = 'measure', format, extra, linkedRecordingOnly }: ClaimViewProps) {
  const [open, setOpen] = useState(false);
  const boundary = useRef<HTMLSpanElement>(null);
  const text = format ? format(claim.value) : String(claim.value);
  return <span ref={boundary} className="k-claim">
    {label && <Text role="label">{label}</Text>}
    <button type="button" className="k-claim__value" aria-haspopup="dialog" aria-expanded={open}
      aria-label={`Inspect the source of ${label && claim.priceEvent ? label + ' ' + text : label ?? text}`} onClick={() => setOpen(value => !value)}>
      <Text role={role}>{text}</Text>
    </button>
    <HeaderPopover open={open} title="Source" width={300} align="right" dismissBoundaryRef={boundary} onClose={() => setOpen(false)}>
      <SourceView claim={claim} linkedRecordingOnly={linkedRecordingOnly} />
      {extra}
    </HeaderPopover>
  </span>;
}
