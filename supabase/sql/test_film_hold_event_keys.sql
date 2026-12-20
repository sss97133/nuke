-- Synthetic read-only fixtures. No copies of live statements.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_events') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database';
  END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Failed %',label; END IF;
END $$;
CREATE VIEW reported_spend_statements AS
  SELECT md5('statement-'||i)::uuid id, md5('vehicle-'||i)::uuid vehicle_id,
         CASE WHEN i=5 THEN gen_random_uuid() END superseded_by
    FROM generate_series(1,5) i;
CREATE VIEW vehicle_events AS SELECT md5('event-'||i)::uuid id FROM (VALUES (1),(3)) t(i);
CREATE VIEW auction_events AS SELECT md5('event-2')::uuid id;
CREATE FUNCTION vehicle_hold(uuid)
RETURNS TABLE(statement_id uuid, sell_event_id uuid, counterfactual_usd numeric, hold_cents numeric, unmeasured_reason text)
LANGUAGE sql STABLE AS $$
  SELECT md5('statement-'||i)::uuid,md5('event-'||i)::uuid,100::numeric,NULL::numeric,'spend_not_a_total'::text
    FROM generate_series(1,5) i WHERE md5('vehicle-'||i)::uuid=$1
$$;
CREATE FUNCTION film_lot_row_rule(text,text,text) RETURNS TABLE(rule text)
LANGUAGE sql STABLE AS $$
  SELECT 'figure_not_sale'::text WHERE $3=md5('event-3')::uuid::text
$$;
\ir ../migrations/20261220153400_film_hold_event_keys.sql
-- The two indexed predicates are the regression. A test of return values alone passes on the scan.
SELECT pg_temp.ok('both event keys remain UUIDs',
  regexp_count(prosrc, 'e[.]id = h[.]sell_event_id')=2 AND prosrc NOT LIKE '%e.id::text%')
FROM pg_proc WHERE oid='public.film_hold_figure_rule(uuid,text,text)'::regprocedure;
WITH cases(i, col, supplied, expected) AS (VALUES
 (1,'hammer_price',md5('event-1')::uuid::text,NULL::text),
 (2,'hammer_price',md5('event-2')::uuid::text,NULL),
 (2,'winning_bid',md5('event-2')::uuid::text,NULL),
 (1,'winning_bid',md5('event-1')::uuid::text,'figure_row_unresolved'),
 (3,'hammer_price',md5('event-3')::uuid::text,'figure_not_sale'),
 (4,'hammer_price',md5('event-4')::uuid::text,'figure_row_unresolved'),
 (5,'hammer_price',md5('event-5')::uuid::text,'hold_row_missing'),
 (1,'hammer_price',md5('event-2')::uuid::text,'hold_not_sell_event'),
 (1,'hammer_price',upper(md5('event-1')::uuid::text),'hold_not_sell_event'),
 (1,'hammer_price','bad-id','hold_not_sell_event'),
 (1,'hammer_price',NULL,'hold_not_sell_event'),
 (1,'counterfactual_usd',md5('statement-1')::uuid::text,NULL),
 (1,'hold_cents',md5('statement-1')::uuid::text,'spend_not_a_total')
)
SELECT pg_temp.ok(concat(i, ' ',col,' ',supplied),
 public.film_hold_figure_rule(md5('statement-'||i)::uuid,col,supplied) IS NOT DISTINCT FROM expected)
FROM cases;
