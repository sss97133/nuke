import React from 'react';
import type { FacetItem, FacetItemSource } from './types';
import { Text } from './Text';
import { Rows } from './Section';
import { day } from './format';
import { resolveSourceLogo } from './sourceLogo';
import { optimizeImageUrl } from '../lib/imageOptimizer';

/**
 * A header token's line items (vehicle_facet_items), rendered as they are read: one row per item, in the reader's
 * order, grouped by facet. The reader decides every status, lead and source order; this renders and folds nothing.
 * A missing item names the evidence that would establish it.
 */

/**
 * Whether the reader's working shows: what evidence is still needed, the rule and equation behind an item, examinations,
 * and sources that are only this record restating itself. A public page shows the value, status and real sources; an
 * admin also sees the working. Default true so every page outside the vehicle profile renders as before.
 */
export const ItemInternals = React.createContext(true);

/** A source that is only the vehicle's own record (no outside document or link). Not provenance a visitor can follow. */
const isSelfRecord = (s: FacetItemSource) => s.class === 'record' && !(s.url && /^https?:\/\//i.test(s.url));

const FACET_TITLE: Record<FacetItem['facet'], string> = { decode: 'Decoded', as_built: 'As built', current: 'Current', derived: 'Derived' };
/** Key segments that place the item (its facet, or the source list it belongs to), not its name. */
const FACET_SEGMENTS = new Set(['as_built', 'current', 'derived', 'sources']);

/** The item's name from its key: `transmission.current.case_casting` → "Case casting". */
export function itemLabel(item: Pick<FacetItem, 'key' | 'facet'>): string {
  const words = item.key.split('.').slice(1).filter(s => !FACET_SEGMENTS.has(s)).join(' ').replace(/_/g, ' ').trim();
  const text = words || FACET_TITLE[item.facet];
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/** Keys that name a quantity (something counted or measured); every other integer is an identifier (year, casting number, code, ZIP) and prints as-is. */
const QUANTITY_KEY = /(^|_)(hours?|hrs|lines?|counts?|miles?|mileage|photos?|images?|days|observations?|bids?|comments?|views?|rows?|total|number_of|n)(_|$)/i;
export const isQuantityKey = (key: string) => QUANTITY_KEY.test(key);
/** A day key (`first_day`, `last_at`, `date`) whose ISO value is shown with the page's date formatter. */
const DAY_KEY = /(^|_)(day|date|at)$/i;
const ISO_DAY = /^\d{4}-\d{2}-\d{2}(?:[T ][\d:.]+(?:Z|[+-]\d{2}:?\d{2})?)?$/;

/** Integers get thousands separators only as quantities: with a unit or a quantity key. Years, casting numbers, codes and ZIPs never do. */
const numberText = (n: number, quantity = true) => (Number.isInteger(n) && quantity ? n.toLocaleString('en-US') : String(n));

/** One decoded key-value pair as words: quantity keys read with separators, day keys with the page's date format, the rest as-is. */
export function decodedText(key: string, value: unknown): string {
  if (typeof value === 'number') return numberText(value, isQuantityKey(key));
  if (typeof value === 'string' && DAY_KEY.test(key) && ISO_DAY.test(value.trim())) return day(value.trim());
  return valueText(value) ?? '';
}

/** Machine codes the reader sent without a label (`not_original_unit`), as words. The reader's label wins when present. */
export const codeText = (s: string) => s.replace(/\b[a-z0-9]+(?:_[a-z0-9]+)+\b/g, code => code.replace(/_/g, ' '));

/** Gear and axle ratios read to two places (1 → "1.00"), the way ratio charts print them. */
export const ratioText = (v: unknown): string | null => {
  const list = Array.isArray(v) ? v : [v];
  const parts = list.map(n => (typeof n === 'number' ? n.toFixed(2) : null)).filter((t): t is string => !!t);
  return parts.length ? parts.join(' / ') : null;
};

/** An equation as the reader wrote it, with its variable and item names as words: `top_gear_ratio` → "top gear ratio",
 * `as_built.type` → "as built type", `<>` → "≠", `pi()` → "π". The arithmetic is unchanged. */
export const equationText = (s: string) =>
  codeText(s.replace(/\bpi\(\)/g, 'π').replace(/<>/g, '≠').replace(/([a-z_])\.([a-z_])/g, '$1 $2'));

const AVAILABLE: Record<string, string> = { true: 'available', false: 'not available', implied: 'available by inference' };

/** A value as words. Arrays are sequences (gear ratios), objects are the area shapes the location items carry. */
export function valueText(value: unknown, unit?: string | null): string | null {
  if (value == null) return null;
  const withUnit = (t: string) => (unit ? `${t} ${unit}` : t);
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  if (typeof value === 'number') return withUnit(numberText(value, !!unit));
  if (typeof value === 'string') return value.trim() ? withUnit(value) : null;
  if (Array.isArray(value)) {
    const parts = value.map(v => valueText(v)).filter((v): v is string => !!v);
    return parts.length ? withUnit(parts.join(' / ')) : null;
  }
  if (typeof value === 'object') {
    const o = value as Record<string, unknown>;
    if (typeof o.label === 'string') return o.label;
    if (Array.isArray(o.areas)) return o.areas.map(a => areaText(a as Record<string, unknown>)).join('; ') || null;
    if (typeof o.observations === 'number') {
      return `${numberText(o.observations)} ${o.observations === 1 ? 'observation' : 'observations'}, ${day(o.first_at as string)} to ${day(o.last_at as string)}`;
    }
  }
  return null;
}

function areaText(a: Record<string, unknown>): string {
  const n = (k: string) => (typeof a[k] === 'number' ? numberText(a[k] as number) : null);
  return [a.label, n('photos') && `${n('photos')} photos`, n('days') && `${n('days')} days`,
    a.first_taken_at && a.last_taken_at ? `${day(a.first_taken_at as string)} to ${day(a.last_taken_at as string)}` : null]
    .filter(Boolean).join(' · ');
}

export function StatusChip({ status }: { status: FacetItem['status'] }) {
  return <span className="k-status" data-status={status}>{status}</span>;
}

function SourceLine({ source }: { source: FacetItemSource }) {
  const url = source.url && /^https?:\/\//i.test(source.url) ? source.url : null;
  const name = source.label || source.slug || source.kind || 'source';
  const logo = resolveSourceLogo(name, url);
  const quote = source.listing_quote;
  const excerpt = url && typeof quote?.text === 'string' && quote.text.trim()
    && Number.isFinite(Date.parse(quote.captured_at)) ? quote : null;
  const said = source.value_label ?? (typeof source.value === 'string' ? codeText(source.value) : valueText(source.value));
  const thumb = source.witness?.kind === 'image' && source.witness.thumb ? optimizeImageUrl(source.witness.thumb, 'thumbnail') : null;
  const decoded = source.decoded ? Object.entries(source.decoded).filter(([, v]) => v != null && v !== '') : [];
  const identity = <span className="k-claim__source-identity">
    {logo ? <img className="k-claim__logo" src={logo} alt={name} width={40} height={16} /> : <Text role="label">{name}</Text>}
  </span>;
  return <li className="k-item__source">
    {thumb && <img className="k-item__thumb" src={thumb} alt={`Photo witness for ${name}`} width={40} height={40} loading="lazy" />}
    <span className="k-item__source-body">
      <span className="k-item__source-head">
        {url ? <a href={url} target="_blank" rel="noreferrer" className={excerpt || source.same_listing ? 'k-item__listing' : undefined}>
          {identity}{excerpt && <Text role="label">Open listing</Text>}
        </a> : identity}
        {excerpt ? <Text role="caption">Captured <time dateTime={excerpt.captured_at}>{day(excerpt.captured_at)}</time></Text>
          : source.same_listing && source.observed_at ? <Text role="caption">Same listing · Extracted <time dateTime={source.observed_at}>{day(source.observed_at)}</time></Text>
          : (source.observed_at || source.class !== 'record') && <Text role="caption">{day(source.observed_at)}</Text>}
      </span>
      {said && <Text role="caption">{said}</Text>}
      {excerpt && <>
        {excerpt.context && <Text role="label">Listing context</Text>}
        <Text role="body" as="q" className="k-item__line">{excerpt.text}</Text>
        <Text role="caption">This listing alone cannot confirm factory or current equipment.</Text>
        {source.limitation && <details className="k-item__quote-notes">
          <summary><Text role="caption">Source notes</Text></summary>
          <Text role="caption">{source.limitation}</Text>
        </details>}
      </>}
      {decoded.length > 0 && <Text role="caption">{decoded.map(([k, v]) => `${k.replace(/_/g, ' ')}: ${decodedText(k, v)}`).join(' · ')}</Text>}
      {!excerpt && source.limitation && <Text role="caption">Limitation: {source.limitation}</Text>}
    </span>
  </li>;
}

function Sources({ sources: all }: { sources: FacetItemSource[] }) {
  const internals = React.useContext(ItemInternals);
  const sources = internals ? all : all.filter(s => !isSelfRecord(s));
  if (!sources.length) return null;
  return <ul className="k-item__sources">{sources.map((s, i) => <SourceLine key={`${s.witness?.id ?? s.slug ?? s.label}-${i}`} source={s} />)}</ul>;
}

function RuleLine({ rule }: { rule: Record<string, unknown> }) {
  const url = typeof rule.citation_url === 'string' && /^https?:\/\//i.test(rule.citation_url) ? rule.citation_url : null;
  const key = typeof rule.label === 'string' ? rule.label : typeof rule.key === 'string' ? codeText(rule.key) : 'rule';
  return <Text role="caption" as="p" className="k-item__line">
    Rule: {url ? <a href={url} target="_blank" rel="noreferrer">{key}</a> : key}
    {typeof rule.code === 'string' && ` · code ${rule.code}`}
    {typeof rule.effect === 'string' && ` · ${rule.effect}`}
  </Text>;
}

function EquationLine({ equation }: { equation: Record<string, unknown> }) {
  const expression = typeof equation.expression === 'string' ? equation.expression : null;
  if (!expression) return null;
  return <Text role="caption" as="p" className="k-item__line">Computed: {equationText(expression)}</Text>;
}

/** One item: name, value and status on one row, then its sources, rule or equation, and what would establish it. */
export function ItemRow({ item, after }: { item: FacetItem; after?: React.ReactNode }) {
  const value = valueText(item.value, item.unit);
  const internals = React.useContext(ItemInternals);
  return <div className="k-item" data-key={item.key} data-status={item.status}>
    <div className="k-row">
      <Text role="label">{itemLabel(item)}</Text>
      <span className="k-item__value">
        {value && <Text role="measure">{value}</Text>}
        <StatusChip status={item.status} />
      </span>
    </div>
    {item.stated && <Text role="caption" as="p" className="k-item__line">Stated: {item.stated}</Text>}
    {item.sides?.length ? <ul className="k-item__sides">{item.sides.map((side, i) => <li key={i}>
      <Text role="body">{valueText(side.value) ?? 'No value'}</Text>
      {side.witnesses != null && <Text role="caption"> · {side.witnesses} {side.witnesses === 0 && side.sources.some(s => s.listing_quote?.context)
        ? 'direct witnesses' : side.witnesses === 1 ? 'witness' : 'witnesses'}</Text>}
      <Sources sources={side.sources} />
    </li>)}</ul> : <Sources sources={item.sources} />}
    {item.agreement?.readings != null && <Text role="caption" as="p" className="k-item__line">
      {[`${item.agreement.readings} ${item.agreement.readings === 1 ? 'reading' : 'readings'}`,
        item.agreement.photos != null ? `${item.agreement.photos} ${item.agreement.photos === 1 ? 'photo' : 'photos'}` : null,
        item.agreement.families != null ? `${item.agreement.families} reader ${item.agreement.families === 1 ? 'family' : 'families'}` : null,
      ].filter(Boolean).join(' · ')}
    </Text>}
    {item.agreement?.readings == null && item.status === 'claim' && (item.agreement?.sources ?? 0) > 1 && <Text role="caption" as="p" className="k-item__line">
      {[`${item.agreement!.sources} sources agree`,
        item.agreement!.source_families != null ? `${item.agreement!.source_families} ${item.agreement!.source_families === 1 ? 'source family' : 'source families'}` : null,
      ].filter(Boolean).join(' · ')}
    </Text>}
    {item.status === 'established' && item.basis?.code && <Text role="caption" as="p" className="k-item__line">
      {[`Established by: ${item.basis.label ?? codeText(item.basis.code)}`,
        item.basis.code.startsWith('independent.') && item.basis.sources != null ? `${item.basis.sources} sources` : null,
      ].filter(Boolean).join(' · ')}
    </Text>}
    {item.candidates?.length ? <ul className="k-item__sides">{item.candidates.map((c, i) => <li key={i}>
      <Text role="body">{[c.code, ratioText(c.gears), c.reverse != null ? `reverse ${ratioText(c.reverse)}` : null,
        c.countershaft_in ? `${c.countershaft_in} in countershaft` : null].filter(Boolean).join(' · ')}</Text>
      {typeof c.citation_url === 'string' && /^https?:\/\//i.test(c.citation_url) &&
        <Text role="caption"> <a href={c.citation_url} target="_blank" rel="noreferrer">{String(c.citation_title ?? 'citation')}</a></Text>}
    </li>)}</ul> : null}
    {internals && item.examined?.length ? <ul className="k-item__sides">{item.examined.map((e, i) => <li key={i}>
      <Text role="caption">Examined: {codeText(String(e.result ?? e.method ?? ''))} · {day(e.observed_at as string)}</Text>
    </li>)}</ul> : null}
    {item.availability?.length ? <ul className="k-item__sides">{item.availability.map((a, i) => <li key={String(a.rule_id ?? i)}>
      <Text role="body">{[a.market, AVAILABLE[String(a.available)] ?? null, a.transmission].filter(Boolean).map(String).join(' · ')}</Text>
      {typeof a.quoted === 'string' && <Text role="caption" as="p" className="k-item__line">Quoted: “{a.quoted}”</Text>}
      {typeof a.inference === 'string' && <Text role="caption" as="p" className="k-item__line">Inference: {a.inference}</Text>}
      {typeof a.conflicts_with === 'string' && <Text role="caption" as="p" className="k-item__line">Disagrees with: {a.conflicts_with}</Text>}
      {typeof a.citation_url === 'string' && /^https?:\/\//i.test(a.citation_url) &&
        <Text role="caption" as="p" className="k-item__line"><a href={a.citation_url} target="_blank" rel="noreferrer">{String(a.citation_title ?? 'citation')}</a>
          {typeof a.citation_locator === 'string' && ` · ${a.citation_locator}`}</Text>}
    </li>)}</ul> : null}
    {internals && item.rule && <RuleLine rule={item.rule} />}
    {internals && item.equation && <EquationLine equation={item.equation} />}
    {internals && item.needed && item.status !== 'established' && <Text role="caption" as="p" className="k-item__line">Needed: {item.needed}</Text>}
    {after}
  </div>;
}

/** A token's items grouped by facet, in the reader's order. `after` adds a renderer for one item (the location map). */
export function ItemList({ items, after }: { items: FacetItem[]; after?: (item: FacetItem) => React.ReactNode }) {
  const groups: Array<{ facet: FacetItem['facet']; items: FacetItem[] }> = [];
  for (const item of items) {
    const last = groups[groups.length - 1];
    if (last && last.facet === item.facet) last.items.push(item); else groups.push({ facet: item.facet, items: [item] });
  }
  return <div className="k-items">
    {groups.map((g, i) => <Rows key={`${g.facet}-${i}`} title={FACET_TITLE[g.facet]}>
      {g.items.map(item => <ItemRow key={item.key} item={item} after={after?.(item)} />)}
    </Rows>)}
  </div>;
}
