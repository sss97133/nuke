-- Restrict broad private-seller reads to candidate IDs before inspecting
-- the live cards. 72 h and 720 h are the public browser and phone requests.
-- This adds a necessary condition only. All #4902 proofs and RLS still apply.
-- Test: supabase/sql/test_classified_private_seller_scope.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name, least(nullif(setting::int, 0),
       CASE name WHEN 'lock_timeout' THEN 350 ELSE 4000 END)::text, true)
FROM pg_settings WHERE name IN ('lock_timeout', 'statement_timeout');

DO $patch$
DECLARE
  target constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  prior constant text := '36e5f95b0d7ebf4e2a28dc341fd5715a';
  expected constant text := '036ecc8bfc25dff1772510db0ac8b9dc';
  definition text := pg_get_functiondef(target);
BEGIN
  IF md5(definition) = expected THEN RETURN; END IF;
  IF md5(definition) IS DISTINCT FROM prior THEN
    RAISE EXCEPTION 'Reconcile changed classified_ask_finds definition (%)', md5(definition);
  END IF;
  EXECUTE replace(definition, $before$
        AND (NOT p_ebay_private OR (f.source_platform='ebay_motors' AND EXISTS (
$before$, $after$
        -- On broad seller-only reads, drive the ask PK from the caller's
        -- visible claims. The same snapshot must still pass every item,
        -- observation and card check below. Keep narrow and price plans.
        AND (NOT p_ebay_private OR p_low_ask OR v_hours < 72 OR f.vehicle_id = ANY (ARRAY(
          SELECT s.vehicle_id FROM public.vehicle_card_claims s
          WHERE s.seller_type='private seller'
        )))
        AND (NOT p_ebay_private OR (f.source_platform='ebay_motors' AND EXISTS (
$after$);
  IF md5(pg_get_functiondef(target)) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected classified_ask_finds result';
  END IF;
END
$patch$;
COMMIT;
