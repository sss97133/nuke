import React, { useEffect, useState } from 'react';
import { EPISODE_READ_LIMIT, readAuctionDay, type AuctionDayPost as Post, type AuctionDayRequest } from '../../hooks/useAuctionComments';
import './DayAuction.css';

type Props = AuctionDayRequest & { requested: boolean };
const utc = (post: Post) => new Date(post.posted_at).toISOString();
const isBat = (url: string) => url.startsWith('https://bringatrailer.com/');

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
export default function DayAuction({ vehicleId, date, url, requested }: Props) {
  const [result, setResult] = useState<Awaited<ReturnType<typeof readAuctionDay>> | 'error' | null>(null);
  const [visible, setVisible] = useState(4);
  useEffect(() => {
    const controller = new AbortController();
    const timeout = window.setTimeout(() => controller.abort(), 10_000);
    let current = true;
    readAuctionDay({ vehicleId, date, url }, controller.signal)
      .then(data => { if (current) setResult(data); })
      .catch(() => { if (current) setResult('error'); })
      .finally(() => window.clearTimeout(timeout));
    return () => { current = false; controller.abort(); window.clearTimeout(timeout); };
  }, [vehicleId, date, url]);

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
