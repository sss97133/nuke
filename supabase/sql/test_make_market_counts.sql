-- Reuse the pre-migration readers and synthetic vehicles from the previous popup contract.
\set ON_ERROR_STOP on
\ir test_classified_model_population.sql
\ir ../migrations/20261228150557_classified_model_population.sql

CREATE TABLE public.fixture_make_names (display_name text, visible boolean);
INSERT INTO public.fixture_make_names VALUES
  ('Example',true), ('Example',true), ('Separate',true), ('Co.',true), ('Small',true),
  ('Held',false), ('Inverted',true), ('Backwards',true), ('Undated',true), ('Tomorrow',true);
ALTER TABLE public.fixture_make_names ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_names ON public.fixture_make_names FOR SELECT USING (visible);
CREATE VIEW public.canonical_makes WITH (security_invoker=true) AS SELECT display_name FROM public.fixture_make_names;
CREATE VIEW public.mv_brand_market AS
  SELECT * FROM (VALUES
    ('Example', 1201::bigint, 1351::bigint, 2004::bigint, '2026-01-08 10:17+00'::timestamptz),
    ('Separate', 5, 5, 5, '2026-01-07'),
    ('Co.', 6, 8, 10, '2026-01-06'),
    ('Raw', 250, 350, 390, '2026-01-05'),
    ('Held', 7, 9, 15, '2026-01-04'),
    ('Small', 4, 9, 15, '2026-01-03'),
    ('Inverted', 13, 12, 14, '2026-01-02'),
    ('Backwards', 10, 13, 12, '2026-01-02'),
    ('Undated', 7, 7, 7, NULL),
    ('Tomorrow', 7, 7, 7, now()+interval '1 day')
  ) AS m(name,sold,sold_any,offered,as_of);
GRANT SELECT ON public.fixture_make_names, public.canonical_makes, public.mv_brand_market TO anon,authenticated;
CREATE TEMP TABLE saved_make AS
  SELECT p.oid AS fn, to_jsonb(p) AS settings FROM pg_proc p WHERE oid='public.popup_make_intel(text)'::regprocedure;
SET ROLE anon;
SELECT public.expect(NOT (public.popup_make_intel('Example') ? 'market_outcomes'), 'prior response has no map counts');
RESET ROLE;

\ir ../migrations/20261230024400_make_market_counts.sql
\ir ../migrations/20261230024400_make_market_counts.sql
SELECT public.expect(to_jsonb(p)-'prosrc' = s.settings-'prosrc','same invoker, permissions and time limit')
  FROM saved_make s JOIN pg_proc p ON p.oid=s.fn;
SET ROLE anon;
DO $check$
DECLARE
  response jsonb := public.popup_make_intel('Example');
  m jsonb := response->'market_outcomes';
  label text;
BEGIN
  PERFORM public.expect(m @> '{"name":"Example","priced":1201,"sold":1351,"outcomes":2004}'
    AND (m->>'as_of')::timestamptz='2026-01-08 10:17+00'::timestamptz, 'one exact public group, its date and all counts');
  PERFORM public.expect(response @> '{"total":8500,"for_sale":45,"top_models":[],"price_scatter":[],"sources":[]}'
    AND response ?& ARRAY['live_now','recent_sales']
    AND (response->>'price_sampled_at')::timestamptz='2026-12-22 20:17+00'::timestamptz
    AND (response->>'counted_at')::timestamptz='2026-12-22 20:17+00'::timestamptz, 'the stored sample and counts remain separate');
  PERFORM public.expect(public.popup_make_intel('Separate')->'market_outcomes' @>
    '{"priced":5,"sold":5,"outcomes":5}', 'the map has an independent population even without stored popup stats');
  PERFORM public.expect(public.popup_make_intel('Co.')->'market_outcomes' @>
    '{"name":"Co.","priced":6}', 'exact punctuation');
  PERFORM public.expect(public.popup_make_intel('Separate')->'price_sampled_at'='null'::jsonb,
    'a missing sample cannot inherit either other date');
  FOREACH label IN ARRAY ARRAY['Raw','Held','Co','CO.','Example ','Small','Inverted','Backwards','Undated','Tomorrow',NULL] LOOP
    PERFORM public.expect(public.popup_make_intel(label)->'market_outcomes'='null'::jsonb,
      'exclude unreadable, guessed, incomplete or ineligible group ' || coalesce(label,'(null)'));
  END LOOP;
END
$check$;
RESET ROLE;
SET ROLE authenticated;
SELECT public.expect(public.popup_make_intel('Example')#>>'{market_outcomes,priced}'='1201'
  AND public.popup_make_intel('Held')->'market_outcomes'='null'::jsonb, 'signed-in visibility');
RESET ROLE;
\ir ../rollbacks/20261230024400_make_market_counts_down.sql
\ir ../rollbacks/20261230024400_make_market_counts_down.sql
SELECT public.expect(bool_and(to_jsonb(p)=s.settings) AND count(*)=1, 'reader restored exactly')
  FROM saved_make s JOIN pg_proc p ON p.oid=s.fn;
