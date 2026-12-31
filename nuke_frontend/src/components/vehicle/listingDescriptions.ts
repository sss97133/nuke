import { htmlToText } from '../../../../supabase/functions/_shared/htmlToText';
import type { classifiedAsk } from '../../pages/vehicle-profile/relistedResult';
import { decodeHtmlEntities } from '../../utils/htmlEntities';

/** Optional source-history contract from the existing get_vehicle_specs reader. */
export interface ListingDescription {
  source_observation_id: string;
  source_url: string;
  text: string;
  recorded_observed_at: string | null;
  source_captured_at: string | null;
  ingested_at: string | null;
  extraction_method: string | null;
  source_text_field?: string | null;
  confidence: number | null;
}

export function listingDescriptionsFromSpecs(specs: unknown): ListingDescription[] {
  if (!Array.isArray(specs)) return [];
  const sources = specs.find(row => row?.field === 'description')?.source_descriptions;
  if (!Array.isArray(sources)) return [];
  return sources.slice(0, 5).filter(entry => {
    if (entry?.status !== 'preserved' || entry.reader_truncated !== false ||
        entry.source_completeness !== 'unknown' || entry.source_event_time_status !== 'unknown' ||
        typeof entry.text !== 'string' || entry.text.length > 32_000 || entry.text.trim().length < 100 ||
        typeof entry.source_observation_id !== 'string' ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(entry.source_observation_id)) return false;
    try { return ['http:', 'https:'].includes(new URL(entry.source_url).protocol); } catch { return false; }
  });
}

export type ClassifiedOffer = NonNullable<ReturnType<typeof classifiedAsk>>;

// The five retained entries can start with projected properties or a different
// listing. Only the exact report used for the displayed price leads the card.
export function orderListingReports(entries: ListingDescription[], offer?: ClassifiedOffer | null) {
  const reports = entries.map(entry => {
    const report = offer && entry.source_url === offer.url && entry.extraction_method === 'html_parse' &&
      entry.source_text_field === 'content_text'
      ? offer.reports.find(r => r.id === entry.source_observation_id && r.at === entry.recorded_observed_at)
      : undefined;
    return { entry, report, primary: !!report && report === offer?.reports[0] };
  });
  return reports.sort((a, b) => Number(b.primary) - Number(a.primary) || Number(!!b.report) - Number(!!a.report));
}

/** Presentation only: preserve plain testimony verbatim and keep original HTML in its observation. */
export function listingDescriptionText(text: string): string {
  if (!/<\/?(?:p|div|ul|ol|li|br|b|strong|em|h[1-6])(?:\s[^>]*)?\/?>/i.test(text)) return text;
  return htmlToText(text.replace(/<(?:ul|ol)\b[^>]*>/gi, '\n'));
}

// Only get_vehicle_specs decides whether there is an ownership question.
// The board may predate a changed title, new capture or extended auction.
// Require the returned question to still match what the reader will see.
export function listingOwnershipEvidence(
  specs: unknown, source: ListingDescription,
  lot: { id: string; title: string; years: number; end: number },
  displayed: string | undefined, now: number,
): { ownershipQuestion: string; purchasePrefix: string } | undefined {
  if (!displayed || !Array.isArray(specs)) return;
  const check = specs.find(row => row?.field === 'description')?.ownership_check;
  if (check?.basis !== 'auction_title_purchase_v1' || check.vehicle_id !== lot.id ||
      check.source_observation_id !== source.source_observation_id ||
      typeof check.title !== 'string' || decodeHtmlEntities(check.title).trim() !== lot.title ||
      check.title_years !== lot.years || typeof check.ends_at !== 'string' ||
      Date.parse(check.ends_at) !== lot.end || lot.end <= now ||
      typeof check.vehicle_updated_at !== 'string' || !(Date.parse(check.vehicle_updated_at) <= now) ||
      !Number.isInteger(check.purchase_year) || check.purchase_year < 1800 || check.purchase_year > 2099 ||
      typeof check.purchase_prefix !== 'string' || check.purchase_prefix.length > 180 ||
      !displayed.startsWith(check.purchase_prefix) || !check.purchase_prefix.endsWith(' ' + check.purchase_year) ||
      check.auction_year !== new Date(lot.end).getUTCFullYear()) return;
  // Keep the short phrase chosen by the reader with the question it
  // prompted. A saved source can show both sides without the full ad.
  return {
    purchasePrefix: check.purchase_prefix,
    ownershipQuestion: 'Was ownership continuous from ' + check.purchase_year + ' to the ' + check.auction_year + ' auction?',
  };
}
