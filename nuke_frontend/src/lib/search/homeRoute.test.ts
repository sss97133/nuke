import { describe, expect, it } from 'vitest';
import { isDiscoveryHome } from './homeRoute';

describe('the front door', () => {
  it.each(['', 'tab=discover', 'tab=notebook', 'tab=archive', 'tab=archive&lot=abc', 'lot=abc&tab=archive',
    'tab=projects', 'tab=projects&view=donor&seller=only', 'need=running&tab=projects&order=price',
    'tab=projects&pair=a~b&find=ask.abc', 'find=lot.abc', 'tab=notebook&find=ask.abc', 'utm_source=mail&fbclid=test'])(
    'opens discovery for %s', query => expect(isDiscoveryHome(new URLSearchParams(query))).toBe(true));
  it.each(['tab=market', 'tab=map', 'tab=garage', 'tab=feed', 'tab=sources', 'make=Ford&family=Bronco',
    'pace_day=2026-10-01', 'seller=only', 'view=donor', 'tab=projects&make=Ford', 'view=sales', 'range=3m', 'force_treemap=1', 'legacy_landing=1',
    'lot=abc', 'tab=archive&make=Ford', 'code=abc', 'utm_source=mail&make=Toyota', 'unknown=1', 'tab=notebook&tab=market'])(
    'keeps the existing destination for %s', query => expect(isDiscoveryHome(new URLSearchParams(query))).toBe(false));
});
