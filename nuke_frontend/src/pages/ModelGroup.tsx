/**
 * A model group's page (/group/:key): a platform, generation, series or body that holds records across makes, e.g.
 * every GM full-size truck. One stored-row read (`model_group_page`); the header count is the group's stored record
 * count, the same number the header search shows beside the group. Member families link to the existing family map.
 */
import React from 'react';
import { Link, useParams } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../lib/supabase';
import { usePageTitle } from '../hooks/usePageTitle';
import { Masthead, Text } from '../kit';
import { buildMarketScopeUrl } from '../lib/search/marketScopeResolver';
import { modelGroupPath } from '../lib/search/searchSuggest';

type GroupRow = { group_key: string; axis: string; label: string; records: number; sold: number; for_sale: number };
type FamilyRow = { make: string; family: string | null; records: number; sold: number };
type CoverageRow = {
  brand: string; names: number; records_read: number; on_platform: number; excluded: number; no_year: number;
  out_of_years: number; unresolved: number; by_decode_only: number;
};
export type ModelGroupPage = {
  group_key: string; axis: string; label: string; platform_key: string; platform_label: string;
  records: number; public_records: number; sold: number; usd: number; for_sale: number; as_of: string | null;
  coverage: CoverageRow[]; groups: GroupRow[]; families: FamilyRow[];
};

const AXIS_HEADINGS: Array<[string, string]> = [
  ['generation', 'Generations'], ['series', 'Series'], ['body', 'Bodies'], ['line', 'Lines'],
];
const n = (v: number | null | undefined) => (Number(v) || 0).toLocaleString('en-US');

/** The sentence under the count: what the number is made of. */
export function groupCountLine(page: Pick<ModelGroupPage, 'sold' | 'for_sale' | 'public_records'>): string {
  return `${n(page.sold)} sold · ${n(page.for_sale)} for sale · ${n(page.public_records)} public`;
}

/** The coverage sentence: how many records under truck-like names the rules did not place, so the gap is a number. */
export function groupCoverageLine(coverage: readonly CoverageRow[]): string | null {
  if (!coverage.length) return null;
  const sum = (k: keyof Omit<CoverageRow, 'brand'>) => coverage.reduce((s, c) => s + (Number(c[k]) || 0), 0);
  return `Read ${n(sum('records_read'))} records under ${n(sum('names'))} names: ${n(sum('on_platform'))} placed by name and year, `
    + `${n(sum('by_decode_only'))} more by VIN decode, ${n(sum('excluded'))} excluded by rule, ${n(sum('out_of_years'))} outside the years, `
    + `${n(sum('no_year'))} with no year, ${n(sum('unresolved'))} not placed.`;
}

const ModelGroup: React.FC = () => {
  const { key = '' } = useParams<{ key: string }>();
  const { data, isPending, isError } = useQuery({
    queryKey: ['model-group-page', key],
    queryFn: async (): Promise<ModelGroupPage | null> => {
      const { data: page, error } = await supabase.rpc('model_group_page', { p_group_key: key });
      if (error) throw error;
      return (page as ModelGroupPage | null) ?? null;
    },
    staleTime: 60_000,
  });
  usePageTitle(data?.label ?? 'Model group');

  if (isPending || isError || !data) {
    return (
      <main>
        <Masthead>
          <Text role="entity" as="h1">Model group</Text>
          <Text role="body">
            {isPending ? 'Reading the group…' : isError ? 'The group could not be read. Try again.' : 'No group has this address.'}
          </Text>
        </Masthead>
      </main>
    );
  }

  const isPlatform = data.group_key === data.platform_key;
  const coverage = isPlatform ? groupCoverageLine(data.coverage ?? []) : null;
  const makes = [...new Set((data.families ?? []).map((f) => f.make))].sort();
  return (
    <main data-testid="model-group-page">
      <Masthead>
        {!isPlatform && (
          <Text role="caption"><Link to={modelGroupPath(data.platform_key)}>{data.platform_label}</Link></Text>
        )}
        <Text role="entity" as="h1">{data.label}</Text>
        {data.as_of ? (
          <>
            <Text role="body"><strong data-testid="model-group-records">{n(data.records)}</strong> records in the database</Text>
            <Text role="caption">{groupCountLine(data)}</Text>
            {coverage && <Text role="caption">{coverage}</Text>}
          </>
        ) : <Text role="body">This group has not been counted yet.</Text>}
      </Masthead>
      {AXIS_HEADINGS.map(([axis, heading]) => {
        const rows = (data.groups ?? []).filter((g) => g.axis === axis && g.group_key !== data.group_key);
        if (!rows.length) return null;
        return (
          <section className="k-section" key={axis}>
            <h2>{heading}</h2>
            <ul>
              {rows.map((g) => (
                <li key={g.group_key}>
                  <Link to={modelGroupPath(g.group_key)}>{g.label}</Link>
                  {' · '}{n(g.records)} records · {n(g.sold)} sold
                </li>
              ))}
            </ul>
          </section>
        );
      })}
      {makes.map((make) => (
        <section className="k-section" key={make}>
          <h2>{make} families</h2>
          <ul>
            {(data.families ?? []).filter((f) => f.make === make).sort((a, b) => b.records - a.records).map((f) => (
              <li key={f.family ?? ''}>
                {f.family
                  ? <Link to={buildMarketScopeUrl({ make, family: f.family, family_name: f.family })}>{f.family}</Link>
                  : 'No family named'}
                {' · '}{n(f.records)} records · {n(f.sold)} sold
              </li>
            ))}
          </ul>
        </section>
      ))}
    </main>
  );
};

export default ModelGroup;
