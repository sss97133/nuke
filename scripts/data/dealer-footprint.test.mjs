// node --test scripts/data/dealer-footprint.test.mjs
// Set TEST_PG_BIN to a PostgreSQL 17 bin directory to exercise both SELECTs
// against disposable local fixtures. No project URL or credentials are used.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { footprintSQL } from './dealer-footprint.mjs';

test('closed inputs, bounded samples, one read per invocation', () => {
  for (const args of [['native', '2026-02-29'], ['native', "2026-02-01'--"], ['ebay'],
    ['ebay', 'name'], ['ebay', '123456789);'], ['ebay', ...Array(11).fill('123456789')], ['other']]) {
    assert.throws(() => footprintSQL(...args));
  }
  assert.equal(footprintSQL('ebay', '123456789', '123456789'), footprintSQL('ebay', '123456789'));
  for (const sql of [footprintSQL('native', '2024-02-29'), footprintSQL('ebay', '123456789')]) {
    assert.match(sql, /^with sample as materialized/i);
    assert.doesNotMatch(sql, /;|\b(insert|update|delete|grant|copy|call|execute|create|alter)\b/i);
  }
});

// Each case is a different set of rows. Nothing is mutated between checks.
const fixture = `
scenario as (select :'scenario'::text as tag),
ebay_deletion_requests as (
  select ebay_member_sha256('FIXTUREPRIVATE') as ebay_username_sha256
  from scenario where tag='pending deletion'
),
vehicles as (
  select 1 id, 1970 as year, tag<>'private' is_public,
    case when tag='deleted' then now() end deleted_at, 'active' as status, 'vehicle' as listing_kind from scenario
),
organizations as (
  select id, tag<>'hidden profile' is_public, true is_active, 'active' as status,
    case when id=1 then 'dealer' else 'marketplace' end business_type from generate_series(1,2) id, scenario
),
organization_vehicles as (
  select 2 organization_id,1 vehicle_id,'service_provider' relationship_type,
    tag='rejected' user_rejected,tag='hidden' hidden_from_public,tag<>'unreadable' vehicle_readable from scenario
),
observation_sources as (
  select 1 id,'gateway-classic-cars' slug,case when tag<>'unbound' then 1 end business_id,
    'https://www.gatewayclassiccars.com' base_url,'dealer' category from scenario
  union all select 2,'ebay_motors',2,'https://www.ebay.com','marketplace'
),
events as (
  select id, 1 vehicle_id, source_platform,source_listing_id,
    case when tag='wrong host' then replace(url,'.com/','.com.invalid/') else url end source_url,
    now()-interval '2 days' created_at, 'listing' event_type, 'active' event_status,
    case when tag='conflict' then 2 end source_organization_id, null::int duplicate_of_event_id,
    case when tag='mismatch' then 'mismatch' end identity_check, null::text[] source_suspect,
    null::date sold_at,null::date ended_at,null::int final_price,
    null::text seller_identifier,null::int seller_external_identity_id, 0 bid_count, 'USD' currency_code,
    '{"seller_username":"FixturePrivate","item_id":"v1|123456789|0","currency":"USD",
      "buying_options":["FIXED_PRICE"],"price_kind":"buy_it_now",
      "observation_id":"00000000-0000-0000-0000-000000000002",
      "snapshot_id":"00000000-0000-0000-0000-000000000003"}'::jsonb ||
      case when tag='redacted' then '{"privacy_redactions":[]}'::jsonb else '{}'::jsonb end metadata
  from (values (1,'www.gatewayclassiccars.com','abc:123','https://www.gatewayclassiccars.com/vehicles/abc/123/1970-auto'),
    (2,'ebay_motors','123456789','https://www.ebay.com/itm/123456789')) e(id,source_platform,source_listing_id,url), scenario
),
vehicle_events as (
  select * from events union all select events.* from events, scenario where id=2 and tag='duplicate'
),
classified_asks_live as (
  select id event_id, vehicle_id,source_platform,jsonb_build_object('url',source_url) card,
    case when tag='expired' then now() else now()+interval '1 day' end live_until,
    null::date ends_at from vehicle_events, scenario
),
vehicle_observations as (
  select ('00000000-0000-0000-0000-00000000000'||id)::uuid id,
    vehicle_id, source_listing_id source_identifier, case when tag='wrong source' then 2 else id end source_id, source_url,
    'listing' kind,tag='superseded' is_superseded,now() observed_at,
    case when id=1 then 'gateway_jsonld_v1' else 'ebay_browse_api_v1' end as extraction_method,
    case when tag<>'wrong capture' then 'listing_page_snapshots:00000000-0000-0000-0000-000000000003' end raw_source_ref,
    jsonb_build_object('raw',jsonb_build_object('seller',jsonb_build_object('username',
      case when tag='wrong observation' then 'other' else 'FixturePrivate' end)), 'snapshot_id','00000000-0000-0000-0000-000000000003','source_capture_sha256',repeat('a',64)) extraction_metadata,
    jsonb_build_object('stock_id',case when tag='wrong stock' then 'abc:456' else 'abc:123' end,
      'source_claims_only',true,'price_currency','USD','asking_price',20000) structured_data from vehicle_events, scenario
),
listing_page_snapshots as (
  select (metadata->>'snapshot_id')::uuid id,true success,now() fetched_at,
    source_platform platform,source_url listing_url,'ebay_browse_getItem' fetch_method,
    jsonb_build_object('seller_handles_sha256',jsonb_build_array(ebay_member_sha256(
      case when tag='wrong hash' then 'other' else 'fixtureprivate' end))) ||
      case when tag='page redacted' then '{"privacy_redactions":[]}'::jsonb else '{}'::jsonb end metadata,
    case when tag='broken' then 'broken' else jsonb_build_object(
      'price',jsonb_build_object('currency',case when tag='foreign' then 'EUR' when tag<>'missing currency' then 'USD' end,
        'value', case when tag='bad value' then 'NaN' when tag='changed' then '9000' else '10000.00' end),
      'legacyItemId',case when tag='wrong item' then '987654321' else '123456789' end,
      'itemId','v1|123456789|0','seller',jsonb_build_object('username',
        case when tag='wrong member' then 'Other' else 'FixturePrivate' end),
      'localizedAspects',jsonb_build_array(jsonb_build_object('name','For Sale By',
        'value',case when tag='owner ad' then 'Private Seller' else 'Dealer' end)),
      'description','Gateway Classic Cars of Example <a href="https://www.gatewayclassiccars.com' ||
        case when tag='spoof' then '.invalid' else '' end || '/" >' || case when tag='unlabelled' then '' else 'Stock # ' end || '123-ABC</a>' ||
        case when tag='ambiguous' then ' Stock # 456-ABC' else '' end)::text end html
  from vehicle_events, scenario where id=2
),
vehicle_price_history as (
  select vehicle_id,'asking' price_type,now()-age_days*interval '1 day' as_of,'ebay_motors' as source,source_url proof_url,
    'listing' proof_type,null::int logged_by,false is_estimate,false is_outlier,
    false is_approximate,id*5000 as value from vehicle_events,scenario,(values (0),(1)) ages(age_days)
  where age_days>0 or tag<>'previous only'
)`;

