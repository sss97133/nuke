import React, { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { EPISODE_READ_LIMIT } from '../../hooks/useAuctionComments';
import { auctionSourceUrlVariants } from './buildAuctionPulse';
import { auctionDiscussionUrl } from './auctionDiscussion';
import './DayAuction.css';

type Post = {
  id: string; vehicle_id: string; vehicles: { id: string };
  auction_event_id: string | null;
  canonical: { id: string; vehicle_id: string; source_url: string } | null;
  source_url: string; platform: string; posted_at: string; is_flagged: boolean | null;
  comment_type: string | null; has_media: boolean | null; is_seller: boolean | null; comment_text: string | null;
  bid_amount: number | string | null; bat_comment_id: number | null;
};

type Props = { vehicleId: string; date: string; url: string; currentListing: boolean; requested: boolean };
const utc = (post: Post) => new Date(post.posted_at).toISOString();
const isBat = (url: string) => url.startsWith('https://bringatrailer.com/');

function belongsToDay(row: Post, { vehicleId, date, url, currentListing }: Props): boolean {
  const auction = row.canonical;
  return !!row.id && row.vehicle_id === vehicleId && row.vehicles?.id === vehicleId
    && (row.is_flagged === false || row.is_flagged === null) && auctionDiscussionUrl(row.source_url) === url
    && (isBat(url) ? ['bat', 'bringatrailer'] : ['cars_and_bids', 'carsandbids']).includes(row.platform)
    && Number.isFinite(Date.parse(row.posted_at)) && utc(row).slice(0, 10) === date
    && (row.auction_event_id === null ? currentListing && auction === null
      : !!auction && auction.id === row.auction_event_id && auction.vehicle_id === vehicleId
        && auctionDiscussionUrl(auction.source_url) === url);
}

async function readDay(props: Props, signal: AbortSignal) {
  const { date, vehicleId, url } = props;
  const start = date + 'T00:00:00Z';
  const end = new Date(Date.parse(start) + 86_400_000).toISOString();
  const { data, error } = await supabase.from('auction_comments')
    .select('id,vehicle_id,auction_event_id,platform,source_url,posted_at,comment_type,comment_text,has_media,is_seller,bid_amount,bat_comment_id,is_flagged,vehicles!inner(id),canonical:auction_events_canonical(id,vehicle_id,source_url)')
    .eq('vehicle_id', vehicleId).eq('vehicles.is_public', true).is('vehicles.deleted_at', null)
    .is('vehicles.merged_into_vehicle_id', null)
    .or('listing_kind.is.null,listing_kind.neq.non_vehicle_item', { referencedTable: 'vehicles' })
    .or('auction_event_id.is.null,canonical.not.is.null')
    .not('is_flagged', 'is', true).in('source_url', auctionSourceUrlVariants(url))
    .gte('posted_at', start).lt('posted_at', end)
    .order('posted_at', { ascending: false }).order('id')
    .limit(EPISODE_READ_LIMIT + 1).abortSignal(signal);
  if (error || !Array.isArray(data)) throw new Error('Auction discussion unavailable');
  const posts = data as unknown as Post[];
  return { rows: posts.slice(0, EPISODE_READ_LIMIT).filter(row => belongsToDay(row, props)),
    limited: posts.length > EPISODE_READ_LIMIT };
}

function postLabel(row: Post) {
  if (row.comment_type === 'bid') return 'Bid';
  if (row.comment_type === 'sold') return 'Sale notice';
  if (row.comment_type === 'seller_response' || row.is_seller) return 'Seller';
  if (row.comment_type === 'question') return 'Question';
  return 'Comment';
}

function postText(row: Post) {
  const text = row.comment_text?.trim() ?? '';
  if (row.comment_type === 'bid') {
    // Keep the source currency. Do not infer a price from a number in a general comment.
    const amount = text.match(/^(?:Bid )?((?:[A-Z]{3} )?[$£€]([\d,]+(?:\.\d{1,2})?))(?=\s|$)/);
    return amount && Number(row.bid_amount) > 0 && Number(amount[2].replace(/,/g, '')) === Number(row.bid_amount)
      ? amount[1] : 'See original bid';
  }
  return text || (row.has_media ? 'Media post · See original' : 'Post text unavailable · See original');
}

function PostRow({ row }: { row: Post }) {
  const comment = row.bat_comment_id;
  const anchor = isBat(row.source_url) && typeof comment === 'number' && Number.isSafeInteger(comment) && comment > 0;
  const posted = <time dateTime={row.posted_at}>{utc(row).slice(11, 19)}</time>;
  return <li>
    <div>{anchor ? <a href={row.source_url + '#comment-' + comment} target="_blank" rel="noopener noreferrer"
      aria-label={'Original post at ' + utc(row).slice(11, 19) + ' UTC'}>{posted} ↗</a> : posted}
      <strong>{postLabel(row)}</strong>
    </div>
    <p>{postText(row)}</p>
  </li>;
}

// Mounted only after the parent vehicle is readable. A historical URL in
// the link is a filter, never evidence of a relationship to this vehicle.
export default function DayAuction({ vehicleId, date, url, currentListing, requested }: Props) {
  const [result, setResult] = useState<Awaited<ReturnType<typeof readDay>> | 'error' | null>(null);
  const [visible, setVisible] = useState(4);
  useEffect(() => {
    const controller = new AbortController();
    const timeout = window.setTimeout(() => controller.abort(), 10_000);
    let current = true;
    readDay({ vehicleId, date, url, currentListing, requested }, controller.signal)
      .then(data => { if (current) setResult(data); })
      .catch(() => { if (current) setResult('error'); })
      .finally(() => window.clearTimeout(timeout));
    return () => { current = false; controller.abort(); window.clearTimeout(timeout); };
  }, [vehicleId, date, url, currentListing, requested]);

  if (!result) return <p role="status">Reading auction activity…</p>;
  if (result === 'error') return <p role="status">Auction activity couldn’t be read for this day.</p>;
  const { rows, limited } = result;
  if (!rows.length) return requested ? <p role="status">No public posts matched this auction and UTC date.</p> : null;
  return <section className="day-auction" aria-label="Auction activity">
    <header>
      <h2>{isBat(url) ? 'Bring a Trailer' : 'Cars & Bids'}</h2>
      <a href={url} target="_blank" rel="noopener noreferrer">Original listing ↗</a>
    </header>
    <p>{rows.length} {rows.length === 1 ? 'entry' : 'entries'} returned · Newest first · UTC
      {limited && <> · Only the latest {EPISODE_READ_LIMIT} checked</>}</p>
    <ol>{rows.slice(0, visible).map(row => <PostRow key={row.id} row={row} />)}</ol>
    {visible < rows.length && <button type="button" onClick={() => setVisible(n => n + 10)}>
      Show {Math.min(10, rows.length - visible)} more
    </button>}
  </section>;
}
