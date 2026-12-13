-- Relativity, operator read only. One UTC cutoff day ($1 date) OR one public vehicle
-- ($2 uuid). Optional $3 integer narrows a day to one UTC hour. This is the current evidence on those lots, never a historical forecast.
-- BaT publisher statements only. Other venues are controls, not negative outcomes.
-- Run via market-sale-reconciliation.mjs. Keep results private.
WITH request AS NOT MATERIALIZED (
  SELECT $1::date AS day, $2::uuid AS parent, statement_timestamp() AS checked,
    $3::integer AS hr, ($3::integer IS NULL OR ($1::date IS NOT NULL AND $3::integer BETWEEN 0 AND 23))
    AND (($1::date IS NULL) <> ($2::uuid IS NULL)) AND coalesce(isfinite($1::date),true) AS valid
), seeds AS MATERIALIZED (
  SELECT a.id, a.vehicle_id, a.canonical_listing_url AS url, a.source,
         a.auction_end_date AS cutoff, a.outcome, a.high_bid, a.currency_code
  FROM request r CROSS JOIN LATERAL (
    SELECT id,vehicle_id,canonical_listing_url,source,auction_end_date,outcome,high_bid,currency_code
    FROM public.auction_events_canonical WHERE r.valid AND vehicle_id=r.parent
    UNION ALL
    SELECT id,vehicle_id,canonical_listing_url,source,auction_end_date,outcome,high_bid,currency_code
    FROM public.auction_events_canonical WHERE r.valid
      AND auction_end_date >= (r.day::timestamp AT TIME ZONE 'UTC') + make_interval(hours=>coalesce(r.hr,0))
      AND auction_end_date < (r.day::timestamp AT TIME ZONE 'UTC') + make_interval(hours=>coalesce(r.hr+1,24))
  ) a
  JOIN public.vehicles v ON v.id=a.vehicle_id
  WHERE a.source IN ('bat','bringatrailer','cars_and_bids') AND v.is_public
    AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND v.status IS DISTINCT FROM 'merged' AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  LIMIT 501
), bounds AS MATERIALIZED (
  SELECT r.*, CASE WHEN NOT valid THEN 'invalid_scope'
    WHEN (SELECT count(*) FROM seeds)>500 THEN 'scope_overflow' ELSE 'complete' END AS state
  FROM request r
), selected AS MATERIALIZED (
  SELECT * FROM seeds WHERE (SELECT state FROM bounds)='complete'
), keys AS MATERIALIZED (
  SELECT url, array_agg(id ORDER BY id) AS seed_ids
  FROM selected WHERE source IN ('bat','bringatrailer') AND url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$'
  GROUP BY url
), siblings AS MATERIALIZED (
  -- A second copy can sit outside the requested day or on another vehicle.
  -- Count ineligible copies as a blocker without exposing their fields.
  SELECT k.url,k.seed_ids,x.*,count(*) OVER (PARTITION BY k.url) AS copies,
    (v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
     AND v.status IS DISTINCT FROM 'merged' AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item') IS TRUE AS visible
  FROM keys k CROSS JOIN LATERAL (
    SELECT a.id,a.vehicle_id,a.source_url,a.auction_end_date AS cutoff,a.outcome,
      a.high_bid,a.winning_bid,a.hammer_price,a.price_basis_conflict,a.currency_code,
      a.price_basis,a.charity_lot
    FROM public.auction_events_canonical a
    WHERE a.canonical_listing_url=k.url AND a.source IN ('bat','bringatrailer')
    LIMIT 9
  ) x LEFT JOIN public.vehicles v ON v.id=x.vehicle_id
), roots AS MATERIALIZED (
  SELECT url,seed_ids,CASE WHEN max(copies)>8 THEN 'alias_overflow'
    WHEN NOT bool_and(visible) THEN 'ineligible_alias'
    WHEN NOT bool_and((source_url IN (url,url||'/')) IS TRUE) THEN 'url_mismatch'
    WHEN count(cutoff)<>count(*) OR count(DISTINCT cutoff)<>1 THEN 'clock_ambiguity'
    END AS blocked
  FROM siblings GROUP BY url,seed_ids
), inputs AS MATERIALIZED (
  SELECT s.*, (s.cutoff AT TIME ZONE 'UTC')::date AS d,
    e.id event_id,e.n event_n,e.ended_at,e.sold_at,e.sale_outcome::text reported,e.event_status,
    e.sale_outcome_observed_at observed,e.sale_outcome_source_url witness,
    e.final_price amount,e.price_basis AS basis,e.currency_code AS unit,
    e.sale_outcome_evidence IS NULL AS uncited,
    e.flagged,e.event_type,
    b.id catalog_id,b.n catalog_n,b.scraped_at,b.listing_status,b.bat_listing_url,
    b.vehicle_id AS catalog_parent,
    CASE WHEN pg_column_size(b.raw_data)<=65536 THEN b.raw_data END AS notice,
    CASE WHEN octet_length(e.sale_outcome_evidence)<=160 THEN e.sale_outcome_evidence END AS quote,
    r.checked
  FROM siblings s JOIN roots k ON k.url=s.url AND k.blocked IS NULL CROSS JOIN request r
  LEFT JOIN LATERAL (
    SELECT z.*,count(*) OVER () n FROM (
      SELECT t.id,t.ended_at,t.sold_at,t.sale_outcome,t.event_status,t.sale_outcome_observed_at,
        t.sale_outcome_source_url,t.final_price,t.price_basis,t.currency_code,
        t.sale_outcome_evidence,t.event_type,
        (t.sale_truth_role='duplicate' OR t.duplicate_of_event_id IS NOT NULL
          OR t.identity_check='mismatch' OR cardinality(t.source_suspect)>0
          OR t.price_verification IN ('contradicted','unverified') OR t.price_basis_conflict IS TRUE
          OR t.hammer_price<>t.final_price OR t.charity_lot IS TRUE
          OR EXISTS(SELECT FROM public.vehicle_event_trust h
                    WHERE h.event_id=t.id AND h.retired_at IS NULL AND h.trust='low')) IS TRUE AS flagged
      FROM public.vehicle_events t WHERE t.vehicle_id=s.vehicle_id AND t.source_platform IN ('bat','bringatrailer')
        AND t.source_url IN (s.url,s.url||'/') LIMIT 2
    ) z
  ) e ON true
  LEFT JOIN LATERAL (
    SELECT b.id,b.vehicle_id,b.bat_listing_url,b.listing_status,b.scraped_at,b.raw_data,count(*) OVER () n
    FROM public.bat_listings b WHERE b.bat_listing_url IN (s.url,s.url||'/')
  ) b ON true
), parsed AS MATERIALIZED (
  SELECT x.*,
    CASE WHEN notice->>'timestamp_end' ~ '^[0-9]{10}$'
         AND notice->>'timestamp_end'=notice->>'sold_text_timestamp'
         THEN to_timestamp((notice->>'timestamp_end')::bigint) END AS catalog_end,
    regexp_match(quote,
      '^Stored page snapshot: Sold for USD [$]([1-9][0-9]{0,2}(?:,[0-9]{3}){0,2}) on ([0-9]{4}-[0-9]{2}-[0-9]{2}) [(]page re-read; listing was untyped ended[)] [(]snapshot ([0-9]{4}-[0-9]{2}-[0-9]{2})[)]$') AS reread,
    regexp_match(quote,
      '^(?:Listing page fetched|Stored page snapshot): Sold for USD [$]([1-9][0-9]{0,2}(?:,[0-9]{3}){0,2}) [(]snapshot ([0-9]{4}-[0-9]{2}-[0-9]{2})[)]$') AS fetched,
    regexp_match(CASE WHEN octet_length(notice->>'sold_text')<=160 THEN notice->>'sold_text' END,
      '^Sold for USD [$]([1-9][0-9]{0,2}(?:,[0-9]{3}){0,2}) <span> on ([0-9]{1,2}/[0-9]{1,2}/[0-9]{4}) </span>$') AS sold
  FROM inputs x
), evidence AS MATERIALIZED (
  SELECT p.*,
    (reported='sold' AND basis='hammer' AND witness IN (url,url||'/')
      AND observed BETWEEN cutoff AND checked AND isfinite(observed)
      AND (catalog_end IS NULL OR observed>=catalog_end)
      AND replace(coalesce(reread[1],fetched[1]),',','')::numeric=amount
      AND (reread IS NULL OR reread[2]=to_char(d,'YYYY-MM-DD'))
      AND CASE WHEN pg_input_is_valid(coalesce(reread[3],fetched[2]),'date') THEN
        coalesce(reread[3],fetched[2])::date BETWEEN d AND (observed AT TIME ZONE 'UTC')::date
      ELSE false END) IS TRUE AS page_sold,
    (catalog_n=1 AND (catalog_parent IS NULL OR catalog_parent=vehicle_id)
      AND notice->>'url'=bat_listing_url AND notice->>'active'='false'
      AND notice->>'currency'='USD' AND listing_status='sold'
      AND sold[2]=to_char(d,'FMMM/FMDD/YYYY') AND replace(sold[1],',','')::numeric=amount
      AND catalog_end>=cutoff AND (catalog_end AT TIME ZONE 'UTC')::date=d
      AND scraped_at BETWEEN catalog_end AND checked) IS TRUE AS catalog_sold
  FROM parsed p
), decisions AS MATERIALIZED (
  SELECT p.*, CASE
    WHEN event_n>1 OR catalog_n>1 THEN 'multiple_claims'
    WHEN event_id IS NULL THEN 'missing_event'
    WHEN flagged OR price_basis_conflict IS NOT NULL OR charity_lot IS TRUE THEN 'flagged'
    WHEN outcome IN ('reserve_not_met','cancelled','withdrawn') OR reported IN ('bid_to','withdrawn','no_sale')
      THEN 'contrary'
    WHEN NOT isfinite(cutoff) OR cutoff>=checked OR ended_at IS DISTINCT FROM cutoff
      OR (sold_at AT TIME ZONE 'UTC')::date<>d THEN 'clock_conflict'
    WHEN event_status IN ('active','live') AND outcome='live' AND amount IS NULL AND reported IS NULL
      AND winning_bid IS NULL AND hammer_price IS NULL AND uncited AND observed IS NULL AND witness IS NULL
      AND (currency_code IS NULL OR currency_code='USD') AND (unit IS NULL OR unit='USD') THEN 'open_record'
    WHEN (event_type='auction' AND event_status IN ('sold','ended') AND (unit='USD' OR (unit IS NULL AND catalog_sold AND reported IS NULL))
      AND amount>0 AND amount<'Infinity'::numeric AND (currency_code IS NULL OR currency_code='USD')
      AND (winning_bid IS NULL OR winning_bid=amount) AND (hammer_price IS NULL OR hammer_price=amount)) IS NOT TRUE
      THEN 'unsupported_event'
    WHEN outcome IN ('no_sale','bid_to') AND winning_bid IS NULL AND hammer_price IS NULL
      AND currency_code='USD' AND reread IS NOT NULL AND page_sold AND catalog_sold THEN 'page_and_catalog'
    WHEN outcome='sold' AND winning_bid=amount AND currency_code='USD' AND fetched IS NOT NULL
      AND sold_at IS NOT NULL AND page_sold AND (catalog_id IS NULL OR catalog_sold) THEN 'page_and_winner'
    WHEN outcome='sold' AND winning_bid=amount AND event_status='sold' AND reported IS NULL
      AND uncited AND witness IS NULL AND observed IS NULL AND catalog_sold AND catalog_end=cutoff THEN 'catalog_and_winner'
    ELSE 'insufficient_notice' END AS reason
  FROM evidence p
), resolved AS MATERIALIZED (
  -- Keep each publisher result intact. A stale live copy blocks attribution to a
  -- vehicle, but does not erase the publisher's one unambiguous venue result.
  SELECT k.url,k.seed_ids,coalesce(k.blocked,CASE
    WHEN count(*) FILTER(WHERE reason IN ('page_and_catalog','page_and_winner','catalog_and_winner'))=1
      AND bool_and(reason IN ('page_and_catalog','page_and_winner','catalog_and_winner','open_record'))
      THEN 'reported_sale'
    WHEN count(DISTINCT id)>1 THEN 'alias_conflict'
    ELSE min(reason) END) AS state,
    array_agg(DISTINCT id ORDER BY id) FILTER(WHERE id IS NOT NULL) AS lot_ids,
    array_agg(DISTINCT event_id ORDER BY event_id) FILTER(WHERE event_id IS NOT NULL) AS event_ids
  FROM roots k LEFT JOIN decisions d ON d.url=k.url GROUP BY k.url,k.seed_ids,k.blocked
), lots AS MATERIALIZED (
  SELECT x.url,x.seed_ids,x.lot_ids,x.event_ids,x.state,d.id lot_id,d.event_id,d.catalog_id,
    CASE WHEN d.copies=1 THEN d.vehicle_id END AS vehicle_id,
    d.reason AS evidence,d.d AS sale_day,d.amount,CASE WHEN d.catalog_sold THEN d.notice->>'currency' ELSE d.unit END AS unit,
    d.basis,d.cutoff,d.catalog_end,
    d.observed AS page_seen,d.scraped_at AS catalog_seen,d.outcome AS recorded_outcome,
    CASE WHEN d.id IS NULL THEN NULL WHEN d.copies>1 THEN 'identity_review'
      WHEN d.high_bid>d.amount OR (d.catalog_sold AND d.notice->>'current_bid' IS DISTINCT FROM trim_scale(d.amount)::text)
        THEN 'bid_review'
      WHEN d.unit IS NULL OR d.basis IS DISTINCT FROM 'hammer' OR d.price_basis<>'hammer' THEN 'basis_review'
      ELSE 'usd_hammer' END AS comparison
  FROM resolved x LEFT JOIN decisions d ON x.url=d.url AND x.state='reported_sale'
    AND d.reason IN ('page_and_catalog','page_and_winner','catalog_and_winner')
), pace AS MATERIALIZED (
  -- Keep this side at vehicle grain. Its price, date and source cannot supply
  -- missing values to the lot side. Exact agreement is not identity proof.
  SELECT s.vehicle_id,s.sale_date,s.source,s.usd
  FROM (SELECT DISTINCT vehicle_id FROM selected WHERE source IN ('bat','bringatrailer')) p
  JOIN public.v_family_sales_by_venue s USING(vehicle_id)
), joined AS MATERIALIZED (
  SELECT l.*,CASE WHEN state<>'reported_sale' THEN 'unresolved'
    WHEN l.vehicle_id IS NULL THEN 'identity_review'
    WHEN p.vehicle_id IS NULL THEN 'no_priced_row'
    WHEN p.sale_date IS DISTINCT FROM l.sale_day THEN 'other_day'
    WHEN p.source IS DISTINCT FROM 'Bring a Trailer' THEN 'other_venue'
    WHEN p.usd IS DISTINCT FROM l.amount THEN 'other_price'
    WHEN count(*) OVER (PARTITION BY l.vehicle_id,l.sale_day,l.amount)>1 THEN 'ambiguous'
    ELSE 'same_venue_day_amount' END AS pace_check
  FROM lots l LEFT JOIN pace p USING(vehicle_id)
), series AS MATERIALIZED (
  -- A tied day has no defensible order. Never choose by UUID or listing slug.
  SELECT vehicle_id,sale_day,count(*) AS n,min(amount) AS usd
  FROM joined WHERE comparison='usd_hammer'
  GROUP BY vehicle_id,sale_day
), history AS MATERIALIZED (
  SELECT *,lag(sale_day) OVER w AS prior_day,lag(usd) OVER w AS prior_amount,
    lag(n) OVER w AS prior_n
  FROM series WINDOW w AS (PARTITION BY vehicle_id ORDER BY sale_day)
), receipt AS MATERIALIZED (
  SELECT j.*,h.prior_day,h.prior_amount,j.amount-h.prior_amount AS price_change,
    b.bid_count,b.last_bid,b.retained_high,b.after_catalog,b.bid_overflow,
    -- Some retained cutoffs are day-grain placeholders at midnight.
    CASE WHEN (j.cutoff AT TIME ZONE 'UTC')::time<>time '00:00' THEN b.cutoff_high END AS cutoff_high,
    CASE WHEN (j.cutoff AT TIME ZONE 'UTC')::time<>time '00:00' THEN b.later_bids END AS later_bids
  FROM joined j LEFT JOIN history h ON $2::uuid IS NOT NULL AND j.comparison='usd_hammer'
    AND h.vehicle_id=j.vehicle_id AND h.sale_day=j.sale_day AND h.n=1 AND h.prior_n=1
  LEFT JOIN LATERAL (
    SELECT count(*)>500 AS bid_overflow,
      CASE WHEN count(*)<=500 THEN count(*) END AS bid_count,
      CASE WHEN count(*)<=500 THEN max(bid_amount) FILTER(WHERE bid_timestamp<=j.cutoff) END AS cutoff_high,
      CASE WHEN count(*)<=500 THEN count(*) FILTER(WHERE bid_timestamp>j.cutoff) END AS later_bids,
      CASE WHEN count(*)<=500 THEN max(bid_timestamp) END AS last_bid,
      CASE WHEN count(*)<=500 THEN max(bid_amount) END AS retained_high,
      CASE WHEN count(*)<=500 AND j.catalog_end IS NOT NULL
           THEN count(*) FILTER(WHERE bid_timestamp>j.catalog_end) END AS after_catalog
    FROM (
      SELECT z.bid_amount,z.bid_timestamp FROM public.external_auction_bids z
      -- Leave bid inspection to the vehicle drill, keeping full days independent
      -- of the size and cache residency of the bid history.
      WHERE $2::uuid IS NOT NULL AND z.auction_event_id=j.lot_id AND z.vehicle_id=j.vehicle_id AND z.superseded_by IS NULL
        AND z.currency='USD' AND z.bid_timestamp_basis='source_posted'
        AND z.bid_amount>0 AND z.bid_amount<'Infinity'::numeric
        AND isfinite(z.bid_timestamp) AND z.bid_timestamp<=statement_timestamp()
      LIMIT 501
    ) stream
  ) b ON $2::uuid IS NOT NULL AND j.vehicle_id IS NOT NULL
)
SELECT jsonb_build_object('contract','market_sale_reconciliation_v1','state',r.state,
  'checked',r.checked,'bid_drill',r.parent IS NOT NULL,'cutoff_day_utc',r.day,'cutoff_hour_utc',r.hr,'requested_vehicle',r.parent,
  'summary',CASE WHEN r.state='complete' THEN jsonb_build_object(
    'seed_lots',(SELECT count(*) FROM selected),
    'controls',(SELECT count(*) FROM selected WHERE source='cars_and_bids'),
    'bat_lots',(SELECT count(*) FROM selected WHERE source IN ('bat','bringatrailer')),
    'unkeyed_bat_lots',(SELECT count(*) FROM selected WHERE source IN ('bat','bringatrailer')
      AND (url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$') IS NOT TRUE),
    'listing_keys',count(t.url),'reported_sales',count(*) FILTER(WHERE t.state='reported_sale'),
    'attributed_vehicles',count(DISTINCT vehicle_id),
    'same_venue_day_amount',count(*) FILTER(WHERE pace_check='same_venue_day_amount'),
    'typed_usd_hammer',count(*) FILTER(WHERE comparison='usd_hammer'),
    'pace_rows',(SELECT count(*) FROM pace)) END,
  'listings',coalesce(jsonb_agg(to_jsonb(t) ORDER BY sale_day,url) FILTER(WHERE t.url IS NOT NULL),'[]'::jsonb),
  'pace',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY vehicle_id) FROM pace p),'[]'::jsonb),
  'seeds',coalesce((SELECT jsonb_agg(to_jsonb(s)-'url' ORDER BY id) FROM selected s),'[]'::jsonb)
) AS receipt
FROM bounds r LEFT JOIN receipt t ON true GROUP BY r.state,r.checked,r.day,r.hr,r.parent;
