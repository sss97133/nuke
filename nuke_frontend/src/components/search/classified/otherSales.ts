import { comparePriceToSourceSales, type SourceSaleEvidence, type SaleComparisonOptions } from '../../../lib/dealRead/batComps';

export interface Receipt {
  eligible: SourceSaleEvidence[]; currency: string; cohort: SaleComparisonOptions['cohort'];
  event_from: string; event_before: string; evidence_as_of: string; computed_at: string;
  knowledge_mode: SaleComparisonOptions['knowledgeMode']; minimum_sales: number;
  subject: { vehicle_id: string };
  coverage: { member_rows: number; complete: boolean };
}
export function otherSales(receipt: Receipt, id: string) {
  if (!receipt?.cohort?.complete || !receipt.coverage?.complete || !Array.isArray(receipt.eligible) || receipt.currency !== 'USD')
    throw Error('Incomplete sale evidence');
  // A classified ask is not a hammer price. Exclude the whole subject
  // vehicle and make no percentile or condition-adjusted comparison.
  const sales = comparePriceToSourceSales(receipt.eligible, {
    cohort: receipt.cohort,
    subject: { amount: null, vehicleId: id, currency: 'USD', priceBasis: 'published_bid_excluding_fees' },
    eventFrom: receipt.event_from, eventBefore: receipt.event_before, evidenceAsOf: receipt.evidence_as_of,
    computedAt: receipt.computed_at, knowledgeMode: receipt.knowledge_mode, minimumSales: receipt.minimum_sales,
  }).eligible;
  return sales.filter(x => x.vehicleId !== id && x.priceBasis === 'published_bid_excluding_fees'
    && x.amount && x.currency === 'USD' && x.eventAt && /^https:\/\/(?:www\.)?bringatrailer\.com\/listing\/[\w-]+\/?$/i.test(x.sourceUrl ?? ''))
    .sort((a,b) => b.eventAt!.localeCompare(a.eventAt!));
}

export interface SaleWindow {
  from: string; before: string; known: string; cohort: string; basis: string;
}

// Pin both server cutoffs, including microseconds. The lower bound is the
// beginning of a UTC day so the valuation page can reproduce it exactly.
export function tenYearWindow(r: Receipt): SaleWindow {
  const end = new Date(r.event_before);
  const year = end.getUTCFullYear() - 10;
  const month = end.getUTCMonth();
  const day = Math.min(end.getUTCDate(), new Date(Date.UTC(year, month + 1, 0)).getUTCDate());
  const from = new Date(Date.UTC(year, month, day)).toISOString().slice(0, 10) + 'T00:00:00Z';
  return { from, before:r.event_before, known:r.evidence_as_of, cohort:r.cohort.key, basis:r.cohort.basis };
}

export function checkedSales(r: Receipt, id: string, range: SaleWindow | null) {
  if (r?.subject?.vehicle_id !== id || !r.cohort?.key || r.knowledge_mode !== 'retrospective'
    || !['exact_recorded_year_model_context','registered_same_year_model_context'].includes(r.cohort.basis)
    || !Number.isSafeInteger(r.coverage?.member_rows) || r.coverage.member_rows < 0
    || !r.event_from || !r.event_before || !r.evidence_as_of
    || !(Date.parse(r.event_from) < Date.parse(r.event_before)) || !Number.isFinite(Date.parse(r.evidence_as_of)))
    throw Error('Missing sale context');
  if (range && (r.cohort.key !== range.cohort || r.cohort.basis !== range.basis
    || r.event_before !== range.before || r.evidence_as_of !== range.known
    || r.event_from.replace(/(?:\.0+)?(?:Z|\+00:00)$/, 'Z') !== range.from))
    throw Error('Sale context changed');
  return { sales:otherSales(r, id), total:r.coverage.member_rows, extended:tenYearWindow(r) };
}
