import { expect, it } from 'vitest';
import { shownEstimate } from './shownEstimate';

it('shows the normal order for a Deals link while the estimate is withheld or not yet known', () => {
  for (const pages of [undefined, [{}], [{ estimate_shown: false }]]) {
    expect(shownEstimate(pages, 'deal_score')).toEqual({ estimateShown: false, shownSort: 'popular' });
    expect(shownEstimate(pages, 'year')).toEqual({ estimateShown: false, shownSort: 'year' });
  }
  expect(shownEstimate([{ estimate_shown: true }], 'deal_score')).toEqual({ estimateShown: true, shownSort: 'deal_score' });
});
