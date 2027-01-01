-- Disposable PG17: scripts/ci/run-db-contracts.sh test_price_facts_ad_sections.sql
-- Proves 20270101174341 on the real text of vehicle_price_facts: with its ad sections in vehicle_price_ad_quotes() it gives the rows it gave
-- before, for cars each section speaks for; a car without an asking price does not reach them; permissions and the undo.
\set ON_ERROR_STOP on
\ir test_a_live_ad_states_the_ask.sql
\ir ../migrations/20261231235958_a_live_ad_states_the_ask.sql
SELECT replace(pg_get_functiondef('public.vehicle_price_facts(uuid[])'::regprocedure), 'FUNCTION public.vehicle_price_facts(', 'FUNCTION public.price_facts_before(') AS d \gset
:d;
SELECT md5(prosrc) AS before_md5 FROM pg_proc WHERE oid = 'public.vehicle_price_facts(uuid[])'::regprocedure \gset
\ir ../migrations/20270101174341_price_facts_read_ad_sections_on_demand.sql
\ir ../migrations/20270101174341_price_facts_read_ad_sections_on_demand.sql

CREATE FUNCTION pg_temp.same(p_what text, p_section text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE ids uuid[] := ARRAY(SELECT id FROM public.vehicles); n int; q record;
BEGIN
  SELECT count(*) INTO n FROM public.vehicle_price_facts(ids);
  ASSERT n > 0, p_what || ': no rows';
  ASSERT NOT EXISTS ((SELECT * FROM public.price_facts_before(ids) EXCEPT ALL SELECT * FROM public.vehicle_price_facts(ids))
    UNION ALL (SELECT * FROM public.vehicle_price_facts(ids) EXCEPT ALL SELECT * FROM public.price_facts_before(ids))), p_what || ': the rows differ';
  IF p_section IS NOT NULL THEN
    SELECT a.* INTO q FROM public.vehicles v, LATERAL public.vehicle_price_ad_quotes(v.id, NULL, v.listing_url, coalesce(v.sale_price_usd, v.sale_price)) a
     WHERE v.id = md5('car:card')::uuid;
    ASSERT to_jsonb(q) ->> p_section IS NOT NULL, p_what || ': the section says nothing: ' || to_jsonb(q)::text;
  END IF;
END $$;

BEGIN;
SELECT pg_temp.same('as the last contract left it', NULL);
DO $$
DECLARE fb boolean;
BEGIN
  FOREACH fb IN ARRAY ARRAY[false, true] LOOP
    PERFORM fixture_apply(card_fixture(fb));       PERFORM pg_temp.same('a later visit', 'revisit_amount');
    PERFORM fixture_apply(opening_fixture(fb));    PERFORM pg_temp.same('the opening price', 'opening_recorded_at');
  END LOOP;
  PERFORM fixture_apply(previous_item_fixture());  PERFORM pg_temp.same('an earlier eBay item', 'previous_item_active');
  PERFORM fixture_apply(equal_card(true));         PERFORM pg_temp.same('a Craigslist card', NULL);
END $$;
ROLLBACK;

DO $$ BEGIN
  ASSERT has_function_privilege('anon', 'public.vehicle_price_ad_quotes(uuid,text,text,numeric)', 'EXECUTE'), 'a visitor reads prices through it';
  ASSERT NOT (SELECT prosecdef FROM pg_proc WHERE proname = 'vehicle_price_ad_quotes'), 'under the visitor''s own row policies';
  ASSERT pg_get_functiondef('public.vehicle_price_facts(uuid[])'::regprocedure) ~ 'WHERE v\.asking_price IS NOT NULL\) ad', 'a car without an asking price does not reach it';
END $$;
DROP FUNCTION public.price_facts_before(uuid[]);
\ir ../rollbacks/20270101174341_price_facts_read_ad_sections_on_demand_down.sql
SELECT (md5(prosrc) = :'before_md5') AND to_regprocedure('public.vehicle_price_ad_quotes(uuid,text,text,numeric)') IS NULL AS undone
  FROM pg_proc WHERE oid = 'public.vehicle_price_facts(uuid[])'::regprocedure \gset
\if :undone
\else
  \warn 'the undo did not restore the text'
  SELECT 1/0;
\endif
