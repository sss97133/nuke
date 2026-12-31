import React, { useEffect, useMemo, useRef, useState } from 'react';
import { HeaderPopover } from '../../components/vehicle/HeaderPopover';
import type { AuctionPulse } from './types';
import type { adAsk, classifiedAsk, relistedResult } from './relistedResult';
import type { TimelineReadState } from './loadVehicleData';
import { isAuctionPresentation, hasFreshAuctionFeed, AUCTION_FEED_FRESH_MS } from './buildAuctionPulse';
import type { ContributionDay } from './useContributionDays';
import { auctionDiscussionUrl } from './auctionDiscussion';
import { publicSourceName } from '../../lib/publicCopy';
import { formatRecordedBid } from '../../utils/currency';
import { recordedSaleDay } from './HeaderPriceClaim';
import type { Claim } from '../../kit';

type ActivityEvent = { id?: string; vehicle_id?: string; event_date?: string; event_type?: string; title?: string; is_superseded?: boolean; metadata?: { status?: string }; auctionUrl?: string | null;
  /** The header's own word for this event, and the listing that states it. */
  word?: string; sourceUrl?: string | null; platform?: string | null };
const MEANINGFUL = /^(work|maintenance|repair|restoration|photo|image|document|sale|auction|bid|comment|purchase|ownership|transfer|inspection|mileage|service|communication)/;

/** The contribution days the timeline bar shows (photos filed, work, paper) as activity: a day of photos is activity
 *  whether or not an event row was written for it (the Firebird read "Active 395d ago" with 448 photos filed that week). */
export function contributionActivity(vehicleId: string, days: ContributionDay[]): ActivityEvent[] {
  return days.filter(d => ['photo', 'work', 'document'].includes(d.kind) && Number.isFinite(d.n) && d.n > 0 && /^\d{4}-\d{2}-\d{2}$/.test(d.day))
    .map(d => ({ vehicle_id: vehicleId, event_date: d.day, event_type: d.kind,
      title: d.kind === 'photo' ? 'Photographs' : d.kind === 'document' ? 'Documents' : 'Work recorded' }));
}

const CLOSED = ['sold', 'ended', 'unsold', 'reserve_not_met', 'no_sale', 'bid-goes-on'];
/** The sale or high bid the header's price already dates, else the close the auction's own record states. The record
 *  alone never says "sold": Mecum files a sale date on lots that went unsold. A passed deadline is not a close. */
export function auctionActivity(price: Claim<number> | null | undefined, pulse: AuctionPulse | null): ActivityEvent | null {
  const sale = price && recordedSaleDay(price);
  const listing = { sourceUrl: price?.source.url, platform: price?.source.label };
  if (sale) return { ...listing, event_date: sale.on, event_type: 'sale', word: sale.exact ? 'Sold' : 'Sale', title: sale.exact ? 'Sold' : 'Sale record' };
  if (price?.priceEvent?.kind === 'bid') return { ...listing, event_date: price.priceEvent.on, event_type: 'bid', word: 'Bid', title: 'High bid' };
  if (!pulse?.end_date || !CLOSED.includes(pulse.listing_status) || !isAuctionPresentation(pulse)) return null;
  return { event_date: pulse.end_date, event_type: 'auction', word: 'Closed', title: 'Auction closed', sourceUrl: pulse.listing_url, platform: pulse.platform };
}

export function elapsedActivity(iso: string, now: number): string {
  if (/^\d{4}-\d{2}-\d{2}$/.test(iso)) {
    const today = Date.parse(new Date(now).toLocaleDateString('en-CA'));
    const days = Math.max(0, Math.round((today - Date.parse(iso)) / 86400000));
    return days === 0 ? 'today' : `${days}d ago`;
  }
  const minutes = Math.max(0, Math.floor((now - Date.parse(iso)) / 60000));
  if (minutes < 1) return 'just now';
  if (minutes < 60) return `${minutes}m ago`;
  if (minutes < 1440) return `${Math.floor(minutes / 60)}h ago`;
  return `${Math.floor(minutes / 1440)}d ago`;
}

