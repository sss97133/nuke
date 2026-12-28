/** The current public total and an older, explicitly dated measurement occupy different fields. */
export interface SummaryTime {
  computed_at?: string;
  measured?: string;
}

export function soldShare(fraction: number | null | undefined): string {
  return typeof fraction === 'number' && fraction >= 0 && fraction <= 1
    ? `${Math.round(fraction * 100)}%` : '—';
}

// get_model_market_stats matches model OR normalized_model within the make.
export const MODEL_GROUP_NOTE =
  'Matches the recorded or standardized model name. Groups can overlap.';

type SummaryGroup = { make: string } | { year: number };

export function marketSummary<T extends { total_listings: number }>(
  raw: unknown, group: SummaryGroup,
): (T & SummaryTime) | null {
  if (!raw || typeof raw !== 'object') return null;
  const envelope = raw as Record<string, unknown>;
  const earlier = 'last_measured' in envelope;
  const record = earlier ? envelope.last_measured : raw;
  if (!record || typeof record !== 'object') return null;
  const row = record as Record<string, unknown>;
  if ('year' in group ? row.year !== group.year
    : typeof row.make !== 'string' || row.make.toLowerCase() !== group.make.toLowerCase()) return null;
  const n = row.total_listings;
  if (typeof n !== 'number' || !Number.isSafeInteger(n) || n < 0) return null;
  const at = envelope.computed_at;
  const stamp = typeof at === 'string' && /(?:Z|[+-]\d{2}:\d{2})$/.test(at) ? Date.parse(at) : NaN;
  if ((earlier && 'total_listings' in envelope) || ((earlier || at != null) && !Number.isFinite(stamp))) return null;
  const measured = Number.isFinite(stamp)
    ? `${earlier ? 'Last measured' : 'Measured'} ${new Date(stamp).toISOString().slice(0, 16).replace('T', ' ')} UTC`
    : undefined;
  return { ...(record as T), computed_at: typeof at === 'string' ? at : undefined, measured };
}
