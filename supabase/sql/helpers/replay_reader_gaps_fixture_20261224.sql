-- Fixture for test_replay_reader_gaps.sql: the bodies main's files leave before the first replay-gap file, from a
-- filename-order replay of supabase/migrations on 2026-12-24, and the tables the replayed files check or index.
-- Nothing here is production data. Bodies are pg_get_functiondef output, not run by the contract.
SET check_function_bodies = off;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE TYPE public.observation_kind AS ENUM ('specification', 'comment', 'sale_result', 'listing');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), kind public.observation_kind, content_text text);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, source_platform text, source_url text);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY, source text, source_url text);
CREATE TABLE public.monitored_auctions (is_live boolean, auction_end_time timestamptz, is_in_soft_close boolean);

CREATE OR REPLACE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
AS $function$
WITH
-- auction_header_form_v1: native appearance -> qualified functional items -> header form.
header_events AS MATERIALIZED (
  SELECT e.* FROM public.vehicle_events e
  JOIN public.vehicles p ON p.id=e.vehicle_id
  WHERE e.vehicle_id=p_vehicle_id AND p.is_public AND p.deleted_at IS NULL
    AND coalesce(p.listing_kind,'vehicle')<>'non_vehicle_item'
    AND e.source_platform='mccormicks' AND e.event_type='auction'
    AND e.duplicate_of_event_id IS NULL AND e.source_organization_id IS NOT NULL
    AND e.metadata->>'projection_method'='mccormick_live_v1'
    AND nullif(e.metadata->>'withdrawn_at','') IS NULL
    AND e.source_listing_id=(e.metadata->>'sale_key')||':'||(e.metadata->>'native_id')
    AND e.metadata->>'sale_key' ~ '^mccormicks-[0-9]+$'
    AND e.metadata->>'native_id' ~ '^[0-9]+$'
    AND e.source_url='https://www.classic-carauction.com/auction-cars?auctionid='||(e.metadata->>'native_id')
    AND e.metadata->>'source_catalog_sha256' ~ '^[a-f0-9]{64}$'
    AND pg_input_is_valid(e.metadata->>'source_catalog_snapshot_id','uuid')
), header_publishers AS MATERIALIZED (
  SELECT source_organization_id,native_id,
    public.organization_source_inventory_read(source_organization_id,native_id) doc
  FROM (SELECT DISTINCT source_organization_id,metadata->>'native_id' native_id FROM header_events) p
), header_qualified AS MATERIALIZED (
  SELECT e.*, p.doc,
    (e.ended_at AT TIME ZONE 'UTC')::date run_on,
    EXISTS (SELECT 1 FROM jsonb_array_elements(p.doc->'inventory') r
      WHERE r->>'vehicle_id'=e.vehicle_id::text AND r->>'native_id'=e.metadata->>'native_id'
        AND r->>'sale_key'=e.metadata->>'sale_key' AND r->>'source_url'=e.source_url
        AND r->>'inventory_kind'='auction' AND r->>'source_status'='scheduled'
        AND r->>'run_on'=to_char(e.ended_at AT TIME ZONE 'UTC','YYYY-MM-DD')) current_roster_match
  FROM header_events e JOIN header_publishers p ON p.source_organization_id=e.source_organization_id
    AND p.native_id=e.metadata->>'native_id'
  JOIN public.vehicle_observations o ON o.id=CASE
    WHEN pg_input_is_valid(e.metadata->>'source_observation_id','uuid')
    THEN (e.metadata->>'source_observation_id')::uuid END
  WHERE p.doc#>>'{publisher,organization_id}'=e.source_organization_id::text
    AND nullif(p.doc#>>'{publisher,name}','') IS NOT NULL
    AND o.vehicle_id=e.vehicle_id AND o.kind='listing' AND NOT o.is_superseded
    AND o.source_id::text=p.doc#>>'{publisher,source_id}'
    AND o.structured_data->>'source_id'=e.metadata->>'native_id'
    AND o.structured_data->>'source_claims_only'='true'
    AND (o.source_url=e.source_url OR (o.source_url='https://www.classic-carauction.com/auction-cars'
      AND o.structured_data->>'evidence_scope'='catalog_row'
      AND o.structured_data->>'parser'='mccormick_catalog_v1'))
    AND e.ended_at IS NOT NULL AND e.metadata->>'ended_at_precision'='day'
    AND e.metadata->>'ended_at_method'='scheduled_run_day'
), header_ranked AS (
  SELECT q.*, dense_rank() OVER (ORDER BY
    CASE WHEN current_roster_match AND run_on=current_date THEN 0
         WHEN current_roster_match AND run_on>current_date THEN 1
         WHEN run_on<current_date THEN 2 ELSE 3 END,
    CASE WHEN run_on>=current_date THEN run_on END ASC,
    CASE WHEN run_on<current_date THEN run_on END DESC) choice_rank
  FROM header_qualified q
), header_choices AS MATERIALIZED (
  SELECT * FROM header_ranked WHERE choice_rank=1
), header_form AS (
  SELECT CASE WHEN count(*)>1 THEN jsonb_build_object(
    'version','auction_header_v1','form','appearance_selection','price_scope','withheld',
    'items',jsonb_build_array(jsonb_build_object('key','appearance','status','ambiguous',
      'origin','vehicle_events.id','candidates',jsonb_agg(jsonb_build_object(
        'event_id',id,'source_listing_id',source_listing_id,'source_url',source_url,
        'source_organization_id',source_organization_id,'run_on',run_on,
        'action',jsonb_build_object('kind','sale_inventory',
          'route','/org/'||source_organization_id||'#source-inventory')) ORDER BY source_listing_id,id))))
    ELSE NULL END doc FROM header_choices HAVING count(*)>1
  UNION ALL
  SELECT jsonb_build_object('version','auction_header_v1',
    'form',CASE WHEN event_status IN ('sold','unsold','no_sale','not sold','bid-goes-on','cancelled','ended') THEN 'auction_result_context'
      WHEN event_status IS DISTINCT FROM 'upcoming' THEN 'auction_context'
      WHEN run_on<current_date THEN 'auction_awaiting_result'
      WHEN NOT current_roster_match THEN 'auction_context'
      WHEN run_on=current_date THEN 'auction_day' ELSE 'auction_acquisition' END,
    'appearance_id',h.id,'price_scope','appearance_only',
    'evidence',jsonb_build_object('source_url',source_url,'source_listing_id',source_listing_id,
      'observation_id',metadata->>'source_observation_id',
      'catalog_snapshot_id',metadata->>'source_catalog_snapshot_id',
      'catalog_sha256',metadata->>'source_catalog_sha256',
      'source_checked_at',metadata->>'source_observed_at','roster_checked_at',doc->'checked_at'),
    'items',jsonb_build_array(
      jsonb_build_object('key','auctioneer','origin','vehicle_events.source_organization_id',
        'status','source_attributed','value',doc->'publisher',
        'action',jsonb_build_object('kind','organization','route','/org/'||source_organization_id)),
      jsonb_build_object('key','auction_state','origin','vehicle_events.event_status',
        'status','source_reported','value',jsonb_build_object('reported',event_status,
          'result_kind',CASE WHEN event_status='sold' THEN 'reported_sale'
            WHEN event_status IN ('unsold','no_sale','not sold') THEN 'reported_unsuccessful'
            WHEN event_status='bid-goes-on' THEN 'continued_offer'
            WHEN event_status='cancelled' THEN 'cancelled' ELSE 'unestablished' END,
          'offer',CASE WHEN event_status='upcoming' AND run_on>=current_date AND current_roster_match
            THEN 'advertised_for_auction' ELSE 'not_established' END,
          'freshness',CASE WHEN coalesce((doc->>'stale')::boolean,true)
            OR coalesce((doc->>'refresh_failed')::boolean,true) THEN 'recheck_required' ELSE 'current_roster' END),
        'action',jsonb_build_object('kind','sale_inventory','route','/org/'||source_organization_id||'#source-inventory')),
      jsonb_build_object('key','schedule','origin','vehicle_events.ended_at',
        'status','source_scheduled','value',jsonb_build_object('run_on',run_on,'precision','day',
          'lot',metadata->>'lot_number','sale_key',metadata->>'sale_key',
          'calendar_basis','UTC','exact_lot_time',NULL,
          'days_until',CASE WHEN run_on>current_date THEN run_on-current_date END),
        'action',jsonb_build_object('kind','sale_inventory','route','/org/'||source_organization_id||'#source-inventory')),
      jsonb_build_object('key','primary_action','origin','valuation_by_ymm',
        'status',CASE WHEN p.year IS NOT NULL AND nullif(p.make,'') IS NOT NULL AND nullif(p.model,'') IS NOT NULL
          THEN 'available' ELSE 'identity_required' END,
        'action',CASE WHEN p.year IS NOT NULL AND nullif(p.make,'') IS NOT NULL AND nullif(p.model,'') IS NOT NULL
          THEN jsonb_build_object('kind','market_comparison','route','/valuation',
            'parameters',jsonb_build_object('year',p.year,'make',p.make,'model',p.model,'vehicle_id',p.id)) END),
      jsonb_build_object('key','hammer_estimate','origin','compute-vehicle-valuation',
        'status','not_established','value',NULL,'reason','qualified_preauction_model_not_connected',
        'action',CASE WHEN p.year IS NOT NULL AND nullif(p.make,'') IS NOT NULL AND nullif(p.model,'') IS NOT NULL
          THEN jsonb_build_object('kind','market_comparison','route','/valuation',
            'parameters',jsonb_build_object('year',p.year,'make',p.make,'model',p.model,'vehicle_id',p.id)) END)
    ))
  FROM header_choices h JOIN public.vehicles p ON p.id=h.vehicle_id
  WHERE (SELECT count(*) FROM header_choices)=1
), v AS (
  SELECT id, user_id, owner_id, uploaded_by, entry_type,
         year, make, model, normalized_model, series, trim, transmission, transmission_model,
         mileage, mileage_source, canonical_body_style, body_style, engine_size, CASE WHEN engine_type ~* '^\s*chassis\s*:' THEN NULL ELSE engine_type END AS engine_type /* engine_type_not_chassis_v1 */,
         drivetrain, city, state, location, listing_location, bat_location, discovery_url, listing_title, is_replica
  FROM public.vehicles
  WHERE id = p_vehicle_id AND deleted_at IS NULL
),
-- native_listing_members_v1: source assertions retain their capture clock and
-- unknown physical configuration. Row policies still bound every observation.
native_listings AS (
  SELECT o.*,
    CASE WHEN o.extraction_method='gateway_jsonld_v1' THEN 'Gateway Classic Cars seller listing'
         WHEN o.structured_data->>'platform'='streetside_classics' THEN 'Streetside Classics seller listing'
         ELSE 'GR Auto Gallery seller listing' END AS source_label
  FROM v JOIN public.vehicle_observations o ON o.vehicle_id=v.id
  WHERE o.kind='listing' AND o.is_superseded=false
    AND o.extraction_method IN ('gateway_jsonld_v1','dealer_microdata_v1','dealer_microdata_v2')
    AND o.structured_data->>'source_claims_only'='true'
    AND o.raw_source_ref='listing_page_snapshots:'||(o.extraction_metadata->>'snapshot_id')
    AND o.extraction_metadata->>'source_capture_sha256' ~ '^[a-f0-9]{64}$'
),
native_members AS (
  SELECT f.dimension,f.value,o.observed_at,o.ingested_at,
    jsonb_build_object('value',f.value,'observed_at',o.observed_at,
      'trust',public.vehicle_profile_kind_trust('listing'),
      'source',jsonb_build_object('kind','listing','url',o.source_url,'label',o.source_label,'method',o.extraction_method),
      'qualification',jsonb_build_object('role','seller_claim','factory_configuration_status','unknown','current_configuration_status','unknown'))
      || CASE WHEN f.dimension='mileage' THEN jsonb_build_object('value',(o.structured_data->>'mileage')::numeric,'unit','mi') ELSE '{}'::jsonb END AS member
  FROM native_listings o
  CROSS JOIN LATERAL (VALUES
    ('engine',o.structured_data->>'engine'),
    ('transmission',o.structured_data->>'transmission'),
    ('mileage',CASE WHEN o.structured_data->'source_mileage'->>'unitCode'='SMI'
                    AND jsonb_typeof(o.structured_data->'mileage')='number' THEN o.structured_data->>'mileage' END)
  ) f(dimension,value)
  WHERE nullif(btrim(f.value),'') IS NOT NULL
),
-- retained_property_profile_members_v1: the quoted extractor value must still
-- match the displayed facet, and canonical parent custody must still qualify.
retained_members AS (
 SELECT CASE o.structured_data->>'property_key'
   WHEN 'engine_configuration' THEN 'engine' WHEN 'engine_displacement_l' THEN 'engine'
   WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' END AS dimension,
   o.structured_data->>'source_value' AS value,o.observed_at,o.ingested_at,o.id,
   jsonb_build_object('value',o.structured_data->>'source_value','observed_at',o.observed_at,
     'trust',least(0.6,o.confidence_score),
     'source',jsonb_build_object('kind','listing','id',o.source_observation_id,'url',o.source_url,
       'label','Retained listing assertion','method',o.extraction_method),
     'qualification',jsonb_build_object('role','extractor_listing_claim','factory_configuration_status','unknown',
       'current_configuration_status','unknown','limitation','The date is when the source testimony was recorded. Original capture time is not established.')) AS member
 FROM v JOIN public.vehicle_observations o ON o.vehicle_id=v.id
 WHERE o.extraction_method='retained_listing_property_projection_v1'
   AND o.structured_data->>'property_key' IN('engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout')
   AND jsonb_typeof(o.structured_data->'source_value')='string'
   AND EXISTS (SELECT FROM public.vehicle_observations p WHERE p.id=o.source_observation_id
     AND p.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid AND p.extraction_method='html_match')
   AND public.retained_listing_property_result_matches(o.source_observation_id,o.property_id,o.id)
),
-- The newest readable title claim per key whose quote is still the vehicle's title. Event time is unknown.
title_claims AS (
  SELECT DISTINCT ON (o.structured_data->>'property_key')
         o.structured_data->>'property_key' AS key,
         btrim(o.structured_data->>(o.structured_data->>'property_key')) AS value,
         jsonb_build_object(
           'value', btrim(o.structured_data->>(o.structured_data->>'property_key')),
           'source', jsonb_build_object('kind', 'listing', 'label', 'record title', 'method', o.extraction_method, 'url', o.source_url),
           'observed_at', NULL,
           'trust', o.confidence_score) AS member
  FROM v
  JOIN public.vehicle_observations o ON o.vehicle_id = v.id
  WHERE o.kind = 'specification'
    AND o.extraction_method = 'vehicle_title_facet_projection_v1'
    AND o.is_superseded IS NOT TRUE
    AND o.structured_data->>'claim_role' = 'record_label'
    AND o.structured_data->>'property_key' IN ('trim', 'body_style')
    AND o.structured_data->>'source_value' = v.listing_title
    AND nullif(btrim(o.structured_data->>(o.structured_data->>'property_key')), '') IS NOT NULL
  ORDER BY o.structured_data->>'property_key', o.confidence_score DESC NULLS LAST, o.ingested_at DESC
),
recorded AS (
  SELECT coalesce(nullif(btrim(v.trim), ''), (SELECT value FROM title_claims WHERE key = 'trim')) AS trim,
         coalesce(nullif(btrim(v.canonical_body_style), ''), nullif(btrim(v.body_style), ''),
                  (SELECT value FROM title_claims WHERE key = 'body_style')) AS body_style
  FROM v
),
who AS (SELECT (SELECT auth.uid()) AS uid),
viewer AS (
  SELECT CASE
    WHEN who.uid IS NULL THEN 'anon'
    WHEN (who.uid = v.user_id AND coalesce(v.entry_type, 'owner_claim') <> 'contributor_data') OR who.uid = v.owner_id
      OR EXISTS (SELECT 1 FROM public.ownership_verifications ov
                 WHERE ov.vehicle_id = v.id AND ov.user_id = who.uid AND ov.status = 'approved'
                   AND coalesce(ov.title_document_url, '') NOT IN ('', 'pending')
                   AND coalesce(ov.drivers_license_url, '') NOT IN ('', 'pending'))
      OR EXISTS (SELECT 1 FROM public.vehicle_contributors vc
                 WHERE vc.vehicle_id = v.id AND vc.user_id = who.uid AND vc.role = 'owner'
                   AND coalesce(vc.status, 'active') = 'active') THEN 'owner'
    WHEN who.uid = v.uploaded_by OR public.vehicle_user_has_access(v.id, who.uid) THEN 'contributor'
    ELSE 'anon' END AS viewer
  FROM v, who
),
-- Accepted evidence for the header's fields, as the viewer may read it.
evidence AS (
  SELECT field_name, source_type, source_confidence, extracted_at,
         lower(regexp_replace(btrim(proposed_value), '\s+', ' ', 'g')) AS norm
  FROM public.field_evidence
  WHERE vehicle_id = p_vehicle_id AND status = 'accepted' AND proposed_value IS NOT NULL
    AND field_name IN ('body_style', 'engine_size', 'engine_type', 'transmission', 'drivetrain', 'mileage')
),
-- The strip's dimensions in order, the value the record holds for each, and the evidence field it is attributed under.
facets AS (
  SELECT f.ord, f.dimension, f.field, f.title_case, btrim(x.value) AS value, x.claim
  FROM v
  CROSS JOIN (VALUES
    (0, 'trim',         NULL::text,     true),
    (1, 'body_style',   'body_style',   true),
    (2, 'engine',       'engine_size',  false),
    (3, 'transmission', 'transmission', true),
    (4, 'drivetrain',   'drivetrain',   false),
    (5, 'location',     NULL::text,     false)) AS f(ord, dimension, field, title_case)
  CROSS JOIN LATERAL (SELECT CASE f.dimension
      WHEN 'trim'         THEN CASE WHEN nullif(btrim(v.trim), '') IS NULL THEN (SELECT value FROM title_claims WHERE key = 'trim') END
      WHEN 'body_style'   THEN coalesce(nullif(v.canonical_body_style, ''), nullif(btrim(v.body_style), ''),
                                        (SELECT value FROM title_claims WHERE key = 'body_style'))
      WHEN 'engine'       THEN coalesce(nullif(btrim(v.engine_size), ''), nullif(btrim(v.engine_type), ''))
      WHEN 'transmission' THEN v.transmission
      WHEN 'drivetrain'   THEN v.drivetrain
      WHEN 'location'     THEN coalesce(
        nullif(concat_ws(', ', nullif(v.city, ''), nullif(v.state, '')), ''),
        nullif(btrim(v.location), ''),
        nullif(btrim(v.listing_location), ''),
        nullif(btrim(v.bat_location), '')
      )
    END AS value,
    CASE
      WHEN f.dimension = 'trim' AND nullif(btrim(v.trim), '') IS NULL
        THEN (SELECT member FROM title_claims WHERE key = 'trim')
      WHEN f.dimension = 'body_style' AND nullif(v.canonical_body_style, '') IS NULL AND nullif(btrim(v.body_style), '') IS NULL
        THEN (SELECT member FROM title_claims WHERE key = 'body_style')
    END AS claim) x
  WHERE x.value IS NOT NULL AND btrim(x.value) <> ''
),
-- The best accepted row whose value is what the record shows; otherwise the legacy claim.
claims AS (
  SELECT fa.ord, fa.dimension,
    CASE WHEN fa.title_case
      THEN (SELECT string_agg(CASE
              WHEN w ~ '^[A-Z0-9]{1,4}$' THEN w
              -- transmission_code_case_v1. Preserve recorded codes only.
              WHEN fa.dimension = 'transmission' AND (
                (w ~ '^[A-Z0-9]{5,8}$' AND w ~ '[0-9]' AND w ~ '[A-Z]')
                OR w ~ '^[A-Z0-9]{1,4}[-/‑–][A-Z0-9]{1,4}$' OR w = 'w/OD'
              ) THEN w
              ELSE upper(left(w, 1)) || lower(substr(w, 2))
            END, ' ' ORDER BY n)
            FROM regexp_split_to_table(fa.value, '\s+') WITH ORDINALITY AS t(w, n))
      ELSE fa.value END AS label,
    coalesce(fa.claim, CASE WHEN e.source_type IS NOT NULL THEN public.vehicle_profile_claim(to_jsonb(fa.value), NULL, e.source_type, e.source_confidence, e.extracted_at) END, n.member, rp.member, public.vehicle_profile_claim(to_jsonb(fa.value), NULL, NULL, NULL, NULL)) AS member
  FROM facets fa
  LEFT JOIN LATERAL (
    SELECT e.source_type, e.source_confidence, e.extracted_at
    FROM evidence e
    WHERE fa.field IS NOT NULL
      AND (CASE WHEN fa.dimension = 'engine' THEN e.field_name IN ('engine_size', 'engine_type') ELSE e.field_name = fa.field END)
      AND e.norm = lower(regexp_replace(fa.value, '\s+', ' ', 'g'))
    ORDER BY e.source_confidence DESC NULLS LAST, e.extracted_at DESC NULLS LAST
    LIMIT 1) e ON true
  LEFT JOIN LATERAL (SELECT nm.member FROM native_members nm WHERE nm.dimension=fa.dimension
    AND lower(regexp_replace(nm.value,'[[:space:]]+',' ','g'))=lower(regexp_replace(fa.value,'[[:space:]]+',' ','g'))
    ORDER BY nm.observed_at DESC NULLS LAST,nm.ingested_at DESC LIMIT 1) n ON true
 LEFT JOIN LATERAL (SELECT rm.member FROM retained_members rm WHERE rm.dimension=fa.dimension
   AND lower(regexp_replace(rm.value,'[[:space:]]+',' ','g'))=lower(regexp_replace(fa.value,'[[:space:]]+',' ','g'))
   ORDER BY rm.observed_at DESC NULLS LAST,rm.ingested_at DESC,rm.id LIMIT 1) rp ON true
),
-- A reading without a source is a guess, and a guess is not shown.
odometer AS (
  SELECT CASE
    WHEN v.mileage IS NULL OR v.mileage <= 0 THEN NULL
    WHEN e.source_type IS NOT NULL
      THEN public.vehicle_profile_claim(to_jsonb(v.mileage), 'mi', e.source_type, e.source_confidence, e.extracted_at)
    WHEN n.member IS NOT NULL THEN n.member
    WHEN nullif(btrim(coalesce(v.mileage_source, '')), '') IS NOT NULL
      THEN jsonb_build_object('value', v.mileage, 'unit', 'mi',
             'source', jsonb_build_object('kind', k.kind, 'label', btrim(v.mileage_source)),
             'observed_at', NULL, 'trust', public.vehicle_profile_kind_trust(k.kind))
    ELSE NULL END AS claim
  FROM v
  LEFT JOIN LATERAL (
    SELECT e.source_type, e.source_confidence, e.extracted_at
    FROM evidence e
    WHERE e.field_name = 'mileage' AND e.norm = v.mileage::text
    ORDER BY e.source_confidence DESC NULLS LAST, e.extracted_at DESC NULLS LAST
    LIMIT 1) e ON true
  LEFT JOIN LATERAL (SELECT nm.member FROM native_members nm WHERE nm.dimension='mileage' AND nm.value=v.mileage::text
    ORDER BY nm.observed_at DESC NULLS LAST,nm.ingested_at DESC LIMIT 1) n ON true
  CROSS JOIN LATERAL (
    SELECT CASE WHEN s.sk = 'legacy' THEN 'listing' ELSE s.sk END AS kind
    FROM (SELECT public.vehicle_profile_source_kind(v.mileage_source) AS sk) s) k
),
-- The headline price as a claim: what kind of price, from which platform, as of when.
-- A recorded sale is not a bid is not an ask; an estimate is never presented as the car's price.
prior_price AS (
  SELECT p.price_kind, p.price_amount, p.price_as_of, p.price_live, p.platform, p.source_url,
         lower(regexp_replace(coalesce(p.platform, ''), '[_\-\s]+', '', 'g')) IN
           ('craigslist', 'facebookmarketplace', 'ksl', 'kslclassifieds', 'classiccars', 'autotrader', 'carscom', 'dealersite') AS classified
  FROM public.vehicle_price_facts(ARRAY[p_vehicle_id]) p
  WHERE p.price_kind IN ('sold', 'bid', 'ask') AND p.price_amount > 0
  LIMIT 1
),
-- cab_appearance_v1. Look only at the two retained writer receipts.
-- No free-text matches, fallback VIN join, inference from timers or reordering
-- of other sales. Recheck both event ledgers and the exact listing witness.
cab_candidate AS MATERIALIZED (
  SELECT x.id, x.vehicle_id, x.source_listing_id AS lot, x.source_url AS url, x.event_status,
         x.ended_at, x.final_price, x.metadata->'repeat_anchor' AS anchor,
         x.metadata->>'repeat_snapshot_id' AS snapshot_id, x.metadata->>'html_sha256' AS digest,
         x.metadata->'episode_supersessions'->-1 AS correction, x.metadata->>'auction_observation_id' AS ob,
         x.metadata->'clock_locked_by_supersession' AS guard, x.extracted_at,
         x.sold_at, x.current_price, x.high_bid, x.sale_outcome
  FROM public.vehicle_events x
  WHERE x.vehicle_id=p_vehicle_id AND x.source_platform='cars_and_bids' AND x.event_type='auction'
    AND x.extraction_source='carsandbids_snapshot' AND x.extraction_method='dom_parse'
    AND x.extractor_version='extract-cars-and-bids-core:3'
    AND ((x.event_status='sold' AND x.metadata ? 'repeat_anchor') OR
         (x.event_status='cancelled' AND x.metadata ? 'episode_supersessions'))
    AND x.duplicate_of_event_id IS NULL AND x.merged_from_vehicle_id IS NULL AND x.sale_truth_role IS NULL
    AND x.identity_check IS NULL AND coalesce(cardinality(x.source_suspect),0)=0
    AND x.price_basis_conflict IS NOT TRUE AND x.price_verification IS NULL
    AND x.metadata->>'withdrawn_at' IS NULL AND x.metadata->>'post_auction_sale' IS NULL
    AND coalesce(x.currency_code,'USD')='USD' AND coalesce(x.high_bid_currency,'USD')='USD'
    AND x.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
    AND split_part(x.source_url,'/',5)=x.source_listing_id AND coalesce(x.lot_number,x.source_listing_id)=x.source_listing_id
    AND x.extracted_at<=now()
  LIMIT 2
),
cab_read AS MATERIALIZED (
  SELECT e.*, a.id AS auction_id, a.raw_data, a.winning_bid, a.high_bid AS closing_bid, a.auction_end_date,
         o.id AS observation_id, o.structured_data, o.observed_at, o.extraction_metadata->'raw'->>'html_sha256' AS observed_sha,
         e.correction->'source' AS witness, parent.listing_url, parent.discovery_url,
         parent.sale_price, parent.sale_status, parent.auction_status, parent.auction_outcome, parent.high_bid AS vehicle_bid
  FROM cab_candidate e JOIN public.vehicles parent ON parent.id=e.vehicle_id
  JOIN public.auction_events_canonical a ON a.vehicle_id=e.vehicle_id
    AND a.source='cars_and_bids' AND a.source_listing_id=e.lot AND a.source_url=e.url AND coalesce(a.lot_number,e.lot)=e.lot
    AND a.outcome=e.event_status AND a.price_basis_conflict IS NOT TRUE AND coalesce(a.currency_code,'USD')='USD'
  JOIN public.vehicle_observations o ON o.id=CASE
    WHEN e.event_status='sold' AND pg_input_is_valid(e.ob,'uuid') THEN e.ob::uuid
    WHEN e.event_status='cancelled' AND pg_input_is_valid(e.correction#>>'{source,listing_observation_id}','uuid')
      THEN (e.correction#>>'{source,listing_observation_id}')::uuid END
    AND o.vehicle_id=e.vehicle_id AND o.kind='listing' AND o.source_identifier=e.lot AND o.source_url=e.url
    AND o.extraction_method='dom_parse' AND o.is_superseded IS FALSE
  WHERE (SELECT count(*) FROM cab_candidate)=1
    AND parent.is_public IS TRUE AND parent.status='active' AND parent.listing_kind='vehicle'
    AND parent.deleted_at IS NULL AND parent.merged_into_vehicle_id IS NULL
    AND parent.is_for_sale IS NOT TRUE AND coalesce(parent.asking_price,0)=0
    AND o.observed_at<=e.extracted_at AND a.raw_data->>'post_auction_sale' IS NULL
    AND NOT EXISTS (SELECT FROM header_form)
    AND NOT EXISTS (SELECT FROM public.auction_events_canonical other
                    WHERE other.vehicle_id=e.vehicle_id AND other.id<>a.id
                      AND (e.event_status='cancelled' OR other.source_listing_id=e.lot OR other.source_url IN (e.url,e.url||'/')
                           OR other.id::text IS DISTINCT FROM e.anchor->>'auction_id'))
    AND NOT EXISTS (SELECT FROM public.vehicle_events other
                    WHERE other.vehicle_id=e.vehicle_id AND other.id<>e.id
                      AND (e.event_status='cancelled' OR other.source_listing_id=e.lot OR other.source_url IN (e.url,e.url||'/')
                           OR (other.id::text IS DISTINCT FROM e.anchor->>'event_id'
                               AND NOT coalesce(other.id::text=e.anchor->>'duplicate_event_id'
                                   AND other.duplicate_of_event_id::text=e.anchor->>'event_id'
                                   AND other.sale_truth_role='duplicate',false))))
),
cab_sale AS (
  SELECT c.final_price, c.ended_at, c.url
  FROM cab_read c
  JOIN public.vehicle_events old ON old.vehicle_id=c.vehicle_id AND old.id::text=c.anchor->>'event_id'
  JOIN public.auction_events_canonical sale ON sale.vehicle_id=c.vehicle_id AND sale.id::text=c.anchor->>'auction_id'
  WHERE c.event_status='sold' AND c.raw_data->>'repeat_event_id'=c.id::text
    AND c.snapshot_id ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    AND c.anchor->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    AND c.snapshot_id<>c.anchor->>'snapshot_id' AND c.anchor->>'html_sha256' ~ '^[0-9a-f]{64}$'
    AND c.digest ~ '^[0-9a-f]{64}$' AND c.observed_sha=c.digest
    AND c.observed_at=CASE WHEN pg_input_is_valid(c.raw_data->>'snapshot_fetched_at','timestamptz')
                   THEN (c.raw_data->>'snapshot_fetched_at')::timestamptz END
    AND c.ended_at<c.observed_at AND c.ended_at=c.sold_at AND c.ended_at=c.auction_end_date
    AND c.final_price>0 AND c.final_price=trunc(c.final_price) AND c.sale_outcome IS NULL
    AND c.final_price=c.current_price AND c.final_price=c.winning_bid AND c.final_price=c.closing_bid
    AND coalesce(c.high_bid,c.final_price)=c.final_price
    AND c.structured_data->>'sale_status'='sold' AND c.structured_data->'sale_price'=to_jsonb(c.final_price)
    AND old.event_type='auction' AND old.ended_at<c.ended_at AND old.ended_at=sale.auction_end_date
    AND old.duplicate_of_event_id IS NULL AND old.merged_from_vehicle_id IS NULL
    AND old.identity_check IS NULL AND coalesce(cardinality(old.source_suspect),0)=0
    AND old.sale_truth_role IS DISTINCT FROM 'duplicate' AND old.metadata->>'withdrawn_at' IS NULL
    AND old.price_basis_conflict IS NOT TRUE AND sale.price_basis_conflict IS NOT TRUE
    AND old.source_url=c.listing_url AND old.source_url=sale.source_url AND old.source_platform=sale.source
    AND sale.source_listing_id=c.anchor->>'listing_id' AND old.source_url<>c.url
    AND ((old.source_platform='cars_and_bids' AND old.source_listing_id=sale.source_listing_id
          AND split_part(old.source_url,'/',5)=sale.source_listing_id)
      OR (old.source_platform='bat' AND old.source_url='https://'||old.source_listing_id
          AND old.source_url ~ '^https://bringatrailer[.]com/listing/[a-z0-9-]+$'))
    AND coalesce(old.currency_code,'USD')='USD' AND coalesce(sale.currency_code,'USD')='USD'
    AND ((old.event_status='sold' AND sale.outcome='sold' AND c.sale_status='sold'
          AND old.sold_at=old.ended_at AND old.final_price=sale.winning_bid AND c.sale_price=sale.winning_bid
          AND EXISTS (SELECT FROM prior_price p WHERE p.price_kind='sold' AND p.price_live IS NOT TRUE
            AND p.source_url=old.source_url AND NOT p.classified
            AND p.platform IN ('cars-and-bids','cars_and_bids','carsandbids','bat','bringatrailer')
            AND p.price_amount=sale.winning_bid AND p.price_as_of=date_trunc('day',old.ended_at)))
      OR (old.event_status='ended' AND sale.outcome='reserve_not_met' AND c.sale_status='ended'
          AND old.sold_at IS NULL AND old.final_price IS NULL AND sale.winning_bid IS NULL AND c.sale_price IS NULL
          AND old.current_price=sale.high_bid AND c.vehicle_bid=sale.high_bid AND c.auction_outcome='reserve_not_met'
          AND NOT EXISTS (SELECT FROM prior_price p WHERE p.price_kind<>'bid' OR p.price_live IS TRUE
                          OR p.source_url IS DISTINCT FROM old.source_url OR p.price_amount<>sale.high_bid)))
),
cab_cancelled AS (
  SELECT jsonb_build_object(
    'version','auction_header_v1','form','auction_result_context','appearance_id',c.id,'price_scope','withheld',
    'evidence',jsonb_build_object('source_url',c.url,'source_listing_id',c.lot,
        'observation_id',c.observation_id,'source_checked_at',c.observed_at),
    'items',jsonb_build_array(jsonb_build_object(
        'key','auction_state','origin','vehicle_events.event_status','status','source_reported',
        'value',jsonb_build_object('reported','cancelled','result_kind','cancelled'),
        'action',jsonb_build_object('kind','source_listing','url',c.url)))) AS doc
  FROM cab_read c
  WHERE c.event_status='cancelled' AND c.listing_url=c.url AND lower(c.discovery_url)=lower(c.url)
    AND c.sale_status='ended' AND c.auction_status='ended' AND c.auction_outcome IS NULL
    AND c.sale_price IS NULL AND c.vehicle_bid IS NULL AND NOT EXISTS (SELECT FROM prior_price)
    AND c.final_price IS NULL AND c.current_price IS NULL AND c.high_bid IS NULL
    AND c.sold_at IS NULL AND c.sale_outcome IS NULL AND c.winning_bid IS NULL AND c.closing_bid IS NULL
    AND c.guard->>'writer'='supersede_vehicle_event_episode' AND c.guard->'fields' ? 'event_status'
    AND c.guard->>'superseded_row_id'=c.correction->>'superseded_row_id'
    AND c.witness->>'type'='listing_page_snapshot' AND c.witness->>'basis'='cab_cancelled_recommendation_v1'
    AND c.witness->>'sha256' ~ '^[0-9a-f]{64}$'
    AND c.witness->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
    AND c.witness->>'lot'=c.lot AND c.witness->>'ref'=c.url
    -- Supersession deliberately assigns a new event ID. The citation
    -- points at the retired event, while the lot row remains the same.
    AND c.correction->>'writer'='supersede_vehicle_event_episode'
    AND c.correction#>>'{corrections,event_status,replacement}'=c.event_status
    AND c.correction#>'{corrections,current_price,replacement}'='null'::jsonb
    AND c.correction->>'supersedes_event_id'=c.witness->>'vehicle_event_id'
    AND c.id::text<>c.witness->>'vehicle_event_id' AND c.witness->>'lot_row_id'=c.auction_id::text
    AND c.correction#>>'{citation_match,snapshot,snapshot_id}'=c.witness->>'snapshot_id'
    AND c.correction#>>'{citation_match,lot_row,lot_row_id}'=c.auction_id::text
    AND c.observed_at=CASE WHEN pg_input_is_valid(c.witness->>'observed_at','timestamptz')
                   THEN (c.witness->>'observed_at')::timestamptz END
),
-- Keep one price in the existing currency, trust and source formatter.
price AS (
  SELECT 'sold'::text AS price_kind, c.final_price AS price_amount, date_trunc('day',c.ended_at) AS price_as_of,
         false AS price_live, 'cars_and_bids'::text AS platform, c.url AS source_url, false AS classified
    FROM cab_sale c
  UNION ALL
  SELECT * FROM prior_price WHERE NOT EXISTS (SELECT FROM cab_sale)
),
price_claim AS (
  SELECT jsonb_build_object(
           'value', p.price_amount,
           'unit', CASE WHEN p.classified THEN '' ELSE 'USD' END,
           'source', CASE WHEN ev.s IS NOT NULL
                          THEN jsonb_build_object('kind', 'listing', 'url', ev.s->>'url', 'label', ev.s->>'label', 'method', p.price_kind)
                          WHEN cite.c IS NOT NULL
                          THEN jsonb_build_object('kind', 'document', 'url', NULL, 'label', cite.c->>'label', 'method', p.price_kind)
                          ELSE jsonb_build_object('kind', 'listing', 'url', coalesce(p.source_url, (SELECT discovery_url FROM v)),
                       'label', upper(regexp_replace(p.platform, '[-_]', ' ', 'g')), 'method', p.price_kind) END,
           'observed_at', p.price_as_of,
           'trust', CASE WHEN ev.s IS NOT NULL THEN 0.9 WHEN cite.c IS NOT NULL THEN 0.85 ELSE CASE p.price_kind WHEN 'sold' THEN 0.9 WHEN 'bid' THEN 0.7 ELSE 0.5 END END) AS claim,
         (CASE p.price_kind
            WHEN 'sold' THEN 'Last recorded sale'
            WHEN 'bid'  THEN CASE WHEN p.price_live THEN 'Current bid' ELSE 'High bid' END
            ELSE 'Asking' END)
         || CASE WHEN p.classified THEN ' · currency unrecorded' ELSE '' END AS label
  FROM price p
  LEFT JOIN LATERAL (SELECT public.vehicle_sale_citation(p_vehicle_id, p.price_amount) AS c WHERE p.price_kind = 'sold') cite ON true
  LEFT JOIN LATERAL (SELECT public.vehicle_sold_event_source(p_vehicle_id, p.price_amount) AS s WHERE p.price_kind = 'sold') ev ON true
),
shown AS (
  SELECT member AS c, ord FROM claims
  UNION ALL
  SELECT claim, 99 FROM odometer WHERE claim IS NOT NULL
),
-- facet_items_v1: the line items of every token but location (read on click), read once.
token_items AS (SELECT public.vehicle_facet_items(p_vehicle_id, 'masthead') AS doc),
strip AS (
  SELECT (SELECT count(*) FROM shown) AS shown,
         (SELECT count(*) FROM shown WHERE c->'source'->>'kind' <> 'legacy') AS attributed,
         (SELECT max((c->>'observed_at')::timestamptz) FROM shown) AS as_of,
         (SELECT coalesce(jsonb_agg(jsonb_build_object('dimension', dimension, 'label', label, 'member', member) ORDER BY ord), '[]'::jsonb)
          FROM claims) AS facets,
         (SELECT claim FROM odometer) AS odometer,
         -- token_gaps_v1: the strip tokens with no facet, and trim when the record names none.
         (SELECT coalesce(jsonb_agg((jsonb_build_object('dimension', g.dim, 'label', g.label) /* strip_gap_lead_v1 */
             || coalesce((SELECT jsonb_build_object('lead', jsonb_build_object('key', x->>'key', 'value', x->>'value', 'status', x->>'status'))
                          FROM jsonb_array_elements(CASE WHEN jsonb_typeof((SELECT doc FROM token_items)->g.dim) = 'array'
                                                         THEN (SELECT doc FROM token_items)->g.dim ELSE '[]'::jsonb END)
                               WITH ORDINALITY e(x, o)
                          WHERE x->>'status' IN ('established', 'reading', 'claim', 'conflict')
                            AND nullif(btrim(x->>'value'), '') IS NOT NULL
                          ORDER BY (x->>'facet' = 'current') DESC, o
                          LIMIT 1), '{}'::jsonb)) ORDER BY g.ord), '[]'::jsonb)
          FROM (VALUES (1, 'trim', 'Trim'), (2, 'body_style', 'Body style'), (3, 'engine', 'Engine'),
                       (4, 'transmission', 'Transmission'), (5, 'drivetrain', 'Drivetrain'),
                       (6, 'location', 'Location')) g(ord, dim, label)
          WHERE NOT EXISTS (SELECT 1 FROM claims c WHERE c.dimension = g.dim)
            AND (g.dim <> 'trim' OR NOT EXISTS (SELECT 1 FROM v
                 WHERE nullif(btrim(v.trim), '') IS NOT NULL OR nullif(btrim(v.series), '') IS NOT NULL))) AS gaps
),
-- The timeline as days × kinds: every dated event the viewer may read, folded to one row per day,
-- newest first, at most 1000 days. Coverage states how many of the vehicle's events the days carry.
timeline_days AS (
  SELECT d.day, d.kinds, d.n
  FROM (
    SELECT k.event_date AS day, jsonb_object_agg(k.kind, k.n ORDER BY k.kind) AS kinds, sum(k.n) AS n
    FROM (SELECT event_date, CASE WHEN event_type = 'pending_analysis' THEN 'photo_upload' /* profile_timeline_photo_upload_v1 */
                    ELSE coalesce(nullif(btrim(event_type), ''), 'event') END AS kind, count(*) AS n
          FROM public.timeline_events
          WHERE vehicle_id = p_vehicle_id AND event_date IS NOT NULL
          GROUP BY 1, 2) k
    GROUP BY k.event_date
    ORDER BY k.event_date DESC
    LIMIT 1000) d
),
timeline AS (
  SELECT (SELECT count(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id) AS total,
         (SELECT max(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id) AS as_of,
         (SELECT coalesce(sum(n), 0) FROM timeline_days) AS dated,
         (SELECT coalesce(jsonb_agg(jsonb_build_object('day', day, 'kinds', kinds) ORDER BY day DESC), '[]'::jsonb) FROM timeline_days) AS days
),
-- The listing's full prose as captured: the newest description-capture observation the viewer may read. vehicles.description
-- is a short summary on some sources (BaT keeps 480 characters); the prose lives in the log, so the document carries it
-- beside the summary, with its source and clock. Absent when no capture is readable.
descr AS (
  SELECT jsonb_build_object(
           'text', o.content_text,
           'length', length(o.content_text),
           'source', jsonb_build_object('kind', 'listing', 'url', o.source_url, 'method', o.extraction_method),
           'observed_at', o.observed_at) AS d
  FROM public.vehicle_observations o
  WHERE o.id = ANY ((SELECT public.vehicle_profile_observation_ids(p_vehicle_id))::uuid[])
    AND o.vehicle_id = p_vehicle_id AND o.kind = 'listing'
    AND coalesce(o.is_superseded, false) = false
    AND (o.structured_data ->> 'description_capture' = 'true' OR EXISTS (SELECT 1 FROM native_listings n WHERE n.id=o.id
      AND nullif(btrim(n.structured_data->>'description'),'') IS NOT NULL AND n.content_text=n.structured_data->>'description'))
    AND length(btrim(coalesce(o.content_text, ''))) > 0
  ORDER BY o.observed_at DESC NULLS LAST, length(o.content_text) DESC
  LIMIT 1
),
-- Vetted period-accurate factory marque emblems, series badges, trim plates, and body silhouettes.
identity_marks AS (
  SELECT coalesce(jsonb_agg(to_jsonb(r.m) ORDER BY r.ord), '[]'::jsonb) AS marks
  FROM v
  CROSS JOIN recorded rc
  CROSS JOIN LATERAL (
    SELECT lower(concat_ws(' ', v.model, v.normalized_model, v.series, rc.trim)) AS ident,
           lower(concat_ws(' ', v.model, v.normalized_model, rc.body_style)) AS body
  ) rec
  CROSS JOIN LATERAL (
    SELECT m, row_number() OVER () AS ord
    FROM public.resolve_vehicle_identity_marks(
      v.make,
      COALESCE(v.normalized_model, v.model),
      v.year,
      v.series,
      rc.trim,
      rc.body_style
    ) m
  ) r
  WHERE (
          -- a series/trim badge is only asserted when the vehicle has a recorded series or trim
          (r.m).mark_kind NOT IN ('trim_badge', 'series_badge')
          OR nullif(btrim(coalesce(v.series, '')), '') IS NOT NULL
          OR nullif(btrim(coalesce(rc.trim, '')), '') IS NOT NULL)
    AND (NOT (coalesce(v.is_replica, false) AND (r.m).mark_kind IN ('trim_badge', 'series_badge')))
    -- tribute_badge_rule_v1: a tribute (vehicles.is_replica) earns no factory series or trim badge
    AND ((r.m).trim_package IS NULL
         OR position(lower(regexp_replace((r.m).trim_package, '\s*\(.*$', '')) in rec.ident) > 0)
    AND ((r.m).series_code IS NULL
         OR position(lower((r.m).series_code) in rec.ident) > 0
         OR position(lower(regexp_replace((r.m).series_code, '^C', 'K')) in rec.ident) > 0)
    AND ((r.m).body_style IS NULL
         OR EXISTS (SELECT 1 FROM regexp_split_to_table(lower((r.m).body_style), '\s*/\s*') p
                    WHERE p <> '' AND position(p in rec.body) > 0))
)
SELECT jsonb_build_object(
  'vehicle_id', v.id,
  'viewer', (SELECT viewer FROM viewer),
  'read_at', now(),
  'description', (SELECT d FROM descr),
  'identity_marks', (SELECT marks FROM identity_marks),
  'sections',
    jsonb_build_array(jsonb_build_object(
      'kind', 'masthead',
      'identity_source', jsonb_build_object(
        'year', v.year, 'make', v.make, 'model', v.model, 'normalized_model', v.normalized_model,
        'series', v.series, 'trim', v.trim, 'transmission', v.transmission, 'transmission_model', v.transmission_model, 'is_replica', coalesce(v.is_replica, false)),
      'year', v.year, 'make', v.make, 'model', v.model,
      'token_items', (SELECT doc FROM token_items),
      'price', /* cab_agreement_v1 */ (
        SELECT c.claim ||
          CASE WHEN p.price_kind='bid' AND p.price_live IS FALSE AND c.label='High bid'
            AND p.platform IN ('cars-and-bids','cars_and_bids')
            AND p.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]+/[a-zA-Z0-9-]+/?$'
            AND p.price_amount > 0 AND p.price_amount=trunc(p.price_amount)
            AND c.claim->>'unit'='USD' AND c.claim#>>'{source,url}'=p.source_url
          THEN coalesce((
            -- No work on other sources. Test uniqueness *before* qualification:
            -- a conflicting alias makes the native ID ambiguous even if one row
            -- would otherwise qualify. Both lookups are scoped to this vehicle.
            WITH lot AS (
              SELECT split_part(p.source_url,'/',5) AS key, rtrim(p.source_url,'/') AS url
            ), auctions AS MATERIALIZED (
              SELECT a.source,a.source_listing_id,a.source_url,a.lot_number,a.outcome,
                     a.high_bid,a.winning_bid,a.auction_end_date,a.currency_code,
                     a.price_basis_conflict,a.raw_data->'post_auction_sale' AS reported
                FROM public.auction_events_canonical a, lot l
               WHERE a.vehicle_id=p_vehicle_id AND
                 (a.source_listing_id=l.key OR split_part(a.source_url,'/',5)=l.key)
               LIMIT 2
            ), appearances AS MATERIALIZED (
              SELECT e.source_platform,e.source_listing_id,e.source_url,e.lot_number,e.event_type,
                     e.event_status,e.duplicate_of_event_id,e.sale_truth_role,e.identity_check,
                     e.source_suspect,e.price_basis_conflict,e.price_verification,e.currency_code,
                     e.ended_at,e.current_price,e.high_bid,e.final_price,e.sold_at,e.sale_outcome,
                     e.extraction_source,e.extraction_method,e.extracted_at,
                     e.metadata->>'withdrawn_at' AS withdrawn_at,e.metadata->'post_auction_sale' AS reported
                FROM public.vehicle_events e, lot l
               WHERE e.vehicle_id=p_vehicle_id AND
                 (e.source_listing_id=l.key OR split_part(e.source_url,'/',5)=l.key)
               LIMIT 2
            )
            SELECT jsonb_build_object('reported_agreement',jsonb_build_object(
              'value',a.reported->'price','unit',c.claim->'unit',
              'source',jsonb_build_object('kind','listing','url',l.url,'label','Cars & Bids',
                'lotNumber',l.key,'method','post_auction_sale'),
              -- One publisher copied to two records. Inherit the bid's source
              -- weight. The parser's observation is never the agreement date.
              'trust',c.claim->'trust','observed_at',e.extracted_at,'occurred_at',NULL,
              'qualification',jsonb_build_object('role','reported_agreement')))
              FROM lot l, auctions a, appearances e, public.vehicles subject
             WHERE subject.id=p_vehicle_id AND subject.is_public AND subject.deleted_at IS NULL
               AND subject.merged_into_vehicle_id IS NULL AND subject.sale_status='not_sold'
               AND subject.listing_kind IS DISTINCT FROM 'non_vehicle_item'
               AND (SELECT count(*) FROM auctions)=1 AND (SELECT count(*) FROM appearances)=1
               AND a.source='cars_and_bids' AND e.source_platform='cars_and_bids'
               AND a.source_listing_id=l.key AND e.source_listing_id=l.key
               AND a.source_url IN (l.url,l.url||'/') AND e.source_url IN (l.url,l.url||'/')
               AND coalesce(a.lot_number,l.key)=l.key AND coalesce(e.lot_number,l.key)=l.key
               AND a.outcome='reserve_not_met' AND a.winning_bid IS NULL
               AND e.event_type='auction' AND e.event_status='reserve_not_met'
               AND e.final_price IS NULL AND e.sold_at IS NULL AND e.sale_outcome IS NULL
               AND e.duplicate_of_event_id IS NULL AND e.sale_truth_role IS NULL
               AND e.identity_check IS NULL AND coalesce(cardinality(e.source_suspect),0)=0
               AND e.price_verification IS NULL AND e.withdrawn_at IS NULL
               AND a.price_basis_conflict IS NOT TRUE AND e.price_basis_conflict IS NOT TRUE
               AND coalesce(a.currency_code,'USD')='USD' AND coalesce(e.currency_code,'USD')='USD'
               AND a.high_bid=p.price_amount AND e.current_price=p.price_amount
               AND coalesce(e.high_bid,p.price_amount)=p.price_amount
               AND e.ended_at=a.auction_end_date AND date_trunc('day',e.ended_at)=p.price_as_of
               AND e.extracted_at >= e.ended_at AND e.extracted_at <= now()
               AND e.extraction_source='carsandbids_snapshot' AND e.extraction_method='dom_parse'
               AND e.reported=a.reported AND a.reported->>'kind'='post_auction_sale'
               AND a.reported->'occurred_at'='null'::jsonb
               AND jsonb_typeof(a.reported->'price')='number'
               AND a.reported->>'price' ~ '^[1-9][0-9]{0,14}$'
          ),'{}'::jsonb) ELSE '{}'::jsonb END
          FROM price_claim c CROSS JOIN price p
      ) /* end_cab_agreement_v1 */,
      'priceLabel', (SELECT label FROM price_claim),
      'identity_marks', (SELECT marks FROM identity_marks),
      'header_form', coalesce((SELECT doc FROM header_form),(SELECT doc FROM cab_cancelled)),
      'listing', public.vehicle_listing_state(v.id))
      || CASE WHEN v.year IS NULL THEN coalesce((
        -- cab_prototype_donor_v1. Show only the current listing observation,
        -- never a donor identity copied from the parent or inferred from a VIN.
        SELECT jsonb_build_object('prototype_donor',jsonb_build_object(
          'method','cab_prototype_donor_v1','role','listing_claim',
          'donor_year',m.claim->'donor_year','make',p.make,'model',p.model,
          'source',jsonb_build_object('kind','listing','url',o.source_url,'observation_id',o.id,
                                     'listing_id',o.source_identifier,'observed_at',o.observed_at)))
        FROM public.vehicles p
        JOIN public.vehicle_events e ON e.vehicle_id=p.id
        JOIN public.auction_events_canonical a ON a.vehicle_id=p.id AND a.source=e.source_platform
          AND a.source_listing_id=e.source_listing_id AND a.source_url=e.source_url
        JOIN public.vehicle_observations o ON o.id=CASE WHEN pg_input_is_valid(e.metadata->>'auction_observation_id','uuid')
          THEN (e.metadata->>'auction_observation_id')::uuid END
          AND o.vehicle_id=p.id AND o.source_url=e.source_url AND o.source_identifier=e.source_listing_id
        CROSS JOIN LATERAL (VALUES(o.extraction_metadata#>'{raw,import_metadata,manufacturer_prototype}')) m(claim)
        WHERE p.id=v.id AND p.status='active' AND p.is_public AND p.listing_kind='vehicle'
          AND p.deleted_at IS NULL AND p.merged_into_vehicle_id IS NULL AND p.year IS NULL AND p.vin IS NULL
          AND p.vin_source IS NULL AND p.vin_source_image_id IS NULL
          AND p.discovery_source='cars-and-bids' AND p.listing_url=o.source_url
          AND lower(rtrim(p.discovery_url,'/'))=lower(o.source_url)
          AND o.source_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]{8}/[a-zA-Z0-9-]+$'
          AND split_part(o.source_url,'/',5)=o.source_identifier AND o.kind='listing'
          AND o.is_superseded IS FALSE AND o.extraction_method='dom_parse'
          AND o.structured_data->>'listing_url'=o.source_url AND o.structured_data->>'title_status'='Bill of Sale'
          AND o.structured_data->>'year' IS NULL AND o.structured_data->>'vin' IS NULL
          AND o.structured_data->>'listing_title'=p.listing_title AND o.structured_data->>'make'=p.make
          AND o.structured_data->>'model'=p.model AND o.structured_data->>'sale_status'='sold'
          AND o.extraction_metadata#>>'{raw,import_metadata,platform}'='carsandbids'
          AND o.extraction_metadata#>'{raw,import_metadata,from_cache}'='true'::jsonb
          AND o.extraction_metadata#>>'{raw,html_sha256}'=e.metadata->>'html_sha256'
          AND e.metadata->>'html_sha256' ~ '^[0-9a-f]{64}$'
          AND e.metadata->>'seed_snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
          AND a.raw_data->>'seed_snapshot_id'=e.metadata->>'seed_snapshot_id' AND a.raw_data->>'seed_event_id'=e.id::text
          AND (o.extraction_metadata#>>'{raw,source_captured_at}')=a.raw_data->>'snapshot_fetched_at'
          AND o.observed_at=CASE WHEN pg_input_is_valid(a.raw_data->>'snapshot_fetched_at','timestamptz')
              THEN (a.raw_data->>'snapshot_fetched_at')::timestamptz END
          AND e.event_type='auction' AND e.source_platform='cars_and_bids' AND e.event_status='sold'
          AND e.extraction_source='carsandbids_snapshot' AND e.extraction_method='dom_parse'
          AND e.extractor_version='extract-cars-and-bids-core:3' AND e.metadata->>'withdrawn_at' IS NULL
          AND e.identity_check IS NULL AND e.sale_truth_role IS NULL AND coalesce(cardinality(e.source_suspect),0)=0
          AND e.duplicate_of_event_id IS NULL AND e.merged_from_vehicle_id IS NULL AND e.metadata->>'title'=m.claim->>'title'
          AND a.outcome='sold' AND a.auction_end_date=e.ended_at AND e.ended_at=e.sold_at
          AND e.ended_at<o.observed_at AND o.observed_at<=e.extracted_at AND e.extracted_at<=now()
          AND m.claim->>'make'=p.make AND m.claim->>'model'=p.model AND m.claim->>'title'=p.listing_title
          AND m.claim->>'title' ~* '\mconcept\M' AND m.claim->>'title' !~ '\m(19|20)[0-9]{2}\M'
          AND m.claim->>'listing_vin' ~ '^[A-HJ-NPR-Z0-9]{17}$'
          AND jsonb_typeof(m.claim->'donor_year')='number' AND m.claim->>'donor_year' ~ '^(19|20)[0-9]{2}$'
          AND m.claim->>'donor_statement'='using a '||(m.claim->>'donor_year')||' '||p.make||' '||p.model||' donor vehicle'
          AND NOT EXISTS (SELECT FROM public.vehicle_observations x WHERE x.vehicle_id=p.id
              AND x.kind='listing' AND x.id<>o.id AND x.is_superseded IS FALSE)
          AND NOT EXISTS (SELECT FROM public.vehicle_events x WHERE x.vehicle_id=p.id AND x.id<>e.id)
          AND NOT EXISTS (SELECT FROM public.auction_events_canonical x WHERE x.vehicle_id=p.id AND x.id<>a.id)
      ),'{}'::jsonb) ELSE '{}'::jsonb END)
    || CASE WHEN s.shown > 0 OR jsonb_array_length(s.gaps) > 0 THEN jsonb_build_array(jsonb_build_object(
      'kind', 'strip',
      'coverage', jsonb_build_object('n', s.attributed, 'of', s.shown, 'grain', 'facts attributed', 'as_of', s.as_of),
      'facets', s.facets,
      'gaps', s.gaps,
      'odometer', s.odometer)) ELSE '[]'::jsonb END
    || CASE WHEN t.total > 0 THEN jsonb_build_array(jsonb_build_object(
      'kind', 'timeline',
      'coverage', jsonb_build_object('n', t.dated, 'of', t.total, 'grain', 'events dated', 'as_of', t.as_of),
      'days', t.days)) ELSE '[]'::jsonb END)
FROM v, strip s, timeline t;
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_price_facts(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, price_kind text, price_amount numeric, price_as_of timestamp with time zone, price_live boolean, sold_amount numeric, sold_on date, sold_basis text, sold_amount_from text, ask_amount numeric, ask_as_of timestamp with time zone, bid_amount numeric, bid_on date, bid_from text, estimate_amount numeric, estimate_confidence integer, estimate_as_of timestamp with time zone, outcome text, platform text, source_url text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- Keep the canonical sale basis once per selected vehicle. The SQL helper
  -- returns all twenty fields, so folding this stage repeats its source rule.
  WITH v AS MATERIALIZED (
    SELECT v.id, v.is_public, v.sale_status, v.auction_outcome, v.reserve_status,
           CASE WHEN public.vehicle_sale_price_untrusted_read(v.id) THEN NULL ELSE coalesce(v.sale_price_usd, v.sale_price) END AS sale_price, v.bat_sold_price, v.sold_price, v.winning_bid, v.high_bid,
           v.asking_price, v.is_for_sale, v.discovery_url, v.sale_date, v.bat_sale_date, v.listing_updated_at, v.listing_posted_at,
           v.nuke_estimate, v.nuke_estimate_confidence, v.valuation_calculated_at,
           v.canonical_outcome, v.canonical_platform,
           COALESCE(v.listing_url, v.bat_auction_url, v.platform_url) AS source_url,
           vehicle_sale_basis(v.sale_status, v.auction_outcome, v.canonical_platform, v.listing_url,
                              v.discovery_url, v.sale_price::numeric, v.notes, v.import_metadata,
                              v.created_at) AS basis,
           v.auction_end_date
    FROM vehicles v
    WHERE v.id = ANY (p_vehicle_ids)
      AND v.deleted_at IS NULL
  ),
  dated AS (
    -- Leave date parsing inline: an unused malformed legacy date must retain
    -- the old lazy CASE behavior rather than becoming a new reader exception.
    SELECT v.*, CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}'
      THEN left(v.auction_end_date, 10)::date END AS auction_end_on
    FROM v
  ),
  f AS (
    SELECT v.*, coalesce(changed_ask.quoted_at, native_ask.observed_at) AS native_ask_at,
      coalesce(changed_ask.source_url, native_ask.source_url) AS native_ask_url,
      CASE WHEN changed_ask.amount IS NOT NULL THEN 'ebay_motors' ELSE native_ask.platform END AS native_ask_platform,
      changed_ask.current_offer AS ebay_offer,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(NULLIF(v.sale_price, 0)::numeric, NULLIF(v.winning_bid, 0)::numeric,
                                                  NULLIF(v.bat_sold_price, 0)::numeric, NULLIF(v.sold_price, 0)::numeric)
      END AS f_sold_amount,
      CASE WHEN v.basis IS NOT NULL THEN
        CASE WHEN v.sale_price > 0 THEN 'sale_price' WHEN v.winning_bid > 0 THEN 'winning_bid'
             WHEN v.bat_sold_price > 0 THEN 'bat_sold_price' WHEN v.sold_price > 0 THEN 'sold_price' END
      END AS f_sold_from,
      CASE WHEN v.basis IS NOT NULL THEN COALESCE(v.sale_date, v.bat_sale_date, v.auction_end_on) END AS f_sold_on,
      COALESCE(changed_ask.amount, NULLIF(v.asking_price, 0)) AS f_ask,
      COALESCE(NULLIF(v.high_bid, 0), NULLIF(v.winning_bid, 0))::numeric AS f_bid,
      CASE WHEN v.high_bid > 0 THEN 'high_bid' WHEN v.winning_bid > 0 THEN 'winning_bid' END AS f_bid_from,
      NULLIF(v.nuke_estimate, 0) AS f_estimate,
      COALESCE(v.sale_status = 'auction_live', false) AS f_live,
      COALESCE(v.sale_status, '') NOT IN ('sold', 'ended', 'not_sold', 'unsold', 'bid_to', 'auction_live', 'upcoming')
        -- ask_needs_offer_v1: an asking price is the current offer only with a listing behind it (a source URL, the
        -- discovery URL a scraped classified was found at, or a listing clock) or the record marking the car for sale;
        -- an unsourced, undated amount stays ask_amount only.
        AND (v.source_url IS NOT NULL OR v.discovery_url IS NOT NULL
             OR v.listing_posted_at IS NOT NULL OR v.listing_updated_at IS NOT NULL
             OR native_ask.observed_at IS NOT NULL OR COALESCE(v.is_for_sale, false))
        AND changed_ask.current_offer IS NOT FALSE AS f_ask_active
    FROM dated v
    -- native_listing_price_clock_v1: bind an existing scalar to its own retained
    -- seller quote. Amounts and sold/bid/estimate priority remain unchanged.
    LEFT JOIN LATERAL (
      SELECT o.observed_at, o.source_url,
             CASE WHEN o.extraction_method='gateway_jsonld_v1' THEN 'gateway_classics'
                  ELSE o.structured_data->>'platform' END AS platform
      FROM public.vehicle_observations o
      WHERE v.source_url ~ '^https?://(www[.])?(gatewayclassiccars|streetsideclassics|grautogallery)[.]com/'
        AND o.vehicle_id=v.id AND o.kind='listing' AND o.is_superseded=false
        AND o.extraction_method IN ('gateway_jsonld_v1','dealer_microdata_v1','dealer_microdata_v2')
        AND o.structured_data->>'source_claims_only'='true'
        AND o.structured_data->>'price_currency'='USD'
        AND jsonb_typeof(o.structured_data->'asking_price')='number'
        AND (o.structured_data->>'asking_price')::numeric=v.asking_price
        AND o.raw_source_ref='listing_page_snapshots:'||(o.extraction_metadata->>'snapshot_id')
        AND o.extraction_metadata->>'source_capture_sha256' ~ '^[a-f0-9]{64}$'
        AND regexp_replace(rtrim(o.source_url,'/'),'^https?://(www[.])?','')=
            regexp_replace(rtrim(v.source_url,'/'),'^https?://(www[.])?','')
      ORDER BY o.observed_at DESC NULLS LAST,o.ingested_at DESC LIMIT 1
    ) native_ask ON true
    -- ebay_same_item_ask_v1. The item receipt must explain the old scalar.
    -- The episode must also carry a later, independently logged, fixed USD price.
    -- This uses only existing invoker-visible relations. Raw snapshots stay private.
    LEFT JOIN LATERAL (
      SELECT e.current_price AS amount, h.as_of AS quoted_at, e.source_url,
             -- A missing or stale board row must not revive the initial quote.
             coalesce(a.event_id = e.id AND a.source_platform = e.source_platform
               AND a.current_price = e.current_price AND a.observation_id = o.id
               AND a.card->>'url' = e.source_url AND a.card->>'price_kind' = 'buy_it_now'
               AND a.witnessed_at BETWEEN h.as_of AND now()
               AND e.metadata->>'last_checked_at' = to_char(a.witnessed_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
               AND a.live_until > now() AND (a.ends_at IS NULL OR a.ends_at > now())
               AND (e.metadata->>'listing_ends_at' IS NULL OR
                 e.metadata->>'listing_ends_at' = to_char(a.ends_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))
               AND e.event_status = 'active' AND e.ended_at IS NULL, false) AS current_offer
      FROM public.vehicle_events e
      JOIN public.vehicle_price_history h ON h.vehicle_id = e.vehicle_id
        AND h.proof_url = e.source_url AND h.source = e.source_platform
        AND h.price_type = 'asking' AND h.proof_type = 'listing' AND h.value = e.current_price
        AND h.logged_by IS NULL AND h.is_outlier IS FALSE AND h.is_estimate IS FALSE AND h.is_approximate IS FALSE
        AND h.as_of <= now()
      JOIN public.vehicle_observations o ON o.vehicle_id = e.vehicle_id
        AND o.id = CASE WHEN e.metadata->>'observation_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                        THEN (e.metadata->>'observation_id')::uuid END
        AND o.source_url = e.source_url AND o.kind = 'listing' AND o.is_superseded IS FALSE
        AND o.extraction_method = 'ebay_browse_api_v1' AND o.observed_at < h.as_of
      LEFT JOIN public.classified_asks_live a ON a.vehicle_id = e.vehicle_id
      WHERE v.is_public AND v.basis IS NULL AND v.sale_status IN ('available','for_sale')
        AND v.source_url ~ '^https://(www[.])?ebay[.]com/itm/[0-9]{9,15}$'
        AND v.asking_price > 0 AND e.current_price <> v.asking_price
        AND (v.listing_updated_at IS NULL OR v.listing_updated_at < h.as_of)
        AND (v.listing_posted_at IS NULL OR v.listing_posted_at < h.as_of)
        AND e.vehicle_id = v.id AND e.source_platform = 'ebay_motors' AND e.event_type = 'listing'
        AND e.source_listing_id = split_part(v.source_url,'/',5)
        AND e.source_url = 'https://www.ebay.com/itm/' || e.source_listing_id
        AND e.metadata->>'item_id' = 'v1|' || e.source_listing_id || '|0'
        AND NOT EXISTS (SELECT FROM public.vehicle_events other
          WHERE other.source_url IN (e.source_url, 'https://ebay.com/itm/' || e.source_listing_id)
            AND other.source_platform = 'ebay_motors'
            AND other.vehicle_id IS DISTINCT FROM v.id AND other.duplicate_of_event_id IS NULL)
        AND e.identity_check IS DISTINCT FROM 'mismatch' AND coalesce(cardinality(e.source_suspect),0)=0
        AND e.duplicate_of_event_id IS NULL AND e.sold_at IS NULL AND e.final_price IS NULL
        AND e.currency_code = 'USD' AND e.current_price > 0 AND e.current_price < 'Infinity'::numeric
        AND e.metadata->>'currency' = 'USD'
        AND e.metadata->'price_original' @> jsonb_build_object('amount', e.current_price, 'currency', 'USD', 'converted', false)
        AND e.metadata->>'price_kind' = 'buy_it_now' AND (e.price_kind IS NULL OR e.price_kind = 'buy_it_now')
        AND e.metadata->'buying_options' IN ('["FIXED_PRICE"]'::jsonb, '["FIXED_PRICE","BEST_OFFER"]'::jsonb, '["BEST_OFFER","FIXED_PRICE"]'::jsonb)
        AND coalesce(e.bid_count, 0) = 0 AND e.metadata->>'bid_count' IS NULL AND e.metadata->>'auction_observation_id' IS NULL
        AND e.metadata->>'price_snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
        AND h.notes = 'ebay item ' || e.source_listing_id || ' search page ' || (e.metadata->>'price_snapshot_id')
        AND e.metadata->>'price_changed_at' = to_char(h.as_of AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
        -- An unchanged getItem revisit may advance the read clock while retaining
        -- the exact earlier change receipt. It cannot reset the quote date.
        AND (e.metadata->>'source_observed_at' = e.metadata->>'price_changed_at' OR
          (e.metadata->>'last_checked_via' = 'ebay_browse_getItem'
           AND e.metadata->>'source_observed_at' = e.metadata->>'last_checked_at'
           AND e.metadata->>'source_observed_at' > e.metadata->>'price_changed_at'))
        AND EXISTS (
          SELECT FROM public.vehicle_price_history orig
          WHERE orig.vehicle_id = v.id AND orig.proof_url = e.source_url AND orig.source = e.source_platform
            AND orig.price_type = 'asking' AND orig.proof_type = 'listing' AND orig.value = v.asking_price
            AND orig.as_of = o.observed_at AND orig.logged_by IS NULL AND orig.is_outlier IS FALSE
            AND orig.is_estimate IS FALSE AND orig.is_approximate IS FALSE)
        AND NOT EXISTS (
          SELECT FROM public.vehicle_price_history later
          WHERE later.vehicle_id = v.id AND later.proof_url = e.source_url AND later.source = e.source_platform
            AND later.price_type = 'asking' AND later.as_of >= h.as_of AND later.value IS DISTINCT FROM h.value)
      LIMIT 1
    ) changed_ask ON true
  )
  SELECT
    f.id,
    CASE WHEN f.basis IS NOT NULL                     THEN 'sold'
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN 'bid'
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN 'ask'
         WHEN f.f_bid IS NOT NULL                     THEN 'bid'
         WHEN f.f_estimate IS NOT NULL                THEN 'estimate'
    END,
    CASE WHEN f.basis IS NOT NULL                     THEN f.f_sold_amount
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN f.f_bid
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN f.f_ask
         WHEN f.f_bid IS NOT NULL                     THEN f.f_bid
         ELSE f.f_estimate
    END,
    CASE WHEN f.basis IS NOT NULL                     THEN f.f_sold_on::timestamptz
         WHEN f.f_live AND f.f_bid IS NOT NULL        THEN NULL
         WHEN f.f_ask_active AND f.f_ask IS NOT NULL  THEN COALESCE(f.native_ask_at, f.listing_updated_at, f.listing_posted_at)
         WHEN f.f_bid IS NOT NULL                     THEN f.auction_end_on::timestamptz
         ELSE f.valuation_calculated_at
    END,
    f.f_live,
    f.f_sold_amount, f.f_sold_on, f.basis, f.f_sold_from,
    f.f_ask, CASE WHEN f.f_ask IS NOT NULL THEN COALESCE(f.native_ask_at, f.listing_updated_at, f.listing_posted_at) END,
    f.f_bid, CASE WHEN f.f_bid IS NOT NULL THEN f.auction_end_on END, f.f_bid_from,
    f.f_estimate, CASE WHEN f.f_estimate IS NOT NULL THEN f.nuke_estimate_confidence END,
    CASE WHEN f.f_estimate IS NOT NULL THEN f.valuation_calculated_at END,
    CASE WHEN f.basis IS NOT NULL THEN 'sold'
         WHEN f.sale_status IN ('not_sold', 'unsold', 'bid_to') OR f.reserve_status = 'reserve_not_met'
              OR f.auction_outcome IN ('reserve_not_met', 'no_sale')                          THEN 'reserve_not_met'
         WHEN f.sale_status IN ('auction_live', 'upcoming')                                   THEN 'active'
         WHEN f.ebay_offer IS FALSE THEN 'unknown'
         WHEN f.sale_status = 'for_sale'
              OR (COALESCE(f.asking_price, 0) > 0 AND COALESCE(f.sale_status, 'available') NOT IN ('ended'))
                                                                                              THEN 'for_sale'
         WHEN f.sale_status = 'ended'                                                         THEN 'ended'
         WHEN f.sale_status = 'available' AND (COALESCE(f.high_bid, 0) > 0 OR COALESCE(f.winning_bid, 0) > 0)
                                                                                              THEN 'ended'
         ELSE 'unknown'
    END,
    CASE WHEN f.basis IS NULL AND NOT (f.f_live AND f.f_bid IS NOT NULL) AND f.f_ask_active AND f.f_ask IS NOT NULL THEN coalesce(f.native_ask_platform,f.canonical_platform) ELSE f.canonical_platform END,
    CASE WHEN f.basis IS NULL AND NOT (f.f_live AND f.f_bid IS NOT NULL) AND f.f_ask_active AND f.f_ask IS NOT NULL THEN coalesce(f.native_ask_url,f.source_url)
         -- Only an admitted sale can use the correction journal. Other kinds
         -- keep their original listing, including when a sale was withheld.
         WHEN f.basis IS NOT NULL AND f.f_sold_from='sale_price' AND f.f_sold_amount>0
           AND f.f_sold_on IS NOT NULL AND f.is_public AND f.is_for_sale IS FALSE
           AND f.canonical_platform='barrett-jackson' AND f.canonical_outcome='sold'
           AND f.sale_status='sold' AND f.auction_outcome='sold'
         THEN coalesce((
           SELECT e.source_url
           FROM public.vehicles car
           CROSS JOIN LATERAL (
             -- The writer appends a receipt for each corrected field. Read
             -- the latest price or day change before checking its source.
             SELECT c AS change, c->'source' AS cite
             FROM jsonb_array_elements(CASE
               WHEN jsonb_typeof(car.provenance_metadata->'sale_provenance_corrections')='array'
               THEN car.provenance_metadata->'sale_provenance_corrections'
               ELSE '[]'::jsonb END) WITH ORDINALITY AS j(c,seq)
             WHERE c->>'field' IN ('sale_date','sale_price')
             ORDER BY seq DESC LIMIT 1
           ) last_sale
           JOIN public.vehicle_events e ON e.vehicle_id=car.id AND e.id::text=cite->>'event_id'
           WHERE car.id=f.id AND car.sale_price=f.f_sold_amount AND car.sale_date=f.f_sold_on
             AND car.sale_price_currency IS NULL AND car.sale_price_usd IS NULL
             AND change->>'corrected'=CASE change->>'field'
               WHEN 'sale_date' THEN to_char(car.sale_date,'YYYY-MM-DD') ELSE car.sale_price::text END
             AND cite @> jsonb_build_object(
               'basis','retained_bj_lot_run_day_v1','type','listing_page_snapshot',
               'run_day',car.sale_date,'reported_amount',f.f_sold_amount,'currency','USD',
               'amount_basis','house_published','lot_number',e.lot_number,'ref',e.source_url)
             AND cite->>'html_sha256' ~ '^[0-9a-f]{64}$' AND nullif(cite->>'snapshot_id','') IS NOT NULL
             AND e.event_status='sold' AND e.source_platform='barrettjackson'
             AND e.source_suspect IS NULL AND e.identity_check IS NULL AND e.duplicate_of_event_id IS NULL
             AND e.final_price=f.f_sold_amount AND e.currency_code='USD' AND nullif(e.lot_number,'') IS NOT NULL
             AND e.source_url IS DISTINCT FROM f.source_url
             AND e.source_url ~ '^https://barrett-jackson[.]com/[a-z0-9-]+/docket/vehicle/[a-z0-9-]+-[0-9]+$'
             AND e.source_url=public.vehicle_sold_event_source(f.id,f.f_sold_amount)->>'url'
         ),f.source_url)
         ELSE f.source_url END
  FROM f;
$function$;

CREATE OR REPLACE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '10s'
AS $function$
  -- popup_public_cohort_v1
  -- popup_comps_head_v1 (20261125234500)
  WITH ref AS MATERIALIZED (
    SELECT v.id, v.year, v.make, v.model
    FROM public.vehicles v
    WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), registry_scopes AS MATERIALIZED (
    SELECT p.subject_id, p.canonical_model, p.comparison_scope_basis, p.year_start, p.year_end
    FROM public.make_model_profiles p CROSS JOIN ref r
    WHERE p.comparison_scope_status = 'supported'
      AND p.grain = 'generation'
      AND lower(p.canonical_make) = lower(r.make)
      AND r.year BETWEEN p.year_start AND p.year_end
  ), supported_scopes AS MATERIALIZED (
    -- The viewed vehicle belongs to a scope when its model satisfies the scope's rule (registry_scopes already holds
    -- its make and model year). Same test as cohort_members(), made on this one row instead of by listing the cohort.
    SELECT p.* FROM registry_scopes p CROSS JOIN ref r
    WHERE lower(r.model) ~ (SELECT cr.pattern FROM public.cohort_scope_rule(p.subject_id) cr)
  ), canonical_candidates AS MATERIALIZED (
    SELECT cm.id, cm.canonical_model, cm.aliases
    FROM public.canonical_models cm CROSS JOIN ref r
    WHERE lower(cm.make) = lower(r.make)
      AND (cm.year_start IS NULL OR r.year >= cm.year_start)
      AND (cm.year_end IS NULL OR r.year <= cm.year_end)
      AND (lower(cm.canonical_model) = lower(r.model)
        OR lower(r.model) = ANY (SELECT lower(a) FROM unnest(cm.aliases) a))
  ), scope AS MATERIALIZED (
    SELECT r.*,
      (SELECT count(*) FROM supported_scopes) AS supported_scope_count,
      (SELECT count(*) FROM canonical_candidates) AS canonical_model_count,
      CASE WHEN (SELECT count(*) FROM supported_scopes) = 1
        THEN (SELECT subject_id FROM supported_scopes) END AS subject_id,
      CASE WHEN (SELECT count(*) FROM canonical_candidates) = 1
        THEN (SELECT canonical_model FROM canonical_candidates) END AS canonical_model,
      CASE WHEN (SELECT count(*) FROM canonical_candidates) = 1
        THEN (SELECT aliases FROM canonical_candidates) END AS aliases
    FROM ref r
  ), members AS MATERIALIZED (
    -- Use the canonical membership resolver only for one supported scope.
    -- Multiple supported scopes are an unresolved policy conflict, never "narrowest wins".
    -- Only public, undeleted vehicles can be comparables (eligible says so again below), so the members are read
    -- by the definer readers that state that rule themselves: under the caller's row policies no make or model
    -- qual can use an index (lower() and ~ are not leakproof) and the scan read every vehicle of the model year.
    SELECT m.vehicle_id
    FROM scope s CROSS JOIN LATERAL public.cohort_members_public(s.subject_id) m
    WHERE s.subject_id IS NOT NULL
    UNION
    -- Conservative fallback: same model year and an unambiguous canonical alias,
    -- otherwise the exact recorded model. Never expand a missing year to all years.
    SELECT m.id
    FROM scope s CROSS JOIN LATERAL public.public_vehicles_by_model_year(s.make, s.year,
      ARRAY[lower(s.model)]
      || CASE WHEN s.canonical_model IS NOT NULL
           THEN ARRAY[lower(s.canonical_model)] || ARRAY(SELECT lower(a) FROM unnest(s.aliases) a)
           ELSE ARRAY[]::text[] END) m(id)
    WHERE s.subject_id IS NULL AND s.year IS NOT NULL AND nullif(btrim(s.model), '') IS NOT NULL
  ), eligible AS MATERIALIZED (
    SELECT v.id, v.year, v.model, v.primary_image_url AS thumbnail, v.mileage,
           -- the date vehicle_price_facts reports as sold_on for a row with a sale basis (its f_sold_on); a malformed
           -- legacy date gives null here (sorts last) instead of raising for the whole cohort
           coalesce(v.sale_date, v.bat_sale_date,
                    CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}' AND pg_input_is_valid(left(v.auction_end_date, 10), 'date')
                         THEN left(v.auction_end_date, 10)::date END) AS sold_on_key
    FROM public.vehicles v
    WHERE v.id = ANY (ARRAY(SELECT m.vehicle_id FROM members m))
      AND v.id <> p_vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      -- Sale candidates only: conditions every comp below already meets (header of 20261112040000).
      AND (v.sale_status = 'sold' OR v.auction_outcome = 'sold'
        OR (v.created_at >= '2026-09-27 00:00:00+00'::timestamptz) IS NOT TRUE)
      AND (v.sale_date IS NOT NULL OR v.bat_sale_date IS NOT NULL OR v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}')
      AND (coalesce(v.sale_price_usd, v.sale_price) > 0 OR v.winning_bid > 0
        OR v.bat_sold_price > 0 OR v.sold_price > 0)
  ), comps_head AS MATERIALIZED (
    -- popup_comps_head_v1: price the 48 newest members first. A member that passes has f.sold_on = sold_on_key, so
    -- when six of these pass they are the six the full pass below would return (same order, every member ahead of
    -- them priced); a member with no key can never pass. The full pass ran on every call before and priced every
    -- member (430 of a 2,931-member cohort).
    SELECT e.id, e.year, e.model, e.thumbnail, e.mileage, f.sold_amount AS sale_price, f.sold_on AS sale_date,
           f.sold_basis, f.sold_amount_from, f.platform, f.source_url,
           false AS condition_matched
    FROM eligible e
    JOIN public.vehicle_price_facts(ARRAY(SELECT id FROM eligible WHERE sold_on_key IS NOT NULL
                                          ORDER BY sold_on_key DESC, id LIMIT 48)) f
      ON f.vehicle_id = e.id
    WHERE f.sold_basis IS NOT NULL AND f.sold_amount > 0 AND f.sold_on IS NOT NULL
    ORDER BY f.sold_on DESC, e.id
    LIMIT 6
  ), comps AS MATERIALIZED (
    SELECT * FROM comps_head
    WHERE (SELECT count(*) FROM comps_head) = 6 OR (SELECT count(*) FROM eligible) <= 48
    UNION ALL
    SELECT * FROM (
      SELECT e.id, e.year, e.model, e.thumbnail, e.mileage, f.sold_amount AS sale_price, f.sold_on AS sale_date,
             f.sold_basis, f.sold_amount_from, f.platform, f.source_url,
             false AS condition_matched
      FROM eligible e
      JOIN public.vehicle_price_facts(ARRAY(SELECT id FROM eligible)) f ON f.vehicle_id = e.id
      WHERE f.sold_basis IS NOT NULL AND f.sold_amount > 0 AND f.sold_on IS NOT NULL
      ORDER BY f.sold_on DESC, e.id
      LIMIT 6
    ) full_pass
    WHERE (SELECT count(*) FROM comps_head) < 6 AND (SELECT count(*) FROM eligible) > 48
  )
  SELECT jsonb_build_object(
    'comment_evidence', (
      WITH source_page AS MATERIALIZED (
        SELECT c.id, c.auction_event_id, c.posted_at, c.is_seller, c.comment_type,
               c.external_identity_id, c.source_url, c.comment_text
        FROM public.auction_comments c
        JOIN public.auction_events_canonical e ON e.id = c.auction_event_id AND e.vehicle_id = c.vehicle_id
        JOIN public.vehicles v ON v.id = c.vehicle_id AND v.is_public IS TRUE
        WHERE c.vehicle_id = p_vehicle_id AND c.bid_amount IS NULL
          AND c.comment_type IS DISTINCT FROM 'bid' AND c.posted_at IS NOT NULL
          AND nullif(btrim(c.comment_text), '') IS NOT NULL
        ORDER BY c.posted_at DESC, c.id DESC LIMIT 21
      ), sources AS MATERIALIZED (
        SELECT * FROM source_page ORDER BY posted_at DESC, id DESC LIMIT 20
      ), atom_page AS MATERIALIZED (
        SELECT o.id, o.source_comment_id, o.content_text, o.structured_data,
               o.confidence_score, o.observed_at, o.ingested_at, o.agent_model,
               o.extraction_method
        FROM public.vehicle_observations o
        JOIN sources c ON c.id = o.source_comment_id
        WHERE o.vehicle_id = p_vehicle_id AND o.kind::text = 'comment'
          AND o.is_superseded IS NOT TRUE AND o.observed_at = c.posted_at
          AND o.confidence_score BETWEEN 0 AND 0.6
          AND o.structured_data->'is_inferred' = 'true'::jsonb
          AND nullif(btrim(o.content_text), '') IS NOT NULL
          AND strpos(c.comment_text, o.content_text) > 0
        ORDER BY o.ingested_at DESC, o.id DESC LIMIT 201
      ), atoms AS MATERIALIZED (
        SELECT * FROM atom_page ORDER BY ingested_at DESC, id DESC LIMIT 200
      )
      SELECT jsonb_build_object(
        'source_limit', 20, 'atom_limit', 200,
        'sources_returned', (SELECT count(*) FROM sources),
        'atoms_returned', (SELECT count(*) FROM atoms),
        'sources_truncated', (SELECT count(*) > 20 FROM source_page),
        'atoms_truncated', (SELECT count(*) > 200 FROM atom_page),
        'scope', 'Latest 20 non-bid public source comments; at most 200 qualified atoms linked to those sources. Inferred source testimony, not verified vehicle facts.',
        'source_comments', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'comment_id', c.id, 'auction_event_id', c.auction_event_id,
            'posted_at', c.posted_at, 'source_url', c.source_url,
            'is_seller', c.is_seller, 'comment_type', c.comment_type,
            'author_identity_id', c.external_identity_id,
            'excerpt', left(c.comment_text, 1200),
            'excerpt_truncated', length(c.comment_text) > 1200,
            'processed', coalesce(p.llm_processed IS TRUE
              AND p.extraction_version = 'public_comment_atoms_v1', false),
            'extraction_version', p.extraction_version,
            'processed_at', p.processed_at
          ) ORDER BY c.posted_at DESC, c.id DESC)
          FROM sources c LEFT JOIN public.comment_claims_progress p ON p.comment_id = c.id
        ), '[]'::jsonb),
        'atoms', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'observation_id', a.id, 'source_comment_id', a.source_comment_id,
            'quote', a.content_text, 'data', a.structured_data,
            'confidence', a.confidence_score, 'is_inferred', true,
            'observed_at', a.observed_at, 'ingested_at', a.ingested_at,
            'agent_model', a.agent_model, 'extraction_method', a.extraction_method
          ) ORDER BY a.ingested_at DESC, a.id DESC) FROM atoms a
        ), '[]'::jsonb)
      )
    ),
    'comment_intel', (
      SELECT jsonb_build_object(
        'sentiment', raw_extraction->'sentiment',
        'key_quotes', raw_extraction->'key_quotes',
        'expert_insights', raw_extraction->'expert_insights',
        'community_concerns', raw_extraction->'community_concerns',
        'price_sentiment', raw_extraction->'price_sentiment',
        'market_signals', raw_extraction->'market_signals',
        'seller_disclosures', raw_extraction->'seller_disclosures',
        'authenticity', raw_extraction->'authenticity_discussion',
        'overall_sentiment', overall_sentiment,
        'sentiment_score', sentiment_score,
        'comment_count', comment_count,
        'analyzed_at', discovered_at,
        'model_used', model_used,
        'prompt_version', prompt_version,
        'comments_analyzed', raw_extraction->'comments_analyzed',
        'quotes_dropped_not_verbatim', raw_extraction->'key_quotes_dropped_not_verbatim'
      )
      FROM comment_discoveries
      WHERE vehicle_id = p_vehicle_id
      ORDER BY discovered_at DESC
      LIMIT 1
    ),
    'description_intel', (
      SELECT jsonb_build_object(
        'red_flags', raw_extraction->'flags',
        'mods', raw_extraction->'mods',
        'work_history', raw_extraction->'work',
        'condition', raw_extraction->'cond',
        'condition_note', raw_extraction->'cond_note',
        'title_status', raw_extraction->'title',
        'owner_count', raw_extraction->'owners',
        'matching_numbers', raw_extraction->'matching',
        'documentation', raw_extraction->'docs',
        'option_codes', raw_extraction->'codes',
        'equipment', raw_extraction->'equip',
        'price_positive', raw_extraction->'price_pos',
        'price_negative', raw_extraction->'price_neg'
      )
      FROM description_discoveries
      WHERE vehicle_id = p_vehicle_id
      ORDER BY discovered_at DESC
      LIMIT 1
    ),
    'scores', (
      -- Estimate and deal come from the gated feed row (vehicle_valuation_feed, 20261202010100):
      -- the same model selection and deal gate the feed and hero deals use. Confidence is shown only
      -- when calibrated (v2: share of held-out sales within 20%); v1 confidence is not calibrated.
      SELECT jsonb_build_object(
        'nuke_estimate', f.nuke_estimate,
        'nuke_estimate_low', f.nuke_estimate_low,
        'nuke_estimate_high', f.nuke_estimate_high,
        'nuke_confidence', CASE WHEN f.estimate_model = 'v2' THEN f.nuke_estimate_confidence END,
        'estimate_model', f.estimate_model,
        'heat_score', v.heat_score,
        'deal_score', CASE WHEN f.deal_gate_reason IS NULL THEN f.deal_score END,
        'deal_score_label', CASE WHEN f.deal_gate_reason IS NULL THEN f.deal_score_label END,
        'deal_gate_reason', f.deal_gate_reason
      )
      FROM vehicles v
      LEFT JOIN vehicle_valuation_feed f ON f.vehicle_id = v.id
      WHERE v.id = p_vehicle_id
    ),
    'apparitions', COALESCE((
      SELECT jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.event_date DESC NULLS LAST)
      FROM (
        SELECT source_platform as platform, source_url as url,
               event_type, COALESCE(sold_at, ended_at, started_at) as event_date,
               COALESCE(final_price, current_price) as price
        FROM vehicle_events
        WHERE vehicle_id = p_vehicle_id
        ORDER BY COALESCE(sold_at, ended_at, started_at) DESC NULLS LAST
        LIMIT 10
      ) sub
    ), '[]'::jsonb),
    'recent_comps_scope', (
      SELECT jsonb_build_object(
        'method', CASE WHEN s.subject_id IS NOT NULL THEN 'supported_registered_cohort'
          WHEN s.year IS NULL OR nullif(btrim(s.model), '') IS NULL THEN 'blocked'
          WHEN s.canonical_model_count = 1 THEN 'same_year_canonical_model'
          ELSE 'same_year_exact_model' END,
        'subject_id', s.subject_id,
        'label', CASE WHEN s.subject_id IS NOT NULL
          THEN (SELECT p.year_start || '-' || p.year_end || ' ' || p.canonical_model FROM supported_scopes p)
          ELSE s.year::text || ' ' || coalesce(s.canonical_model, s.model) END,
        'basis', CASE WHEN s.subject_id IS NOT NULL
          THEN (SELECT comparison_scope_basis FROM supported_scopes)
          ELSE 'Same recorded model year; canonical aliases only when the canonical model resolves uniquely.' END,
        'fallback_reason', CASE WHEN s.subject_id IS NOT NULL THEN NULL
          WHEN s.year IS NULL THEN 'missing_model_year'
          WHEN nullif(btrim(s.model), '') IS NULL THEN 'missing_model'
          WHEN s.supported_scope_count > 1 THEN 'overlapping_supported_scopes'
          WHEN s.canonical_model_count > 1 THEN 'ambiguous_canonical_model'
          ELSE 'no_supported_registered_scope' END,
        'supported_scope_count', s.supported_scope_count,
        'condition_matched', false,
        'condition_note', 'Sold context only. Condition, restoration and build class have not been matched.',
        'sale_rule', 'vehicle_price_facts / vehicle_sale_basis',
        'date_rule', 'Recorded sold date required; ingest time is never a sale date.',
        'grain', 'one current recorded sale per public vehicle; not a historical transaction ledger'
      ) FROM scope s
    ),
    'recent_comps', COALESCE((
      SELECT jsonb_agg(to_jsonb(c) ORDER BY c.sale_date DESC, c.id) FROM comps c
    ), '[]'::jsonb)
  )
  WHERE EXISTS (SELECT 1 FROM ref);
