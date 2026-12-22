import { comparePriceToSourceSales, type SourceSaleEvidence, type SaleComparisonOptions } from '../../../lib/dealRead/batComps';

export interface Receipt {
  eligible: SourceSaleEvidence[]; currency: string; cohort: SaleComparisonOptions['cohort'];
  event_from: string; event_before: string; evidence_as_of: string; computed_at: string;
  knowledge_mode: SaleComparisonOptions['knowledgeMode']; minimum_sales: number;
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
