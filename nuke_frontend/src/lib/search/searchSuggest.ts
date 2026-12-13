import { supabase } from '../supabase';
import type { UniversalSearchResult } from '../../services/universalSearchService';
import { buildMarketScopeUrl } from './marketScopeResolver';

/** One row of `search_autocomplete` (reads `search_suggest`; answers in a few ms). */
export interface SearchSuggestRow {
  category: string;
  label: string;
  /** make: the make name. model: brand TAB family [TAB sub-model], the market map's own address. group: the group_key. */
  value: string;
  count: number | string | null;
}

const MAX_GROUPS = 3;
const GROUP_PHRASE_WAIT_MS = 800;
const MAX_MAKES = 2;
const MAX_MODELS = 6;

/** A model group's page (platform, generation, series ...): every record in the group, across makes. */
export function modelGroupPath(groupKey: string): string {
  return `/group/${encodeURIComponent(groupKey)}`;
}

/**
 * Turn suggestion rows into the header search's existing market rows (type `tag` with `metadata.marketUrl`).
 * A group row ("gm trucks", "squarebody") opens the group's page; its count is the group's stored record count, the
 * same number that page's header shows.
 * A model row opens the family or folded sub-model on the map. Its count is the map's tile count for that label
 * (treemap_family_models). A family's landing header shows the same number; a sub-model's header can show more,
 * because the map's drill also counts longer labels that start with it (Defender 90: tile 547, header 829).
 */
export function suggestRowsToResults(rows: readonly SearchSuggestRow[], currentSearch = ''): UniversalSearchResult[] {
  const out: UniversalSearchResult[] = [];
  let groups = 0;
  let makes = 0;
  let models = 0;
  for (const row of rows) {
    const count = Number(row.count) || 0;
    if (row.category === 'group' && groups < MAX_GROUPS && row.value) {
      // A group counts every record it holds (sold, listed, never sold), so the word is RECORDS, not SALES.
      groups += 1;
      const marketUrl = modelGroupPath(row.value);
      out.push({
        id: `model_group:${row.value}`,
        type: 'tag',
        title: row.label,
        subtitle: `GROUP · ${count.toLocaleString('en-US')} RECORDS · CLICK TO VIEW`,
        relevance_score: 1,
        metadata: { marketUrl, tag: row.label, suggest: 'group' },
      });
    } else if (row.category === 'make' && makes < MAX_MAKES && row.value) {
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

/**
 * The group a typed phrase names exactly ("gm trucks", "squarebody", "c10"): its page path, or null. One stored-row
 * read (`model_group_by_alias`). Never throws; an error is no group.
 */
export async function resolveGroupPhrase(text: string): Promise<string | null> {
  const q = text.trim();
  if (!q || q.length > 80) return null;
  try {
    // A slow read never holds a search: after GROUP_PHRASE_WAIT_MS the phrase is treated as no group.
    const read = Promise.resolve(supabase.rpc('model_group_by_alias', { p_text: q })).then(({ data, error }) => (
      error || !Array.isArray(data) || !data[0]?.group_key ? null : modelGroupPath(String(data[0].group_key))
    ));
    const wait = new Promise<null>((resolve) => { setTimeout(() => resolve(null), GROUP_PHRASE_WAIT_MS); });
    return await Promise.race([read, wait]);
  } catch {
    return null;
  }
}

/** What the exact-make panel shows: the make's public-vehicle count and its top families by sales. */
export interface MakeSuggestStats {
  make: string;
  /** Public vehicles under the canonical make name (mv_vehicle_name_dictionary, as of the daily refresh). */
  total: number;
  /** Families and folded sub-models of the make, most sales first; count is sales; url is the map address. */
  topModels: Array<{ model: string; count: number; url: string }>;
}

export function makeStatsFromSuggestRows(
  make: string,
  rows: readonly SearchSuggestRow[],
  currentSearch = '',
): MakeSuggestStats | null {
  const wanted = make.trim().toLowerCase();
  const makeRow = rows.find((r) => r.category === 'make' && String(r.value).toLowerCase() === wanted);
  if (!makeRow) return null;
  const name = String(makeRow.value);
  const topModels: MakeSuggestStats['topModels'] = [];
  for (const row of rows) {
    if (row.category !== 'model') continue;
    const [brand, family, subModel] = String(row.value ?? '').split('\t');
    if (!brand || !family || brand.toLowerCase() !== wanted) continue;
    topModels.push({
      model: subModel || family,
      count: Number(row.count) || 0,
      url: buildMarketScopeUrl({ make: brand, family, family_name: family, model: subModel || undefined }, currentSearch),
    });
  }
  return { make: name, total: Number(makeRow.count) || 0, topModels: topModels.slice(0, MAX_MODELS) };
}

/** One read of the stored fold for an exact make; null when the text is not a canonical make. */
export async function fetchMakeSuggestStats(make: string, currentSearch = ''): Promise<MakeSuggestStats | null> {
  try {
    const { data, error } = await supabase.rpc('search_autocomplete', { p_prefix: make, p_limit: MAX_MODELS });
    if (error || !Array.isArray(data)) return null;
    return makeStatsFromSuggestRows(make, data as SearchSuggestRow[], currentSearch);
  } catch {
    return null;
  }
}
