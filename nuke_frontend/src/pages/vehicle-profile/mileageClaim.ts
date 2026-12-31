import type { FieldEvidenceMap } from './hooks/useFieldEvidence';

/** A listing's own words on its odometer figure ("shown", "shown, TMU", "TMU"), written out: a visitor may not know TMU.
 * Only for the figure that listing gave: the same source must state both. Null when nobody qualified this figure. */
export function mileageInWords(evidence: FieldEvidenceMap, miles: unknown): string | null {
  const n = Number(miles);
  if (miles === null || miles === undefined || !Number.isFinite(n) || n <= 0) return null;
  const sameFigure = new Set((evidence.mileage?.sources ?? [])
    .filter(s => Number(String(s.field_value).replace(/,/g, '')) === n).map(s => s.source_type));
  const said = (evidence.mileage_claim?.sources ?? []).filter(s => sameFigure.has(s.source_type)).map(s => s.field_value);
  const claim = said.find(c => /\btmu\b|unknown/i.test(c)) ?? said.find(c => /\bshown\b/i.test(c));
  if (!claim) return null;
  return `${n.toLocaleString('en-US')} mi${/\bshown\b/i.test(claim) ? ' shown' : ''}${/\btmu\b|unknown/i.test(claim) ? ', true mileage unknown' : ''}`;
}
