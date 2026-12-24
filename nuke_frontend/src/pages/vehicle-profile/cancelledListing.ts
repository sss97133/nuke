const record = (x: unknown): x is Record<string, unknown> => !!x && typeof x === 'object' && !Array.isArray(x);
const uuid = (x: unknown) => typeof x === 'string' && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);

// Only render the server's explicit terminal state and its own listing action.
// An ended timer, a blank amount or a retracted listing cannot supply the label.
export function cancelledListing(form: unknown, listing: string | null | undefined) {
  if (!record(form) || form.version !== 'auction_header_v1' || form.form !== 'auction_result_context' ||
      form.price_scope !== 'withheld' || !uuid(form.appearance_id) || !record(form.evidence) ||
      !Array.isArray(form.items) || form.items.length !== 1) return null;
  const evidence = form.evidence;
  const url = evidence.source_url;
  if (typeof url !== 'string' || !/^https:\/\/carsandbids\.com\/auctions\/[a-zA-Z0-9]{8}\/[a-zA-Z0-9-]+$/.test(url) ||
      url !== listing || url.split('/')[4] !== evidence.source_listing_id || !uuid(evidence.observation_id) ||
      typeof evidence.source_checked_at !== 'string' || !Number.isFinite(Date.parse(evidence.source_checked_at))) return null;
  const item: unknown = form.items[0];
  if (!record(item) || item.key !== 'auction_state' || item.origin !== 'vehicle_events.event_status' ||
      item.status !== 'source_reported' || !record(item.value) || item.value.reported !== 'cancelled' ||
      item.value.result_kind !== 'cancelled' || !record(item.action) || item.action.kind !== 'source_listing' ||
      item.action.url !== url) return null;
  return url;
}
