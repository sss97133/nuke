-- Contract: vehicle_sale_read places a recorded sale inside its nearest rung with enough like sales, reads the same
-- rank off today's window, cites the rows, and reads the lot's price remarks through phrase rules, all as anon.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------- existing owners (stubs)
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, year integer, transmission text,
                              listing_url text, discovery_url text, is_public boolean NOT NULL DEFAULT true);
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_anon_public_only ON public.vehicles FOR SELECT TO anon USING (is_public = true);
GRANT SELECT ON public.vehicles TO anon, authenticated;
CREATE TABLE public.mv_family_sales (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), brand text, family_key text, model text, year integer,
                                     source text, usd bigint, sale_date date);
CREATE TABLE public.mv_model_family_names (make_l text, model_l text, vehicles bigint, make text, family_id uuid, family text,
                                           matched text, year_start integer, year_end integer);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), event_status text,
                                    ended_at timestamptz, created_at timestamptz DEFAULT now());
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), posted_at timestamptz,
                                      is_seller boolean, bid_amount numeric, analyzed_at timestamptz, comment_text text);
CREATE TABLE public.test_price_facts (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), sold_amount numeric, sold_on date, platform text);
CREATE TABLE public.test_index (brand text, family_key text, body jsonb);
GRANT SELECT ON public.mv_family_sales, public.mv_model_family_names, public.vehicle_events, public.auction_comments,
                public.test_price_facts, public.test_index TO anon, authenticated;

CREATE FUNCTION public.classify_transmission(trans text) RETURNS text LANGUAGE sql IMMUTABLE AS $f$
  SELECT CASE WHEN trans IS NULL THEN NULL
              WHEN lower(trans) ~ '(manual|speed manual|stick|mt-|mt$)' THEN 'manual'
              WHEN lower(trans) ~ '(auto|tiptronic|dsg|dct|cvt|pdk|sequential|at-|at$|powerglide)' THEN 'automatic'
              ELSE 'other' END $f$;
CREATE FUNCTION public.vehicle_price_facts(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, sold_amount numeric, sold_on date, platform text) LANGUAGE sql STABLE AS $f$
  SELECT f.vehicle_id, f.sold_amount, f.sold_on, f.platform FROM public.test_price_facts f WHERE f.vehicle_id = ANY (p_vehicle_ids) $f$;
CREATE FUNCTION public.family_price_index_read(p_brand text, p_family_key text) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT coalesce((SELECT body FROM public.test_index WHERE brand = p_brand AND family_key = p_family_key),
                  jsonb_build_object('series', '[]'::jsonb, 'change', NULL, 'period_kind', NULL, 'fitted_at', NULL)) $f$;

\i supabase/migrations/20261204213000_vehicle_sale_read.sql
-- idempotent re-run
\i supabase/migrations/20261204213000_vehicle_sale_read.sql

-- ---------------------------------------------------------------------------------------------- fixture
-- Family "Rondo" of brand Testa. Subject: a 1965 "Rondo 327 4-Speed", manual, sold 2015-06-15 for 47,000.
CREATE FUNCTION pg_temp.add_sale(p_model text, p_year integer, p_trans text, p_usd bigint, p_date date, p_public boolean DEFAULT true)
RETURNS uuid LANGUAGE plpgsql AS $f$
DECLARE v uuid := gen_random_uuid();
BEGIN
  INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url, is_public)
    VALUES (v, 'Testa', p_model, p_year, p_trans, 'https://example.test/lot/' || v, p_public);
  INSERT INTO public.mv_family_sales VALUES (v, 'Testa', '11111111-1111-4111-8111-111111111111', p_model, p_year, 'Test House', p_usd, p_date);
  RETURN v;
END $f$;

INSERT INTO public.mv_model_family_names VALUES
  ('testa', 'rondo 327 4-speed', 1, 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo', 'rondo', 1960, NULL);
INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url) VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'Testa', 'Rondo 327 4-Speed', 1965, '4-Speed Manual', 'https://example.test/subject'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'Testa', 'Mystery', 1970, NULL, NULL);
-- a subject the caller may not read (the live fold is built from public vehicles only; this row stands for a stale one)
INSERT INTO public.vehicles (id, make, model, year, transmission, listing_url, is_public) VALUES
  ('aaaaaaaa-0000-4000-8000-000000000003', 'Testa', 'Rondo', 1965, '4-Speed Manual', NULL, false);
