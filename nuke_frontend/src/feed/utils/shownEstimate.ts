/**
 * The feed answers whether the model estimate may be shown (estimate_shown, from pricing_config). While it may not,
 * the Deals sort, its panel and its table column stay out of sight, and a link that asks for that sort shows the
 * normal order, which is what feed-query answers with.
 */
import type { SortBy } from '../../types/feedTypes';
import type { FeedQueryResponse } from '../types/feed';

export function shownEstimate(pages: Pick<FeedQueryResponse, 'estimate_shown'>[] | undefined, sort: SortBy) {
  const estimateShown = pages?.[0]?.estimate_shown === true;
  return { estimateShown, shownSort: !estimateShown && sort === 'deal_score' ? ('popular' as SortBy) : sort };
}
