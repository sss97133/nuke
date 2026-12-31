import test from 'node:test';
import assert from 'node:assert/strict';
import {edition, monthlySQL} from './film-market-brief.mjs';

const month = '2025-01';
function sample(observed_at = '2025-02-02T00:00:00Z') {
  return ['2024-12-01', '2025-01-01'].flatMap((period_start, index) => {
    const row = {observed_at, period_start, period_end: index ? '2025-02-01' : '2025-01-01',
      lots: 6, sold: 2, resolved: 5, unresolved: 1};
    return [{...row, overall:1, source:null, matches_reader:true},
      {...row, overall:0, source:index ? 'new' : 'old', sold_change:null}];
  });
}

test('bound one completed month and its predecessor', () => {
  for (const bad of [null, [], '2024-13', '2024-00', '2024-1', '2025-01-10', "2025-01'"]) {
    assert.throws(() => monthlySQL(bad), /YYYY-MM/);
  }
  assert.match(monthlySQL(month), /'2025-01-01'::date/);
  assert.doesNotMatch(monthlySQL(month), /:month/);
});

test('missing venue remains absent, total and named series are distinct', () => {
  const {readings} = edition(month, () => sample());
  assert.deepEqual(readings.map(r => r.source), [null,'old',null,'new']);
  assert.equal(readings[3].sold_change, null);
});

test('withholds partial reads, mixed clocks and inconsistent populations', () => {
  for (const rows of [[], {}, sample().slice(2), sample().slice(0,3)]) {
    assert.throws(() => edition(month, () => rows));
  }
  for (const change of [{matches_reader:false},{observed_at:'different'},
                         {sold:3},{resolved:0},{period_end:'2024-12-31'}]) {
    const rows = sample();
    Object.assign(rows[0],change);
    assert.throws(() => edition(month, () => rows));
  }
});

test('reread advances the clock but a changed source or total invalidates reuse', () => {
  const saved = edition(month, () => sample());
  const reread = edition(month, () => sample('2025-02-03T00:00:00Z'), saved);
  assert.notEqual(saved.observed_at, reread.observed_at);
  for (const change of [{source:'corrected'}, {days_observed: 9}]) {
    const rows = sample();
    Object.assign(rows[1], change);
    assert.throws(() => edition(month, () => rows, saved), /Rebuild/);
  }
  const changed = sample().map(r => ({...r, sold:1}));
  assert.throws(() => edition(month, () => changed, saved), /Rebuild/);
});
