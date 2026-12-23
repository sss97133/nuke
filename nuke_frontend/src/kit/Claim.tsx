import React, { useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { HeaderPopover } from '../components/vehicle/HeaderPopover';
import type { Claim, Role } from './types';
import { Text } from './Text';
import { day, formatMeasure } from './format';

const SOURCE_KIND_LABEL: Record<Claim['source']['kind'], string> = {
  listing: 'Listing',
  owner: 'Owner',
  image: 'Image',
  document: 'Document',
  agent: 'Agent',
  model: 'Model',
  legacy: 'Legacy record',
};

const SOURCE_LOGO_PATTERNS: Array<{ pattern: RegExp; logo: string }> = [
  { pattern: /\bmecum\b|mecum\.com/i, logo: '/source-logos/mecum.png' },
  { pattern: /\bbring\s*a\s*trailer\b|\bbat\b|bringatrailer\.com/i, logo: '/source-logos/bat.png' },
  { pattern: /\bbarrett[\s-]*jackson\b|barrett-jackson\.com/i, logo: '/source-logos/barrett-jackson.png' },
  { pattern: /\bcars\s*(?:&|and)\s*bids\b|cars_and_bids|carsandbids\.com/i, logo: '/source-logos/cars-and-bids.png' },
  { pattern: /\brm\s*sotheby|rm_sothebys|rmsothebys\.com/i, logo: '/source-logos/rm-sothebys.png' },
  { pattern: /\bgooding\b|goodingco\.com/i, logo: '/source-logos/gooding.png' },
  { pattern: /\bbonhams\b|bonhams\.com/i, logo: '/source-logos/bonhams.png' },
  { pattern: /\bbroad\s*arrow\b|broad_arrow|broadarrowauctions\.com/i, logo: '/source-logos/broad-arrow.png' },
  { pattern: /\bpcarmarket\b|pcarmarket\.com/i, logo: '/source-logos/pcarmarket.png' },
  { pattern: /\bcollecting\s*cars\b|collectingcars\.com/i, logo: '/source-logos/collecting-cars.png' },
  { pattern: /\bsbx\b|sbxcars\.com/i, logo: '/source-logos/sbx-cars.png' },
  { pattern: /\bclassiccars\b|classiccars\.com/i, logo: '/source-logos/classiccars-com.png' },
  { pattern: /\bclassic\.com\b|classic-com/i, logo: '/source-logos/classic-com.png' },
  { pattern: /\bebay\b|ebay\.com/i, logo: '/source-logos/ebay_motors.png' },
  { pattern: /\bfacebook\b|facebook\.com/i, logo: '/source-logos/facebook_marketplace.png' },
  { pattern: /\bcraigslist\b|craigslist\.org/i, logo: '/source-logos/craigslist.png' },
  { pattern: /\bksl\b|ksl\.com/i, logo: '/source-logos/ksl.png' },
  { pattern: /\bhemmings\b|hemmings\.com/i, logo: '/source-logos/hemmings.png' },
  { pattern: /\bhagerty\b|hagerty\.com/i, logo: '/source-logos/hagerty-marketplace.png' },
  { pattern: /\bjames\s*edition\b|jamesedition\.com/i, logo: '/source-logos/jamesedition.png' },
  { pattern: /\bbarn\s*finds?\b|barnfinds\.com/i, logo: '/source-logos/barnfinds.png' },
  { pattern: /\bbeverly\s*hills\s*car\s*club\b|beverlyhillscarclub\.com/i, logo: '/source-logos/beverlyhillscarclub.png' },
  { pattern: /\bmotorious\b|motorious\.com/i, logo: '/source-logos/motorious.png' },
  { pattern: /\bstreetside\s*classics\b|streetsideclassics\.com/i, logo: '/source-logos/streetside-classics.png' },
  { pattern: /\bgrand\s*prix\s*classics\b|grandprixclassics\.com/i, logo: '/source-logos/grand-prix-classics.png' },
  { pattern: /\bvelocity\s*restorations\b|velocityrestorations\.com/i, logo: '/source-logos/velocity-restorations.png' },
  { pattern: /\bvanguard\s*motor\s*sales\b|vanguardmotorsales\.com/i, logo: '/source-logos/vanguard-motor-sales.png' },
  { pattern: /\bgateway\s*classic\s*cars\b|gatewayclassiccars\.com/i, logo: '/source-logos/gateway-classic-cars.png' },
  { pattern: /\bcar\s*(?:&|and)\s*classic\b|carandclassic\.com/i, logo: '/source-logos/carandclassic.png' },
  { pattern: /\bclassic\s*driver\b|classicdriver\.com/i, logo: '/source-logos/classicdriver.png' },
  { pattern: /\bautotrader\s*classics\b|classics\.autotrader\.com/i, logo: '/source-logos/autotrader-classics.png' },
  { pattern: /\bconceptcarz\b|conceptcarz\.com/i, logo: '/source-logos/conceptcarz.png' },
  { pattern: /\bavant[\s-]*garde\s*collection\b|a-gc\.com/i, logo: '/source-logos/avant-garde-collection.png' },
  { pattern: /\b1600\s*veloce\b|1600veloce\.com/i, logo: '/source-logos/1600veloce.png' },
  { pattern: /\bfantasy\s*junction\b|fantasyjunction\.com/i, logo: '/source-logos/fantasy-junction.png' },
  { pattern: /\bgaa\s*classic\s*cars\b|gaaclassiccars\.com/i, logo: '/source-logos/gaa-classic-cars.png' },
];

export function resolveSourceLogo(label?: string | null, url?: string | null): string | null {
  const combined = `${label ?? ''} ${url ?? ''}`.trim();
  if (!combined) return null;
  for (const entry of SOURCE_LOGO_PATTERNS) {
    if (entry.pattern.test(combined)) return entry.logo;
  }
  return null;
}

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
  const priceDisplay =
    claim.source.video?.priceText ??
    (typeof claim.value === 'number' && claim.unit === 'USD' ? formatMeasure(claim.value, 'USD') : String(claim.value));

  return (
    <div className="k-claim__source">
      <p>
        <Text role="label">{claim.priceEvent?.kind === 'bid' ? 'Bid date' : claim.priceEvent?.kind === 'sold' ? 'Sale date' : 'Observed'}</Text>
        <Text role="body">{day(claim.priceEvent?.on ?? claim.observed_at)}</Text>
      </p>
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
      {showRecording && videoOpen && typeof document !== 'undefined' && createPortal(
        <div
          className="k-video-modal-backdrop"
          role="dialog"
          aria-modal="true"
          aria-label="Auction broadcast"
          onKeyDown={e => { if (e.key === 'Escape') { e.stopPropagation(); closeVideo(); } }}
          onClick={closeVideo}
        >
          <div className="k-video-modal" onClick={(e) => e.stopPropagation()}>
            <div className="k-video-modal__head">
              <div className="k-video-modal__brand">
                {logoUrl && <img className="k-video-modal__logo" src={logoUrl} alt={sourceName} />}
                <div className="k-video-modal__titles">
                  <Text role="label">
                    {[sourceName, auctionName, lotNumber ? `LOT ${lotNumber}` : null].filter(Boolean).join(' · ')}
                  </Text>
                  <Text role="entity" dense>
                    {claim.source.video?.title || `${sourceName} broadcast`}
                  </Text>
                </div>
              </div>
              <div className="k-video-modal__meta">
                <Text role="measure">{priceDisplay}</Text>
                <button
                  type="button"
                  className="k-video-modal__close" autoFocus
                  aria-label="Close auction video"
                  onClick={closeVideo}
                >
                  ×
                </button>
              </div>
            </div>
            <div className="k-video-modal__body">
              {recording.embed ? (
                <div className="k-video-modal__player">
                  <iframe
                    className="k-video-modal__iframe"
                    src={recording.embed}
                    title={claim.source.video?.title || 'Auction broadcast'}
                    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture"
                    allowFullScreen
                  />
                </div>
              ) : (
                <div className="k-video-modal__stage">
                  {claim.source.video?.imageUrl && (
                    <img
                      className="k-video-modal__hero"
                      src={claim.source.video.imageUrl}
                      alt={claim.source.video?.title || sourceName}
                    />
                  )}
                  <div className="k-video-modal__overlay">
                    {logoUrl && <img className="k-video-modal__stage-logo" src={logoUrl} alt={sourceName} />}
                    <Text role="label">
                      {[lotLine || sourceName, day(claim.priceEvent?.on ?? claim.observed_at)].filter(Boolean).join(' · ')}
                    </Text>
                    <Text role="figure">{priceDisplay}</Text>
                    <div className="k-video-modal__cta-row">
                      <a
                        className="k-video-modal__watch-btn"
                        href={recording.href}
                        target="_blank"
                        rel="noreferrer"
                      >
                        <span aria-hidden="true">▶</span>
                        <span>Play broadcast ↗</span>
                      </a>
                      {url && (
                        <a
                          className="k-video-modal__lot-btn"
                          href={url}
                          target="_blank"
                          rel="noreferrer"
                        >
                          {lotNumber ? `Open Official Lot ${lotNumber} ↗` : 'Open Official Lot Record ↗'}
                        </a>
                      )}
                    </div>
                  </div>
                </div>
              )}
            </div>
            {recording.embed && (
              <div className="k-video-modal__source">
                {video?.lotPresentation && <Text role="caption">Footage of the lot. The auction result supplies the price.</Text>}
                <a className="k-body k-claim__link" href={recording.href} target="_blank" rel="noreferrer">
                  Open on YouTube{startLabel ? ` at ${startLabel}` : ''} ↗
                </a>
              </div>
            )}
          </div>
        </div>,
        document.body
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
      aria-label={`Inspect the source of ${label ?? text}`} onClick={() => setOpen(value => !value)}>
      <Text role={role}>{text}</Text>
    </button>
    <HeaderPopover open={open} title="Source" width={300} align="right" dismissBoundaryRef={boundary} onClose={() => setOpen(false)}>
      <SourceView claim={claim} linkedRecordingOnly={linkedRecordingOnly} />
      {extra}
    </HeaderPopover>
  </span>;
}
