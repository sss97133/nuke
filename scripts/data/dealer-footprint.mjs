#!/usr/bin/env node
/**
 * Local evidence only. Print one bounded SELECT to use via scripts/data/q.sh.
 *   node scripts/data/dealer-footprint.mjs native [YYYY-MM-DD]
 *   scripts/data/q.sh "$(node scripts/data/dealer-footprint.mjs native)"
 *   node scripts/data/dealer-footprint.mjs ebay ITEM_NUMBER [ITEM_NUMBER ...]
 * The date limits event creation (UTC), never a historical state reconstruction.
 * Keep results private. A missing row is inconclusive, including withheld evidence.
 * Neither a publisher nor a vehicle relationship identifies a marketplace seller.
 */
import { pathToFileURL } from 'node:url';

// Sample before joins. One platform can have more than one historical spelling.
function native(before) {
  if (before !== undefined && (!/^\d{4}-\d{2}-\d{2}$/.test(before) ||
      !Number.isFinite(Date.parse(before)) || new Date(before).toISOString().slice(0, 10) !== before)) {
    throw Error('Expected YYYY-MM-DD');
  }
  const cutoff = before ? `'${before}T00:00:00Z'::timestamptz` : 'now()';
  return `sample as materialized (
    select e.*, c.slug, c.host
    from (values
      ('www.gatewayclassiccars.com','gateway-classic-cars','www.gatewayclassiccars.com'),
      ('gatewayclassiccars','gateway-classic-cars','www.gatewayclassiccars.com'),
      ('Streetside Classics','streetside-classics','www.streetsideclassics.com'),
      ('GR Auto Gallery','gr-auto-gallery','www.grautogallery.com')
    ) c(channel, slug, host)
    cross join lateral (
      select id,vehicle_id,source_platform,source_listing_id,source_url,source_organization_id,
        created_at,ended_at,sold_at,final_price,event_type,event_status,duplicate_of_event_id,identity_check,source_suspect
      from vehicle_events where source_platform=c.channel and created_at < ${cutoff}
      order by created_at desc limit 12
    ) e
  )`;
}

function ebay(items) {
  if (!items.length || items.length > 10 || items.some(i => !/^[0-9]{9,15}$/.test(i))) {
    throw Error('Expected 1 to 10 numeric eBay item IDs');
  }
  return `sample as materialized (
    select e.*, 'ebay_motors' as slug
    from (values ${[...new Set(items)].map(i => `('${i}')`).join(',')}) k(item)
    cross join lateral (
      select matches.*, count(matches.id) over () as key_rows from (
        select id,vehicle_id,source_platform,source_listing_id,source_url,source_organization_id,
          created_at,ended_at,sold_at,final_price,event_type,event_status,duplicate_of_event_id,identity_check,source_suspect,
          seller_identifier,seller_external_identity_id,bid_count,currency_code,metadata
        from vehicle_events where source_platform='ebay_motors' and source_listing_id=k.item limit 2
      ) matches
    ) e
    where e.key_rows=1 and e.source_url='https://www.ebay.com/itm/'||k.item
      and e.metadata->>'item_id'='v1|'||k.item||'|0'
      and not (e.metadata ? 'privacy_redactions')
      and e.metadata->>'seller_username' ~ '^[A-Za-z0-9][A-Za-z0-9._*-]{1,63}$'
      and lower(e.metadata->>'seller_username') not like 'deleted-ebay-member-%'
      and (nullif(trim(e.seller_identifier),'') is null
        or ebay_member_sha256(e.seller_identifier)=ebay_member_sha256(e.metadata->>'seller_username'))
      and not exists (select from ebay_deletion_requests d
        where d.ebay_username_sha256=ebay_member_sha256(e.metadata->>'seller_username'))
  )`;
}

// Only public vehicle parents. Preserve rejected and hidden decisions even on
// unlinked publisher candidates. Do not fetch any organization book amounts.
const visible = `eligible as materialized (
  select s.*, v.year, r.id as registry_id, r.business_id, r.base_url, r.category
  from sample s
  join vehicles v on v.id=s.vehicle_id and v.is_public and v.deleted_at is null
    and v.status is distinct from 'merged' and coalesce(v.listing_kind,'vehicle') <> 'non_vehicle_item'
  join observation_sources r on r.slug=s.slug
  where s.event_type='listing' and s.duplicate_of_event_id is null
    and s.identity_check is distinct from 'mismatch' and coalesce(cardinality(s.source_suspect),0)=0
    and not exists (select from organization_vehicles x where x.vehicle_id=s.vehicle_id
      and (x.user_rejected or x.hidden_from_public or x.vehicle_readable is not true))
)`;