export function selectProfileActivity(vehicleId: string, events: ActivityEvent[], pulse: AuctionPulse | null, now: number, days: ContributionDay[] = [], price?: Claim<number> | null) {
  const sourceAt = pulse?.source_observed_at;
  const sourceTime = sourceAt ? Date.parse(sourceAt) : NaN;
  const live = !!pulse && isAuctionPresentation(pulse) && hasFreshAuctionFeed(pulse.listing_status, pulse.end_date, sourceAt, now);
  // Bidding is open whether or not the house was read in the last minutes; only the bid ages.
  const biddable = !!pulse && isAuctionPresentation(pulse) && ['active', 'live'].includes(pulse.listing_status) && Date.parse(pulse.end_date ?? '') > now;
  const auctionUrl = auctionDiscussionUrl(pulse?.listing_url);
  const auctionEvents: ActivityEvent[] = pulse ? [
    { event_date: pulse.last_bid_at ?? undefined, event_type: 'bid', title: 'Recorded auction bid', auctionUrl },
    // The discussion also includes seller replies and platform result notices.
    { event_date: pulse.last_comment_at ?? undefined, event_type: 'comment', title: 'Recorded auction post', auctionUrl },
  ] : [];
  const closed = auctionActivity(price, pulse);
  const latest = [...events, ...auctionEvents, ...(closed ? [closed] : []), ...contributionActivity(vehicleId, days)].filter(event => (!event.vehicle_id || event.vehicle_id === vehicleId) && !event.is_superseded
    && MEANINGFUL.test(event.event_type ?? '') && !['planned', 'cancelled', 'failed'].includes(event.metadata?.status ?? '')
    && event.event_date && Number.isFinite(Date.parse(event.event_date)) && Date.parse(event.event_date) <= now)
    .sort((a, b) => Date.parse(b.event_date!) - Date.parse(a.event_date!))[0];
  return { live, biddable, latest, sourceAt: Number.isFinite(sourceTime) ? sourceAt : null };
}

type Offer = NonNullable<ReturnType<typeof classifiedAsk>>;
type Ad = NonNullable<ReturnType<typeof adAsk>>;

const local = (at: string) => new Date(at).toLocaleString('en-US', {
  month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit', timeZoneName: 'short',
});
/** "Nov 18", with its year once that is not this one. */
const adDay = (at: string, now: number) => new Date(at).toLocaleDateString('en-US', { month: 'short', day: 'numeric',
  year: new Date(at).getFullYear() === new Date(now).getFullYear() ? undefined : 'numeric' });

/** The one ad behind the header's asking price: when it was last seen, gone, or marked sold by its seller. */
function AdEvidence({ ad }: { ad: Ad }) {
  const site = publicSourceName(ad.site, ad.url);
  const { sold } = ad;
  return <section className="vp-ask-history" aria-label={`Ad on ${site}`}>
    <strong>{site}</strong>
    {sold ? <p>The seller marked it sold{sold.within && ` within ${sold.within} of listing it`}.
      {sold.listed && <> Listed <time dateTime={sold.listed}>{local(sold.listed)}</time>.</>} Seen as sold <time dateTime={sold.by}>{local(sold.by)}</time>.
      What it sold for is not stated.</p>
    : <p>{ad.state === 'ended' ? 'The ad was gone by' : ad.state === 'seen' ? 'Ad seen on' : 'Ad last seen on'} <time dateTime={ad.checked}>{local(ad.checked)}</time>.
      {ad.state !== 'seen' && ' Sale outcome unknown.'}</p>}
    {ad.url && <a className="vp-header-history" href={ad.url} target="_blank" rel="noopener noreferrer">
      {ad.state === 'ended' ? 'Original link' : `View on ${site}`} ↗
    </a>}
  </section>;
}

