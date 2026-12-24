// Live list of existing functions that name a house (not checked by the gate, which reads only added migrations):
//   select p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace
//     and p.prosrc ~* '(source|platform|source_platform)\s*=\s*''(bat|bringatrailer|cars_and_bids|mecum)''';
import test from 'node:test';
import assert from 'node:assert/strict';
import { houseNamed, functionsIn } from './no-house-in-reader.mjs';

const fn = (body, extra = '') => `CREATE OR REPLACE FUNCTION public.r() RETURNS jsonb LANGUAGE sql AS $$ ${body} $$;${extra}`;

test('a reader filtered to one house fails', () => {
  assert.deepEqual(houseNamed(fn("select 1 from auction_events a where a.source = 'bat'")), [{ fn: 'r', why: "filters to the house 'bat'" }]);
  assert.equal(houseNamed(fn("select 1 from vehicle_events e where e.source_platform IN ('carsandbids', 'cars_and_bids')")).length, 1);
  assert.equal(houseNamed(fn("select 1 from x where platform <> 'mecum'")).length, 1);
});

test('reading a bat_* table fails', () => {
  assert.equal(houseNamed(fn('select count(*) from public.bat_bids b join bat_listings l on true'))[0].why, 'reads bat_bids, which holds one house');
});

test('a reader over every house passes', () => {
  assert.deepEqual(houseNamed(fn('select a.source, count(*) from auction_events a where a.source is not null group by 1')), []);
  assert.deepEqual(houseNamed(fn('select 1 from auction_events a where a.source = p_source')), []);
  assert.deepEqual(houseNamed(fn("select 1 from auction_events a where a.outcome = 'sold' and a.source_url ~ 'bat'")), []);
});

test('a marked one-house job passes, and a comment alone does not trip it', () => {
  assert.deepEqual(houseNamed(fn("-- house-ok: re-reads this house's own lots\n select 1 from auction_events where source = 'cars_and_bids'")), []);
  assert.deepEqual(houseNamed(fn("select 1 -- used to be source = 'bat'\n from auction_events")), []);
});

test('each function is judged alone', () => {
  const sql = fn("select 1 from t where source = 'bat'") + '\n' + 'CREATE FUNCTION ok() RETURNS int LANGUAGE sql AS $$ select 1 $$;';
  assert.deepEqual(functionsIn(sql).map((f) => f.name), ['r', 'ok']);
  assert.deepEqual(houseNamed(sql).map((v) => v.fn), ['r']);
});

test('text outside a function is ignored', () => {
  assert.deepEqual(houseNamed("UPDATE job_registry SET x = 1 WHERE source = 'bat';"), []);
});