const fields = `now() as checked_at, e.id as event_id, e.vehicle_id, e.year, e.source_platform,
  e.source_listing_id as item, e.created_at as event_recorded_at,
  exists (select from classified_asks_live a where a.event_id=e.id and a.vehicle_id=e.vehicle_id
    and a.source_platform=e.source_platform and a.card->>'url'=e.source_url
    and a.live_until>now() and (a.ends_at is null or a.ends_at>now())
    and e.ended_at is null and e.sold_at is null and e.final_price is null
    and e.event_status in ('active','unknown')) as in_live_asks,
  e.source_organization_id is not null as has_event_org,
  array(select distinct x.relationship_type from organization_vehicles x
    join organizations b on b.id=x.organization_id and b.is_public and b.is_active and b.status='active'
    where x.organization_id=e.business_id and x.vehicle_id=e.vehicle_id
      and x.vehicle_readable and not coalesce(x.user_rejected,false)
      and not coalesce(x.hidden_from_public,false) order by 1 limit 8) as source_org_vehicle_roles`;

// The source evidence must agree on publisher, path, stock and capture.
// Old and recent observation windows can overlap. UNION deduplicates by receipt.
const publishers = `select ${fields}, e.source_url, e.slug,
  case when quotes.reads>0 and (e.source_organization_id is null or e.source_organization_id=g.id)
    then g.id end as publisher_org,
  (g.id=e.source_organization_id) is true as event_names_publisher,
  quotes.reads, quotes.first_seen_in_sample, quotes.last_seen_in_sample, quotes.usd_asks
from eligible e
left join organizations g on g.id=e.business_id and g.is_public and g.is_active
  and g.status='active' and g.business_type='dealer'
cross join lateral (
  select count(o.id) as reads, min(o.observed_at) as first_seen_in_sample,
    max(o.observed_at) as last_seen_in_sample,
    jsonb_agg(jsonb_build_array(o.observed_at,o.structured_data->'asking_price') order by o.observed_at)
      filter (where o.structured_data->>'price_currency'='USD'
        and jsonb_typeof(o.structured_data->'asking_price')='number'
        and (o.structured_data->'asking_price') > '0'::jsonb) as usd_asks
  from (
    (select id from vehicle_observations
      where vehicle_id=e.vehicle_id order by observed_at desc limit 8)
    union
    (select id from vehicle_observations
      where vehicle_id=e.vehicle_id order by observed_at asc limit 4)
  ) window_ids
  join vehicle_observations o on o.id=window_ids.id
  where o.source_id=e.registry_id and o.source_url=e.source_url
    and o.kind='listing' and o.is_superseded=false and o.observed_at<=now()
    and o.extraction_method=any(case when e.slug='gateway-classic-cars'
      then array['gateway_jsonld_v1'] else array['dealer_microdata_v1','dealer_microdata_v2'] end)
    and o.structured_data->>'stock_id'=e.source_listing_id
    and o.structured_data->>'source_claims_only'='true'
    and o.extraction_metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    and o.raw_source_ref='listing_page_snapshots:'||(o.extraction_metadata->>'snapshot_id')
    and o.extraction_metadata->>'source_capture_sha256' ~ '^[a-f0-9]{64}$'
) quotes
where e.category='dealer' and e.base_url='https://'||e.host
  and split_part(e.source_url,'/',3)=e.host
  and case when e.slug='gateway-classic-cars' then
    e.source_url ~ '^https://www[.]gatewayclassiccars[.]com/vehicles/[a-z]{2,4}/[0-9]+/[a-z0-9-]+/?$'
    and e.source_listing_id=split_part(e.source_url,'/',5)||':'||split_part(e.source_url,'/',6)
  else e.source_url ~ '^https://www[.](streetsideclassics|grautogallery)[.]com/vehicles/[a-z0-9-]+/[a-z0-9-]+/?$'
    and e.source_listing_id=split_part(e.source_url,'/',5) end
order by e.source_platform, e.created_at desc, e.id`;

// A dealer declaration plus a first-party link and a stock token is evidence
// inside this ad only. Never resolve a person, branch or org from the token.
// Reject incomplete, mismatched and redacted receipts before reading ad claims.
const uuid = key => `case when e.metadata->>'${key}' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
  then (e.metadata->>'${key}')::uuid end`;