INSERT INTO public.mv_family_sales VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo 327 4-Speed', 1965, 'Test House', 47000, '2015-06-15'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'Testa', 'other', 'Mystery', 1970, 'Test House', 9000, '2015-06-15'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'Testa', '11111111-1111-4111-8111-111111111111', 'Rondo', 1965, 'Test House', 1000000, '2000-01-01');
INSERT INTO public.test_price_facts VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 47000, '2015-06-15', 'testhouse'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 9000, '2015-06-15', 'testhouse'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 1000000, '2000-01-01', 'testhouse');

-- then window (2012-06-15 .. 2015-06-14)
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 30000 + 2000 * g, date '2015-06-01' - 30 * g)) FROM generate_series(0, 11) g;  -- 12 plain manual: 30k..52k, 9 below 47k
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Automatic', 10000, date '2015-05-01' - 30 * g)) FROM generate_series(0, 9) g;                       -- 10 plain automatic
SELECT count(pg_temp.add_sale('Rondo SS 396', 1965, 'Four-Speed Manual', 90000, date '2015-05-01' - 30 * g)) FROM generate_series(0, 19) g;       -- 20 SS manual
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 100, '2015-01-02'));                                                           -- under the price floor
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 20000, '2010-01-01'));                                                         -- before the then window
-- now window
SELECT count(pg_temp.add_sale('Rondo', 1965, 'Four-Speed Manual', 60000, current_date - 40 * (g + 1))) FROM generate_series(0, 3) g;              -- 4 plain manual 1965 now: thin
SELECT count(pg_temp.add_sale('Rondo', 1966, 'Four-Speed Manual', 40000 + 2000 * g, current_date - 20 * (g + 1))) FROM generate_series(0, 11) g;  -- 12 plain manual 1966 now

