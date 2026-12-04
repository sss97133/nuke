-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_listing_url_ids -f this-file.sql
-- Contract for 20261204211700_listing_url_vehicle_ids_craigslist_post.sql. Synthetic rows only; never production.
--   * craigslist_post_id reads the post id from any regional post page (sub-area, category, slug, query, fragment,
--     www, trailing slash), and nothing from a share link, a search page or another host;
--   * listing_url_vehicle_ids resolves a pasted link by listing_url / discovery_url (typed or canonical), by the
--     Craigslist post id an episode carries (source_listing_id or regional source_url) under any region and slug,
--     and by the share link an episode holds; a card-only episode and an unknown post id resolve nothing;
--   * a listing_url match ranks before a post-id match; the post-id lookup uses the partial expression index;
--   * EXECUTE is service_role only; the migration applies twice.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '120s';
SET lock_timeout = '3s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

-- Live body, pg_get_functiondef 2026-12-04.
CREATE FUNCTION public.canonical_listing_url(u text) RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE
  SET search_path TO 'pg_catalog' AS $function$
  select case when u is null or btrim(u) = '' then null else
    regexp_replace(regexp_replace(lower(split_part(split_part(btrim(u), '#', 1), '?', 1)),
                   '^https?://(www\.)?', 'https://'), '/+$', '') end
$function$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, listing_url text, discovery_url text, is_public boolean DEFAULT true,
  deleted_at timestamptz);
CREATE INDEX idx_vehicles_listing_url ON public.vehicles (listing_url);
CREATE UNIQUE INDEX vehicles_discovery_url_unique ON public.vehicles (discovery_url) WHERE discovery_url IS NOT NULL;
CREATE TABLE public.vehicle_events (id bigserial PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), source_platform text,
  source_listing_id text, source_url text);
CREATE INDEX idx_vehicle_events_source_url ON public.vehicle_events (source_url);
GRANT SELECT ON public.vehicles, public.vehicle_events TO anon, authenticated, service_role;

-- a: detail ingest (post id in source_listing_id, share link stored); b: regional source_url only;
-- c: search card only; d: a BaT car; e: regional discovery_url only, no episode; f: duplicate of a's post.
INSERT INTO public.vehicles (id, listing_url, discovery_url) VALUES
  ('00000000-0000-4000-8000-00000000000a', 'https://craigslist.org/view/d/las-vegas-1972-chevy-k10/tokenAAAAAAA', NULL),
  ('00000000-0000-4000-8000-00000000000b', NULL, 'https://denver.craigslist.org/ctd/d/denver-1985-ford-f250/7812345678.html'),
  ('00000000-0000-4000-8000-00000000000c', NULL, NULL),
  ('00000000-0000-4000-8000-00000000000d', 'https://bringatrailer.com/listing/1973-porsche-911', NULL),
  ('00000000-0000-4000-8000-00000000000e', NULL, 'https://tucson.craigslist.org/cto/d/tucson-1966-mustang/7700000001.html'),
  ('00000000-0000-4000-8000-00000000000f', 'https://craigslist.org/view/d/las-vegas-1972-chevy-k10/tokenFFFFFFF', NULL);
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_listing_id, source_url) VALUES
  ('00000000-0000-4000-8000-00000000000a', 'craigslist', '8010914250', 'https://www.craigslist.org/view/d/las-vegas-1972-chevy-k10/tokenAAAAAAA'),
  ('00000000-0000-4000-8000-00000000000b', 'craigslist', NULL, 'https://denver.craigslist.org/ctd/d/denver-1985-ford-f250/7812345678.html'),
  ('00000000-0000-4000-8000-00000000000c', 'craigslist', 'card:cardCCCCCCCC', 'https://www.craigslist.org/view/d/cerritos-2020-silverado/cardCCCCCCCC'),
  ('00000000-0000-4000-8000-00000000000d', 'bat', '8010914250', 'https://bringatrailer.com/listing/1973-porsche-911'),
  ('00000000-0000-4000-8000-00000000000f', 'craigslist', '8010914250', 'https://www.craigslist.org/view/d/las-vegas-1972-chevy-k10/tokenFFFFFFF');
-- filler so the planner has a table to choose an index over
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_listing_id, source_url)
SELECT NULL::uuid, (ARRAY['bat', 'craigslist', 'cars_and_bids'])[1 + g % 3], (7000000000 + g)::text,
       'https://example.invalid/' || g FROM generate_series(1, 20000) g;
ANALYZE public.vehicle_events;

\ir ../migrations/20261204211700_listing_url_vehicle_ids_craigslist_post.sql
-- A second application changes nothing and passes its own guards.
\ir ../migrations/20261204211700_listing_url_vehicle_ids_craigslist_post.sql
RESET statement_timeout;
RESET lock_timeout;

SELECT pg_temp.ok('post id from a regional post page, any region, sub-area, slug, query, fragment, www, slash',
  public.craigslist_post_id('https://lasvegas.craigslist.org/cto/d/las-vegas-1972-chevy-k10/8010914250.html') = '8010914250'
  AND public.craigslist_post_id('https://sfbay.craigslist.org/eby/ctd/d/oakland-anything/8010914250.html?lang=en#x') = '8010914250'
  AND public.craigslist_post_id('HTTP://WWW.LasVegas.Craigslist.org/cto/d/x/8010914250.html/') = '8010914250'
  AND public.craigslist_post_id('  lasvegas.craigslist.org/cto/d/x/8010914250.html  ') = '8010914250');