/** Each price has its own currency evidence, even within a single listing. */
export function ClassifiedEvidence({ offer, link = false }: { offer: Offer; link?: boolean }) {
  const units = [...new Set(offer.reports.flatMap(r => r.unit ?? []))].join(', ');
  return <section className="vp-ask-history" aria-label="Craigslist price history">
    <strong>Craigslist · {offer.post}</strong>
    <p>{offer.removed ? 'The ad was gone when checked on' : 'Ad seen on'} <time dateTime={offer.checked}>{local(offer.checked)}</time>.
      {offer.removed && ' Sale outcome unknown.'}</p>
    <p>Asking prices when observed · {!units ? 'Currency unrecorded'
      : offer.reports.every(r => r.unit) ? units : `${units} where marked. Other amounts have no recorded currency.`}</p>
    <ol>{offer.reports.map(r => <li key={r.id}>
      <time dateTime={r.at}>{local(r.at)}</time>
      <strong>{formatRecordedBid(r.amount, r.unit)}</strong>
    </li>)}</ol>
    {link && <a className="vp-header-history" href={offer.url} target="_blank" rel="noopener noreferrer">
      {offer.removed ? 'Original link · removed' : 'View on Craigslist'} ↗
    </a>}
  </section>;
}

export default function ProfileActivity({ vehicleId, offer, ad, price, trackerClose, events, pulse, days, readState, open, onToggle, onClose, boundaryRef }: {
  offer?: Offer | null;
  /** The ad behind an asking price without a dated form of its own. */
  ad?: Ad | null;
  /** The header's price claim: it dates the car's last sale or a closed lot's high bid. */
  price?: Claim<number> | null;
  trackerClose?: ReturnType<typeof relistedResult>;
  vehicleId: string; events: ActivityEvent[]; pulse: AuctionPulse | null; days?: ContributionDay[]; readState?: TimelineReadState;
  open: boolean; onToggle: () => void; onClose: () => void; boundaryRef: React.RefObject<HTMLDivElement | null>;
}) {
  const [now, setNow] = useState(Date.now);
  const trigger = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    const update = () => setNow(Date.now());
    update();
    let timer: number;
    const tick = () => {
      const current = Date.now();
      const boundaries = [pulse?.end_date ? Date.parse(pulse.end_date) : NaN,
        pulse?.source_observed_at ? Date.parse(pulse.source_observed_at) + AUCTION_FEED_FRESH_MS + 1 : NaN];
      const next = Math.min(60_000, ...boundaries.filter(value => value > current).map(value => value - current));
      timer = window.setTimeout(() => { update(); tick(); }, next);
    };
    tick();
    document.addEventListener('visibilitychange', update);
    return () => { clearTimeout(timer); document.removeEventListener('visibilitychange', update); };
  }, [pulse?.end_date, pulse?.source_observed_at]);
  const activity = useMemo(() => selectProfileActivity(vehicleId, events, pulse, now, days ?? [], price), [vehicleId, events, pulse, now, days, price]);
  // A tracker can have a verified close on the linked car and no timeline of
  // its own. Link to the actual listing, never to an empty day on the tracker.
  const recorded = activity.latest?.event_date;
  const result = trackerClose && !activity.live && Date.parse(trackerClose.at) <= now &&
    (!recorded || Date.parse(trackerClose.at) > Date.parse(recorded)) ? trackerClose : null;
  const at = result?.at ?? recorded;
  const incomplete = readState && Object.values(readState).some(state => state !== 'ready');
  const auction = auctionDiscussionUrl(activity.latest?.auctionUrl);
  const kind = activity.latest?.event_type;
  const action = result ? 'Closed' : activity.latest?.word ?? (kind === 'bid' ? 'Bid' : kind === 'comment' ? (auction ? 'Auction post' : 'Comment') : 'Active');
  const listing = /^https:\/\//i.test(activity.latest?.sourceUrl ?? '') ? activity.latest!.sourceUrl! : null;
  const source = !activity.live && !result ? offer : null;
  // The ad's last sighting is the car's latest activity unless something was recorded after it.
  const lastAd = !activity.live && !result && !source && ad && !(recorded && Date.parse(recorded) > Date.parse(ad.checked)) ? ad : null;
  const checked = (source ?? lastAd) && adDay((source ?? lastAd)!.checked, now);
  // The price's own label says that it was marked sold; how fast is said here.
  const adLabel = lastAd?.sold?.within ? `Ad gone within ${lastAd.sold.within} of listing`
    : source?.removed || lastAd?.state === 'ended' ? `Ad gone by ${checked}`
    : source && source.reports.length > 1 ? `Price history · ${source.reports.length}` : `Ad seen · ${checked}`;
  const auctionOpen = activity.live || (activity.biddable && !source && !at);
  const label = activity.live ? 'Live' : source || lastAd ? adLabel : at ? `${action} ${elapsedActivity(at, now)}` : auctionOpen ? 'Open for bids'
    : incomplete ? 'Activity unavailable' : 'Activity undated';
  const utc = at && new Date(at).toISOString();
  const day = utc?.slice(0, 10);
  const search = auction ? '?auction=' + encodeURIComponent(auction) : '';
  const dated = lastAd?.checked ?? at;
  const age = dated ? Math.max(0, now - Date.parse(dated)) : 0;
  const tone = activity.live ? 'live' : age >= 30 * 86400000 ? 'older' : 'recorded';
  return <>
    <button ref={trigger} type="button" className="vp-profile-activity" data-tone={tone} aria-label={`Explore activity: ${label}`} aria-haspopup="dialog" aria-expanded={open} onClick={onToggle}>
      <span aria-hidden="true">●</span> {label}
    </button>
    {open && <HeaderPopover open title={source ? 'Listing history' : lastAd ? 'Listing' : 'Activity'} align="right" width={440} onClose={() => { onClose(); trigger.current?.focus(); }} dismissBoundaryRef={boundaryRef}>
      <div className="vp-financial-panel">
        {source && <ClassifiedEvidence offer={source} link />}
        {lastAd && <AdEvidence ad={lastAd} />}
        {auctionOpen && pulse ? <><h3>{activity.live ? 'Live auction' : 'Open for bids'} · {publicSourceName(pulse.platform, pulse.listing_url)}</h3>
          <p>Closes <time dateTime={pulse.end_date!}>{new Date(pulse.end_date!).toLocaleString('en-US', { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit', timeZoneName: 'short' })}</time></p>
          {/^https:\/\//i.test(pulse.listing_url) && <a href={pulse.listing_url} target="_blank" rel="noreferrer">Open auction source ↗</a>}</>
        : result ? <><h3>{result.sold ? 'Sold' : 'Reserve not met'} · Bring a Trailer</h3>
          <p>Auction closed · <time dateTime={result.at}>{result.on}</time></p>
          <a href={result.url} target="_blank" rel="noopener noreferrer">Open auction source ↗</a>
        </> : activity.latest ? <><h3>{activity.latest.title || activity.latest.event_type?.replace(/_/g, ' ') || 'Recorded activity'}{listing && ` · ${publicSourceName(activity.latest.platform, listing)}`}</h3>
          <p><time dateTime={at}>{day}{auction && utc && ` · ${utc.slice(11, 19)} UTC`}</time></p>
          {listing ? <a href={listing} target="_blank" rel="noopener noreferrer">Open auction source ↗</a>
            : <a href={`/vehicle/${vehicleId}/day/${day}${search}`} onClick={onClose}>View this day’s evidence →</a>}
        </> : !source && !lastAd && <p>No dated activity is available in the visible records.</p>}
        {ad && !lastAd && !activity.live && <AdEvidence ad={ad} />}
        {incomplete && !auctionOpen && <p>Some activity reads are pending or unavailable. The visible record may not be the latest activity.</p>}
      </div>
    </HeaderPopover>}
  </>;
}
