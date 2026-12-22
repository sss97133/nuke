// Native lot IDs are case sensitive. Only the optional final slash varies.
export function auctionDiscussionUrl(value?: string | null): string | null {
  if (typeof value !== 'string') return null;
  return /^https:\/\/(?:bringatrailer\.com\/listing\/[A-Za-z0-9_-]+|carsandbids\.com\/auctions\/[A-Za-z0-9]{8}\/[A-Za-z0-9-]+)\/?$/.test(value)
    ? value.replace(/\/$/, '') : null;
}