const bin = process.env.TEST_PG_BIN;
test('publisher proof, ad declarations, price isolation and deletion vetoes', { skip: !bin }, () => {
  const dir = mkdtempSync('/tmp/footprint-');
  const db = join(dir, 'db');
  const run = (cmd, args, input) => execFileSync(join(bin, cmd), args,
    { env: { PATH: '/usr/bin:/bin', LC_ALL: 'C' }, input, encoding: 'utf8' });
  const sql = (query, tag = '') => run('psql',
    ['-XAtq', '-v', 'ON_ERROR_STOP=1', '-v', 'scenario=' + tag, '-h', dir, '-U', 'test', 'postgres'], query);
  try {
    run('initdb', ['-D', db, '-A', 'trust', '-U', 'test', '--no-sync', '-E', 'UTF8']);
    run('pg_ctl', ['-D', db, '-l', join(dir, 'log'), '-o', `-k ${dir} -c listen_addresses=''`, '-w', 'start']);
    try {
      sql(`create function ebay_member_sha256(text) returns text language sql as
        'select encode(sha256(convert_to(lower(trim($1)),''UTF8'')),''hex'')';`);
      function read(mode, tag) {
        const query = mode === 'native' ? footprintSQL(mode) : footprintSQL(mode, '123456789');
        const text = sql(`with ${fixture} select coalesce(json_agg(r),'[]') from (${query}) r;`, tag);
        assert.doesNotMatch(text, /fixtureprivate|username|seller_handles|sha256|description/i);
        return JSON.parse(text);
      }
      const [native] = read('native');
      assert.equal(native.publisher_org, 1);
      assert.equal(native.reads, 1);
      assert.equal(native.usd_asks[0][1], 20000);
      assert.deepEqual(native.source_org_vehicle_roles, []);
      const [ad] = read('ebay');
      assert.deepEqual(ad.source_org_vehicle_roles, ['service_provider']);
      assert.equal(ad.gateway_ad_stock, '123-ABC');
      assert.deepEqual(ad.usd_asks.map(x => x[1]), [10000]);
      for (const tag of ['previous only','foreign','missing currency','bad value','changed']) {
        assert.equal(read('ebay', tag)[0].usd_asks, null, tag);
      }
      assert.equal(ad.publisher_org, undefined);
      for (const tag of ['private','deleted','rejected','hidden','unreadable','mismatch','wrong host']) {
        for (const mode of ['native','ebay']) assert.deepEqual(read(mode, tag), [], tag);
      }
      for (const tag of ['pending deletion','duplicate','page redacted','redacted','wrong member',
        'wrong item','wrong observation','broken','wrong hash','superseded']) assert.deepEqual(read('ebay', tag), [], tag);
      for (const tag of ['owner ad','spoof','unlabelled','ambiguous']) assert.equal(read('ebay', tag)[0].gateway_ad_stock, null, tag);
      for (const tag of ['hidden profile','unbound','superseded','conflict','wrong source','wrong capture','wrong stock']) {
        assert.equal(read('native', tag)[0].publisher_org, null, tag);
      }
      assert.equal(read('native', 'expired')[0].in_live_asks, false);
    } finally {
      run('pg_ctl', ['-D', db, '-w', '-m', 'fast', 'stop']);
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