SELECT pg_temp.ok('no post id from a share link, a search page, another host or nothing',
  public.craigslist_post_id('https://www.craigslist.org/view/d/las-vegas-1972-chevy-k10/tokenAAAAAAA') IS NULL
  AND public.craigslist_post_id('https://lasvegas.craigslist.org/search/cta?query=k10') IS NULL
  AND public.craigslist_post_id('https://barnfinds.com/craigslist-find/8010914250.html') IS NULL
  AND public.craigslist_post_id('https://notcraigslist.org/cto/d/x/8010914250.html') IS NULL
  AND public.craigslist_post_id(NULL) IS NULL AND public.craigslist_post_id('') IS NULL);
SELECT pg_temp.ok('episode post id from either column',
  public.craigslist_event_post_id('8010914250', 'https://www.craigslist.org/view/d/x/tok') = '8010914250'
  AND public.craigslist_event_post_id(NULL, 'https://denver.craigslist.org/ctd/d/x/7812345678.html') = '7812345678'
  AND public.craigslist_event_post_id('card:tok', 'https://www.craigslist.org/view/d/x/tok') IS NULL);

CREATE FUNCTION pg_temp.ids(u text) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(right(vehicle_id::text, 1) || ':' || matched_by, ' ' ORDER BY ord), '')
  FROM public.listing_url_vehicle_ids(u) WITH ORDINALITY AS r(vehicle_id, matched_by, ord) $$;

SELECT pg_temp.ok('pasted regional post page resolves every vehicle holding that post id (detail-ingest shape)',
  pg_temp.ids('https://lasvegas.craigslist.org/cto/d/las-vegas-1972-chevy-k10/8010914250.html')
    = 'a:craigslist_post_id f:craigslist_post_id');
SELECT pg_temp.ok('another region and slug for the same post id resolves the same; a BaT event with those digits does not',
  pg_temp.ids('https://www.reno.craigslist.org/cto/d/some-other-slug/8010914250.html?x=1') = 'a:craigslist_post_id f:craigslist_post_id');
SELECT pg_temp.ok('post id held only in a regional source_url resolves under another slug; exact link ranks discovery_url first',
  pg_temp.ids('https://denver.craigslist.org/cto/d/renamed/7812345678.html') = 'b:craigslist_post_id'
  AND pg_temp.ids('https://denver.craigslist.org/ctd/d/denver-1985-ford-f250/7812345678.html') = 'b:discovery_url');
SELECT pg_temp.ok('discovery_url only (no episode) resolves its exact link',
  pg_temp.ids('https://tucson.craigslist.org/cto/d/tucson-1966-mustang/7700000001.html/') = 'e:discovery_url');
SELECT pg_temp.ok('share link: listing_url first, then an episode that holds it (card-only vehicle too)',
  pg_temp.ids('https://www.craigslist.org/view/d/las-vegas-1972-chevy-k10/tokenAAAAAAA') = 'a:listing_url'
  AND pg_temp.ids('https://www.craigslist.org/view/d/cerritos-2020-silverado/cardCCCCCCCC') = 'c:craigslist_share_url'
  AND pg_temp.ids('https://craigslist.org/view/d/cerritos-2020-silverado/cardCCCCCCCC/') = 'c:craigslist_share_url');
SELECT pg_temp.ok('BaT link still resolves by listing_url in every typed form',
  pg_temp.ids('https://www.BringATrailer.com/listing/1973-porsche-911/?utm=x') = 'd:listing_url'
  AND pg_temp.ids('https://bringatrailer.com/listing/1973-porsche-911') = 'd:listing_url');
SELECT pg_temp.ok('unknown post id, card post page, junk and empty resolve nothing',
  pg_temp.ids('https://lasvegas.craigslist.org/cto/d/fake/1000000001.html') = ''
  AND pg_temp.ids('https://lasvegas.craigslist.org/search/cta') = ''
  AND pg_temp.ids('') = '' AND pg_temp.ids(NULL) = '' AND pg_temp.ids(repeat('x', 5000)) = '');

SELECT pg_temp.ok('index is valid, partial on craigslist, over the episode post id',
  (SELECT i.indisvalid AND pg_get_indexdef(i.indexrelid) LIKE '%craigslist_event_post_id(source_listing_id, source_url)%'
      AND pg_get_indexdef(i.indexrelid) LIKE '%WHERE (source_platform = ''craigslist''::text)%'
   FROM pg_index i WHERE i.indexrelid = 'public.idx_vehicle_events_craigslist_post_id'::regclass));
CREATE TEMP TABLE plan_lines (line text);
DO $$ DECLARE l text; BEGIN
  FOR l IN EXECUTE $q$EXPLAIN SELECT vehicle_id FROM public.vehicle_events e WHERE e.source_platform = 'craigslist'
    AND public.craigslist_event_post_id(e.source_listing_id, e.source_url) = '8010914250'$q$ LOOP
    INSERT INTO plan_lines VALUES (l);
  END LOOP;
END $$;
SELECT pg_temp.ok('the post-id lookup reads the partial index',
  EXISTS (SELECT 1 FROM plan_lines WHERE line LIKE '%idx_vehicle_events_craigslist_post_id%'));

SELECT pg_temp.ok('EXECUTE on the resolver is service_role only',
  has_function_privilege('service_role', 'public.listing_url_vehicle_ids(text)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.listing_url_vehicle_ids(text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.listing_url_vehicle_ids(text)', 'EXECUTE'));
SET ROLE service_role;
SELECT pg_temp.ok('service_role runs it',
  (SELECT count(*) FROM public.listing_url_vehicle_ids('https://lasvegas.craigslist.org/cto/d/x/8010914250.html')) = 2);
RESET ROLE;
