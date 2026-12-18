-- Synthetic values on disposable PG17 only.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database required'; END IF;
END $$;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE FUNCTION fixture_id(i int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5(i::text)::uuid $$;
CREATE VIEW vehicle_events AS SELECT fixture_id(i) id, fixture_id(9) vehicle_id,
 'https://example.org/lot/'||i||'/?view=brief' source_url, d::timestamptz sold_at,
 null::uuid duplicate_of_event_id, null::text[] source_suspect
 FROM (VALUES (1,'2021-10-10'),(2,'2022-03-31'),(5,'2022-03-31'),(3,'2022-06-30'),(4,'2022-12-01')) v(i,d);
CREATE VIEW mv_source_episodes AS SELECT id event_id,vehicle_id,
 (CASE id WHEN fixture_id(2) THEN 26750 WHEN fixture_id(5) THEN 26750 WHEN fixture_id(3) THEN 26000 ELSE 20000 END)::numeric sold_price,
 CASE WHEN id<>fixture_id(3) THEN sold_at END happened_at,'sold'::text status FROM vehicle_events;
CREATE VIEW auction_events AS SELECT fixture_id(13) duplicate_of, fixture_id(12) id,fixture_id(9) vehicle_id,
 -- Same price and day as 2. The larger UUID loses DISTINCT ON.
 'https://example.org/lot/5'::text canonical_listing_url;
CREATE VIEW auction_events_canonical AS SELECT * FROM auction_events WHERE duplicate_of IS NULL;
CREATE VIEW ownership_fold_flags AS SELECT fixture_id(v) vehicle_id, fixture_id(12) auction_event_id, reason,
 CASE WHEN current_setting('fixture.resolved',true)='yes' AND reason='relist_same_seller' AND v=9 THEN now() END resolved_at
 FROM (VALUES (9,'relist_same_seller'),(9,'relist_same_seller'),(9,'same_clock'),(8,'relist_same_seller')) f(v,reason);
CREATE FUNCTION canonical_listing_url(u text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
 SELECT regexp_replace(regexp_replace(lower(split_part(split_part(btrim(u), '#', 1), '?', 1)),
                   '^https?://(www\.)?', 'https://'), '/+$', '')
$$;
CREATE VIEW reported_spend_statements AS SELECT fixture_id(99) id, fixture_id(9) vehicle_id,
 fixture_id(2) since_event_id,fixture_id(3) sell_event_id,null::uuid superseded_by,'vehicle'::text spend_scope,
 3000::numeric low_usd,'reported'::text statement_kind,'listing'::text witness_class;
CREATE VIEW mv_family_sales AS SELECT fixture_id(9) vehicle_id,'A'::text brand,'B'::text family_key,'2022-06-30'::date sale_date;
CREATE VIEW family_price_index AS SELECT 'A'::text brand,'B'::text family_key,'month'::text period_kind,
 d::date period_start,100::numeric index_usd,20 n,90::numeric lo_usd,110::numeric hi_usd
 FROM (VALUES ('2022-03-01'),('2022-06-01')) v(d);
\if :{?hold_migration}
\i :hold_migration
\else
-- Standalone signature and prior clock. The full integration runs with -v hold_migration=...
CREATE FUNCTION vehicle_hold(uuid) RETURNS integer LANGUAGE sql AS $$ SELECT 1 $$;
CREATE FUNCTION vehicle_resale_spans(p_vehicle_id uuid)
RETURNS TABLE(vehicle_id uuid,buy_event_id uuid,sell_event_id uuid,buy_usd numeric,sell_usd numeric,
 bought_on date,sold_on date,days_held integer,usable boolean,unusable_reason text)
LANGUAGE sql AS $$
 SELECT e.vehicle_id, e.event_id, e.event_id, e.sold_price, e.sold_price,
 coalesce(e.happened_at, ve.sold_at)::date, ve.sold_at::date, 0, false, null::text
 FROM mv_source_episodes e JOIN vehicle_events ve ON ve.id=e.event_id WHERE false
$$;
\endif
REVOKE ALL ON FUNCTION vehicle_resale_spans(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION vehicle_resale_spans(uuid) TO service_role;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO service_role;
\ir ../migrations/20261218023423_resale_exclude_relisted_lots.sql
\ir ../migrations/20261218023423_resale_exclude_relisted_lots.sql
SET ROLE service_role;
DO $$ DECLARE v uuid := fixture_id(9); BEGIN
 IF (SELECT count(*) FROM vehicle_resale_spans(v)) <> 3 OR
    (SELECT count(*) FROM vehicle_resale_spans(v) WHERE NOT usable AND unusable_reason='relist_same_seller') <> 2 OR
    NOT EXISTS (SELECT FROM vehicle_resale_spans(v) WHERE buy_event_id=fixture_id(3) AND sell_event_id=fixture_id(4) AND usable) OR
    NOT EXISTS (SELECT FROM vehicle_resale_spans(v) WHERE days_held=91 AND buy_usd=26750 AND sell_usd=26000 AND NOT usable)
 THEN RAISE EXCEPTION 'must reject both adjacent pairs without bridging or losing a hammer'; END IF;
 IF has_function_privilege('anon','vehicle_resale_spans(uuid)','execute') OR
    has_function_privilege('authenticated','vehicle_resale_spans(uuid)','execute')
 THEN RAISE EXCEPTION 'reader access widened'; END IF;
END $$;
\if :{?hold_migration}
DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM vehicle_hold(fixture_id(9)) WHERE unmeasured_reason='no_usable_span'
   AND hold_cents IS NULL AND counterfactual_usd IS NULL) THEN RAISE EXCEPTION 'false investment return'; END IF;
END $$;
\endif
SET fixture.resolved = 'yes';
DO $$ BEGIN
 IF (SELECT count(*) FROM vehicle_resale_spans(fixture_id(9)) WHERE usable) <> 3
 THEN RAISE EXCEPTION 'resolved, unrelated or cross-vehicle flags suppressed valid spans'; END IF;
END $$;
\if :{?hold_migration}
DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM vehicle_hold(fixture_id(9)) WHERE unmeasured_reason IS NULL AND hold_cents=-25)
 THEN RAISE EXCEPTION 'resolved flag must restore the ordinary calculation'; END IF;
END $$;
\endif
RESET ROLE;