INSERT INTO public.vehicle_events (id, vehicle_id, event_status, ended_at, created_at) VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'sold', '2015-06-15 00:00:00+00', '2020-01-01'),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'sold', '2015-06-15 20:43:07+00', '2019-01-01');
INSERT INTO public.auction_comments (id, vehicle_id, posted_at, is_seller, bid_amount, comment_text) VALUES
  ('cccccccc-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-10 12:00+00', false, NULL, 'Can''t wait to see the final price .. 40-50 ?'),
  ('cccccccc-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-15 21:00+00', false, NULL, 'Big money for a non ss 327 car'),
  ('cccccccc-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-12 12:00+00', true,  NULL, 'It is worth far more than that, @someone_else'),
  ('cccccccc-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-15 20:00+00', false, 45000, 'big money bid'),
  ('cccccccc-0000-4000-8000-000000000005', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-11 12:00+00', false, NULL, 'The 65-66 Rondos are the best looking ones'),
  ('cccccccc-0000-4000-8000-000000000006', 'aaaaaaaa-0000-4000-8000-000000000001', '2015-06-15 21:05+00', false, NULL, '@bob_51 well bought &amp; well presented'),
  ('cccccccc-0000-4000-8000-000000000007', 'aaaaaaaa-0000-4000-8000-000000000001', '2012-01-01 12:00+00', false, NULL, 'well sold, from an earlier listing');

-- ---------------------------------------------------------------------------------------------- assertions, as anon
DO $t$
DECLARE
  r jsonb; g jsonb; n integer; x numeric; skip text;
BEGIN
  SELECT value_text INTO skip FROM public.sale_read_params WHERE param_key = 'variant_skip_pattern';
  IF public.sale_read_label_variant('Rondo SS 396', 'rondo', skip) IS DISTINCT FROM 'ss' THEN RAISE EXCEPTION 'variant word: ss expected'; END IF;
  IF public.sale_read_label_variant('Rondo 4-Speed', 'rondo', skip) IS DISTINCT FROM '' THEN RAISE EXCEPTION 'variant word: gearbox word must be skipped'; END IF;
  IF public.sale_read_label_variant('Something Else', 'rondo', skip) IS NOT NULL THEN RAISE EXCEPTION 'variant word: absent phrase is unresolved'; END IF;
  IF (SELECT label FROM public.sale_read_verdict_rules WHERE pct_range @> 75::numeric) <> 'on_the_money'
     OR (SELECT label FROM public.sale_read_verdict_rules WHERE pct_range @> 75.1::numeric) <> 'over'
     OR (SELECT label FROM public.sale_read_verdict_rules WHERE pct_range @> 24.9::numeric) <> 'under'
     OR (SELECT label FROM public.sale_read_verdict_rules WHERE pct_range @> 25::numeric) <> 'on_the_money' THEN
    RAISE EXCEPTION 'verdict ranges do not cover the quartile edges';
  END IF;

  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000001');

  IF r #>> '{sale,price}' <> '47000' OR r #>> '{sale,sold_on}' <> '2015-06-15' OR r #>> '{sale,venue_slug}' <> 'testhouse'
     OR r #>> '{sale,event_id}' <> 'bbbbbbbb-0000-4000-8000-000000000002' THEN
    RAISE EXCEPTION 'sale block wrong: %', r->'sale';
  END IF;
  IF r #>> '{subject,gearbox}' <> 'manual' OR r #>> '{subject,label_variant}' <> 'plain' THEN
    RAISE EXCEPTION 'subject traits wrong: %', r->'subject';
  END IF;

  -- nearest rung decides: 12 plain manual 1965 sales, 9 below 47,000; under-floor and out-of-window rows never counted
  IF r #>> '{verdict_then,rung_key}' <> 'year_variant_gearbox' OR (r #>> '{verdict_then,n}')::int <> 12
     OR (r #>> '{verdict_then,pct}')::numeric <> 75.0 OR r #>> '{verdict_then,label}' <> 'on_the_money'
     OR r #>> '{verdict_then,rule_id}' <> 'quartile_v1_on' OR r #>> '{verdict_then,condition}' <> 'unmeasured' THEN
    RAISE EXCEPTION 'verdict wrong: %', r->'verdict_then';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year_variant';
  IF (g->>'n_before')::int <> 22 THEN RAISE EXCEPTION 'year_variant should hold 12 manual + 10 automatic plain sales: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year_gearbox';
  IF (g->>'n_before')::int <> 32 THEN RAISE EXCEPTION 'year_gearbox should hold 12 plain + 20 SS manual sales: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year';
  IF (g->>'n_before')::int <> 42 THEN RAISE EXCEPTION 'year should hold 42 sales: %', g; END IF;
  IF jsonb_array_length(r->'rungs') <> 8 OR (SELECT count(*) FROM jsonb_array_elements(r->'rungs') e WHERE (e->>'decides')::boolean) <> 1 THEN
    RAISE EXCEPTION 'every rung is returned and exactly one decides';
  END IF;

  -- worth now: the deciding rung has 4 sales now (thin), so the nearest rung with 10 now carries the rank
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'year_variant_gearbox';
  IF (g->>'eligible_now')::boolean OR (g->>'n_now')::int <> 4 OR g->>'rank_held_now' IS NOT NULL THEN
    RAISE EXCEPTION 'thin now window must not carry a figure: %', g;
  END IF;
  IF r #>> '{worth_now,mid_rung_key}' <> 'span_variant_gearbox' OR r #>> '{worth_now,method}' <> 'rank_held' THEN
    RAISE EXCEPTION 'worth_now mid rung wrong: %', r->'worth_now';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r->'rungs') e WHERE e->>'rung_key' = 'span_variant_gearbox';
  SELECT round(percentile_cont((g->>'pct_then')::numeric / 100.0) WITHIN GROUP (ORDER BY m.price)::numeric, -2) INTO x
  FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'span_variant_gearbox', 'now') m;
  IF (g->>'n_now')::int <> 16 OR (g->>'rank_held_now')::numeric IS DISTINCT FROM x OR (r #>> '{worth_now,mid}')::numeric IS DISTINCT FROM x THEN
    RAISE EXCEPTION 'rank held must equal the same percentile of the cited now rows: % vs % / %', x, g, r->'worth_now';
  END IF;
  IF NOT ((r #>> '{worth_now,low}')::numeric <= x AND x <= (r #>> '{worth_now,high}')::numeric) THEN
    RAISE EXCEPTION 'worth_now range must contain its mid: %', r->'worth_now';
  END IF;
  IF r #>> '{worth_now,index}' <> 'unbuilt' OR NOT (r->'unknowns' ? 'index') THEN RAISE EXCEPTION 'no index series: index must be unbuilt'; END IF;

  -- cited rows: the then window of the deciding rung is exactly its 12 sales, none private
  SELECT count(*) INTO n FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'year_variant_gearbox', 'then');
  IF n <> 12 THEN RAISE EXCEPTION 'members(then) should cite 12 rows, got %', n; END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'year_variant_gearbox', 'then') m
             WHERE m.price < 500 OR m.page IS NULL OR m.sold_on < date '2012-06-15') THEN
    RAISE EXCEPTION 'members cite an under-floor, out-of-window or pageless row';
  END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000001', 'year_variant_gearbox', 'sideways')) THEN
    RAISE EXCEPTION 'an unknown window cites nothing';
  END IF;

  -- remarks: guess before close, remark after close, seller claim flagged, bids and cue-less ranges out, handles scrubbed
  IF (r #>> '{remarks,n_comments}')::int <> 5 OR (r #>> '{remarks,n_bids}')::int <> 1 OR r #>> '{remarks,method}' <> 'phrase_rule' THEN
    RAISE EXCEPTION 'remark counts wrong: %', r->'remarks';
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000001';
  IF g->>'kind' <> 'guess' OR (g->>'low')::numeric <> 40000 OR (g->>'high')::numeric <> 50000 OR g->>'stance' <> 'fair' OR (g->>'after_close')::boolean THEN
    RAISE EXCEPTION 'guess item wrong: %', g;
  END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000002';
  IF g->>'kind' <> 'remark' OR g->>'stance' <> 'high' OR NOT (g->>'after_close')::boolean THEN RAISE EXCEPTION 'post-close remark wrong: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000003';
  IF NOT (g->>'is_seller')::boolean OR g->>'stance' <> 'low' OR g->>'excerpt' LIKE '%someone_else%' THEN RAISE EXCEPTION 'seller claim wrong: %', g; END IF;
  SELECT e INTO g FROM jsonb_array_elements(r #> '{remarks,items}') e WHERE e->>'comment_id' = 'cccccccc-0000-4000-8000-000000000006';
  IF g->>'stance' <> 'low' OR g->>'excerpt' LIKE '%bob_51%' OR g->>'excerpt' LIKE '%&amp;%' THEN RAISE EXCEPTION 'handle scrub or stance wrong: %', g; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(r #> '{remarks,items}') e
             WHERE e->>'comment_id' IN ('cccccccc-0000-4000-8000-000000000004', 'cccccccc-0000-4000-8000-000000000005', 'cccccccc-0000-4000-8000-000000000007')) THEN
    RAISE EXCEPTION 'a bid, a cue-less number range or an out-of-window comment became a remark: %', r #> '{remarks,items}';
  END IF;
  IF (r #> '{remarks,stance_counts}') <> '{"fair": 1, "high": 1, "low": 1}'::jsonb THEN
    RAISE EXCEPTION 'stance counts leave the seller out: %', r #> '{remarks,stance_counts}';
  END IF;

  -- honest unknowns
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000002');
  IF r #>> '{verdict_then,label}' <> 'unknown' OR NOT (r->'unknowns' ? 'family') OR r #>> '{sale,price}' <> '9000' OR r->'worth_now'->>'mid' IS NOT NULL THEN
    RAISE EXCEPTION 'a sale outside every named family is unknown, with its sale kept: %', r;
  END IF;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000003');
  IF r #>> '{verdict_then,label}' <> 'unknown' OR NOT (r->'unknowns' ? 'family') OR jsonb_array_length(r->'rungs') <> 0
     OR EXISTS (SELECT 1 FROM public.vehicle_sale_read_members('aaaaaaaa-0000-4000-8000-000000000003', 'family', 'now')) THEN
    RAISE EXCEPTION 'a subject the caller cannot read gets no ladder and no cited rows: %', r;
  END IF;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-00000000ffff');
  IF r #>> '{verdict_then,label}' <> 'unknown' OR NOT (r->'unknowns' ? 'sale') THEN RAISE EXCEPTION 'no sale: unknown expected: %', r; END IF;
  RESET ROLE;

  -- a fitted index that spans the sale and today is reported, and carries the sale
  INSERT INTO public.test_index VALUES ('Testa', '11111111-1111-4111-8111-111111111111', jsonb_build_object(
    'period_kind', 'quarter', 'fitted_at', now(),
    'change', jsonb_build_object('method', 'hedonic_v1', 'change_12m', 0.05, 'lo', 0.01, 'hi', 0.09, 'verdict', 'up', 'pairs', 7),
    'series', jsonb_build_array(jsonb_build_object('period_start', '2015-04-01', 'index_usd', 20000),
                                jsonb_build_object('period_start', date_trunc('quarter', now())::date, 'index_usd', 30000))));
  SET LOCAL ROLE anon;
  r := public.vehicle_sale_read('aaaaaaaa-0000-4000-8000-000000000001');
  IF r #>> '{worth_now,index}' <> 'fitted' OR (r #>> '{worth_now,index_detail,index_carried}')::numeric <> 70500
     OR (r #>> '{worth_now,index_detail,repeat_sale_pairs}')::int <> 7 OR (r->'unknowns' ? 'index') THEN
    RAISE EXCEPTION 'fitted index not reported: %', r->'worth_now';
  END IF;
  RESET ROLE;
END
$t$;
SELECT 'ok' AS vehicle_sale_read;