$function$;

CREATE OR REPLACE FUNCTION public.search_vehicles_in_band(p_price_min numeric, p_price_max numeric, p_sources text[], p_year_min integer, p_year_max integer, p_query text, p_require_running boolean, p_exclude_needs_work boolean, p_limit integer, p_offset integer, p_state text, p_sort text, p_photos_only boolean, p_posted_since timestamp with time zone, p_require_driving boolean)
 RETURNS TABLE(vehicle_id uuid, year integer, make text, model text, "trim" text, mileage integer, display_price numeric, asking_price numeric, discovery_source text, city text, state text, listing_location text, latitude double precision, longitude double precision, place_basis text, primary_image_url text, has_photos boolean, nuke_estimate numeric, deal_score numeric, deal_score_label text, feed_rank_score numeric, listing_started_at timestamp with time zone, listing_clock_source text, days_on_market numeric, runs_and_drives boolean, needs_work boolean, needs_tires boolean, parts_or_bait boolean, title_issue boolean, condition_text_present boolean, cohort_n bigint, cohort_median_price double precision, cohort_median_days_on_market double precision, price_vs_cohort_median numeric, total_count bigint, price_source text, listing_url text, running_phrase text, condition_field text, native_listing_id text, listing_event_id uuid, listing_status text, last_recorded_at timestamp with time zone, driving_phrase text, negotiation_phrase text, concern_phrase text, odometer_phrases text[])
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_custom_plan'
AS $function$
BEGIN
  RETURN QUERY
  WITH band AS MATERIALIZED (
    SELECT s.*, quote.ad_ask,
      (s.discovery_source IN ('facebook_marketplace', 'craigslist')) IS TRUE AS classified,
      round((extract(epoch FROM (coalesce(s.listing_ended_at, now()) - s.listing_started_at)) / 86400.0)::numeric, 1) AS days_on_market_calc
    FROM public.mv_vehicle_search_feed s
    -- clean_vehicle_prices can still show the previous price after the
    -- search feed has folded the new ask. Filter on the price we will
    -- display. An exception to the usual equality requires proof below.
    CROSS JOIN LATERAL (VALUES (
      -- Keep indexed display-price bounds when this source is excluded.
      CASE WHEN (p_sources IS NULL OR cardinality(p_sources) = 0 OR 'craigslist' = ANY (p_sources))
             AND s.discovery_source = 'craigslist' THEN s.asking_price ELSE s.display_price END
    )) quote(ad_ask)
    WHERE s.is_for_sale IS TRUE AND s.display_price > 0 AND quote.ad_ask > 0
      AND (p_price_min IS NULL OR quote.ad_ask >= p_price_min)
      AND (p_price_max IS NULL OR quote.ad_ask <= p_price_max)
      AND (p_sources IS NULL OR cardinality(p_sources) = 0 OR s.discovery_source = ANY (p_sources))
      AND (p_year_min IS NULL OR s.year >= p_year_min)
      AND (p_year_max IS NULL OR s.year <= p_year_max)
      AND (nullif(btrim(p_query),'') IS NULL OR strpos(s.search_text, lower(btrim(p_query))) > 0)
      -- The older folded flag misses literal phrases such as "running and driving".
      AND (s.discovery_source IN ('facebook_marketplace','craigslist') OR NOT coalesce(p_require_running, false) OR s.runs_and_drives)
      AND (NOT coalesce(p_exclude_needs_work, false) OR NOT (s.needs_work OR s.parts_or_bait))
      AND (nullif(btrim(p_state), '') IS NULL OR upper(s.state) = upper(btrim(p_state)))
      AND (NOT coalesce(p_photos_only, false) OR s.has_photos AND nullif(btrim(s.primary_image_url), '') IS NOT NULL)
      AND (p_posted_since IS NULL OR (
        s.listing_clock_source IN ('vehicles.listing_posted_at', 'marketplace_listings.listing_created_at', 'vehicle_events.metadata.listing_posted_at')
        AND s.listing_started_at BETWEEN p_posted_since AND now()))
      AND ((s.discovery_source IN ('facebook_marketplace','craigslist')) IS NOT TRUE OR (
        s.price_source = 'asking_price' AND (s.asking_price = s.display_price OR
          (s.discovery_source = 'craigslist' AND s.sale_status IN ('available', 'for_sale')))
        AND s.listing_ended_at IS NULL AND s.listing_url IS NOT NULL))
  ),
  -- Bind the price to one current, unexpired listing. A changed ask
  -- waits for the board, vehicle, event and public report to agree.
  episodes AS MATERIALIZED (
    SELECT s.vehicle_id, e.id AS listing_event_id, e.event_status::text AS listing_status,
      f.witnessed_at AS last_recorded_at,
      CASE WHEN s.discovery_source = 'facebook_marketplace' THEN
        substring(public.canonical_listing_url(s.listing_url) FROM '^https://facebook\.com/marketplace/item/([0-9]+)$')
      ELSE coalesce(public.craigslist_post_id(s.listing_url),
        substring(s.listing_url FROM '^https://(?:www\.)?craigslist\.org/view/d/[^/?#]+/([a-zA-Z0-9]+)(?:[?#/]|$)')) END AS page_id,
      CASE WHEN e.source_listing_id ~ '^[0-9]{6,24}$' THEN e.source_listing_id END AS post_id,
      s.ad_ask, seller.headline, seller.description, capture.bound,
      CASE WHEN capture.bound AND seller.description IS NOT NULL THEN f.observation_id END AS report_id
    FROM band s
    JOIN LATERAL (
      SELECT x.event_id, x.witnessed_at, x.observation_id FROM public.classified_asks_live x
      WHERE x.vehicle_id = s.vehicle_id AND x.source_platform = s.discovery_source AND x.live_until > now()
        AND x.current_price = s.ad_ask
      LIMIT 1
    ) f ON true
    -- The writer can reuse an observation when post ID, words and structured
    -- fields are unchanged. A new snapshot ID alone does not mean new text.
    -- The folded ask and the active event must name the SAME public report.
    LEFT JOIN LATERAL (
      SELECT nullif(o.content_text, '') AS body, o.source_identifier
      FROM public.vehicle_observations o
      WHERE s.discovery_source = 'craigslist' AND o.id = f.observation_id
        AND o.vehicle_id = s.vehicle_id
        AND o.source_id = (SELECT source.observation_source_id FROM public.classified_ask_sources source
                           WHERE source.source_platform = 'craigslist' AND source.admitted)
        AND o.source_url = s.listing_url
        AND o.kind = 'listing' AND o.extraction_method = 'html_parse' AND o.is_superseded IS FALSE
        AND o.subject_type = 'vehicle' AND (o.subject_id IS NULL OR o.subject_id = o.vehicle_id)
        AND coalesce(o.structured_data->>'subject_type','vehicle') = 'vehicle'
        AND o.structured_data->'listing_asking_price' = to_jsonb(s.ad_ask)
        AND o.observed_at <= f.witnessed_at AND f.witnessed_at <= now() AND o.ingested_at <= now()
        AND public.observation_is_public(o.kind, o.structured_data)
      LIMIT 1
    ) report ON true
    JOIN LATERAL (
      SELECT x.id, x.listing_title, x.description, x.description_generated_at
      FROM public.vehicles x
      WHERE x.id = s.vehicle_id AND x.is_public IS TRUE AND x.deleted_at IS NULL
        AND x.merged_into_vehicle_id IS NULL AND x.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND x.is_for_sale IS TRUE AND x.asking_price = s.ad_ask
        AND (s.asking_price = s.display_price OR x.sale_status IN ('available', 'for_sale'))
        -- Preserve the case of the opaque Craigslist /view token.
        AND CASE WHEN s.discovery_source = 'craigslist' THEN
          regexp_replace(x.listing_url, '^https://www\.', 'https://') =
          regexp_replace(s.listing_url, '^https://www\.', 'https://')
          ELSE public.canonical_listing_url(x.listing_url) = public.canonical_listing_url(s.listing_url) END
        -- Check the matching words before fetching an event for every card
        -- in an all-years search. The event must still confirm the report.
        AND (NOT (coalesce(p_require_running, false) OR coalesce(p_require_driving, false))
          OR CASE WHEN s.discovery_source = 'craigslist' AND f.observation_id IS NOT NULL
            THEN left(report.body, 20000)
            ELSE concat_ws(' ', x.listing_title, CASE WHEN x.description_generated_at IS NULL THEN left(x.description, 20000) END)
          END ~* '\y(runs|running|drives|starts)\y')
      LIMIT 1
    ) v ON true
    JOIN LATERAL (
      SELECT a.id, a.event_status, a.source_listing_id,
        a.metadata->>'observation_id' AS origin, a.metadata->>'snapshot_id' AS snapshot
      FROM public.vehicle_events a
      WHERE a.id = f.event_id AND a.vehicle_id = v.id AND a.event_type = 'listing'
        AND a.source_platform = s.discovery_source AND a.source_url = s.listing_url
        AND a.event_status = 'active' AND a.ended_at IS NULL AND a.sold_at IS NULL
        AND a.current_price = s.ad_ask
      LIMIT 1
    ) e ON true
    -- A missing, private or superseded report must not resurrect old vehicle
    -- prose. Keep the prior reader only for ads without a capture pointer.
    CROSS JOIN LATERAL (
      SELECT s.discovery_source = 'craigslist' AND
        (f.observation_id IS NOT NULL OR e.origin IS NOT NULL OR e.snapshot IS NOT NULL) AS bound
    ) capture
    CROSS JOIN LATERAL (
      SELECT CASE WHEN NOT capture.bound THEN v.listing_title END AS headline,
        CASE WHEN capture.bound THEN
               CASE WHEN f.observation_id::text = e.origin AND report.source_identifier = e.source_listing_id
                    THEN report.body END
             WHEN v.description_generated_at IS NULL THEN v.description END AS description
      OFFSET 0
    ) seller
    WHERE s.classified
      -- Neither a legacy description nor a stale or private capture
      -- can justify overriding a lagging display price.
      AND (s.asking_price = s.display_price OR (capture.bound AND seller.description IS NOT NULL))
      AND (NOT (coalesce(p_require_running, false) OR coalesce(p_require_driving, false))
        OR NOT capture.bound OR seller.description IS NOT NULL)
  ),
  -- Reuse the condition reader, and return bounded, literal phrases from
  -- seller text. A request to trade for a daily driver is not such evidence.
  interpreted AS MATERIALIZED (
    SELECT ep.vehicle_id, ep.listing_event_id, ep.listing_status, ep.last_recorded_at, ep.report_id,
      ep.page_id, coalesce(ep.post_id,ep.page_id) AS native_id, ep.bound, (nullif(btrim(ep.description),'') IS NOT NULL) AS has_body,
      CASE WHEN ep.headline IS NOT NULL THEN public.running_condition_match(ep.headline, true) END AS title_match,
      public.running_condition_match(left(ep.description, 20000), false) AS body_match,
      substring(ep.headline FROM '(?i)\y(runs (?:good|strong|perfect(?:ly)?|excellent)|drives good|starts and drives|running & driving)\y') AS extra_title,
      substring(left(ep.description, 20000) FROM '(?i)\y(runs (?:good|strong|perfect(?:ly)?|excellent)|drives good|starts and drives|running & driving)\y') AS extra_body,
      substring(ad.words FROM '(?i)\y((?:starts, )?runs,? (?:and|&) drives|running (?:and|&) driving|starts and drives|drives (?:good|great|well|excellent)|i drive (?:it|this|her)(?: to work)?(?: daily| every day| occasionally| every once in a while)?|driven daily|gets driven (?:almost )?daily)\y') AS driving,
      ad.words AS seller_words,
      ad.words ~* '\y((?:do(?:es)?n[''’]?t|does not|won[''’]?t|will not|cannot|can[''’]?t|no longer|not|never) (?:currently |yet )?(?:run|runs|drive|drives|start|running|driving|(?:a )?turn[ -]?key|road[ -]?(?:ready|worthy))|(?:won[''’]?t|doesn[''’]?t|does not) (?:shift|move)|(?:trade (?:for|toward)|looking for|want(?:ed)?|seek(?:ing)?) [^.?!]{0,80}(?:runs|drives|running and driving)|(?:used to|last time) (?:runs|drives)|(?:runs|drives) (?:and|&) (?:drives|runs) (?:poorly|bad(?:ly)?|terribly)|(?:must|needs? to|has to|should) be (?:towed|trailered)|yard truck)\y'
        OR ad.words ~* '\yisn[''’]?t (?:currently )?(?:running|driving)\y'
        AS contradicted
    FROM episodes ep
    CROSS JOIN LATERAL (
      SELECT concat_ws(E'\n', ep.headline, left(ep.description, 20000)) AS words OFFSET 0
    ) ad
    WHERE ep.page_id IS NOT NULL
      -- The ask may buy two vehicles while the running claim describes
      -- only one. Compare the explicit package amount. A different amount
      -- for a pair or optional parts does not invalidate the single ask.
      AND CASE WHEN strpos(ad.words, '$') = 0 THEN true
          WHEN ad.words ~* '\y(?:package deal|for both)\y'
           AND ad.words ~* '\y(?:sell (?:them )?separately|pair or separate|both (?:cars|vehicles|trucks)|two [[:alnum:] -]{1,48} for sale)\y'
          THEN NOT EXISTS (
            SELECT FROM regexp_matches(ad.words,
              '(?i)(?:\ypackage deal[[:space:]:-]*[$] *((?:[0-9]{1,3}(?:,[0-9]{3}){1,2}|[0-9]{3,8}))(?:[.]00)?\y(?![,.][0-9])'
              '|[$] *((?:[0-9]{1,3}(?:,[0-9]{3}){1,2}|[0-9]{3,8}))(?:[.]00)?(?: +obo)? +for both\y)', 'g') AS cost(part)
            WHERE replace(coalesce(cost.part[1], cost.part[2]), ',', '')::numeric = ep.ad_ask
          )
          ELSE true END
      AND (ep.post_id IS NULL OR ep.page_id !~ '^[0-9]+$' OR ep.page_id = ep.post_id)
  ),
  proof AS (
    SELECT i.vehicle_id, i.listing_event_id, i.listing_status, i.last_recorded_at, i.report_id,
      i.page_id, i.native_id, i.driving, i.seller_words,
      CASE WHEN NOT i.contradicted
        AND coalesce(i.title_match[1], 'running') = 'running'
        AND coalesce(i.body_match[1], 'running') = 'running'
        THEN coalesce(i.title_match[2], i.body_match[2], i.extra_title, i.extra_body) END AS claim,
      CASE WHEN i.title_match[2] IS NOT NULL OR (i.body_match[2] IS NULL AND i.extra_title IS NOT NULL)
        THEN 'vehicles.listing_title'
        WHEN i.bound THEN 'vehicle_observations.content_text'
        ELSE 'vehicles.description' END AS cited_from,
      CASE WHEN i.bound THEN i.has_body END AS has_capture_text
    FROM interpreted i
  ),
  candidates AS MATERIALIZED (
    SELECT s.*, ep.listing_event_id, ep.listing_status, ep.last_recorded_at, ep.native_id, ep.claim, ep.cited_from,
      ep.driving, ep.seller_words, ep.has_capture_text, ep.report_id,
      row_number() OVER (
        PARTITION BY s.discovery_source, coalesce(ep.native_id, s.vehicle_id::text)
        ORDER BY ep.last_recorded_at DESC NULLS LAST, s.has_photos DESC NULLS LAST, s.feed_rank_score DESC NULLS LAST, s.vehicle_id
      ) AS copy,
      row_number() OVER (
        PARTITION BY s.discovery_source, coalesce(ep.page_id, s.vehicle_id::text)
        ORDER BY ep.last_recorded_at DESC NULLS LAST, s.has_photos DESC NULLS LAST, s.feed_rank_score DESC NULLS LAST, s.vehicle_id
      ) AS same_page
    FROM band s
    LEFT JOIN proof ep ON ep.vehicle_id = s.vehicle_id
    WHERE NOT s.classified OR ep.native_id IS NOT NULL
  ),
  qualified AS MATERIALIZED (
    SELECT c.*, ARRAY[upper(c.make),upper(c.model)] AS model_key
    FROM candidates c
    WHERE c.copy = 1 AND c.same_page = 1 AND (NOT c.classified OR NOT coalesce(p_require_running, false) OR c.claim IS NOT NULL)
      AND (NOT coalesce(p_require_driving, false) OR c.claim IS NOT NULL AND c.driving IS NOT NULL)
  ),
  -- Attach price terms and repair quotes only to the listings that survive
  -- identity, copy and condition checks. Keep the repair filter before totals.
  cand AS MATERIALIZED (
    SELECT ep.*, detail.*
    FROM qualified ep
    CROSS JOIN LATERAL (SELECT ep.seller_words AS words) ad
    CROSS JOIN LATERAL (
      -- Mask just the denied or completed item, never a whole sentence.
      -- The separator keeps text on opposite sides from forming a quote.
      SELECT regexp_replace(ad.words, '(?i)\y(?:'
        '(?:was|previously|originally|not) (?:(?:asking(?: price)?|priced at|price is) *:? *)?'
        '[$] *[0-9][0-9,.]{1,14}(?: +(?:firm|o[.]?b[.]?o|or best (?:reasonable )?offer))?|'
        '(?:do(?:es)?n[''’]?t|does not|do not|will not|won[''’]?t|no longer|never|not|no)'
        ' (?:(?:currently|really|even) )?(?:needs?|overheats?|leaks?|fails? emissions|lose fuel pressure)|'
        'not (?:a )?(?:bad|slipping|worn) (?:clutch|transmission)|'
        '(?:no|without) (?:(?:visible|known) )?'
        '(?:(?:oil|coolant|transmission|fluid|fuel)(?: leaks?)?|rust(?: on (?:the )?frame)?) (?:or|and) '
        '(?:(?:oil|coolant|transmission|fluid|fuel) leaks?|rust)|'
        '(?:not|isn[''’]?t) a running (?:and driving )?project|'
        '(?:no|never had|without|does not have|doesn[''’]?t have|no longer has|never has|'
        'not|isn[''’]?t|(?<!not |never |n[''’]t )(?:fixed|repaired|resolved|addressed))'
        ' (?:(?:the|a|an|any) )?(?:(?:prior )?(?:signs?|evidence) of )?'
        '(?:(?:visible|known|major|body|frame|surface|small|bad|minor) )?'
        '(?:rust|(?:oil|transmission|fluid|coolant|fuel|exhaust(?: manifold)?|'
        '(?:rear )?differential|(?:valve cover )?gasket) leaks?|'
        'cracked windshield|smoke at start[ -]?up|leaks?|cosmetic (?:damage|wear|issues)|'
        'project|for parts|parts only|salvage title|rebuilt title|'
        'hard to put in gear|prone to stalling)|'
        '(?:oil|transmission|fluid|coolant|fuel|exhaust(?: manifold)?|'
        '(?:rear )?differential|(?:valve cover )?gasket) leaks? '
        '(?:(?:was|were|(?:has|have) (?:already )?been|is) )?(?:(?:now|fully|already) )?'
        '(?:fixed|repaired|resolved|addressed)|'
        '(?<!not |never |n[''’]t )replaced (?:a |the )?cracked windshield|'
        'cracked windshield (?:(?:was|has (?:already )?been|is) )?(?:(?:now|fully|already) )?'
        '(?:fixed|repaired|replaced)|'
        'no (?:title|power steering) (?:issues?|problems?|leaks?)|no brakes (?:needed|issues?)|has (?:a )?rust[ -]free'
        ')\y', '|', 'g') AS words OFFSET 0
    ) reported
    CROSS JOIN LATERAL (
      SELECT
      -- A listing can have a different explicit asking price in the prose.
      -- Keep the exact conflicting term. Never substitute it for the live ask
      -- or infer another price from a service bill, a deposit or an option.
      coalesce(CASE WHEN strpos(reported.words, '$') > 0 THEN (
        SELECT hit.parts[1]
        FROM regexp_matches(reported.words,
          '(?i)((?:\y(?:asking(?: price)?|priced at|price is) *:? *'
          '[$] *(?:[0-9]{1,3}(?:,[0-9]{3}){1,2}|[0-9]{3,8})(?:[.]00)?'
          '(?: +(?:firm|o[.]?b[.]?o|or best (?:reasonable )?offer))?|'
          '[$] *(?:[0-9]{1,3}(?:,[0-9]{3}){1,2}|[0-9]{3,8})(?:[.]00)?'
          ' +(?:firm|o[.]?b[.]?o|or best (?:reasonable )?offer)))'
          '\y(?![,.][0-9]| +(?:deposit|down|per month)\y)', 'g')
          WITH ORDINALITY AS hit(parts, n)
        WHERE replace(substring(hit.parts[1] FROM '[$] *([0-9,]+)'), ',', '')::numeric <> ep.ad_ask
        ORDER BY hit.n LIMIT 1
      ) END,
        substring(reported.words FROM '(?i)\y(price (?:is )?firm|firm (?:on price|price)|or best offer|o\.?b\.?o|open to offers|no offers|no haggle|(?:not |non[- ]?)?negotiable)\y')) AS terms,
      -- Preserve a literal, bounded quote. A specific unresolved repair can
      -- exclude an ad. A cosmetic or title warning alone stays on the card.
      substring(reported.words FROM '(?i)\y('
        '(?:needs?|will need)(?: *[:-] *| +)'
        '(?:(?:a|some|a few|a couple) +)?'
        '(?:(?:new|small|minor|extensive|little) +)?'
        '(?:(?:front|rear|parking) +)?'
        '(?:tires?|brakes?|brake (?:adjustment|work|pads|lines?|cable)|master cylinder|'
        'clutch|transmission|engine|motor|battery|jump|struts?|suspension bushings?|'
        'heater core(?: replaced)?|dash gauges(?: wired in)?|bed|'
        'step wells(?: (?:and|-) floor patches)?|repairs?|'
        '(?:(?:emissions|engine|body(?: and interior)?|electrical(?: and cosmetic)?) +)?'
        'work|tlc|towed|to be towed)|'
        '(?:(?:front|rear|parking) +)?(?:brakes?|brake lights?|tires?|(?:windshield )?frame|'
        'transfer case|exhaust|clutch|suspension|battery|engine|transmission|heater core)'
        '(?: are older and)? (?:will )?needs? (?:to be )?'
        '(?:attention|fixing|fixed|repair(?: or replacement)?|replaced|replacement|replacing|work)|'
        '(?:oil|coolant|fuel|fluid|transmission|(?:rear )?differential|exhaust(?: manifold)?|'
        '(?:valve cover )?gasket) leaks?|'
        'leaks? (?:a (?:bit of|little) )?(?:oil|fluids?|coolant|fuel)|'
        '(?:assume the )?(?:(?:heater )?core|radiator|transmission|strut|gasket) is leaking|'
        '(?:valve cover )?gasket seeps oil|brakes are (?:a little (?:bit )?)?soft|'
        '(?:seems to )?loses? fuel pressure|fails emissions|'
        '(?:speedometer|odometer|(?:front |rear )?gas tank) (?:just went out|'
        'stopped working|not working|doesn[''’]?t work|does not work)|'
        '(?:just |currently )removed (?:the )?intake manifold(?! and (?:replaced|reinstalled))|'
        'seat[ -]?belt (?:isn[''’]?t|is not) working(?: right now)?|wipers need re-?installation|'
        'windshield is cracked|cracked windshield|(?:leaf spring|(?:one )?leaflet) is broke(?:n)?(?: on the inside)?|'
        '(?:must|should) be (?:towed|trailered)|(?:bad|worn|slipping) (?:clutch|transmission)|'
        'hard to put in gear|clutch is worn|project (?:truck|car|vehicle)|'
        '(?:isn[''’]?t|not|no longer) (?:currently )?(?:running|driving)(?: project(?: truck| vehicle| car)?)?|'
        'running(?: and driving)? project|(?:not|isn[''’]?t) road[ -]?worthy|'
        'prone to stalling|overheats|no brakes|parts only|for parts|non[ -]?running|'
        'does not (?:drive|run|start)'
        ')\y') AS repair,
      coalesce(substring(reported.words FROM '(?i)\y(odometer (?:shows|reads) [0-9,]+ (?:miles )?\(rolled over\))'),
        substring(reported.words FROM '(?i)\y('
        'no title|salvage title|rebuilt title|bill of sale only|not currently registered|'
        '(?:after sitting )?(?:does )?smoke at start[ -]?up(?: and clears out)?|(?:slight )?idle sway'
        ')\y'),
        substring(reported.words FROM '(?i)\y('
        '(?:body(?: and interior)?|interior|paint) (?:(?:is|are) )?rough|'
        '(?:has |has some |a little )?rust (?:on|in) (?:the )?(?:body|frame|floor|rockers?|(?:front |rear )?fenders?)|'
        'has (?:some )?rust'
        ')\y'),
        substring(reported.words FROM '(?i)\y('
        '(?:very )?(?:little|minimal|some) rust(?: spots)?|rusty(?: in spots)?|'
        'tires are old(?: but in good shape)?|(?:age-related |normal )?cosmetic (?:issues|damage|wear)|'
        'seats are not in good shape|no power steering|'
        'needs? (?:new )?paint'
        ')\y')) AS caution
      OFFSET 0
    ) detail
    WHERE NOT coalesce(p_exclude_needs_work, false) OR detail.repair IS NULL
  ),
  cohort AS MATERIALIZED (
    SELECT c.model_key, count(*) AS cohort_n,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.ad_ask) AS cohort_median_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY c.days_on_market_calc) AS cohort_median_days_on_market
    FROM cand c GROUP BY c.model_key
  ),
  total AS MATERIALIZED (SELECT count(*) AS total_count FROM cand),
  -- Page first. The retained-attribute check reads the original capture,
  -- which is unnecessary for rows outside the requested page.
  page AS MATERIALIZED (
    SELECT c.* FROM cand c
    ORDER BY
      CASE WHEN p_sort = 'newest' AND c.listing_clock_source IN
        ('vehicles.listing_posted_at','marketplace_listings.listing_created_at','vehicle_events.metadata.listing_posted_at')
        THEN c.listing_started_at END DESC NULLS LAST,
      CASE WHEN p_sort = 'lowest' THEN c.ad_ask END,
      c.feed_rank_score DESC NULLS LAST, c.listing_started_at DESC NULLS LAST, c.vehicle_id
    LIMIT least(greatest(coalesce(p_limit, 100), 1), 500)
    OFFSET greatest(coalesce(p_offset, 0), 0)
  )

  SELECT
    c.vehicle_id, c.year, c.make, c.model, c."trim",
    CASE WHEN c.has_capture_text IS NULL THEN c.mileage
         WHEN meter.evidence->'value'=to_jsonb(c.mileage)
          AND meter.listed=to_jsonb(c.mileage)
          AND meter.evidence->'odometer_broken'='false'::jsonb
          AND meter.evidence->'odometer_rolled_over'='false'::jsonb
          AND note.words IS NULL THEN c.mileage END,
    c.ad_ask, c.asking_price, c.discovery_source,
    c.city, c.state, c.listing_location,
    c.latitude, c.longitude, c.place_basis,
    c.primary_image_url, c.has_photos,
    c.nuke_estimate, c.deal_score, c.deal_score_label, c.feed_rank_score,
    c.listing_started_at, c.listing_clock_source, c.days_on_market_calc,
    CASE WHEN c.classified THEN c.claim IS NOT NULL ELSE c.runs_and_drives END, (c.needs_work OR c.repair IS NOT NULL), c.needs_tires, c.parts_or_bait, c.title_issue,
    coalesce(c.has_capture_text, c.condition_text_present),
    co.cohort_n, co.cohort_median_price, co.cohort_median_days_on_market,
    (c.ad_ask - co.cohort_median_price::numeric) AS price_vs_cohort_median,
    t.total_count,
    c.price_source, c.listing_url,
    c.claim, CASE WHEN c.claim IS NOT NULL THEN c.cited_from END, c.native_id,
    c.listing_event_id, c.listing_status, c.last_recorded_at,
    CASE WHEN c.claim IS NOT NULL THEN c.driving END, c.terms, coalesce(c.repair, c.caution),
    -- Keep source labels distinct from the separate condition quote, even
    -- when the ad also describes a repair. No free-form metadata leaves here.
    array_remove(ARRAY[
      CASE WHEN meter.evidence->'odometer_broken'='true'::jsonb
            AND lower(meter.broken)='odometer broken' THEN meter.broken END,
      CASE WHEN meter.evidence->'odometer_rolled_over'='true'::jsonb
            AND lower(meter.rolled)='odometer rolled over' THEN meter.rolled END,
      note.words
    ],NULL::text) AS odometer_phrases
  FROM page c
  JOIN cohort co ON co.model_key = c.model_key
  CROSS JOIN total t
  -- report_id comes only from the public, exact-post binding above, in the
  -- same statement snapshot. An absent witness never licenses a feed value.
  LEFT JOIN LATERAL (
    SELECT public.retained_craigslist_odometer_witness(o) AS evidence,
      o.structured_data->'mileage' AS listed,
      btrim(o.extraction_metadata#>>'{raw,attributes,raw,odometer_broken}') AS broken,
      btrim(o.extraction_metadata#>>'{raw,attributes,raw,odometer_rolled_over}') AS rolled
    FROM public.vehicle_observations o
    WHERE c.report_id IS NOT NULL AND o.id=c.report_id
      AND o.vehicle_id=c.vehicle_id AND o.source_identifier=c.native_id
      AND o.source_url=c.listing_url
    LIMIT 1
  ) meter ON true
  -- The checkbox can be clear while the seller calls the reading a guess.
  -- Match a bounded, literal qualification, never a number from the prose.
  LEFT JOIN LATERAL (
    SELECT substring(c.seller_words FROM '(?i)(?:^|[\n.!?;:,*][[:space:]]*)(?:- )?(?:the )?('
        '(?:(?:total|actual|true|original) )?(?:mileage|miles) (?:is |are )?(?:unknown|not known|exempt|unverified)'
          '(?:, reads [0-9]{1,3}k on the dash)?|'
        '(?:mileage: )?TMU|'
        'odometer (?:number is a (?:pure )?guess|(?:is )?(?:broken|inaccurate)|(?:has )?(?:stopped working|rolled over)|does(?: not|n[''’]t) work)|'
        'odometer (?:reads|says|shows) (?:[0-9]{1,3}(?:, ?[0-9]{3}){1,2}|[0-9]{1,7}) (?:probably rolled over|approx(?:imately)?)'
        ')(?=$|[[:space:]]*(?:[.,!?;:\n]|$|as the car\y))') AS words
    WHERE c.report_id IS NOT NULL
    OFFSET 0
  ) note ON true
  ORDER BY
    CASE WHEN p_sort = 'newest' AND c.listing_clock_source IN
      ('vehicles.listing_posted_at','marketplace_listings.listing_created_at','vehicle_events.metadata.listing_posted_at')
      THEN c.listing_started_at END DESC NULLS LAST,
    CASE WHEN p_sort = 'lowest' THEN c.ad_ask END,
    c.feed_rank_score DESC NULLS LAST, c.listing_started_at DESC NULLS LAST, c.vehicle_id;
END
$function$;

CREATE OR REPLACE FUNCTION public.retained_listing_property_result_matches(p_source uuid, p_property uuid, p_result uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '3s'
AS $function$
-- retained_bat_sale_properties_v1
 SELECT EXISTS(SELECT FROM public.vehicle_observations p JOIN public.vehicle_observations o ON o.id=p_result
  WHERE p.id=p_source AND o.property_id=p_property AND (public.retained_description_property_matches(p,o) OR public.retained_listing_identity_matches(p,o) OR public.retained_craigslist_odometer_matches(p,o) OR public.retained_craigslist_year_matches(p,o) OR public.retained_description_year_matches(p,o) OR public.retained_description_identity_matches(p,o))) OR EXISTS(SELECT 1 FROM public.vehicle_observations o
 JOIN public.vehicle_observations p ON p.id=p_source
 JOIN public.vehicles v ON v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
  AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
 JOIN public.observation_sources s ON s.id=p.source_id AND (s.slug='bat' OR public.retained_native_listing_source(p))
 JOIN public.observation_properties r ON r.id=p_property AND r.namespace='core' AND r.deprecated_at IS NULL
 WHERE o.id=p_result AND o.id<>p.id AND o.source_observation_id=p.id AND o.property_id=r.id
 AND o.vehicle_id=p.vehicle_id AND o.source_id=p.source_id AND o.source_url=p.source_url
 AND (((p.kind='listing' OR (p.kind='sale_result' AND p.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid AND public.observation_is_public(p.kind,p.structured_data))) AND p.extraction_method='html_match') OR public.retained_native_listing_source(p)) AND p.is_superseded IS FALSE
 AND p.property_id IS NULL AND p.subject_type='vehicle' AND p.subject_id IS NULL
 AND (p.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$' OR public.retained_native_listing_source(p))
 AND p.confidence_score BETWEEN 0.6 AND 1 AND isfinite(p.ingested_at)
 AND (p.observed_at IS NULL OR isfinite(p.observed_at))
 AND o.kind='specification' AND o.is_superseded IS FALSE AND o.subject_type='vehicle' AND o.subject_id IS NULL
 AND o.extraction_method='retained_listing_property_projection_v1' AND o.observed_at=p.ingested_at
 AND o.raw_source_ref='vehicle_observations:'||p.id::text AND o.confidence_score BETWEEN 0 AND 0.6
 AND o.agent_cost_cents=0 AND o.content_hash IS NOT NULL
 AND r.property_key IN('interior_color','exterior_color','engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout') AND 'specification'=ANY(r.applies_to_kinds)
 AND o.source_identifier='retained_listing_'||r.property_key||'_v1:'||p.id::text
 AND o.structured_data->>'source_observation_id'=p.id::text
 AND o.structured_data->>'property_key'=r.property_key AND o.structured_data->>'claim_role'='listing_claim'
 AND o.structured_data->>'observed_at_basis'='source_testimony_recorded_at'
 AND o.structured_data->>'source_field'=CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
  WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END
 AND ((r.property_key IN('interior_color','exterior_color') AND o.structured_data->r.property_key=p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
  WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END)) OR
  (r.property_key IN('engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout')
   AND o.structured_data->r.property_key=public.retained_powertrain_value(r.property_key,p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
  WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END))
   AND o.structured_data->'source_value'=p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
  WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END)
   AND o.structured_data->>'normalization_version'='retained_powertrain_v1'))
 AND o.structured_data->>'projection_version'='retained_listing_'||r.property_key||'_v1'
 AND o.structured_data->>'analysis_kind'='retained_listing_property_projection'
 AND (o.structured_data->>'source_recorded_at')::timestamptz=p.ingested_at
 AND (o.structured_data->>'source_observed_at')::timestamptz IS NOT DISTINCT FROM p.observed_at
 AND o.structured_data->'source_confidence_score'=to_jsonb(p.confidence_score)
 AND o.structured_data->>'source_extraction_method'=p.extraction_method
 AND o.structured_data->>'factory_configuration_status'='unknown'
 AND o.structured_data->>'current_configuration_status'='unknown'
 AND o.structured_data->'independent_source'='false'::jsonb);
$function$;
