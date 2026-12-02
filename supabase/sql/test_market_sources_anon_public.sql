-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_market_sources_anon_public -f this-file.sql
-- Contract for 20261201124500_market_sources_read_anon_public.sql, on top of the cohort contract's synthetic board
-- (test_market_sources_cohorts.sql). Synthetic rows only; never production.
--   * the migration applies twice;
--   * a caller with no user JWT (SET ROLE anon, no request.jwt.claims.sub) does not receive owner_private rows,
--     the Owner's private data species group, the capture-channels footnote, or those sources' landing keys;
--     public venues (auctions, dealers, classifieds, private-seller cohorts, and the rest of the allowlist) stay;
--   * a signed-in JWT still reads the full unfiltered board, including the owner source and the footnote;
--   * market_sources_read_all() and market_sources_public_board() are not executable by anon or authenticated;
--   * market_sources_read() keeps EXECUTE for anon, authenticated and service_role, remains a definer with a
--     pinned search_path, and PUBLIC still cannot run it.
\ir test_market_sources_cohorts.sql

\ir ../migrations/20261201124500_market_sources_read_anon_public.sql
\ir ../migrations/20261201124500_market_sources_read_anon_public.sql

SELECT set_config('request.jwt.claim.sub', '', false);
SELECT set_config('request.jwt.claims', '', false);

SET ROLE anon;
DO $$
DECLARE b jsonb := public.market_sources_read();
  cols jsonb := b -> 'columns';
  sp int;
  names text;
BEGIN
  SELECT i - 1 INTO sp FROM jsonb_array_elements_text(cols) WITH ORDINALITY c(n, i) WHERE n = 'species';
  PERFORM pg_temp.ok('anon without a user JWT does not receive owner_private rows',
    NOT EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'rows') x WHERE x ->> sp = 'owner_private')
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'rows') x WHERE x ->> 0 = 'iphoto'));
  PERFORM pg_temp.ok('anon does not receive the owner species group or the capture-channels footnote',
    NOT EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'species_groups') g WHERE g ->> 'species' = 'owner_private')
    AND (b -> 'not_ranked' -> 'capture channels') IS NULL
    AND (b -> 'not_ranked' -> 'owner_private') IS NULL);
  names := b::text;
  PERFORM pg_temp.ok('anon payload names no private capture channel',
    names NOT ILIKE '%iphoto%' AND names NOT ILIKE '%iMessage%' AND names NOT ILIKE '%Apple Photos%'
    AND names NOT ILIKE '%Claude Extension%' AND names NOT ILIKE '%K5 Owner Email%'
    AND names NOT ILIKE '%Owner''s private data%');
  PERFORM pg_temp.ok('anon still sees public venues, including private-seller cohorts',
    EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'rows') x WHERE x ->> 0 = 'bat')
    AND EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'rows') x WHERE x ->> 0 = 'streetside-classics')
    AND EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'rows') x WHERE x ->> 0 = 'bat-sellers-1')
    AND (SELECT array_agg(g ->> 'species' ORDER BY o)
         FROM jsonb_array_elements(b -> 'species_groups') WITH ORDINALITY x(g, o))
      @> ARRAY['timed_auction', 'dealer', 'aggregator', 'private_seller']);
  PERFORM pg_temp.ok('anon landing.sources does not name the owner source',
    (b -> 'landing' -> 'sources' -> 'iphoto') IS NULL
    AND (b -> 'landing' -> 'sources' -> 'bat') IS NOT NULL);
END $$;
SELECT pg_temp.fails('anon cannot call the unfiltered body', $s$SELECT public.market_sources_read_all()$s$);
SELECT pg_temp.fails('anon cannot call the filter helper as an RPC', $s$SELECT public.market_sources_public_board('{}'::jsonb)$s$);
RESET ROLE;

SET ROLE authenticated;
SELECT set_config('request.jwt.claims',
  jsonb_build_object('sub', '00000000-0000-0000-0000-000000000001', 'role', 'authenticated')::text, false);
DO $$
DECLARE b jsonb := public.market_sources_read();
  cols jsonb := b -> 'columns';
  sp int; ch int; held int;
  r jsonb;
BEGIN
  SELECT i - 1 INTO sp FROM jsonb_array_elements_text(cols) WITH ORDINALITY c(n, i) WHERE n = 'species';
  SELECT i - 1 INTO ch FROM jsonb_array_elements_text(cols) WITH ORDINALITY c(n, i) WHERE n = 'counts_as_held';
  SELECT i - 1 INTO held FROM jsonb_array_elements_text(cols) WITH ORDINALITY c(n, i) WHERE n = 'held_lots';
  SELECT x INTO r FROM jsonb_array_elements(b -> 'rows') x WHERE x ->> 0 = 'iphoto';
  PERFORM pg_temp.ok('a signed-in JWT still reads the owner source and the capture-channels footnote',
    r ->> sp = 'owner_private' AND (r ->> held)::int = 2 AND r -> ch = 'false'::jsonb
    AND (SELECT g ->> 'label' = 'Owner''s private data'
         FROM jsonb_array_elements(b -> 'species_groups') g WHERE g ->> 'species' = 'owner_private')
    AND b -> 'not_ranked' = '{"capture channels": 1}'::jsonb);
END $$;
SELECT pg_temp.fails('authenticated cannot call the unfiltered body directly', $s$SELECT public.market_sources_read_all()$s$);
RESET ROLE;
SELECT set_config('request.jwt.claims', '', false);

SELECT pg_temp.ok('the public reader is still a definer with a pinned search_path that PUBLIC cannot run',
  (SELECT prosecdef AND proconfig @> ARRAY['search_path=public, pg_temp'] FROM pg_proc
   WHERE proname = 'market_sources_read' AND pg_get_function_identity_arguments(oid) = '')
  AND NOT has_function_privilege('public', 'public.market_sources_read()', 'execute')
  AND has_function_privilege('anon', 'public.market_sources_read()', 'execute')
  AND has_function_privilege('authenticated', 'public.market_sources_read()', 'execute')
  AND has_function_privilege('service_role', 'public.market_sources_read()', 'execute'));
SELECT pg_temp.ok('the unfiltered body and the filter helper are not public RPCs',
  NOT has_function_privilege('anon', 'public.market_sources_read_all()', 'execute')
  AND NOT has_function_privilege('authenticated', 'public.market_sources_read_all()', 'execute')
  AND has_function_privilege('service_role', 'public.market_sources_read_all()', 'execute')
  AND NOT has_function_privilege('anon', 'public.market_sources_public_board(jsonb)', 'execute')
  AND NOT has_function_privilege('authenticated', 'public.market_sources_public_board(jsonb)', 'execute'));