const marketplace = String.raw`pages as materialized (
  select e.id, s.fetched_at, case when pg_input_is_valid(s.html,'jsonb') then s.html::jsonb end as doc
  from eligible e
  join lateral (
    select vehicle_id,source_id,source_url,source_identifier,kind,is_superseded,
      extraction_method,extraction_metadata,structured_data
    from vehicle_observations where id=${uuid('observation_id')} limit 1
  ) o on o.vehicle_id=e.vehicle_id and o.source_id=e.registry_id and o.source_url=e.source_url
    and o.source_identifier=e.source_listing_id
    and o.extraction_metadata#>>'{raw,seller,username}'=e.metadata->>'seller_username'
    and o.kind='listing' and o.is_superseded=false and o.extraction_method='ebay_browse_api_v1'
    and not (coalesce(o.extraction_metadata,'{}') ? 'privacy_redactions')
    and not (coalesce(o.structured_data,'{}') ? 'privacy_redactions')
  join listing_page_snapshots s on s.id=${uuid('snapshot_id')}
    and s.success and s.platform=e.source_platform and s.listing_url=e.source_url
    and s.fetch_method='ebay_browse_getItem' and octet_length(s.html) between 2 and 1048576
    and not (s.metadata ? 'privacy_redactions')
    and s.metadata->'seller_handles_sha256' ? ebay_member_sha256(e.metadata->>'seller_username')
), verified as materialized (
  select e.*, p.doc->>'description' as ad,
    p.doc->>'itemCreationDate' as posted, p.fetched_at as detail_at,
    -- Price history has no currency. Only the matching detail read proves USD.
    case when p.doc#>>'{price,currency}'='USD'
      and p.doc#>>'{price,value}' ~ '^[0-9]{1,14}([.][0-9]{1,4})?$'
      then (p.doc#>>'{price,value}')::numeric end as detail_usd,
    (select array_agg(a->>'value') from jsonb_array_elements(case
      when jsonb_typeof(p.doc->'localizedAspects')='array' then p.doc->'localizedAspects' end) a
      where lower(a->>'name')='for sale by') as declarations
  from eligible e join pages p on p.id=e.id
  where p.doc->>'legacyItemId'=e.source_listing_id and p.doc->>'itemId'=e.metadata->>'item_id'
    and p.doc#>>'{seller,username}'=e.metadata->>'seller_username'
    and not (p.doc ? 'privacy_redactions')
)
select ${fields}, e.seller_external_identity_id is not null as has_seller_id,
  case when e.posted=e.metadata->>'listing_posted_at' and pg_input_is_valid(e.posted,'timestamptz')
    and e.posted ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$' then e.posted::timestamptz end as posted_at,
  case when e.declarations=array['Dealer'] then 'dealer'
       when e.declarations=array['Private Seller'] then 'private' else 'unknown' end as declared,
  case when e.declarations=array['Dealer'] and e.ad ~* '\mGateway Classic Cars of\M'
      and e.ad ~* '\shref=["'']https://www[.]gatewayclassiccars[.]com/'
    then (select min(m[1]) from regexp_matches(regexp_replace(e.ad,'<[^>]+>',' ','g'),
        '\m[Ss][Tt][Oo][Cc][Kk][[:space:][:punct:]]{0,14}([0-9]{2,6}-[A-Z]{2,4})\M','g') m
      having count(distinct m[1])=1 and lower(min(m[1]))<>lower(e.metadata->>'seller_username'))
    end as gateway_ad_stock,
  case when e.currency_code='USD' and e.metadata->>'currency'='USD'
      and e.metadata->>'price_kind'='buy_it_now' and coalesce(e.bid_count,0)=0
      and e.metadata->'buying_options' in ('["FIXED_PRICE"]','["FIXED_PRICE","BEST_OFFER"]','["BEST_OFFER","FIXED_PRICE"]')
    then (select jsonb_agg(jsonb_build_array(h.as_of,h.value) order by h.as_of)
      from (select source,proof_url,proof_type,logged_by,is_estimate,is_outlier,is_approximate,as_of,value
        from vehicle_price_history where vehicle_id=e.vehicle_id and price_type='asking'
        order by as_of desc limit 12) h
      where h.source=e.source_platform and h.proof_url=e.source_url and h.proof_type='listing'
        and h.logged_by is null and not h.is_estimate and not h.is_outlier and not h.is_approximate
        and h.as_of=e.detail_at and h.as_of<=now() and h.value=e.detail_usd and h.value>0) end as usd_asks
from verified e
order by e.source_listing_id, e.id`;

export function footprintSQL(mode, ...args) {
  if (mode === 'native' && args.length <= 1) return `with ${native(...args)}, ${visible}\n${publishers}`;
  if (mode === 'ebay') return `with ${ebay(args)}, ${visible}, ${marketplace}`;
  throw Error('Use native [YYYY-MM-DD] or ebay ITEM_NUMBER ...');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  console.log(footprintSQL(...process.argv.slice(2)));
}
