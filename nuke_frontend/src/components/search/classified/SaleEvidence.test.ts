import { describe, it, expect } from 'vitest';
import { otherSales } from './otherSales';

const sourceUrl = 'https://bringatrailer.com/listing/1989-example-1/';
const sale = {
  sourceUrl, amount:13500, vehicleId:'other', currency:'USD', knownAt:'2026-02-01T04:05:06Z',
  eventAt:'2025-09-03', outcome:'sold' as const, priceBasis:'published_bid_excluding_fees' as const,
  unitSource:sourceUrl, conditionEvidence:'unknown' as const,
};
const receipt = {
  eligible:[sale], currency:'USD', knowledge_mode:'retrospective' as const, minimum_sales:5,
  cohort:{key:'example',label:'Example',basis:'exact_recorded_year_model_context',complete:true},
  coverage:{member_rows:47,complete:true}, event_from:'2010-01-01', event_before:'2026-12-01',
  evidence_as_of:'2026-12-09T12:00:00Z', computed_at:'2026-12-09T12:00:05Z',
};

describe('sale evidence for a current ask',()=>{
  it('keeps individual sources when the sample is too small to estimate value',()=>{
    expect(otherSales({...receipt,eligible:[sale,sale]},'subject').map(x=>x.amount)).toEqual([13500]);
  });
  it('distinguishes no support from a failed or incomplete read',()=>{
    expect(otherSales({...receipt,eligible:[]},'subject')).toEqual([]);
    expect(()=>otherSales({...receipt,cohort:{...receipt.cohort,complete:false}},'subject')).toThrow();
    expect(()=>otherSales({...receipt,coverage:{...receipt.coverage,complete:false}},'subject')).toThrow();
  });
  it('drops the same vehicle, unsold ads, unknown units, buyer totals, conflicts and out-of-window sales',()=>{
    for (const patch of [{vehicleId:'subject'},{outcome:'not_sold' as const},{currency:'EUR'},
      {priceBasis:'buyer_total' as const},{unitSource:''},{eventAt:'2026-12-08'},
      {sourceUrl:'https://example.invalid/listing/1989-example-1/'}]) {
      expect(otherSales({...receipt,eligible:[{...sale,...patch}]},'subject')).toEqual([]);
    }
    expect(otherSales({...receipt,eligible:[sale,{...sale,amount:9000}]},'subject')).toEqual([]);
  });
});
