import { supabase } from '../supabase';
import type { UniversalSearchResult } from '../../services/universalSearchService';
import { buildMarketScopeUrl } from './marketScopeResolver';

/** One row of `search_autocomplete` (reads `mv_search_suggest`; answers in a few ms). */
export interface SearchSuggestRow {
  category: string;
  label: string;
  /** make: the make name. model: brand TAB family [TAB sub-model], the market map's own address. */
  value: string;
  count: number | string | null;
}

const MAX_MAKES = 2;
const MAX_MODELS = 6;

/**
 * Turn suggestion rows into the header search's existing market rows (type `tag` with `metadata.marketUrl`).
 * A model row opens the family or folded sub-model on the map, where its count of sales is the number shown.
 */
export function suggestRowsToResults(rows: readonly SearchSuggestRow[], currentSearch = ''): UniversalSearchResult[] {
  const out: UniversalSearchResult[] = [];
  let makes = 0;
  let models = 0;
  for (const row of rows) {
    const count = Number(row.count) || 0;
    if (row.category === 'make' && makes < MAX_MAKES && row.value) {
      makes += 1;
      const marketUrl = buildMarketScopeUrl({ make: row.value }, currentSearch);
      out.push({
        id: `market_scope:${marketUrl}`,
        type: 'tag',
        title: row.label,
        subtitle: `MAKE · ${count.toLocaleString('en-US')} VEHICLES · CLICK TO VIEW IN MARKET`,
        relevance_score: 1,
        metadata: { marketUrl, tag: row.label, suggest: 'make' },
      });
    } else if (row.category === 'model' && models < MAX_MODELS) {
      const [brand, family, subModel] = String(row.value ?? '').split('\t');
      if (!brand || !family) continue;
      models += 1;
      const marketUrl = buildMarketScopeUrl(
        { make: brand, family, family_name: family, model: subModel || undefined },
        currentSearch,
      );
      out.push({
        id: `market_scope:${marketUrl}`,
        type: 'tag',
        title: row.label,
        subtitle: `${subModel ? 'MODEL' : 'FAMILY'} · ${count.toLocaleString('en-US')} SALES · CLICK TO VIEW IN MARKET`,
        relevance_score: 1,
        metadata: { marketUrl, tag: row.label, suggest: 'model' },
      });
    }
  }
  return out;
}

/** Suggestions first, then the slower search's rows that are not the same market address, capped. */
export function mergeSuggestResults(
  suggestions: readonly UniversalSearchResult[],
  rest: readonly UniversalSearchResult[],
  cap = 24,
): UniversalSearchResult[] {
  const seen = new Set(suggestions.map((r) => r.id));
  const titles = new Set(suggestions.map((r) => r.title.toLowerCase()));
  const tail = rest.filter((r) => {
    if (seen.has(r.id)) return false;
    return !(r.metadata?.marketUrl && titles.has(String(r.title).toLowerCase()));
  });
  return [...suggestions, ...tail].slice(0, cap);
}

/** Makes, families and folded sub-models for a typed prefix. Never throws; an error is no suggestions. */
export async function fetchSearchSuggestions(prefix: string, currentSearch = ''): Promise<UniversalSearchResult[]> {
  try {
    const { data, error } = await supabase.rpc('search_autocomplete', { p_prefix: prefix, p_limit: MAX_MODELS });
    if (error || !Array.isArray(data)) return [];
    return suggestRowsToResults(data as SearchSuggestRow[], currentSearch);
  } catch {
    return [];
  }
}
